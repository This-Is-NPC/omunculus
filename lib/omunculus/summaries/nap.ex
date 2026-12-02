defmodule Omunculus.Summaries.Nap do
  @moduledoc """
  Harness-owned async post-run conversation memory maintenance. Nap folds
  immutable `[lo..hi]` source ranges into committed summary nodes, records the
  summarizer model call as a normal run model event, and advances the committed
  cursor only under CAS.
  """

  alias Omunculus.Id
  alias Omunculus.Store.{Events, Query, Runs, Summaries}

  @version "nap-v1"
  @tail_events 8
  @max_pairs 4

  @spec version() :: String.t()
  def version, do: @version

  @spec enqueue(Omunculus.Store.Connection.t(), map) :: {:ok, :enqueued | :noop} | {:error, term}
  def enqueue(conn, opts) do
    scope_type = opts[:scope_type] || "conversation"
    scope_id = opts[:scope_id]

    cond do
      not (is_binary(scope_id) and scope_id != "") ->
        {:ok, :noop}

      nap_inflight?(conn, scope_id) ->
        {:ok, :noop}

      true ->
        Task.start(fn ->
          _ = perform(conn, Map.merge(%{scope_type: scope_type, scope_id: scope_id}, opts))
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

    with {:ok, cursor} <- Summaries.cursor(conn, scope_type, scope_id),
         {:ok, ranges} <- eligible_ranges(conn, scope_type, scope_id, cursor, opts) do
      case ranges do
        [] -> {:ok, :noop, %{cursor: cursor}}
        _ -> fold_ranges(conn, scope_type, scope_id, summarizer_version, ranges, opts)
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
         {:ok, summary, usage, model_key} <- summarize(source, range, opts),
         {:ok, run_id} <- record_nap_run(conn, scope_id, summary, usage, model_key, opts),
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
  defp eligible?(%{committed_hi: committed_hi}, range), do: range.lo == committed_hi + 1

  defp ensure_missing(conn, scope_type, scope_id, summarizer_version, range, _cursor) do
    case Summaries.node_by_key(conn, scope_type, scope_id, range.lo, range.hi, summarizer_version) do
      {:ok, nil} -> {:ok, :missing}
      {:ok, _node} -> {:ok, :noop, %{reason: :duplicate}}
      {:error, _reason} = error -> error
    end
  end

  defp eligible_ranges(conn, scope_type, scope_id, cursor, opts) do
    tail = opts[:tail_events] || @tail_events
    max_pairs = opts[:max_pairs] || @max_pairs
    from = if(cursor, do: cursor.committed_hi + 1, else: 1)

    with {:ok, rows} <-
           Query.all(
             conn,
             """
             SELECT sequence FROM events
             WHERE conversation_id = ? AND sequence >= ?
             ORDER BY sequence
             """,
             [scope_id, from]
           ) do
      seqs = Enum.map(rows, & &1.sequence)
      stable = Enum.drop(seqs, -tail)

      ranges =
        stable
        |> Enum.chunk_every(2)
        |> Enum.filter(&(length(&1) == 2))
        |> Enum.take(max_pairs)
        |> Enum.map(fn [lo, hi] -> %{lo: lo, hi: hi} end)

      {:ok, if(scope_type == "conversation", do: ranges, else: [])}
    end
  end

  defp source_text(conn, "conversation", scope_id, lo, hi) do
    with {:ok, rows} <-
           Query.all(
             conn,
             """
             SELECT sequence, type, actor_kind, actor_id, body
             FROM events
             WHERE conversation_id = ? AND sequence >= ? AND sequence <= ?
             ORDER BY sequence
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

  defp summarize(source, range, opts) do
    model = opts[:model] || opts[:summarizer]

    cond do
      is_function(model, 1) ->
        case model.(%{source: source, range: range}) do
          {:ok, %{summary: summary} = reply} ->
            {:ok, summary, Map.get(reply, :usage, %{}),
             Map.get(reply, :model_key, opts[:model_key])}

          {:ok, summary} when is_binary(summary) ->
            {:ok, summary, %{}, opts[:model_key]}

          {:error, _} = error ->
            error

          other ->
            {:ok, to_string(other), %{}, opts[:model_key]}
        end

      is_binary(model) ->
        {:ok, "Summary [#{range.lo}..#{range.hi}]: #{String.slice(source, 0, 200)}", %{}, model}

      true ->
        {:ok, "Summary [#{range.lo}..#{range.hi}]: #{String.slice(source, 0, 200)}", %{},
         opts[:model_key]}
    end
  end

  defp record_nap_run(conn, conversation_id, summary, usage, model_key, opts) do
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
         reply = model_reply(summary, usage, model_key),
         {:ok, _event} <- Runs.record_model(conn, run_id, Jason.encode!(reply)),
         {:ok, _closed} <- Runs.close(conn, run_id) do
      {:ok, run_id}
    end
  end

  defp model_reply(summary, usage, model_key) do
    reply = %{"content" => summary, "usage" => normalize_usage(usage)}

    if is_binary(model_key) and model_key != "",
      do: Map.put(reply, "model_key", model_key),
      else: reply
  end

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
                 Summaries.committed_nodes(conn, scope_type, scope_id, 1, committed_hi) do
            nodes =
              nodes |> Enum.sort_by(&{&1.lo, -(&1.hi - &1.lo)}) |> Enum.uniq_by(&{&1.lo, &1.hi})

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
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.flat_map(fn
      [a, b] when a.hi + 1 == b.lo -> [{a, b}]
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
         {:ok, summary, usage, model_key} <- summarize(source, range, opts),
         {:ok, run_id} <- record_nap_run(conn, scope_id, summary, usage, model_key, opts) do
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
