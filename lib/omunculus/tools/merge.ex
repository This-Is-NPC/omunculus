defmodule Omunculus.Tools.Merge do
  @moduledoc """
  Builtin `merge` tool: merges the worktree branch of a finished work handed
  down from the run's own into the run's root (`Omunculus.Worktree`).

  Supports optional `mode`:
  - `"single"` (default): merges `work_id`; a conflict aborts the merge and
    fails the call, naming the conflicting paths. Needs a writable root.
  - `"batch"`: sequentially merges `work_ids` (all done child works); returns
    a JSON summary of merged, conflicted, and errored work ids without
    leaving the root half-merged. Needs a writable root.
  - `"inspect"`: inspects potential conflicts for `work_id` via pure
    `git merge-tree` without modifying the working tree; returns a JSON
    conflict report with structured hunks.
  """

  alias Omunculus.Errors
  alias Omunculus.Execution.Policy
  alias Omunculus.Tools.Out
  alias Omunculus.Worktree

  @spec run(map, Policy.t()) :: map
  def run(%{view: view, roots: [root | _]} = input, %Policy{} = policy) do
    args = Map.get(input, :args, %{}) || %{}

    case Map.get(args, "mode", "single") do
      mode when mode in [nil, "single"] ->
        run_single(root, view, policy)

      "batch" ->
        run_batch(root, view, args, policy)

      "inspect" ->
        run_inspect(root, view)

      _other ->
        Out.fail("mode must be single, batch, or inspect")
    end
  end

  defp run_single(root, view, policy) do
    with {:ok, id} <- child(view),
         :ok <- writable(policy, root) do
      case Worktree.merge(root, id) do
        {:ok, said} ->
          Out.ok(said)

        {:conflict, paths} ->
          Out.fail("conflict in: " <> Enum.join(paths, ", ") <> "; nothing merged")

        {:error, message} ->
          Out.fail(message)
      end
    else
      {:error, message} -> Out.fail(message)
    end
  end

  defp run_batch(root, view, args, policy) do
    with {:ok, work_ids} <- validate_work_ids(Map.get(args, "work_ids")),
         {:ok, ids} <- batch_children(view, work_ids),
         :ok <- writable(policy, root) do
      {:ok, summary} = Worktree.merge_batch(root, ids)
      payload = Jason.encode!(summary)

      if summary.conflicts == [] and summary.errors == [] do
        Out.ok(payload)
      else
        Out.fail(payload)
      end
    else
      {:error, message} -> Out.fail(message)
    end
  end

  defp run_inspect(root, view) do
    with {:ok, id} <- child(view) do
      case Worktree.inspect_conflicts(root, id) do
        {:ok, report} -> Out.ok(Jason.encode!(report))
        {:error, reason} -> Out.fail(Errors.format(reason))
      end
    else
      {:error, message} -> Out.fail(message)
    end
  end

  defp child(%{"own" => %{id: parent}, "target" => %{id: id, parent_id: parent, state: "done"}}),
    do: {:ok, id}

  defp child(%{"target" => %{}}),
    do: {:error, "work_id must name a done work handed down from this run's"}

  defp child(_view), do: {:error, "work_id must name a work below this run's"}

  defp validate_work_ids([_ | _] = work_ids) do
    if Enum.all?(work_ids, &(is_binary(&1) and &1 != "")),
      do: {:ok, work_ids},
      else: {:error, "work_ids must be a non-empty list of work ids"}
  end

  defp validate_work_ids(_other),
    do: {:error, "work_ids must be a non-empty list of work ids"}

  defp batch_children(%{"own" => %{id: parent}, "children" => children}, work_ids)
       when is_list(children) do
    allowed =
      children
      |> Enum.filter(fn
        %{id: id, parent_id: ^parent, state: "done"} when is_binary(id) -> true
        _ -> false
      end)
      |> MapSet.new(& &1.id)

    case Enum.reject(work_ids, &MapSet.member?(allowed, &1)) do
      [] ->
        {:ok, work_ids}

      invalid ->
        {:error,
         "work_ids must name done works handed down from this run's: " <>
           Enum.join(invalid, ", ")}
    end
  end

  defp batch_children(_view, _work_ids),
    do: {:error, "work_ids must name done works handed down from this run's"}

  defp writable(policy, root) do
    if Policy.writable?(policy, root), do: :ok, else: {:error, "the workspace is not writable"}
  end
end
