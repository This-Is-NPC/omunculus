defmodule Omunculus.Execution.Resources do
  @moduledoc """
  Tracks live and recent OS process tree resource usage (RSS memory, CPU time,
  and process count) for sandboxed executions via Linux `/proc`.

  Backed by a lazily initialized public ETS table owned by an unlinked holder
  process so no application supervision tree change is required and table state
  survives individual execution process exits.
  """

  @table __MODULE__
  @owner :"#{__MODULE__}.Owner"
  @clk_tck 100
  @max_history_per_project 50

  @type sample_result :: %{
          rss_bytes: non_neg_integer(),
          cpu_ms: non_neg_integer(),
          pids: [pos_integer()]
        }

  @type run_summary :: %{
          run_id: String.t() | nil,
          work_id: String.t() | nil,
          os_pid: pos_integer(),
          status: :active | :completed,
          rss_bytes: non_neg_integer(),
          peak_rss_bytes: non_neg_integer(),
          cpu_ms: non_neg_integer(),
          pids: [pos_integer()],
          started_at: integer(),
          finished_at: integer() | nil
        }

  @type project_summary :: %{
          active_processes: non_neg_integer(),
          rss_bytes: non_neg_integer(),
          peak_rss_bytes: non_neg_integer(),
          cpu_ms: non_neg_integer(),
          runs: [run_summary()]
        }

  @doc """
  Registers an active sandbox OS PID under `key`, capturing metadata
  (`:project_id`, `:run_id`, `:work_id`, `:started_at`) and taking an initial
  resource sample.
  """
  @spec register(term(), pos_integer(), map()) :: :ok
  def register(key, os_pid, meta \\ %{})

  def register(key, os_pid, meta) when is_integer(os_pid) and os_pid > 0 and is_map(meta) do
    table = ensure_table()
    now = System.system_time(:millisecond)
    initial = sample_pid_tree(os_pid)

    entry = %{
      key: key,
      project_id: fetch_meta(meta, :project_id),
      run_id: fetch_meta(meta, :run_id),
      work_id: fetch_meta(meta, :work_id),
      os_pid: os_pid,
      started_at: fetch_meta(meta, :started_at) || now,
      sampled_at: now,
      finished_at: nil,
      rss_bytes: initial.rss_bytes,
      peak_rss_bytes: initial.rss_bytes,
      cpu_ms: initial.cpu_ms,
      pids: initial.pids,
      status: :active
    }

    :ets.insert(table, {{:active, key}, entry})
    :ok
  end

  def register(_key, _os_pid, _meta), do: :ok

  @doc """
  Samples the registered process tree under `key`, updates its current and peak
  resource metrics in ETS, and returns `{:ok, entry}` or `{:error, :not_found}`.
  """
  @spec sample(term()) :: {:ok, map()} | {:error, :not_found}
  def sample(key) do
    table = ensure_table()

    case :ets.lookup(table, {:active, key}) do
      [{{:active, ^key}, entry}] ->
        current = sample_pid_tree(entry.os_pid)

        updated = %{
          entry
          | rss_bytes: current.rss_bytes,
            peak_rss_bytes: max(entry.peak_rss_bytes, current.rss_bytes),
            cpu_ms: max(entry.cpu_ms, current.cpu_ms),
            pids: current.pids,
            sampled_at: System.system_time(:millisecond)
        }

        :ets.insert(table, {{:active, key}, updated})
        {:ok, updated}

      [] ->
        {:error, :not_found}
    end
  end

  @doc """
  Reads `/proc/<pid>/stat`, `/proc/<pid>/status` (`VmRSS`), and
  `/proc/<pid>/task/*/children` recursively to compute aggregate `rss_bytes`,
  `cpu_ms`, and live `pids` for the process tree rooted at `os_pid`.

  Returns `%{rss_bytes: 0, cpu_ms: 0, pids: []}` when the process has exited or
  `/proc` is unreadable.
  """
  @spec sample_pid_tree(term()) :: sample_result()
  def sample_pid_tree(os_pid) when is_integer(os_pid) and os_pid > 0 do
    case collect_tree([os_pid], MapSet.new(), []) do
      [] ->
        empty_sample()

      samples ->
        {rss_bytes, cpu_ms, pids} =
          Enum.reduce(samples, {0, 0, []}, fn {pid, rss, cpu}, {acc_rss, acc_cpu, acc_pids} ->
            {acc_rss + rss, acc_cpu + cpu, [pid | acc_pids]}
          end)

        %{
          rss_bytes: rss_bytes,
          cpu_ms: cpu_ms,
          pids: Enum.sort(pids)
        }
    end
  end

  def sample_pid_tree(_os_pid), do: empty_sample()

  @doc """
  Unregisters an active process under `key`, recording its final peak metrics
  into the bounded per-project recent history. Idempotent if already removed.
  """
  @spec unregister(term()) :: :ok
  def unregister(key) do
    table = ensure_table()

    case :ets.take(table, {:active, key}) do
      [{{:active, ^key}, entry}] ->
        final = sample_pid_tree(entry.os_pid)
        now = System.system_time(:millisecond)

        completed = %{
          entry
          | status: :completed,
            rss_bytes: 0,
            peak_rss_bytes: max(entry.peak_rss_bytes, final.rss_bytes),
            cpu_ms: max(entry.cpu_ms, final.cpu_ms),
            pids: [],
            sampled_at: now,
            finished_at: now
        }

        :ets.insert(table, {{:history, key}, completed})
        prune_history(table, completed.project_id)
        :ok

      [] ->
        :ok
    end
  end

  @doc """
  Returns an aggregate resource summary across all active and recent runs for
  `project_id`.
  """
  @spec project_summary(term()) :: project_summary()
  def project_summary(project_id) do
    table = ensure_table()

    entries =
      table
      |> :ets.tab2list()
      |> Enum.reduce([], fn
        {{kind, _key}, %{project_id: ^project_id} = entry}, acc
        when kind in [:active, :history] ->
          [entry | acc]

        _other, acc ->
          acc
      end)

    summarize_entries(entries)
  end

  @doc """
  Returns a map of `project_id => summary` across all tracked projects for
  cross-project analytics.
  """
  @spec all_summaries() :: %{term() => project_summary()}
  def all_summaries do
    table = ensure_table()

    table
    |> :ets.tab2list()
    |> Enum.reduce(%{}, fn
      {{kind, _key}, entry}, acc when kind in [:active, :history] ->
        Map.update(acc, entry.project_id, [entry], &[entry | &1])

      _other, acc ->
        acc
    end)
    |> Map.new(fn {project_id, entries} -> {project_id, summarize_entries(entries)} end)
  end

  # --- Summary helpers ---

  defp summarize_entries(entries) do
    {active, history} = Enum.split_with(entries, &(&1.status == :active))
    cur_rss = Enum.reduce(active, 0, &(&1.rss_bytes + &2))
    max_entry_peak = Enum.reduce(entries, 0, &max(&2, &1.peak_rss_bytes))
    peak_rss = max(cur_rss, max_entry_peak)
    total_cpu = Enum.reduce(entries, 0, &(&1.cpu_ms + &2))

    runs =
      (active ++ history)
      |> Enum.sort_by(& &1.started_at, :desc)
      |> Enum.map(&run_entry/1)

    %{
      active_processes: length(active),
      rss_bytes: cur_rss,
      peak_rss_bytes: peak_rss,
      cpu_ms: total_cpu,
      runs: runs
    }
  end

  defp run_entry(entry) do
    %{
      run_id: entry.run_id,
      work_id: entry.work_id,
      os_pid: entry.os_pid,
      status: entry.status,
      rss_bytes: entry.rss_bytes,
      peak_rss_bytes: entry.peak_rss_bytes,
      cpu_ms: entry.cpu_ms,
      pids: entry.pids,
      started_at: entry.started_at,
      finished_at: entry.finished_at
    }
  end

  defp prune_history(table, project_id) do
    history =
      table
      |> :ets.tab2list()
      |> Enum.reduce([], fn
        {{:history, key}, %{project_id: ^project_id} = entry}, acc ->
          [{key, entry.finished_at || entry.started_at} | acc]

        _other, acc ->
          acc
      end)

    if length(history) > @max_history_per_project do
      history
      |> Enum.sort_by(fn {_key, ts} -> ts end, :desc)
      |> Enum.drop(@max_history_per_project)
      |> Enum.each(fn {key, _ts} -> :ets.delete(table, {:history, key}) end)
    end
  end

  # --- /proc traversal and parsing ---

  defp empty_sample, do: %{rss_bytes: 0, cpu_ms: 0, pids: []}

  defp collect_tree([], _visited, acc), do: acc

  defp collect_tree([pid | rest], visited, acc) do
    if MapSet.member?(visited, pid) do
      collect_tree(rest, visited, acc)
    else
      visited = MapSet.put(visited, pid)

      case read_pid_metrics(pid) do
        {:ok, rss_bytes, cpu_ms} ->
          children = read_children(pid)
          collect_tree(children ++ rest, visited, [{pid, rss_bytes, cpu_ms} | acc])

        :error ->
          collect_tree(rest, visited, acc)
      end
    end
  end

  defp read_pid_metrics(pid) do
    with {:ok, stat} <- File.read("/proc/#{pid}/stat"),
         {:ok, cpu_ms} <- parse_stat_cpu_ms(stat) do
      rss_bytes = read_rss_bytes(pid)
      {:ok, rss_bytes, cpu_ms}
    else
      _ -> :error
    end
  end

  # `/proc/<pid>/stat` fields after the last `)` start at field 3 (state).
  # Field 14 (index 11) = utime, 15 (12) = stime, 16 (13) = cutime, 17 (14) = cstime.
  defp parse_stat_cpu_ms(stat) do
    case :binary.matches(stat, ")") do
      [] ->
        :error

      matches ->
        {pos, _len} = List.last(matches)
        rest = binary_part(stat, pos + 1, byte_size(stat) - pos - 1)
        fields = String.split(rest)

        with {:ok, utime} <- parse_field(fields, 11),
             {:ok, stime} <- parse_field(fields, 12),
             {:ok, cutime} <- parse_field(fields, 13),
             {:ok, cstime} <- parse_field(fields, 14) do
          ticks = max(utime + stime + cutime + cstime, 0)
          {:ok, div(ticks * 1_000, @clk_tck)}
        end
    end
  end

  defp parse_field(fields, index) do
    case Enum.at(fields, index) do
      value when is_binary(value) ->
        case Integer.parse(value) do
          {int, ""} -> {:ok, int}
          _ -> :error
        end

      _ ->
        :error
    end
  end

  defp read_rss_bytes(pid) do
    case File.read("/proc/#{pid}/status") do
      {:ok, status} ->
        case Regex.run(~r/^VmRSS:\s+(\d+)\s+kB/m, status) do
          [_, kb] -> String.to_integer(kb) * 1024
          _ -> 0
        end

      {:error, _reason} ->
        0
    end
  end

  defp read_children(pid) do
    task_dir = "/proc/#{pid}/task"

    case File.ls(task_dir) do
      {:ok, tids} ->
        tids
        |> Enum.flat_map(&read_task_children(task_dir, &1))
        |> Enum.uniq()

      {:error, _reason} ->
        []
    end
  end

  defp read_task_children(task_dir, tid) do
    case File.read(Path.join([task_dir, tid, "children"])) do
      {:ok, content} ->
        content
        |> String.split()
        |> Enum.flat_map(fn token ->
          case Integer.parse(token) do
            {child, ""} when child > 0 -> [child]
            _ -> []
          end
        end)

      {:error, _reason} ->
        []
    end
  end

  # --- Lazy ETS initialization ---

  defp ensure_table do
    case :ets.whereis(@table) do
      :undefined -> start_owner()
      ref -> ref
    end
  end

  defp start_owner do
    caller = self()
    ref = make_ref()

    spawn(fn ->
      try do
        Process.register(self(), @owner)
        table = create_table()
        send(caller, {ref, table})
        owner_loop()
      rescue
        ArgumentError ->
          send(caller, {ref, :retry})
      end
    end)

    receive do
      {^ref, :retry} -> wait_for_table(50)
      {^ref, table} -> table
    after
      1_000 -> create_table()
    end
  end

  defp wait_for_table(0), do: create_table()

  defp wait_for_table(attempts) do
    case :ets.whereis(@table) do
      :undefined ->
        Process.sleep(1)
        wait_for_table(attempts - 1)

      ref ->
        ref
    end
  end

  defp create_table do
    :ets.new(@table, [:named_table, :public, :set, {:read_concurrency, true}])
  rescue
    error in ArgumentError ->
      case :ets.whereis(@table) do
        :undefined -> reraise error, __STACKTRACE__
        ref -> ref
      end
  end

  defp owner_loop do
    receive do
      :stop -> :ok
    end
  end

  defp fetch_meta(meta, key) do
    case Map.fetch(meta, key) do
      {:ok, value} -> value
      :error -> Map.get(meta, Atom.to_string(key))
    end
  end
end
