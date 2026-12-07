defmodule Omunculus.Server.Analytics do
  @moduledoc """
  Cross-project analytics aggregator over readable project stores and live
  sandbox resource summaries (`Omunculus.Execution.Resources`).
  """

  alias Omunculus.{Artifacts, Config, Project, Usage}
  alias Omunculus.Execution.Resources
  alias Omunculus.Store.{Access, Query}

  @type project_input ::
          String.t()
          | {String.t(), Project.t()}
          | {String.t(), Project.t(), Access.principal() | nil}
          | %{required(:id) => String.t(), required(:project) => Project.t()}

  @type report :: %{
          totals: map(),
          top_agents: [map()],
          top_projects: [map()],
          top_models: [map()],
          daily: [map()],
          resources: [map()]
        }

  @doc """
  Aggregates usage, runs, works, artifacts, code changes, daily activity, and
  sandbox CPU/RAM metrics across `projects`.

  Unreachable or closed stores are skipped without crashing.

  Options:
  - `:days` — optional positive integer window (`7`, `30`, `90`, or `nil` for all time)
  - `:principal` — optional default principal for RBAC scoping when not specified per project
  - `:now` — optional `DateTime.t()` reference clock (default `DateTime.utc_now()`)
  """
  @spec aggregate([project_input()], keyword()) :: report()
  def aggregate(projects, opts \\ []) when is_list(projects) and is_list(opts) do
    days = normalize_days(Keyword.get(opts, :days))
    default_principal = Keyword.get(opts, :principal)
    now = Keyword.get(opts, :now, DateTime.utc_now())
    today = DateTime.to_date(now)
    cutoff_date = if is_integer(days), do: Date.add(today, -(days - 1)), else: nil

    per_project =
      projects
      |> Enum.map(&collect_project(&1, default_principal, cutoff_date))
      |> Enum.reject(&(&1 == :skip))

    merge_reports(per_project, days, today)
  end

  defp normalize_days(days) when is_integer(days) and days > 0, do: days
  defp normalize_days(_other), do: nil

  defp collect_project(entry, default_principal, cutoff_date) do
    case resolve_entry(entry, default_principal) do
      {:ok, project_id, %Project{conn: conn} = project, principal, preloaded_config}
      when not is_nil(conn) ->
        do_collect_project(project_id, project, principal, preloaded_config, cutoff_date)

      _ ->
        :skip
    end
  rescue
    _ -> :skip
  catch
    :exit, _ -> :skip
  end

  defp resolve_entry(project_id, default_principal) when is_binary(project_id) do
    {:ok, project_id, Omunculus.Server.Project.project(project_id), default_principal, nil}
  end

  defp resolve_entry({project_id, %Project{} = project}, default_principal)
       when is_binary(project_id) do
    {:ok, project_id, project, default_principal, nil}
  end

  defp resolve_entry({project_id, %Project{} = project, principal}, _default_principal)
       when is_binary(project_id) do
    {:ok, project_id, project, principal, nil}
  end

  defp resolve_entry(%{id: project_id, project: %Project{} = project} = entry, default_principal)
       when is_binary(project_id) do
    principal = Map.get(entry, :principal, default_principal)
    config = Map.get(entry, :config)
    {:ok, project_id, project, principal, config}
  end

  defp resolve_entry(_other, _default_principal), do: :skip

  defp do_collect_project(project_id, project, principal, preloaded_config, cutoff_date) do
    with {:ok, config} <- load_config(project, preloaded_config),
         {:ok, scope} <- resolve_scope(project, config, principal),
         {:ok, runs} <- query_runs(project.conn, scope),
         {:ok, works} <- query_works(project.conn, scope),
         {:ok, model_rows} <- query_model_events(project.conn, scope),
         {:ok, artifact_rows} <- query_artifact_events(project.conn, scope),
         {:ok, change_rows} <- query_change_events(project.conn, scope) do
      runs = Enum.filter(runs, &in_window?(&1.started_at, cutoff_date))
      works = Enum.filter(works, &in_window?(&1.created_at, cutoff_date))
      model_rows = Enum.filter(model_rows, &in_window?(&1.at, cutoff_date))
      artifact_rows = Enum.filter(artifact_rows, &in_window?(&1.at, cutoff_date))
      change_rows = Enum.filter(change_rows, &in_window?(&1.at, cutoff_date))

      resource = safe_project_resources(project_id)

      summarize_project(
        project_id,
        config,
        runs,
        works,
        model_rows,
        artifact_rows,
        change_rows,
        resource
      )
    else
      _ -> :skip
    end
  end

  defp load_config(_project, %Config{} = config), do: {:ok, config}
  defp load_config(%Project{config_path: path}, _), do: Config.load(path)

  defp resolve_scope(_project, _config, nil), do: {:ok, :all}

  defp resolve_scope(project, config, principal) do
    with {:ok, ids} <- Access.readable(project, principal) do
      include_unlinked? =
        Access.check(project.conn, config.access, principal, "project.manage_config", nil) == :ok

      {:ok, {:scoped, ids, include_unlinked?}}
    end
  end

  defp query_runs(conn, :all) do
    Query.all(conn, "SELECT id, agent, started_at FROM runs")
  end

  defp query_runs(conn, {:scoped, ids, true}) do
    Query.all(
      conn,
      """
      SELECT id, agent, started_at FROM runs
      WHERE conversation_id IS NULL OR conversation_id IN (SELECT value FROM json_each(?1))
      """,
      [Jason.encode!(ids)]
    )
  end

  defp query_runs(conn, {:scoped, ids, false}) do
    Query.all(
      conn,
      """
      SELECT id, agent, started_at FROM runs
      WHERE conversation_id IN (SELECT value FROM json_each(?1))
      """,
      [Jason.encode!(ids)]
    )
  end

  defp query_works(conn, :all) do
    Query.all(conn, "SELECT id, assignee, state, created_at FROM works")
  end

  defp query_works(conn, {:scoped, ids, true}) do
    Query.all(
      conn,
      """
      SELECT id, assignee, state, created_at FROM works
      WHERE conversation_id IS NULL OR conversation_id IN (SELECT value FROM json_each(?1))
      """,
      [Jason.encode!(ids)]
    )
  end

  defp query_works(conn, {:scoped, ids, false}) do
    Query.all(
      conn,
      """
      SELECT id, assignee, state, created_at FROM works
      WHERE conversation_id IN (SELECT value FROM json_each(?1))
      """,
      [Jason.encode!(ids)]
    )
  end

  defp query_model_events(conn, :all) do
    Query.all(
      conn,
      """
      SELECT runs.agent AS agent, events.body AS body, events.at AS at
      FROM events JOIN runs ON runs.id = events.run_id
      WHERE events.type = 'model'
      ORDER BY events.sequence
      """
    )
  end

  defp query_model_events(conn, {:scoped, ids, true}) do
    Query.all(
      conn,
      """
      SELECT runs.agent AS agent, events.body AS body, events.at AS at
      FROM events JOIN runs ON runs.id = events.run_id
      WHERE events.type = 'model'
        AND (events.conversation_id IS NULL OR events.conversation_id IN (SELECT value FROM json_each(?1)))
      ORDER BY events.sequence
      """,
      [Jason.encode!(ids)]
    )
  end

  defp query_model_events(conn, {:scoped, ids, false}) do
    Query.all(
      conn,
      """
      SELECT runs.agent AS agent, events.body AS body, events.at AS at
      FROM events JOIN runs ON runs.id = events.run_id
      WHERE events.type = 'model'
        AND events.conversation_id IN (SELECT value FROM json_each(?1))
      ORDER BY events.sequence
      """,
      [Jason.encode!(ids)]
    )
  end

  defp query_artifact_events(conn, :all) do
    Query.all(conn, "SELECT body, at FROM events WHERE type = 'artifact'")
  end

  defp query_artifact_events(conn, {:scoped, ids, true}) do
    Query.all(
      conn,
      """
      SELECT body, at FROM events
      WHERE type = 'artifact'
        AND (conversation_id IS NULL OR conversation_id IN (SELECT value FROM json_each(?1)))
      """,
      [Jason.encode!(ids)]
    )
  end

  defp query_artifact_events(conn, {:scoped, ids, false}) do
    Query.all(
      conn,
      """
      SELECT body, at FROM events
      WHERE type = 'artifact'
        AND conversation_id IN (SELECT value FROM json_each(?1))
      """,
      [Jason.encode!(ids)]
    )
  end

  defp query_change_events(conn, :all) do
    Query.all(
      conn,
      """
      SELECT body, at FROM events
      WHERE type = 'tool' AND json_extract(body, '$.changes') IS NOT NULL
      """
    )
  end

  defp query_change_events(conn, {:scoped, ids, true}) do
    Query.all(
      conn,
      """
      SELECT body, at FROM events
      WHERE type = 'tool' AND json_extract(body, '$.changes') IS NOT NULL
        AND (conversation_id IS NULL OR conversation_id IN (SELECT value FROM json_each(?1)))
      """,
      [Jason.encode!(ids)]
    )
  end

  defp query_change_events(conn, {:scoped, ids, false}) do
    Query.all(
      conn,
      """
      SELECT body, at FROM events
      WHERE type = 'tool' AND json_extract(body, '$.changes') IS NOT NULL
        AND conversation_id IN (SELECT value FROM json_each(?1))
      """,
      [Jason.encode!(ids)]
    )
  end

  defp safe_project_resources(project_id) do
    Resources.project_summary(project_id)
  rescue
    _ -> empty_resource_summary()
  catch
    :exit, _ -> empty_resource_summary()
  end

  defp empty_resource_summary do
    %{active_processes: 0, rss_bytes: 0, peak_rss_bytes: 0, cpu_ms: 0, runs: []}
  end

  defp summarize_project(
         project_id,
         config,
         runs,
         works,
         model_rows,
         artifact_rows,
         change_rows,
         resource
       ) do
    {saved_artifacts, temp_artifacts} = count_artifacts(artifact_rows)
    total_artifacts = saved_artifacts + temp_artifacts
    {commits, lines_added, lines_removed} = count_changes(change_rows)
    done_works = Enum.count(works, &(&1.state == "done"))

    # Seed per-agent accumulators from runs & works
    agents =
      Enum.reduce(runs, %{}, fn run, acc ->
        update_agent(acc, run.agent, config, fn item -> %{item | runs: item.runs + 1} end)
      end)

    agents =
      Enum.reduce(works, agents, fn work, acc ->
        if is_binary(work.assignee) and work.assignee != "" do
          update_agent(acc, work.assignee, config, fn item -> %{item | works: item.works + 1} end)
        else
          acc
        end
      end)

    # Seed daily counts from runs & works
    daily =
      Enum.reduce(runs, %{}, fn run, acc ->
        bump_daily(acc, extract_date(run.started_at), :runs, 1)
      end)

    daily =
      Enum.reduce(works, daily, fn work, acc ->
        bump_daily(acc, extract_date(work.created_at), :works, 1)
      end)

    # Fold model calls into totals, agents, models, and daily spend
    init = %{
      spend_usd: 0.0,
      input_tokens: 0,
      output_tokens: 0,
      cache_read_tokens: 0,
      agents: agents,
      models: %{},
      daily: daily
    }

    folded =
      Enum.reduce(model_rows, init, fn row, acc ->
        reply = Usage.reply(row.body)
        totals = Usage.sum([reply])
        model_key = Config.model_key(config, row.agent, reply)
        price = model_key && Config.price(config, model_key)
        usd = if price, do: Usage.spend(totals, price), else: totals.cost * 1.0

        input = trunc_int(totals.input)
        output = trunc_int(totals.output)
        cached = trunc_int(totals.cached)
        tokens = input + output

        model_name = model_key || reply["model"] || "unknown"
        provider = reply["model"] || model_api(config, model_key)

        agents_acc =
          update_agent(acc.agents, row.agent, config, fn item ->
            counts = Map.update(item.model_counts, model_name, 1, &(&1 + 1))

            %{
              item
              | spend_usd: item.spend_usd + usd,
                tokens: item.tokens + tokens,
                model_counts: counts
            }
          end)

        model_bucket_key = {model_name, provider}

        models_acc =
          Map.update(
            acc.models,
            model_bucket_key,
            %{
              model: model_name,
              provider: provider,
              calls: 1,
              input_tokens: input,
              cache_read_tokens: cached,
              tokens: tokens,
              spend_usd: usd
            },
            fn m ->
              %{
                m
                | calls: m.calls + 1,
                  input_tokens: m.input_tokens + input,
                  cache_read_tokens: m.cache_read_tokens + cached,
                  tokens: m.tokens + tokens,
                  spend_usd: m.spend_usd + usd
              }
            end
          )

        daily_acc = bump_daily(acc.daily, extract_date(row.at), :spend_usd, usd)

        %{
          acc
          | spend_usd: acc.spend_usd + usd,
            input_tokens: acc.input_tokens + input,
            output_tokens: acc.output_tokens + output,
            cache_read_tokens: acc.cache_read_tokens + cached,
            agents: agents_acc,
            models: models_acc,
            daily: daily_acc
        }
      end)

    agent_entries =
      for {agent, item} <- folded.agents do
        %{
          agent: agent,
          project_id: project_id,
          model: primary_model(item),
          runs: item.runs,
          works: item.works,
          spend_usd: round_usd(item.spend_usd),
          tokens: item.tokens
        }
      end

    project_entry = %{
      project_id: project_id,
      runs: length(runs),
      works: length(works),
      spend_usd: round_usd(folded.spend_usd),
      artifacts: total_artifacts,
      rss_bytes: resource.rss_bytes,
      peak_rss_bytes: resource.peak_rss_bytes,
      cpu_ms: resource.cpu_ms
    }

    resource_entry = %{
      project_id: project_id,
      active_processes: resource.active_processes,
      rss_bytes: resource.rss_bytes,
      peak_rss_bytes: resource.peak_rss_bytes,
      cpu_ms: resource.cpu_ms
    }

    %{
      totals: %{
        spend_usd: folded.spend_usd,
        input_tokens: folded.input_tokens,
        output_tokens: folded.output_tokens,
        cache_read_tokens: folded.cache_read_tokens,
        runs: length(runs),
        works: length(works),
        done_works: done_works,
        artifacts: total_artifacts,
        saved_artifacts: saved_artifacts,
        temp_artifacts: temp_artifacts,
        commits: commits,
        lines_added: lines_added,
        lines_removed: lines_removed
      },
      agents: agent_entries,
      project: project_entry,
      models: folded.models,
      daily: folded.daily,
      resource: resource_entry
    }
  end

  defp merge_reports(parts, days, today) do
    totals =
      Enum.reduce(parts, empty_totals(), fn part, acc ->
        t = part.totals

        %{
          spend_usd: acc.spend_usd + t.spend_usd,
          input_tokens: acc.input_tokens + t.input_tokens,
          output_tokens: acc.output_tokens + t.output_tokens,
          cache_read_tokens: acc.cache_read_tokens + t.cache_read_tokens,
          runs: acc.runs + t.runs,
          works: acc.works + t.works,
          done_works: acc.done_works + t.done_works,
          artifacts: acc.artifacts + t.artifacts,
          saved_artifacts: acc.saved_artifacts + t.saved_artifacts,
          temp_artifacts: acc.temp_artifacts + t.temp_artifacts,
          commits: acc.commits + t.commits,
          lines_added: acc.lines_added + t.lines_added,
          lines_removed: acc.lines_removed + t.lines_removed
        }
      end)
      |> Map.update!(:spend_usd, &round_usd/1)

    top_agents =
      parts
      |> Enum.flat_map(& &1.agents)
      |> Enum.sort_by(fn a -> {-a.spend_usd, -a.tokens, -a.runs, a.project_id, a.agent} end)

    top_projects =
      parts
      |> Enum.map(& &1.project)
      |> Enum.sort_by(fn p -> {-p.spend_usd, -p.runs, -p.works, p.project_id} end)

    top_models =
      parts
      |> Enum.reduce(%{}, fn part, acc ->
        Enum.reduce(part.models, acc, fn {key, m}, acc ->
          Map.update(acc, key, m, fn prev ->
            %{
              prev
              | calls: prev.calls + m.calls,
                input_tokens: prev.input_tokens + m.input_tokens,
                cache_read_tokens: prev.cache_read_tokens + m.cache_read_tokens,
                tokens: prev.tokens + m.tokens,
                spend_usd: prev.spend_usd + m.spend_usd
            }
          end)
        end)
      end)
      |> Map.values()
      |> Enum.map(fn m ->
        cache_hit_pct =
          if m.input_tokens > 0,
            do: Float.round(m.cache_read_tokens * 100.0 / m.input_tokens, 2),
            else: 0.0

        %{
          model: m.model,
          provider: m.provider,
          calls: m.calls,
          tokens: m.tokens,
          cache_hit_pct: cache_hit_pct,
          spend_usd: round_usd(m.spend_usd)
        }
      end)
      |> Enum.sort_by(fn m -> {-m.spend_usd, -m.tokens, -m.calls, m.model} end)

    merged_daily =
      Enum.reduce(parts, %{}, fn part, acc ->
        Enum.reduce(part.daily, acc, fn {date, bucket}, acc ->
          Map.update(acc, date, bucket, fn prev ->
            %{
              runs: prev.runs + bucket.runs,
              works: prev.works + bucket.works,
              spend_usd: prev.spend_usd + bucket.spend_usd
            }
          end)
        end)
      end)

    daily = build_daily_series(merged_daily, days, today)

    resources =
      parts
      |> Enum.map(& &1.resource)
      |> Enum.sort_by(& &1.project_id)

    %{
      totals: totals,
      top_agents: top_agents,
      top_projects: top_projects,
      top_models: top_models,
      daily: daily,
      resources: resources
    }
  end

  defp build_daily_series(daily_map, days, today) when is_integer(days) and days > 0 do
    start_date = Date.add(today, -(days - 1))

    Date.range(start_date, today)
    |> Enum.map(fn date ->
      bucket = Map.get(daily_map, date, %{runs: 0, works: 0, spend_usd: 0.0})

      %{
        date: Date.to_iso8601(date),
        runs: bucket.runs,
        works: bucket.works,
        spend_usd: round_usd(bucket.spend_usd)
      }
    end)
  end

  defp build_daily_series(daily_map, _days, _today) do
    daily_map
    |> Enum.sort_by(fn {date, _bucket} -> date end, Date)
    |> Enum.map(fn {date, bucket} ->
      %{
        date: Date.to_iso8601(date),
        runs: bucket.runs,
        works: bucket.works,
        spend_usd: round_usd(bucket.spend_usd)
      }
    end)
  end

  defp empty_totals do
    %{
      spend_usd: 0.0,
      input_tokens: 0,
      output_tokens: 0,
      cache_read_tokens: 0,
      runs: 0,
      works: 0,
      done_works: 0,
      artifacts: 0,
      saved_artifacts: 0,
      temp_artifacts: 0,
      commits: 0,
      lines_added: 0,
      lines_removed: 0
    }
  end

  defp count_artifacts(rows) do
    Enum.reduce(rows, {0, 0}, fn row, {saved, temp} ->
      case decode_map(row.body) do
        {:ok, body} ->
          if Artifacts.retention_of(body) == "temp",
            do: {saved, temp + 1},
            else: {saved + 1, temp}

        :error ->
          {saved + 1, temp}
      end
    end)
  end

  defp count_changes(rows) do
    Enum.reduce(rows, {0, 0, 0}, fn row, {commits, added, removed} ->
      case decode_map(row.body) do
        {:ok, %{"changes" => %{"files" => files}}} when is_list(files) and files != [] ->
          {file_added, file_removed} =
            Enum.reduce(files, {0, 0}, fn file, {a, d} ->
              {a + non_neg_int(file["added"]), d + non_neg_int(file["deleted"])}
            end)

          {commits + 1, added + file_added, removed + file_removed}

        _ ->
          {commits, added, removed}
      end
    end)
  end

  defp update_agent(agents, agent, config, fun) when is_binary(agent) and agent != "" do
    default_model =
      case Map.get(config.agents, agent) do
        %{model: model} when is_binary(model) -> model
        _ -> nil
      end

    Map.update(
      agents,
      agent,
      fun.(%{
        runs: 0,
        works: 0,
        spend_usd: 0.0,
        tokens: 0,
        default_model: default_model,
        model_counts: %{}
      }),
      fun
    )
  end

  defp update_agent(agents, _agent, _config, _fun), do: agents

  defp primary_model(%{model_counts: counts, default_model: default}) when map_size(counts) == 0,
    do: default

  defp primary_model(%{model_counts: counts}) do
    counts
    |> Enum.max_by(fn {model, count} -> {count, model} end)
    |> elem(0)
  end

  defp model_api(_config, nil), do: nil

  defp model_api(config, model_key) do
    case Map.get(config.models, model_key) do
      %{api: api} when is_binary(api) -> api
      _ -> nil
    end
  end

  defp bump_daily(acc, nil, _field, _delta), do: acc

  defp bump_daily(acc, date, field, delta) do
    Map.update(
      acc,
      date,
      Map.put(%{runs: 0, works: 0, spend_usd: 0.0}, field, delta),
      &Map.update!(&1, field, fn cur -> cur + delta end)
    )
  end

  defp in_window?(_ts, nil), do: true

  defp in_window?(ts, cutoff_date) do
    case extract_date(ts) do
      %Date{} = date -> Date.compare(date, cutoff_date) != :lt
      nil -> false
    end
  end

  defp extract_date(ts) when is_binary(ts) do
    case DateTime.from_iso8601(ts) do
      {:ok, dt, _offset} ->
        DateTime.to_date(dt)

      {:error, _} ->
        case Date.from_iso8601(String.slice(ts, 0, 10)) do
          {:ok, date} -> date
          _ -> nil
        end
    end
  end

  defp extract_date(_ts), do: nil

  defp decode_map(raw) when is_binary(raw) do
    case Jason.decode(raw) do
      {:ok, map} when is_map(map) -> {:ok, map}
      _ -> :error
    end
  end

  defp decode_map(_), do: :error

  defp non_neg_int(n) when is_integer(n) and n > 0, do: n
  defp non_neg_int(_), do: 0

  defp trunc_int(n) when is_integer(n), do: n
  defp trunc_int(n) when is_float(n), do: trunc(n)
  defp trunc_int(_), do: 0

  defp round_usd(n) when is_number(n), do: Float.round(n * 1.0, 6)
  defp round_usd(_), do: 0.0
end
