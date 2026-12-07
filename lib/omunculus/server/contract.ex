defmodule Omunculus.Server.Contract do
  @moduledoc "The versioned public representation of project state and events."

  @version 1

  @doc "The states a work is in, as the store keeps them."
  @spec work_states() :: [String.t()]
  def work_states, do: ~w(open waiting done cancelled)

  defp cursor(nil), do: nil
  defp cursor(sequence), do: Base.url_encode64(<<sequence::unsigned-64>>, padding: false)

  @spec decode_cursor(String.t() | nil) :: {:ok, non_neg_integer} | {:error, :invalid}
  def decode_cursor(nil), do: {:ok, 0}

  def decode_cursor(value) when is_binary(value) do
    case Base.url_decode64(value, padding: false) do
      {:ok, <<sequence::unsigned-64>>} -> {:ok, sequence}
      _ -> {:error, :invalid}
    end
  end

  def decode_cursor(_), do: {:error, :invalid}

  @doc "The versions of artifacts, grouped by artifact."
  @spec artifacts([map]) :: [map]
  def artifacts(versions) do
    versions
    |> Omunculus.Artifacts.group()
    |> Enum.map(fn artifact ->
      latest = List.last(artifact["versions"])
      retention = Omunculus.Artifacts.retention_of(latest || artifact)

      artifact
      |> Map.put("retention", retention)
      |> Map.update!("versions", fn versions ->
        Enum.map(versions, fn version ->
          version
          |> Map.take(~w(conversation_id version media_type bytes sha256 note at by work_id))
          |> Map.put("retention", Omunculus.Artifacts.retention_of(version))
        end)
      end)
    end)
  end

  @spec event(String.t(), map) :: map
  def event(project_id, event) do
    %{
      v: @version,
      cursor: cursor(event.sequence),
      project: project_id,
      conversation_id: event.conversation_id,
      type: event.type,
      at: event.at,
      actor: actor(event),
      origin: origin(event),
      run_id: event.run_id,
      work_id: event.work_id,
      request_id: event.request_id,
      released_by: event.released_by,
      inbox_id: event.inbox_id,
      prompt_id: event.prompt_id,
      comment_id: event.comment_id,
      body: body(event.body)
    }
  end

  @spec delta(String.t(), map) :: map
  def delta(project_id, delta) do
    %{
      v: @version,
      project: project_id,
      type: "run.delta",
      conversation_id: delta.conversation_id,
      run_id: delta.run_id,
      work_id: delta.work_id,
      text: delta.text
    }
  end

  @doc "A transient project stream notification frame (e.g. `device_auth`, `budget_warning`)."
  @spec stream_notice(String.t(), String.t(), map) :: map
  def stream_notice(project_id, type, payload) when is_binary(type) and is_map(payload) do
    %{
      v: @version,
      project: project_id,
      type: type,
      conversation_id: Map.get(payload, :conversation_id) || Map.get(payload, "conversation_id"),
      at:
        Map.get(payload, :at) || Map.get(payload, "at") ||
          DateTime.utc_now() |> DateTime.to_iso8601(),
      body: payload
    }
  end

  @doc "Serializes a project's sandbox process resource summary."
  @spec resources(map) :: map
  def resources(summary) when is_map(summary) do
    %{
      active_processes: Map.get(summary, :active_processes, 0),
      rss_bytes: Map.get(summary, :rss_bytes, 0),
      peak_rss_bytes: Map.get(summary, :peak_rss_bytes, 0),
      cpu_ms: Map.get(summary, :cpu_ms, 0),
      runs:
        summary
        |> Map.get(:runs, [])
        |> Enum.map(&resource_run/1)
    }
  end

  defp resource_run(run) do
    %{
      run_id: Map.get(run, :run_id),
      work_id: Map.get(run, :work_id),
      os_pid: Map.get(run, :os_pid),
      status: to_string(Map.get(run, :status, "completed")),
      rss_bytes: Map.get(run, :rss_bytes, 0),
      peak_rss_bytes: Map.get(run, :peak_rss_bytes, 0),
      cpu_ms: Map.get(run, :cpu_ms, 0),
      pids: Map.get(run, :pids, []),
      started_at: Map.get(run, :started_at),
      finished_at: Map.get(run, :finished_at)
    }
  end

  @doc "Serializes a pure `git merge-tree` conflict report for a work branch."
  @spec conflicts(map) :: map
  def conflicts(report) when is_map(report) do
    %{
      work_id: report.work_id,
      branch: report.branch,
      base: report.base,
      conflicted: report.conflicted,
      files:
        Enum.map(report.files, fn file ->
          %{
            path: file.path,
            hunks:
              Enum.map(file.hunks, fn hunk ->
                %{
                  index: hunk.index,
                  current: hunk.current,
                  incoming: hunk.incoming,
                  raw: hunk.raw
                }
              end)
          }
        end)
    }
  end

  @doc "Serializes a batch worktree merge result."
  @spec merge_batch(map) :: map
  def merge_batch(result) when is_map(result) do
    %{
      merged: Map.get(result, :merged, []),
      conflicts:
        Enum.map(Map.get(result, :conflicts, []), fn item ->
          %{work_id: item.work_id, paths: item.paths}
        end),
      errors:
        Enum.map(Map.get(result, :errors, []), fn item ->
          %{work_id: item.work_id, reason: to_string(item.reason)}
        end)
    }
  end

  @doc "Serializes configured peer nodes with raw tokens and env var names redacted."
  @spec nodes([map]) :: [map]
  def nodes(list) when is_list(list) do
    Enum.map(list, fn node ->
      url = Map.get(node, :url)
      socket = Map.get(node, :socket)
      token = Map.get(node, :token)
      token_env = Map.get(node, :token_env)

      %{
        id: Map.fetch!(node, :id),
        kind: if(is_binary(url) and url != "", do: "http", else: "socket"),
        url: url,
        socket: socket,
        auth_configured:
          (is_binary(token) and token != "") or (is_binary(token_env) and token_env != "")
      }
    end)
  end

  @doc "Serializes an OAuth 2.0 Device Authorization session without leaking `device_code`."
  @spec device_auth(map) :: map
  def device_auth(session) when is_map(session) do
    %{
      provider: Map.get(session, :provider) || Map.get(session, "provider"),
      user_code: Map.get(session, :user_code) || Map.get(session, "user_code"),
      verification_uri:
        Map.get(session, :verification_uri) || Map.get(session, "verification_uri"),
      verification_uri_complete:
        Map.get(session, :verification_uri_complete) ||
          Map.get(session, "verification_uri_complete"),
      interval: Map.get(session, :interval) || Map.get(session, "interval"),
      expires_in: Map.get(session, :expires_in) || Map.get(session, "expires_in")
    }
  end

  @doc "Serializes cross-project analytics aggregation."
  @spec analytics(map) :: map
  def analytics(report) when is_map(report) do
    totals = Map.get(report, :totals, %{})

    %{
      totals: %{
        spend_usd: Map.get(totals, :spend_usd, 0.0),
        input_tokens: Map.get(totals, :input_tokens, 0),
        output_tokens: Map.get(totals, :output_tokens, 0),
        cache_read_tokens: Map.get(totals, :cache_read_tokens, 0),
        runs: Map.get(totals, :runs, 0),
        works: Map.get(totals, :works, 0),
        done_works: Map.get(totals, :done_works, 0),
        artifacts: Map.get(totals, :artifacts, 0),
        saved_artifacts: Map.get(totals, :saved_artifacts, 0),
        temp_artifacts: Map.get(totals, :temp_artifacts, 0),
        commits: Map.get(totals, :commits, 0),
        lines_added: Map.get(totals, :lines_added, 0),
        lines_removed: Map.get(totals, :lines_removed, 0)
      },
      top_agents:
        Enum.map(Map.get(report, :top_agents, []), fn item ->
          %{
            agent: item.agent,
            project_id: item.project_id,
            model: item.model,
            runs: item.runs,
            works: item.works,
            spend_usd: item.spend_usd,
            tokens: item.tokens
          }
        end),
      top_projects:
        Enum.map(Map.get(report, :top_projects, []), fn item ->
          %{
            project_id: item.project_id,
            runs: item.runs,
            works: item.works,
            spend_usd: item.spend_usd,
            artifacts: item.artifacts,
            rss_bytes: item.rss_bytes,
            peak_rss_bytes: item.peak_rss_bytes,
            cpu_ms: item.cpu_ms
          }
        end),
      top_models:
        Enum.map(Map.get(report, :top_models, []), fn item ->
          %{
            model: item.model,
            provider: item.provider,
            calls: item.calls,
            tokens: item.tokens,
            cache_hit_pct: item.cache_hit_pct,
            spend_usd: item.spend_usd
          }
        end),
      daily:
        Enum.map(Map.get(report, :daily, []), fn item ->
          %{
            date: item.date,
            runs: item.runs,
            works: item.works,
            spend_usd: item.spend_usd
          }
        end),
      resources:
        Enum.map(Map.get(report, :resources, []), fn item ->
          %{
            project_id: item.project_id,
            active_processes: item.active_processes,
            rss_bytes: item.rss_bytes,
            peak_rss_bytes: item.peak_rss_bytes,
            cpu_ms: item.cpu_ms
          }
        end)
    }
  end

  @spec item(atom, map) :: map
  def item(:works, row),
    do:
      Map.take(
        row,
        ~w(id conversation_id parent_id workspace assignee title goal workflow stage state waiting created_at updated_at)a
      )

  def item(:runs, row),
    do:
      Map.take(
        row,
        ~w(id work_id agent depth via request_id status started_at finished_at origin_issuer origin_subject)a
      )

  def item(:prompts, row),
    do: Map.take(row, ~w(id kind body subject run_id created_at actor_issuer actor_subject)a)

  def item(:requests, row) do
    row
    |> Map.take(
      ~w(id run_id requester work_id options arbiter status created_at reason workflow stage origins interception)a
    )
    |> Map.update!(:options, &body/1)
    |> Map.update!(:requester, &body/1)
    |> Map.update!(:arbiter, &body/1)
    |> Map.update(:interception, nil, &interception/1)
    |> Map.update(
      :origins,
      %{},
      &Map.new(&1, fn {part, origin} -> {part, item(:requests, origin)} end)
    )
  end

  def item(:inbox, row),
    do: Map.take(row, ~w(id run_id agent work_id read_at created_at)a)

  defp interception(nil), do: nil

  defp interception(review),
    do: %{
      action: review.action,
      summary: review.summary,
      target: Omunculus.Store.Interception.target_label(review.target),
      args: Omunculus.Store.Interception.lines(review.emit),
      files: Omunculus.Store.Interception.files(review.emit),
      level: review.level,
      under: review.under,
      step: review.step + 1,
      of: length(review.reviewers)
    }

  def member(row), do: Map.take(row, ~w(issuer subject role updated_at)a)

  def read_mark(row),
    do: Map.take(row, ~w(conversation_id issuer subject read_sequence read_event_id updated_at)a)

  @doc """
  Usage per agent and per work, from the model `calls` of `Access.usage/3`.
  Each call is priced by the model of `config` that made it
  (`Omunculus.Config.model_key/3`), shown by that key, with the provider's id
  as `provider`. An entry holds the totals, its `usd` (nil when no call has a
  price), the `models` used and those `unpriced`. A work has `own`, its
  calls, with each call's model, provider and `usd` in `calls`, and `branch`,
  with the works below it, `parents` mapping a work to its parent. Work "" is
  the calls made outside any work.
  """
  def usage(calls, parents, config) do
    calls =
      for call <- calls do
        model = Omunculus.Config.model_key(config, call.agent, call.reply)
        price = model && Omunculus.Config.price(config, model)

        call
        |> Map.delete(:reply)
        |> Map.merge(%{
          model: model,
          provider: call.reply["model"],
          usd: price && Omunculus.Usage.spend(call.totals, price)
        })
      end

    agents =
      calls
      |> Enum.group_by(& &1.agent)
      |> Enum.sort()
      |> Enum.map(fn {agent, own} -> Map.put(entry(own), :agent, agent) end)

    own = Enum.group_by(calls, & &1.work)

    branch =
      Enum.reduce(calls, %{}, fn call, acc ->
        call.work
        |> lineage(parents)
        |> Enum.reduce(acc, fn id, acc -> Map.update(acc, id, [call], &[call | &1]) end)
      end)

    works =
      for {id, below} <- Enum.sort(branch) do
        mine = Map.get(own, id, [])

        %{
          work: id,
          own: entry(mine),
          branch: entry(Enum.reverse(below)),
          calls:
            for call <- mine do
              call.totals
              |> Map.take([:fresh, :cache_write, :cached, :output])
              |> Map.merge(%{model: call.model, provider: call.provider, usd: call.usd})
            end
        }
      end

    total = entry(calls)
    %{agents: agents, works: works, total: %{total | usd: total.usd || 0.0}}
  end

  # A work and its ancestors; "" has none.
  defp lineage("", _parents), do: [""]

  defp lineage(id, parents),
    do: [id | if(parents[id], do: lineage(parents[id], parents), else: [])]

  defp entry(calls) do
    priced = Enum.filter(calls, & &1.usd)

    calls
    |> Enum.map(& &1.totals)
    |> Omunculus.Usage.total()
    |> Map.merge(%{
      usd: if(priced == [], do: nil, else: Enum.reduce(priced, 0.0, &(&1.usd + &2))),
      models: calls |> Enum.map(& &1.model) |> Enum.reject(&is_nil/1) |> Enum.uniq(),
      unpriced:
        calls
        |> Enum.reject(& &1.usd)
        |> Enum.map(& &1.model)
        |> Enum.reject(&is_nil/1)
        |> Enum.uniq()
    })
  end

  def conversation(row),
    do: Map.take(row, ~w(id created_at created_issuer created_subject job)a)

  def accepted(result) do
    result
    |> Map.update!("cursor", &cursor/1)
    |> Map.put("status", "accepted")
  end

  def created(%{id: id, cursor: sequence}), do: %{id: id, cursor: cursor(sequence)}

  def snapshot(%{conversation: conversation, items: items, cursor: sequence}) do
    %{
      v: @version,
      conversation: conversation(conversation),
      cursor: cursor(sequence),
      works: Enum.map(items.works, &item(:works, &1)),
      runs: Enum.map(items.runs, &item(:runs, &1)),
      prompts: Enum.map(items.prompts, &item(:prompts, &1)),
      requests: Enum.map(items.requests, &item(:requests, &1)),
      inbox: Enum.map(items.inbox, &item(:inbox, &1))
    }
  end

  defp actor(%{actor_kind: "human"} = event),
    do: %{kind: "human", issuer: event.actor_issuer, subject: event.actor_subject}

  defp actor(%{actor_kind: "agent"} = event), do: %{kind: "agent", id: event.actor_id}
  defp actor(%{actor_kind: "harness"}), do: %{kind: "harness"}
  defp actor(_), do: nil

  defp origin(%{origin_issuer: issuer, origin_subject: subject})
       when is_binary(issuer) and is_binary(subject),
       do: %{issuer: issuer, subject: subject}

  defp origin(_), do: nil

  defp body(body) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, decoded} -> decoded
      _ -> body
    end
  end

  defp body(body), do: body
end
