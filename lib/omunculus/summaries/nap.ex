defmodule Omunculus.Summaries.Nap do
  @moduledoc """
  Harness-owned async post-run conversation memory maintenance. Nap folds
  immutable `[lo..hi]` source ranges of non-nap events into committed summary
  nodes using the project's configured model, records each summarizer model
  call as an internal `via = "nap"` run, and advances the committed cursor only
  under CAS.
  """

  alias Omunculus.{Config, Id, Prompt}
  alias Omunculus.Store.{Events, Query, Runs, Summaries}

  @version "nap-v1"
  @leaf_events 24
  @tail_events 32
  @max_chunks 4

  @summarizer_instructions """
  You summarize older conversation history for an AI team's memory.
  Write a concise, factual summary in plain text covering the key requests,
  decisions, answers, files or artifacts mentioned, and outcomes. Keep it brief
  and omit raw event metadata or formatting boilerplate.
  """

  @spec version() :: String.t()
  def version, do: @version

  @spec leaf_events() :: pos_integer
  def leaf_events, do: @leaf_events

  @spec tail_events() :: non_neg_integer
  def tail_events, do: @tail_events

  @doc """
  Resolves the `[models.<key>]` key for conversation summarization from `config`,
  avoiding `Omunculus.Model.Fake`. Prefers an explicit `model_key`, an
  `[agents.memory]` or `[models.memory]` configuration, the triggering
  `source_agent`'s model, `default_agent`'s model, or a depth-0 agent's model.
  Returns `nil` when the resolved model is fake or no real model is configured.
  """
  @spec model_key(Config.t(), map) :: String.t() | nil
  def model_key(%Config{} = config, opts \\ %{}) do
    candidates = [
      opts[:model_key],
      agent_model(config, opts[:agent] || "memory"),
      if(Map.has_key?(config.models, "memory"), do: "memory"),
      agent_model(config, opts[:source_agent]),
      agent_model(config, config.default_agent),
      depth_zero_model(config)
    ]

    case Enum.find(candidates, &usable_model_key?(config, &1)) do
      nil ->
        # If an explicit/agent candidate named a configured model (e.g. `fake`),
        # respect that instead of silently routing to an unrelated model.
        if Enum.any?(candidates, &configured_model_key?(config, &1)) do
          nil
        else
          first_usable_model_key(config)
        end

      key ->
        key
    end
  end

  @spec enqueue(Omunculus.Store.Connection.t(), map) :: {:ok, :enqueued | :noop} | {:error, term}
  def enqueue(conn, opts) do
    scope_type = opts[:scope_type] || "conversation"
    scope_id = opts[:scope_id]

    cond do
      not (is_binary(scope_id) and scope_id != "") ->
        {:ok, :noop}

      not has_summarizer?(opts) ->
        {:ok, :noop}

      nap_inflight?(conn, scope_id) ->
        {:ok, :noop}

      true ->
        Task.start(fn ->
          try do
            _ = perform(conn, Map.merge(%{scope_type: scope_type, scope_id: scope_id}, opts))
          rescue
            _ -> :ok
          catch
            _, _ -> :ok
          end
        end)

        {:ok, :enqueued}
    end
  end

  defp nap_inflight?(conn, scope_id) do
    case Query.one(
           conn,
           "SELECT id FROM runs WHERE conversation_id = ? AND via = 'nap' AND status = 'open' LIMIT 1",
           [scope_id]
         ) do
      {:ok, nil} -> false
      {:ok, _run} -> true
      {:error, _} -> false
    end
  end

  @spec perform(Omunculus.Store.Connection.t(), map) ::
          {:ok, :noop | :committed | :deferred, map} | {:error, term}
  def perform(conn, opts) do
    scope_type = opts[:scope_type] || "conversation"
    scope_id = opts[:scope_id]
    summarizer_version = opts[:summarizer_version] || @version

    if not has_summarizer?(opts) do
      {:ok, :noop, %{reason: :no_model}}
    else
      with {:ok, cursor} <- Summaries.cursor(conn, scope_type, scope_id),
           {:ok, ranges} <- eligible_ranges(conn, scope_type, scope_id, cursor, opts) do
        case ranges do
          [] -> {:ok, :noop, %{cursor: cursor}}
          _ -> fold_ranges(conn, scope_type, scope_id, summarizer_version, ranges, opts)
        end
      end
    end
  end

  defp fold_ranges(conn, scope_type, scope_id, summarizer_version, ranges, opts) do
    result =
      Enum.reduce_while(ranges, {:ok, :noop, %{}}, fn range, _acc ->
        case fold_range(conn, scope_type, scope_id, summarizer_version, range, opts) do
          {:ok, :noop, info} -> {:cont, {:ok, :noop, info}}
          {:ok, :committed, info} -> {:cont, {:ok, :committed, info}}
          {:error, _reason} = error -> {:halt, error}
        end
      end)

    case result do
      {:ok, :committed, _info} = ok ->
        _ = build_parents(conn, scope_type, scope_id, summarizer_version, opts)
        ok

      other ->
        other
    end
  end

  defp fold_range(conn, scope_type, scope_id, summarizer_version, range, opts) do
    with {:ok, cursor} <- Summaries.cursor(conn, scope_type, scope_id),
         expected_hi = cursor && cursor.committed_hi,
         true <- eligible?(cursor, range),
         {:ok, :missing} <-
           ensure_missing(conn, scope_type, scope_id, summarizer_version, range, cursor),
         {:ok, source} <- source_text(conn, scope_type, scope_id, range.lo, range.hi),
         true <- source != "",
         {:ok, summary, usage, model_key, provider_model} <- summarize(source, range, opts),
         {:ok, run_id} <-
           record_nap_run(conn, scope_id, summary, usage, model_key, provider_model, opts),
         {:ok, {status, result}} <-
           commit(
             conn,
             scope_type,
             scope_id,
             summarizer_version,
             range,
             summary,
             source,
             run_id,
             expected_hi
           ) do
      {:ok, status, %{result: result, run_id: run_id}}
    else
      false -> {:ok, :noop, %{reason: :stale}}
      {:ok, :noop, info} -> {:ok, :noop, info}
      {:error, _reason} = error -> error
    end
  end

  defp eligible?(nil, _range), do: true
  defp eligible?(%{committed_hi: committed_hi}, range), do: range.lo > committed_hi

  defp ensure_missing(conn, scope_type, scope_id, summarizer_version, range, _cursor) do
    case Summaries.node_by_key(conn, scope_type, scope_id, range.lo, range.hi, summarizer_version) do
      {:ok, nil} -> {:ok, :missing}
      {:ok, _node} -> {:ok, :noop, %{reason: :duplicate}}
      {:error, _reason} = error -> error
    end
  end

  defp eligible_ranges(conn, scope_type, scope_id, cursor, opts) do
    leaf_events = max(opts[:leaf_events] || @leaf_events, 1)
    tail = max(opts[:tail_events] || @tail_events, 0)
    max_chunks = max(opts[:max_chunks] || opts[:max_pairs] || @max_chunks, 1)
    from = if(cursor, do: cursor.committed_hi + 1, else: 1)

    with {:ok, rows} <-
           Query.all(
             conn,
             """
             SELECT e.sequence FROM events e
             LEFT JOIN runs r ON r.id = e.run_id
             WHERE e.conversation_id = ?
               AND e.sequence >= ?
               AND COALESCE(r.via, '') != 'nap'
               AND NOT (COALESCE(e.actor_kind, '') = 'agent' AND COALESCE(e.actor_id, '') = 'memory')
             ORDER BY e.sequence
             """,
             [scope_id, from]
           ) do
      seqs = Enum.map(rows, & &1.sequence)
      stable = if(tail == 0, do: seqs, else: Enum.drop(seqs, -tail))

      ranges =
        stable
        |> Enum.chunk_every(leaf_events)
        |> Enum.filter(&(length(&1) == leaf_events))
        |> Enum.take(max_chunks)
        |> Enum.map(fn chunk -> %{lo: List.first(chunk), hi: List.last(chunk)} end)

      {:ok, if(scope_type == "conversation", do: ranges, else: [])}
    end
  end

  defp source_text(conn, "conversation", scope_id, lo, hi) do
    with {:ok, rows} <-
           Query.all(
             conn,
             """
             SELECT e.sequence, e.type, e.actor_kind, e.actor_id, e.body
             FROM events e
             LEFT JOIN runs r ON r.id = e.run_id
             WHERE e.conversation_id = ?
               AND e.sequence >= ?
               AND e.sequence <= ?
               AND COALESCE(r.via, '') != 'nap'
               AND NOT (COALESCE(e.actor_kind, '') = 'agent' AND COALESCE(e.actor_id, '') = 'memory')
             ORDER BY e.sequence
             """,
             [scope_id, lo, hi]
           ) do
      text =
        Enum.map_join(rows, "\n", fn row ->
          body = row.body |> to_string() |> String.slice(0, 500)
          "[#{row.sequence}] #{row.type} #{row.actor_kind || "?"}:#{row.actor_id || "?"} #{body}"
        end)

      {:ok, text}
    end
  end

  defp source_text(_conn, _scope, _id, _lo, _hi), do: {:ok, ""}

  defp has_summarizer?(opts) do
    cond do
      is_function(opts[:model] || opts[:summarizer], 1) -> true
      match?(%Config{}, opts[:config]) -> is_binary(model_key(opts[:config], opts))
      true -> false
    end
  end

  defp agent_model(%Config{agents: agents}, name) when is_binary(name) do
    case Map.get(agents, name) do
      %{model: model} when is_binary(model) -> model
      _ -> nil
    end
  end

  defp agent_model(_config, _name), do: nil

  defp depth_zero_model(%Config{} = config) do
    case Config.agents_at_depth(config, 0) do
      [{_name, %{model: model}} | _] when is_binary(model) -> model
      _ -> nil
    end
  end

  defp configured_model_key?(%Config{models: models}, key) when is_binary(key),
    do: Map.has_key?(models, key)

  defp configured_model_key?(_config, _key), do: false

  defp usable_model_key?(%Config{models: models}, key) when is_binary(key) do
    case Map.get(models, key) do
      %{module: Omunculus.Model.Fake} -> false
      %{} -> true
      _ -> false
    end
  end

  defp usable_model_key?(_config, _key), do: false

  defp first_usable_model_key(%Config{models: models}) do
    models
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.find_value(fn
      {_key, %{module: Omunculus.Model.Fake}} -> nil
      {key, _spec} -> key
    end)
  end

  defp summarize(source, range, opts) do
    model = opts[:model] || opts[:summarizer]

    cond do
      is_function(model, 1) ->
        call_custom_summarizer(model, source, range, opts)

      match?(%Config{}, opts[:config]) ->
        call_configured_model(opts[:config], source, range, opts)

      true ->
        {:ok, :noop, %{reason: :no_model}}
    end
  end

  defp call_custom_summarizer(model, source, range, opts) do
    case model.(%{source: source, range: range}) do
      {:ok, %{summary: summary} = reply} ->
        {:ok, summary, Map.get(reply, :usage, %{}), Map.get(reply, :model_key, opts[:model_key]),
         Map.get(reply, :model)}

      {:ok, summary} when is_binary(summary) ->
        {:ok, summary, %{}, opts[:model_key], nil}

      {:error, _} = error ->
        error

      other ->
        {:ok, to_string(other), %{}, opts[:model_key], nil}
    end
  end

  defp call_configured_model(config, source, range, opts) do
    case model_key(config, opts) do
      nil ->
        {:ok, :noop, %{reason: :no_model}}

      key ->
        with {:ok, model_fun} <- Config.model(config, key) do
          invoke_model(model_fun, key, source, range, opts)
        end
    end
  end

  defp invoke_model(model_fun, key, source, range, opts) do
    prompt = %Prompt{
      instructions: @summarizer_instructions,
      context: "Summarize conversation events [#{range.lo}..#{range.hi}]:\n\n#{source}"
    }

    ref = make_ref()
    Process.put(ref, [])

    record = fn reply ->
      Process.put(ref, [reply | Process.get(ref, [])])
      :ok
    end

    call = fn _name, _args -> {:error, :no_tools} end
    delta = fn _text -> :ok end

    try do
      case model_fun.(prompt, [], call, record, delta, opts[:execution]) do
        {:ok, text} when is_binary(text) ->
          summary = String.trim(text)

          if summary == "" do
            {:error, :empty_summary}
          else
            recorded = Process.get(ref, []) |> List.first()
            {usage, provider_model} = extract_reply_meta(recorded)
            {:ok, summary, usage, key, provider_model}
          end

        {:error, _reason} = error ->
          error

        other ->
          {:error, {:unexpected_model_reply, other}}
      end
    after
      Process.delete(ref)
    end
  end

  defp extract_reply_meta(%{} = reply) do
    usage = Map.get(reply, "usage") || Map.get(reply, :usage) || %{}
    provider_model = Map.get(reply, "model") || Map.get(reply, :model)
    {normalize_usage(usage), if(is_binary(provider_model), do: provider_model)}
  end

  defp extract_reply_meta(_other), do: {%{}, nil}

  defp record_nap_run(conn, conversation_id, summary, usage, model_key, provider_model, opts) do
    run_id = Id.new()
    now = Events.now()
    agent = opts[:agent] || "memory"

    with :ok <-
           Query.insert(conn, :runs, %{
             id: run_id,
             conversation_id: conversation_id,
             work_id: nil,
             prompt_id: nil,
             event_id: nil,
             agent: agent,
             depth: "0",
             via: "nap",
             request_id: nil,
             cause_id: nil,
             tools: "[]",
             status: "open",
             started_at: now
           }),
         reply = model_reply(summary, usage, model_key, provider_model),
         {:ok, _event} <- Runs.record_model(conn, run_id, Jason.encode!(reply)),
         {:ok, _closed} <- Runs.close(conn, run_id) do
      {:ok, run_id}
    end
  end

  defp model_reply(summary, usage, model_key, provider_model) do
    %{"content" => summary, "usage" => normalize_usage(usage)}
    |> maybe_put_string("model_key", model_key)
    |> maybe_put_string("model", provider_model)
  end

  defp maybe_put_string(map, key, value) when is_binary(value) and value != "",
    do: Map.put(map, key, value)

  defp maybe_put_string(map, _key, _value), do: map

  defp normalize_usage(usage) when is_map(usage), do: usage
  defp normalize_usage(_), do: %{}

  defp commit(
         conn,
         scope_type,
         scope_id,
         summarizer_version,
         range,
         summary,
         source,
         run_id,
         expected_hi
       ) do
    node = %{
      id: Id.new(),
      scope_type: scope_type,
      scope_id: scope_id,
      lo: range.lo,
      hi: range.hi,
      summarizer_version: summarizer_version,
      summary: summary,
      summary_format: "text",
      parent_id: nil,
      child_lo_id: nil,
      child_hi_id: nil,
      source_hash: :crypto.hash(:sha256, source) |> Base.encode16(case: :lower),
      created_at: Events.now(),
      created_run_id: run_id
    }

    Summaries.commit(conn, node, expected_hi)
  end

  defp build_parents(conn, scope_type, scope_id, summarizer_version, opts) do
    Enum.reduce_while(1..4, :ok, fn _level, _acc ->
      case merge_one_level(conn, scope_type, scope_id, summarizer_version, opts) do
        {:ok, 0} -> {:halt, :ok}
        {:ok, _n} -> {:cont, :ok}
        {:error, _} -> {:halt, :ok}
      end
    end)
  end

  defp merge_one_level(conn, scope_type, scope_id, summarizer_version, opts) do
    with {:ok, cursor} <- Summaries.cursor(conn, scope_type, scope_id) do
      case cursor do
        nil ->
          {:ok, 0}

        %{committed_hi: committed_hi} ->
          with {:ok, nodes} <-
                 Summaries.covering(conn, scope_type, scope_id, 1, committed_hi) do
            pairs = adjacent_pairs(nodes)

            merged =
              Enum.reduce(pairs, 0, fn {left, right}, acc ->
                case merge_pair(conn, scope_type, scope_id, summarizer_version, left, right, opts) do
                  {:ok, {:committed, _}} -> acc + 1
                  _ -> acc
                end
              end)

            {:ok, merged}
          end
      end
    end
  end

  defp adjacent_pairs(nodes) do
    nodes
    |> Enum.sort_by(&{&1.lo, &1.hi})
    |> Enum.chunk_every(2, 2, :discard)
    |> Enum.flat_map(fn
      [a, b] when a.hi < b.lo -> [{a, b}]
      _ -> []
    end)
    |> Enum.uniq_by(fn {a, b} -> {a.lo, b.hi} end)
  end

  defp merge_pair(conn, scope_type, scope_id, summarizer_version, left, right, opts) do
    range = %{lo: left.lo, hi: right.hi}

    source =
      "LEFT [#{left.lo}..#{left.hi}]: #{left.summary}\nRIGHT [#{right.lo}..#{right.hi}]: #{right.summary}"

    with {:ok, cursor} <- Summaries.cursor(conn, scope_type, scope_id),
         {:ok, :missing} <-
           ensure_missing(conn, scope_type, scope_id, summarizer_version, range, cursor),
         {:ok, summary, usage, model_key, provider_model} <- summarize(source, range, opts),
         {:ok, run_id} <-
           record_nap_run(conn, scope_id, summary, usage, model_key, provider_model, opts) do
      node = %{
        id: Id.new(),
        scope_type: scope_type,
        scope_id: scope_id,
        lo: range.lo,
        hi: range.hi,
        summarizer_version: summarizer_version,
        summary: summary,
        summary_format: "text",
        parent_id: nil,
        child_lo_id: left.id,
        child_hi_id: right.id,
        source_hash: :crypto.hash(:sha256, source) |> Base.encode16(case: :lower),
        created_at: Events.now(),
        created_run_id: run_id
      }

      Summaries.commit(conn, node, cursor && cursor.committed_hi)
    else
      {:ok, :noop, info} -> {:ok, :noop, info}
      {:error, _reason} = error -> error
    end
  end
end
