defmodule Omunculus.Worktree do
  @moduledoc """
  The git worktree a work of a workflow with `isolate = "worktree"` works
  in: `<workspace root>/.omunculus-worktrees/<work id>`, on the branch
  `work/<work id>` (or `<prefix><slug>-<short_id>` when `[worktree] prefix`
  is configured). `prepare/4` creates it before the work's run, from the
  parent work's branch when the parent is isolated too, else from the
  workspace's `HEAD`; allocates a port when `[worktree]` configures a port
  range; and runs `[worktree] setup_hook` when present inside the worktree.
  The folder is listed in the repository's `info/exclude`. `remove/1`
  commits what the work left, removes the worktree, and releases its
  allocated port, keeping the branch. `merge/2` and `merge_batch/3` merge
  work branches into the checkout at a root; on a conflict they abort and
  name the paths. `inspect_conflicts/2` inspects potential conflicts via
  pure `git merge-tree` without touching the working tree, and
  `resolve_conflict/4` applies per-file resolutions and commits cleanly.
  git runs through `Omunculus.Git`.
  """

  import Bitwise

  alias Omunculus.{Config, Git, Store}
  alias Omunculus.Path, as: FilesystemPath

  @dir ".omunculus-worktrees"
  @table :omunculus_worktree_state
  @owner :omunculus_worktree_state_owner
  @max_slug_len 40
  @short_id_len 8
  @default_setup_hook_timeout_ms 60_000
  @max_hook_output_bytes 65_536

  @type conflict_hunk :: %{
          index: non_neg_integer,
          current: String.t(),
          incoming: String.t(),
          raw: String.t()
        }

  @type conflict_file :: %{
          path: String.t(),
          hunks: [conflict_hunk]
        }

  @type conflict_report :: %{
          work_id: String.t(),
          branch: String.t(),
          base: String.t(),
          conflicted: boolean,
          files: [conflict_file]
        }

  @type batch_result :: %{
          merged: [String.t()],
          conflicts: [%{work_id: String.t(), paths: [String.t()]}],
          errors: [%{work_id: String.t(), reason: String.t()}]
        }

  @doc "Whether `work` goes through a workflow that isolates its works."
  @spec isolated?(Config.t(), map | nil) :: boolean
  def isolated?(%Config{isolated: names}, %{workflow: workflow}) when is_binary(workflow),
    do: workflow in names

  def isolated?(_config, _work), do: false

  @doc "The folder that holds the worktrees of the workspace at `root`."
  @spec dir(String.t()) :: String.t()
  def dir(root), do: Path.join(root, @dir)

  @doc "The worktree of the work `id` in the workspace at `root`."
  @spec path(String.t(), String.t()) :: String.t()
  def path(root, id), do: Path.join([root, @dir, id])

  @doc "The default branch name for the work `id`."
  @spec branch(String.t()) :: String.t()
  def branch(id), do: "work/" <> id

  @doc """
  The branch name for `work` under `config`. When `config.worktree.prefix`
  is configured, formats `<prefix><slug>-<short_id>` with a sanitized
  lowercase slug from `work.title` (falling back to `work.id`). Otherwise
  returns `work/<id>`.
  """
  @spec branch(Config.t() | map | nil, map | String.t()) :: String.t()
  def branch(%{worktree: %{prefix: prefix}}, work)
      when is_binary(prefix) and prefix != "" do
    id = work_id(work)
    slug = slug_from(work_title(work), id)
    prefix <> slug <> "-" <> short_id(id)
  end

  def branch(_config, work), do: branch(work_id(work))

  @doc """
  Deterministically allocates a free TCP port for `work_id` within
  `config.worktree.port_start..config.worktree.port_end`, tracking
  assignments in ETS so concurrent worktrees never collide. Returns
  `{:ok, nil}` when no port pool is configured.
  """
  @spec allocate_port(Config.t() | map | nil, String.t()) ::
          {:ok, pos_integer | nil} | {:error, {:worktree, String.t()}}
  def allocate_port(%{worktree: %{port_start: start_port, port_end: end_port}}, work_id)
      when is_integer(start_port) and is_integer(end_port) and start_port <= end_port and
             is_binary(work_id) do
    :global.trans({{__MODULE__, :ports}, self()}, fn ->
      table = ensure_table()

      case :ets.lookup(table, {:work_port, work_id}) do
        [{{:work_port, ^work_id}, port}] when port >= start_port and port <= end_port ->
          {:ok, port}

        [{{:work_port, ^work_id}, old_port}] ->
          delete_port_entries(table, work_id, old_port)
          pick_and_assign_port(table, work_id, start_port, end_port)

        [] ->
          pick_and_assign_port(table, work_id, start_port, end_port)
      end
    end)
  end

  def allocate_port(_config, _work_id), do: {:ok, nil}

  @doc """
  Returns the environment map with `"PORT"` for `work_id` when a port pool
  is configured, or `%{}` otherwise.
  """
  @spec port_env(Config.t() | map | nil, String.t()) :: %{String.t() => String.t()}
  def port_env(config, work_id) do
    case allocate_port(config, work_id) do
      {:ok, port} when is_integer(port) -> %{"PORT" => Integer.to_string(port)}
      _ -> %{}
    end
  end

  @doc "Releases any port allocated to `work_id`."
  @spec release_port(String.t()) :: :ok
  def release_port(work_id) when is_binary(work_id) do
    :global.trans({{__MODULE__, :ports}, self()}, fn ->
      case :ets.whereis(@table) do
        :undefined ->
          :ok

        table ->
          case :ets.lookup(table, {:work_port, work_id}) do
            [{{:work_port, ^work_id}, port}] -> delete_port_entries(table, work_id, port)
            [] -> :ok
          end
      end
    end)
  end

  def release_port(_work_id), do: :ok

  @doc "Creates the worktree of `work` at `path` when its workflow isolates and it is not there."
  @spec prepare(Store.Connection.t(), Config.t(), map | nil, String.t()) ::
          :ok | {:error, {:worktree, String.t()}}
  def prepare(conn, config, work, path) do
    if isolated?(config, work) and not File.dir?(path) do
      base = base_of(path)

      :global.trans({{__MODULE__, base}, self()}, fn ->
        with :ok <- repository(base),
             :ok <- exclude(base),
             {:ok, start} <- start(conn, config, work),
             :ok <- add(base, path, config, work, start) do
          with {:ok, port} <- allocate_port(config, work.id),
               :ok <- run_setup_hook(config, path, work.id, port) do
            :ok
          else
            {:error, _reason} = error ->
              cleanup_failed_prepare(base, path, work.id)
              error
          end
        end
      end)
    else
      :ok
    end
  end

  @doc """
  Commits what the work left in the worktree at `path`, removes the
  worktree, and releases any allocated port; its branch stays.
  """
  @spec remove(String.t()) :: :ok | {:error, {:worktree, String.t()}}
  def remove(path) do
    work_id = Path.basename(path)

    result =
      if File.dir?(path) do
        with {:ok, status} <- git(["status", "--porcelain"], path),
             :ok <- commit(status, path, work_id),
             {:ok, _said} <- git(["worktree", "remove", "--force", path], base_of(path)),
             do: :ok
      else
        :ok
      end

    release_port(work_id)
    result
  end

  @doc """
  Merges the branch of the work `id` into the checkout at `root`. A
  conflict is aborted and returned with its paths.
  """
  @spec merge(String.t(), String.t()) ::
          {:ok, String.t()} | {:conflict, [String.t()]} | {:error, String.t()}
  def merge(root, id) do
    do_merge(root, id, [])
  end

  @doc """
  Sequentially merges each work branch in `work_ids` into `root`. Never
  leaves `root` in a dirty half-merged state.
  """
  @spec merge_batch(String.t(), [String.t()], keyword) :: {:ok, batch_result}
  def merge_batch(root, work_ids, opts \\ []) when is_binary(root) and is_list(work_ids) do
    stop_on_conflict? = Keyword.get(opts, :stop_on_conflict, false)
    atomic? = Keyword.get(opts, :atomic, false)

    :global.trans({{__MODULE__, root}, self()}, fn ->
      initial_head = if atomic?, do: current_head(root), else: nil

      {merged, conflicts, errors} =
        Enum.reduce_while(work_ids, {[], [], []}, fn id, {merged, conflicts, errors} ->
          case do_merge(root, id, opts) do
            {:ok, _said} ->
              {:cont, {[id | merged], conflicts, errors}}

            {:conflict, paths} ->
              ensure_clean_merge(root)
              next = {merged, [%{work_id: id, paths: paths} | conflicts], errors}
              if stop_on_conflict?, do: {:halt, next}, else: {:cont, next}

            {:error, reason} ->
              ensure_clean_merge(root)
              next = {merged, conflicts, [%{work_id: id, reason: reason} | errors]}
              if stop_on_conflict?, do: {:halt, next}, else: {:cont, next}
          end
        end)

      merged = Enum.reverse(merged)
      conflicts = Enum.reverse(conflicts)
      errors = Enum.reverse(errors)

      merged =
        if atomic? and (conflicts != [] or errors != []) and is_binary(initial_head) do
          _ = Git.run(["reset", "--hard", initial_head], root)
          []
        else
          merged
        end

      {:ok, %{merged: merged, conflicts: conflicts, errors: errors}}
    end)
  end

  @doc """
  Inspects potential merge conflicts between `HEAD` and `work_id`'s branch
  using pure `git merge-tree --write-tree --messages`, leaving the working
  tree and index untouched.
  """
  @spec inspect_conflicts(String.t(), String.t(), keyword) ::
          {:ok, conflict_report} | {:error, {:worktree, String.t()}}
  def inspect_conflicts(root, work_id, opts \\ [])
      when is_binary(root) and is_binary(work_id) do
    branch = resolve_branch(root, work_id, opts)

    with {:ok, head_sha} <- verify_ref(root, "HEAD"),
         {:ok, _branch_sha} <- verify_ref(root, branch),
         base = merge_base(root, branch, head_sha),
         {:ok, outcome} <- run_merge_tree(root, base, branch) do
      case outcome do
        :clean ->
          {:ok,
           %{
             work_id: work_id,
             branch: branch,
             base: base,
             conflicted: false,
             files: []
           }}

        {:conflicted, tree_oid, paths} ->
          files =
            Enum.map(paths, fn path ->
              %{path: path, hunks: inspect_file_hunks(root, tree_oid, branch, path)}
            end)

          {:ok,
           %{
             work_id: work_id,
             branch: branch,
             base: base,
             conflicted: true,
             files: files
           }}

        {:legacy_conflicted, files} ->
          {:ok,
           %{
             work_id: work_id,
             branch: branch,
             base: base,
             conflicted: true,
             files: files
           }}
      end
    end
  end

  @doc """
  Merges `work_id`'s branch into `root`, applies per-file conflict
  resolutions (`"current"`, `"incoming"`, `"both"`, `"custom"`), and commits
  the resolved merge cleanly. Passing `"abort"` (or any error) aborts
  cleanly without leaving `root` dirty.
  """
  @spec resolve_conflict(String.t(), String.t(), map | String.t() | :abort, keyword) ::
          {:ok, %{commit: String.t(), resolved_files: [String.t()]}} | {:error, term}
  def resolve_conflict(root, work_id, resolutions, opts \\ [])

  def resolve_conflict(root, work_id, abort, _opts)
      when is_binary(root) and is_binary(work_id) and abort in ["abort", :abort] do
    ensure_clean_merge(root)
    {:error, {:worktree_conflict, work_id, "aborted"}}
  end

  def resolve_conflict(root, work_id, resolutions, opts)
      when is_binary(root) and is_binary(work_id) and is_map(resolutions) do
    with {:ok, normalized} <- normalize_resolutions(work_id, resolutions) do
      branch = resolve_branch(root, work_id, opts)

      :global.trans({{__MODULE__, root}, self()}, fn ->
        with {:ok, _branch_sha} <- verify_ref(root, branch) do
          do_resolve_conflict(root, work_id, branch, normalized, opts)
        end
      end)
    end
  end

  def resolve_conflict(_root, work_id, _resolutions, _opts) do
    {:error, {:worktree_conflict, work_id, "resolutions must be a map or \"abort\""}}
  end

  # --- Merge & conflict resolution internals ---

  defp do_merge(root, id, opts) do
    branch = resolve_branch(root, id, opts)

    args = [
      "-c",
      "commit.gpgsign=false",
      "merge",
      "--no-ff",
      "--no-verify",
      "-m",
      "merge work " <> id,
      branch
    ]

    case Git.run(args, root) do
      {:ok, said} -> {:ok, String.trim(said)}
      {:error, _status, said} -> failed_merge(root, said)
    end
  end

  defp failed_merge(root, said) do
    with {:ok, unmerged} <- Git.run(["diff", "--name-only", "--diff-filter=U"], root),
         [_ | _] = paths <- String.split(unmerged, "\n", trim: true) do
      abort_merge(root)
      {:conflict, paths}
    else
      _no_conflict ->
        ensure_clean_merge(root)
        {:error, String.trim(said)}
    end
  end

  defp do_resolve_conflict(root, work_id, branch, resolutions, opts) do
    merge_args = [
      "-c",
      "commit.gpgsign=false",
      "merge",
      "--no-ff",
      "--no-commit",
      "--no-verify",
      branch
    ]

    case Git.run(merge_args, root) do
      {:ok, _said} ->
        commit_if_merging(root, work_id, [], opts)

      {:error, _status, said} ->
        case unmerged_paths(root) do
          [_ | _] = paths ->
            apply_resolutions_and_commit(root, work_id, paths, resolutions, opts)

          [] ->
            ensure_clean_merge(root)
            {:error, {:worktree, String.trim(said)}}
        end
    end
  end

  defp apply_resolutions_and_commit(root, work_id, paths, resolutions, opts) do
    missing = Enum.reject(paths, &Map.has_key?(resolutions, &1))

    if missing != [] do
      abort_merge(root)
      {:error, {:worktree_conflict, work_id, missing}}
    else
      try do
        with :ok <- apply_all_resolutions(root, paths, resolutions),
             [] <- unmerged_paths(root),
             {:ok, sha} <- commit_resolved(root, work_id, opts) do
          {:ok, %{commit: sha, resolved_files: paths}}
        else
          [_ | _] = remaining ->
            abort_merge(root)
            {:error, {:worktree_conflict, work_id, remaining}}

          {:error, reason} ->
            abort_merge(root)
            {:error, {:worktree_conflict, work_id, reason}}
        end
      rescue
        exception ->
          abort_merge(root)
          {:error, {:worktree_conflict, work_id, Exception.message(exception)}}
      end
    end
  end

  defp commit_if_merging(root, work_id, resolved_files, opts) do
    if merge_in_progress?(root) do
      case commit_resolved(root, work_id, opts) do
        {:ok, sha} ->
          {:ok, %{commit: sha, resolved_files: resolved_files}}

        {:error, reason} ->
          abort_merge(root)
          {:error, {:worktree, reason}}
      end
    else
      case current_head(root) do
        sha when is_binary(sha) -> {:ok, %{commit: sha, resolved_files: resolved_files}}
        nil -> {:error, {:worktree, "could not read HEAD after merge"}}
      end
    end
  end

  defp commit_resolved(root, work_id, opts) do
    message = Keyword.get(opts, :message, "merge work " <> work_id)

    args = [
      "-c",
      "commit.gpgsign=false",
      "commit",
      "--no-verify",
      "-m",
      message
    ]

    with {:ok, _said} <- run_git_reason(args, root),
         {:ok, sha} <- run_git_reason(["rev-parse", "HEAD"], root) do
      {:ok, String.trim(sha)}
    end
  end

  defp apply_all_resolutions(root, paths, resolutions) do
    Enum.reduce_while(paths, :ok, fn path, :ok ->
      case apply_file_resolution(root, path, Map.fetch!(resolutions, path)) do
        :ok -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp apply_file_resolution(root, path, spec) do
    with {:ok, full_path} <- safe_target_path(root, path) do
      case spec do
        %{strategy: "custom", content: content} ->
          File.mkdir_p!(Path.dirname(full_path))
          File.write!(full_path, content)
          stage_file(root, path)

        %{strategy: strategy} when strategy in ["current", "incoming", "both"] ->
          apply_strategy(root, path, full_path, strategy)
      end
    end
  end

  defp apply_strategy(root, path, full_path, strategy) do
    case File.read(full_path) do
      {:ok, content} ->
        if has_conflict_markers?(content) do
          resolved = resolve_markers(content, strategy)
          File.write!(full_path, resolved)
          stage_file(root, path)
        else
          apply_stage_strategy(root, path, full_path, strategy)
        end

      {:error, :enoent} ->
        apply_stage_strategy(root, path, full_path, strategy)

      {:error, posix} ->
        {:error, "could not read #{path}: #{:file.format_error(posix)}"}
    end
  end

  defp apply_stage_strategy(root, path, _full_path, "current") do
    if index_stage_exists?(root, 2, path) do
      with {:ok, _} <- run_git_reason(["checkout", "--ours", "--", path], root),
           do: stage_file(root, path)
    else
      remove_file(root, path)
    end
  end

  defp apply_stage_strategy(root, path, _full_path, "incoming") do
    if index_stage_exists?(root, 3, path) do
      with {:ok, _} <- run_git_reason(["checkout", "--theirs", "--", path], root),
           do: stage_file(root, path)
    else
      remove_file(root, path)
    end
  end

  defp apply_stage_strategy(root, path, full_path, "both") do
    ours = read_index_stage(root, 2, path)
    theirs = read_index_stage(root, 3, path)

    case {ours, theirs} do
      {nil, nil} ->
        remove_file(root, path)

      {o, t} ->
        File.mkdir_p!(Path.dirname(full_path))
        File.write!(full_path, join_both_contents(o, t))
        stage_file(root, path)
    end
  end

  defp join_both_contents(nil, theirs), do: theirs
  defp join_both_contents(ours, nil), do: ours
  defp join_both_contents("", theirs), do: theirs
  defp join_both_contents(ours, ""), do: ours

  defp join_both_contents(ours, theirs) do
    if String.ends_with?(ours, "\n"), do: ours <> theirs, else: ours <> "\n" <> theirs
  end

  defp index_stage_exists?(root, stage, path) do
    match?({:ok, _}, Git.run(["cat-file", "-e", ":#{stage}:#{path}"], root))
  end

  defp read_index_stage(root, stage, path) do
    case Git.run(["show", ":#{stage}:#{path}"], root) do
      {:ok, content} -> content
      {:error, _, _} -> nil
    end
  end

  defp stage_file(root, path) do
    with {:ok, _} <- run_git_reason(["add", "--", path], root), do: :ok
  end

  defp remove_file(root, path) do
    with {:ok, _} <- run_git_reason(["rm", "-f", "--", path], root), do: :ok
  end

  defp safe_target_path(root, path) do
    expanded_root = Path.expand(root)
    target = Path.expand(path, expanded_root)

    if FilesystemPath.within?(expanded_root, target) and target != expanded_root do
      {:ok, target}
    else
      {:error, "path #{path} escapes workspace root"}
    end
  end

  defp normalize_resolutions(work_id, resolutions) do
    Enum.reduce_while(resolutions, {:ok, %{}}, fn {path, raw}, {:ok, acc} ->
      if not is_binary(path) or path == "" do
        {:halt,
         {:error, {:worktree_conflict, work_id, "resolution path must be a non-empty string"}}}
      else
        case normalize_resolution_entry(work_id, path, raw) do
          {:ok, spec} -> {:cont, {:ok, Map.put(acc, path, spec)}}
          {:error, _} = error -> {:halt, error}
        end
      end
    end)
  end

  defp normalize_resolution_entry(work_id, _path, abort) when abort in ["abort", :abort] do
    {:error, {:worktree_conflict, work_id, "aborted"}}
  end

  defp normalize_resolution_entry(_work_id, _path, strategy)
       when strategy in ["current", "incoming", "both"] do
    {:ok, %{strategy: strategy}}
  end

  defp normalize_resolution_entry(_work_id, _path, strategy)
       when strategy in [:current, :incoming, :both] do
    {:ok, %{strategy: Atom.to_string(strategy)}}
  end

  defp normalize_resolution_entry(work_id, path, spec) when is_map(spec) do
    raw_strategy = Map.get(spec, "strategy", Map.get(spec, :strategy))

    strategy =
      cond do
        is_atom(raw_strategy) and not is_nil(raw_strategy) -> Atom.to_string(raw_strategy)
        is_binary(raw_strategy) -> raw_strategy
        true -> nil
      end

    case strategy do
      "abort" ->
        {:error, {:worktree_conflict, work_id, "aborted"}}

      s when s in ["current", "incoming", "both"] ->
        {:ok, %{strategy: s}}

      "custom" ->
        content = Map.get(spec, "content", Map.get(spec, :content))

        if is_binary(content) do
          {:ok, %{strategy: "custom", content: content}}
        else
          {:error,
           {:worktree_conflict, work_id, "custom strategy for #{path} requires string content"}}
        end

      other ->
        {:error,
         {:worktree_conflict, work_id,
          "unknown resolution strategy #{inspect(other)} for #{path}"}}
    end
  end

  defp normalize_resolution_entry(work_id, path, other) do
    {:error, {:worktree_conflict, work_id, "invalid resolution #{inspect(other)} for #{path}"}}
  end

  defp unmerged_paths(root) do
    case Git.run(["diff", "--name-only", "--diff-filter=U"], root) do
      {:ok, out} -> String.split(out, "\n", trim: true)
      {:error, _, _} -> []
    end
  end

  defp merge_in_progress?(root) do
    match?({:ok, _}, Git.run(["rev-parse", "--verify", "--quiet", "MERGE_HEAD"], root))
  end

  defp ensure_clean_merge(root) do
    if merge_in_progress?(root), do: abort_merge(root), else: :ok
  end

  defp abort_merge(root) do
    case Git.run(["merge", "--abort"], root) do
      {:ok, _} -> :ok
      {:error, _, _} -> _ = Git.run(["reset", "--merge"], root)
    end

    :ok
  end

  defp current_head(root) do
    case Git.run(["rev-parse", "--verify", "HEAD"], root) do
      {:ok, sha} -> String.trim(sha)
      {:error, _, _} -> nil
    end
  end

  # --- Pure conflict inspection (`git merge-tree`) ---

  defp verify_ref(root, ref) do
    case Git.run(["rev-parse", "--verify", "--quiet", ref], root) do
      {:ok, sha} -> {:ok, String.trim(sha)}
      {:error, _, _} -> {:error, {:worktree, "unknown git ref #{ref}"}}
    end
  end

  defp merge_base(root, branch, head_sha) do
    case Git.run(["merge-base", "HEAD", branch], root) do
      {:ok, sha} -> String.trim(sha)
      {:error, _, _} -> head_sha
    end
  end

  defp run_merge_tree(root, base, branch) do
    case Git.run(["merge-tree", "--write-tree", "--messages", "HEAD", branch], root) do
      {:ok, _out} ->
        {:ok, :clean}

      {:error, 1, out} ->
        parse_merge_tree_output(out)

      {:error, 129, _out} ->
        run_merge_tree_fallback(root, base, branch)

      {:error, _status, out} ->
        {:error, {:worktree, String.trim(out)}}
    end
  end

  defp run_merge_tree_fallback(root, base, branch) do
    case Git.run(["merge-tree", "--write-tree", "HEAD", branch], root) do
      {:ok, _out} ->
        {:ok, :clean}

      {:error, 1, out} ->
        parse_merge_tree_output(out)

      {:error, 129, _out} ->
        run_legacy_merge_tree(root, base, branch)

      {:error, _status, out} ->
        {:error, {:worktree, String.trim(out)}}
    end
  end

  defp run_legacy_merge_tree(root, base, branch) do
    case Git.run(["merge-tree", base, "HEAD", branch], root) do
      {:ok, out} ->
        files = parse_legacy_merge_tree(out)
        if files == [], do: {:ok, :clean}, else: {:ok, {:legacy_conflicted, files}}

      {:error, _status, out} ->
        {:error, {:worktree, String.trim(out)}}
    end
  end

  defp parse_merge_tree_output(out) do
    lines = String.split(out, "\n")

    case lines do
      [tree_oid | rest] when tree_oid != "" ->
        paths =
          rest
          |> Enum.take_while(&(&1 != ""))
          |> Enum.flat_map(fn line ->
            case String.split(line, "\t", parts: 2) do
              [_meta, path] when path != "" -> [unquote_git_path(path)]
              _ -> []
            end
          end)
          |> Enum.uniq()

        {:ok, {:conflicted, String.trim(tree_oid), paths}}

      _ ->
        {:error, {:worktree, "unexpected git merge-tree output: #{String.trim(out)}"}}
    end
  end

  defp unquote_git_path(path) do
    if String.starts_with?(path, "\"") and String.ends_with?(path, "\"") and
         byte_size(path) >= 2 do
      path
      |> String.slice(1, String.length(path) - 2)
      |> String.replace("\\\"", "\"")
      |> String.replace("\\\\", "\\")
    else
      path
    end
  end

  defp parse_legacy_merge_tree(out) do
    out
    |> String.split(~r/\n(?=changed in both|added in both|removed in local|removed in remote)/)
    |> Enum.flat_map(fn section ->
      if String.contains?(section, "<<<<<<<") do
        path =
          case Regex.run(~r/^\s+(?:base|our|their)\s+\d+\s+[0-9a-f]+\s+(.+)$/m, section) do
            [_, matched] -> String.trim(matched)
            _ -> nil
          end

        hunks = parse_hunks(section)

        if is_binary(path) and hunks != [] do
          [%{path: path, hunks: hunks}]
        else
          []
        end
      else
        []
      end
    end)
  end

  defp inspect_file_hunks(root, tree_oid, branch, path) do
    case Git.run(["cat-file", "-p", "#{tree_oid}:#{path}"], root) do
      {:ok, content} ->
        case parse_hunks(content) do
          [] -> fallback_file_hunks(root, branch, path)
          hunks -> hunks
        end

      {:error, _, _} ->
        fallback_file_hunks(root, branch, path)
    end
  end

  defp fallback_file_hunks(root, branch, path) do
    current = show_ref_file(root, "HEAD", path)
    incoming = show_ref_file(root, branch, path)

    if current == "" and incoming == "" do
      []
    else
      raw =
        Enum.join(
          ["<<<<<<< HEAD", current, "=======", incoming, ">>>>>>> " <> branch],
          "\n"
        )

      [%{index: 0, current: current, incoming: incoming, raw: raw}]
    end
  end

  defp show_ref_file(root, ref, path) do
    case Git.run(["show", "#{ref}:#{path}"], root) do
      {:ok, content} -> String.trim_trailing(content, "\n")
      {:error, _, _} -> ""
    end
  end

  # --- Conflict marker parsing & resolution ---

  defp has_conflict_markers?(content) do
    String.contains?(content, "<<<<<<<") and
      String.contains?(content, "=======") and
      String.contains?(content, ">>>>>>>")
  end

  defp parse_hunks(content) do
    lines = split_body_lines(content)

    {hunks, _state} =
      Enum.reduce(lines, {[], :outside}, fn line, {hunks, state} ->
        case state do
          :outside ->
            if String.starts_with?(line, "<<<<<<<") do
              {hunks, {:current, [line], [], []}}
            else
              {hunks, :outside}
            end

          {:current, raw, current, incoming} ->
            cond do
              String.starts_with?(line, "|||||||") ->
                {hunks, {:base, [line | raw], current, incoming}}

              separator_line?(line) ->
                {hunks, {:incoming, [line | raw], current, incoming}}

              true ->
                {hunks, {:current, [line | raw], [line | current], incoming}}
            end

          {:base, raw, current, incoming} ->
            if separator_line?(line) do
              {hunks, {:incoming, [line | raw], current, incoming}}
            else
              {hunks, {:base, [line | raw], current, incoming}}
            end

          {:incoming, raw, current, incoming} ->
            if String.starts_with?(line, ">>>>>>>") do
              hunk = %{
                index: length(hunks),
                current: current |> Enum.reverse() |> Enum.join("\n"),
                incoming: incoming |> Enum.reverse() |> Enum.join("\n"),
                raw: [line | raw] |> Enum.reverse() |> Enum.join("\n")
              }

              {[hunk | hunks], :outside}
            else
              {hunks, {:incoming, [line | raw], current, [line | incoming]}}
            end
        end
      end)

    Enum.reverse(hunks)
  end

  defp resolve_markers(content, strategy) do
    trailing_newline? = String.ends_with?(content, "\n")
    lines = split_body_lines(content)

    {rev_out, state} =
      Enum.reduce(lines, {[], :outside}, fn line, {out, state} ->
        case state do
          :outside ->
            if String.starts_with?(line, "<<<<<<<") do
              {out, {:current, [line], [], []}}
            else
              {[line | out], :outside}
            end

          {:current, raw, current, incoming} ->
            cond do
              String.starts_with?(line, "|||||||") ->
                {out, {:base, [line | raw], current, incoming}}

              separator_line?(line) ->
                {out, {:incoming, [line | raw], current, incoming}}

              true ->
                {out, {:current, [line | raw], [line | current], incoming}}
            end

          {:base, raw, current, incoming} ->
            if separator_line?(line) do
              {out, {:incoming, [line | raw], current, incoming}}
            else
              {out, {:base, [line | raw], current, incoming}}
            end

          {:incoming, raw, current, incoming} ->
            if String.starts_with?(line, ">>>>>>>") do
              chosen =
                case strategy do
                  "current" -> Enum.reverse(current)
                  "incoming" -> Enum.reverse(incoming)
                  "both" -> Enum.reverse(current) ++ Enum.reverse(incoming)
                end

              {Enum.reverse(chosen, out), :outside}
            else
              {out, {:incoming, [line | raw], current, [line | incoming]}}
            end
        end
      end)

    final_rev =
      case state do
        :outside -> rev_out
        {_phase, raw, _current, _incoming} -> raw ++ rev_out
      end

    out_lines = Enum.reverse(final_rev)

    case {out_lines, trailing_newline?} do
      {[], _} -> ""
      {lines_list, true} -> Enum.join(lines_list, "\n") <> "\n"
      {lines_list, false} -> Enum.join(lines_list, "\n")
    end
  end

  defp split_body_lines(""), do: []

  defp split_body_lines(content) do
    lines = String.split(content, "\n")
    if String.ends_with?(content, "\n"), do: Enum.drop(lines, -1), else: lines
  end

  defp separator_line?(line), do: Regex.match?(~r/^={7,}$/, line)

  # --- Branch helpers ---

  defp work_id(id) when is_binary(id), do: id
  defp work_id(%{id: id}) when is_binary(id), do: id
  defp work_id(%{"id" => id}) when is_binary(id), do: id

  defp work_title(%{title: title}) when is_binary(title), do: title
  defp work_title(%{"title" => title}) when is_binary(title), do: title
  defp work_title(_work), do: nil

  defp slug_from(title, id) do
    case sanitize_slug(title) do
      "" ->
        case sanitize_slug(id) do
          "" -> "work"
          slug -> slug
        end

      slug ->
        slug
    end
  end

  defp sanitize_slug(nil), do: ""

  defp sanitize_slug(text) when is_binary(text) do
    text
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/u, "-")
    |> String.trim("-")
    |> String.slice(0, @max_slug_len)
    |> String.trim("-")
  end

  defp short_id(id) do
    case id |> String.slice(0, @short_id_len) |> sanitize_slug() do
      "" -> "0"
      short -> short
    end
  end

  defp resolve_branch(root, work_id, opts) do
    cond do
      is_binary(opts[:branch]) ->
        opts[:branch]

      is_map(opts[:branches]) and is_binary(opts[:branches][work_id]) ->
        opts[:branches][work_id]

      branch_exists?(root, branch(work_id)) ->
        branch(work_id)

      true ->
        lookup_branch(root, work_id) || branch(work_id)
    end
  end

  defp lookup_branch(root, work_id) do
    case lookup_recorded_branch(root, work_id) do
      found when is_binary(found) ->
        if branch_exists?(root, found), do: found, else: scan_branch_by_short_id(root, work_id)

      nil ->
        scan_branch_by_short_id(root, work_id)
    end
  end

  defp record_branch(base, work_id, branch_name) do
    table = ensure_table()
    key = canonical_or_expanded(base)
    :ets.insert(table, {{:work_branch, key, work_id}, branch_name})
    :ok
  end

  defp lookup_recorded_branch(root, work_id) do
    case :ets.whereis(@table) do
      :undefined ->
        nil

      table ->
        key = canonical_or_expanded(root)

        case :ets.lookup(table, {:work_branch, key, work_id}) do
          [{{:work_branch, ^key, ^work_id}, branch_name}] -> branch_name
          [] -> nil
        end
    end
  end

  defp scan_branch_by_short_id(root, work_id) do
    suffix = "-" <> short_id(work_id)

    case Git.run(["for-each-ref", "--format=%(refname:short)", "refs/heads/"], root) do
      {:ok, out} ->
        matches =
          out
          |> String.split("\n", trim: true)
          |> Enum.filter(&String.ends_with?(&1, suffix))

        case matches do
          [only] -> only
          _ -> nil
        end

      {:error, _, _} ->
        nil
    end
  end

  defp branch_exists?(root, name) do
    match?({:ok, _}, Git.run(["rev-parse", "--verify", "--quiet", "refs/heads/" <> name], root))
  end

  defp canonical_or_expanded(path) do
    case FilesystemPath.canonical(path) do
      {:ok, canonical} -> canonical
      {:error, _} -> Path.expand(path)
    end
  end

  # --- Port pool & ETS internals ---

  defp pick_and_assign_port(table, work_id, start_port, end_port) do
    size = end_port - start_port + 1
    offset = :erlang.phash2(work_id, size)

    found =
      Enum.find_value(0..(size - 1), fn step ->
        candidate = start_port + rem(offset + step, size)

        if :ets.lookup(table, {:port_owner, candidate}) == [] and port_available?(candidate) do
          candidate
        else
          nil
        end
      end)

    case found do
      nil ->
        {:error, {:worktree, "no free port available in #{start_port}..#{end_port}"}}

      port ->
        :ets.insert(table, {{:work_port, work_id}, port})
        :ets.insert(table, {{:port_owner, port}, work_id})
        {:ok, port}
    end
  end

  defp port_available?(port) do
    case :gen_tcp.listen(port, reuseaddr: true) do
      {:ok, socket} ->
        :gen_tcp.close(socket)
        true

      {:error, _reason} ->
        false
    end
  end

  defp delete_port_entries(table, work_id, port) do
    :ets.delete(table, {:work_port, work_id})

    case :ets.lookup(table, {:port_owner, port}) do
      [{{:port_owner, ^port}, ^work_id}] -> :ets.delete(table, {:port_owner, port})
      _ -> :ok
    end

    :ok
  end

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

  # --- Setup hook execution ---

  defp run_setup_hook(%{worktree: %{setup_hook: setup_hook}} = config, path, work_id, port)
       when is_binary(setup_hook) and setup_hook != "" do
    hook_path = Path.expand(setup_hook, path)

    with {:ok, canonical_root} <- FilesystemPath.canonical(path),
         {:ok, canonical_hook} <- FilesystemPath.canonical(hook_path),
         true <- FilesystemPath.within?(canonical_root, canonical_hook),
         true <- File.regular?(canonical_hook) do
      timeout_ms = hook_timeout_ms(config)

      env =
        [{"WORKTREE_PATH", path}, {"WORK_ID", work_id}] ++
          if(is_integer(port), do: [{"PORT", Integer.to_string(port)}], else: [])

      {executable, args} = hook_command(canonical_hook)
      exec_hook_with_timeout(executable, args, path, env, timeout_ms, setup_hook)
    else
      _missing_or_outside -> :ok
    end
  end

  defp run_setup_hook(_config, _path, _work_id, _port), do: :ok

  defp hook_timeout_ms(%{execution: %{timeout_ms: ms}}) when is_integer(ms) and ms > 0, do: ms
  defp hook_timeout_ms(_config), do: @default_setup_hook_timeout_ms

  defp hook_command(hook_path) do
    case File.stat(hook_path) do
      {:ok, %File.Stat{mode: mode}} when band(mode, 0o111) != 0 ->
        {hook_path, []}

      _ ->
        {sh_executable(), [hook_path]}
    end
  end

  defp sh_executable, do: System.find_executable("sh") || "/bin/sh"

  defp exec_hook_with_timeout(executable, args, cd, env, timeout_ms, label) do
    port_opts = [
      :binary,
      :exit_status,
      :stderr_to_stdout,
      :hide,
      {:args, args},
      {:cd, String.to_charlist(cd)},
      {:env, Enum.map(env, fn {k, v} -> {String.to_charlist(k), String.to_charlist(v)} end)}
    ]

    try do
      port_ref = Port.open({:spawn_executable, String.to_charlist(executable)}, port_opts)
      os_pid = port_os_pid(port_ref)
      deadline = System.monotonic_time(:millisecond) + timeout_ms
      collect_hook_output(port_ref, os_pid, deadline, timeout_ms, label, [], 0)
    rescue
      error in ErlangError ->
        if error.original == :enoexec and executable != sh_executable() do
          exec_hook_with_timeout(sh_executable(), [executable | args], cd, env, timeout_ms, label)
        else
          {:error, {:worktree, "setup hook #{label} failed to start: #{inspect(error.original)}"}}
        end
    end
  end

  defp port_os_pid(port_ref) do
    case Port.info(port_ref, :os_pid) do
      {:os_pid, pid} -> pid
      _ -> nil
    end
  end

  defp collect_hook_output(port_ref, os_pid, deadline, timeout_ms, label, chunks, bytes) do
    remaining = deadline - System.monotonic_time(:millisecond)

    if remaining <= 0 do
      kill_hook_port(port_ref, os_pid)
      {:error, {:worktree, "setup hook #{label} timed out after #{timeout_ms}ms"}}
    else
      receive do
        {^port_ref, {:data, chunk}} ->
          {next_chunks, next_bytes} = append_hook_chunk(chunks, bytes, chunk)

          collect_hook_output(
            port_ref,
            os_pid,
            deadline,
            timeout_ms,
            label,
            next_chunks,
            next_bytes
          )

        {^port_ref, {:exit_status, 0}} ->
          :ok

        {^port_ref, {:exit_status, status}} ->
          output = chunks |> Enum.reverse() |> IO.iodata_to_binary() |> String.trim()

          detail =
            if output == "",
              do: "setup hook #{label} exited with status #{status}",
              else: "setup hook #{label} exited with status #{status}: #{output}"

          {:error, {:worktree, detail}}
      after
        remaining ->
          kill_hook_port(port_ref, os_pid)
          {:error, {:worktree, "setup hook #{label} timed out after #{timeout_ms}ms"}}
      end
    end
  end

  defp append_hook_chunk(chunks, bytes, chunk) when bytes < @max_hook_output_bytes do
    keep = min(byte_size(chunk), @max_hook_output_bytes - bytes)
    part = binary_part(chunk, 0, keep)
    {[part | chunks], bytes + keep}
  end

  defp append_hook_chunk(chunks, bytes, _chunk), do: {chunks, bytes}

  defp kill_hook_port(port_ref, os_pid) do
    try do
      Port.close(port_ref)
    rescue
      ArgumentError -> :ok
    end

    if is_integer(os_pid) do
      _ = System.cmd("kill", ["-9", Integer.to_string(os_pid)], stderr_to_stdout: true)
    end

    :ok
  end

  defp cleanup_failed_prepare(base, path, work_id) do
    release_port(work_id)
    _ = Git.run(["worktree", "remove", "--force", path], base)
    if File.dir?(path), do: _ = File.rm_rf(path)
    :ok
  end

  # --- Worktree lifecycle internals ---

  defp base_of(path), do: path |> Path.dirname() |> Path.dirname()

  defp repository(base) do
    with true <- File.dir?(base),
         {:ok, top} <- Git.run(["rev-parse", "--show-toplevel"], base),
         {:ok, canonical} <- FilesystemPath.canonical(base),
         true <- String.trim(top) == canonical do
      :ok
    else
      _ ->
        {:error,
         {:worktree, "isolate = \"worktree\" needs #{base} to be the root of a git repository"}}
    end
  end

  # Keeps the worktrees out of the repository's status and commits.
  defp exclude(base) do
    with {:ok, said} <- git(["rev-parse", "--git-path", "info/exclude"], base) do
      file = Path.expand(String.trim(said), base)
      line = @dir <> "/"
      lines = if File.exists?(file), do: file |> File.read!() |> String.split("\n"), else: []

      if line in lines do
        :ok
      else
        File.mkdir_p!(Path.dirname(file))
        File.write!(file, line <> "\n", [:append])
      end
    end
  end

  defp start(conn, config, %{parent_id: parent_id}) when is_binary(parent_id) do
    with {:ok, parent} <- Store.view(conn, "work", parent_id) do
      {:ok, if(isolated?(config, parent), do: branch(config, parent), else: "HEAD")}
    end
  end

  defp start(_conn, _config, _work), do: {:ok, "HEAD"}

  defp add(base, path, config, work, start) do
    branch_name = branch(config, work)

    with {:ok, _said} <- git(["worktree", "prune"], base) do
      args =
        case Git.run(["rev-parse", "--verify", "--quiet", "refs/heads/" <> branch_name], base) do
          {:ok, _said} -> ["worktree", "add", path, branch_name]
          {:error, _status, _said} -> ["worktree", "add", "-b", branch_name, path, start]
        end

      with {:ok, _said} <- git(args, base) do
        record_branch(base, work.id, branch_name)
        :ok
      end
    end
  end

  defp commit("", _path, _id), do: :ok

  defp commit(_status, path, id) do
    commit = [
      "-c",
      "commit.gpgsign=false",
      "commit",
      "--quiet",
      "--no-verify",
      "-m",
      "work " <> id
    ]

    with {:ok, _said} <- git(["add", "--all"], path),
         {:ok, _said} <- git(commit, path),
         do: :ok
  end

  defp git(args, cd) do
    case Git.run(args, cd) do
      {:ok, said} -> {:ok, said}
      {:error, _status, said} -> {:error, {:worktree, String.trim(said)}}
    end
  end

  defp run_git_reason(args, cd) do
    case Git.run(args, cd) do
      {:ok, said} -> {:ok, said}
      {:error, _status, said} -> {:error, String.trim(said)}
    end
  end
end
