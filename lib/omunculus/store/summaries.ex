defmodule Omunculus.Store.Summaries do
  @moduledoc """
  Immutable hierarchical summary nodes and committed cursors for conversation
  memory. Nodes cover `[lo..hi]` source ranges; readers see only nodes at or
  below the committed cursor for a scope. Commits are compare-and-swap on the
  cursor so concurrent naps cannot regress or duplicate committed coverage.
  """

  alias Omunculus.Store.Query

  @node_fields ~w(id scope_type scope_id lo hi summarizer_version summary summary_format
    parent_id child_lo_id child_hi_id source_hash created_at created_run_id)a
  @cursor_fields ~w(scope_type scope_id committed_hi committed_node_id summarizer_version
    updated_at updated_run_id)a

  @spec cursor(Omunculus.Store.Connection.t(), String.t(), String.t()) ::
          {:ok, map | nil} | {:error, term}
  def cursor(conn, scope_type, scope_id) do
    Query.one(
      conn,
      "SELECT * FROM summary_cursors WHERE scope_type = ? AND scope_id = ?",
      [scope_type, scope_id]
    )
  end

  @spec node(Omunculus.Store.Connection.t(), String.t()) :: {:ok, map | nil} | {:error, term}
  def node(conn, id) do
    Query.one(conn, "SELECT * FROM summary_nodes WHERE id = ?", [id])
  end

  @spec node_by_key(
          Omunculus.Store.Connection.t(),
          String.t(),
          String.t(),
          integer,
          integer,
          String.t()
        ) ::
          {:ok, map | nil} | {:error, term}
  def node_by_key(conn, scope_type, scope_id, lo, hi, summarizer_version) do
    Query.one(
      conn,
      """
      SELECT * FROM summary_nodes
      WHERE scope_type = ? AND scope_id = ? AND lo = ? AND hi = ? AND summarizer_version = ?
      LIMIT 1
      """,
      [scope_type, scope_id, lo, hi, summarizer_version]
    )
  end

  @doc """
  The committed node for an exact range, newest created first among committed
  rows for the same range and summarizer version.
  """
  @spec current_node(Omunculus.Store.Connection.t(), String.t(), String.t(), map) ::
          {:ok, map | nil} | {:error, term}
  def current_node(conn, scope_type, scope_id, %{lo: lo, hi: hi} = opts) do
    version = opts[:summarizer_version]

    {version_sql, version_args} =
      if is_binary(version),
        do: {"AND n.summarizer_version = ?", [version]},
        else: {"", []}

    Query.one(
      conn,
      """
      SELECT n.* FROM summary_nodes n
      JOIN summary_cursors c
        ON c.scope_type = n.scope_type AND c.scope_id = n.scope_id
      WHERE n.scope_type = ? AND n.scope_id = ? AND n.lo = ? AND n.hi = ?
        AND n.hi <= c.committed_hi #{version_sql}
      ORDER BY n.created_at DESC, n.id DESC
      LIMIT 1
      """,
      [scope_type, scope_id, lo, hi] ++ version_args
    )
  end

  @doc """
  Maximal committed nodes covering `[lo, hi]`. Returns nodes ordered by `lo`;
  gaps above committed coverage are not filled here.
  """
  @spec covering(Omunculus.Store.Connection.t(), String.t(), String.t(), integer, integer) ::
          {:ok, [map]} | {:error, term}
  def covering(conn, scope_type, scope_id, lo, hi) when lo <= hi do
    with {:ok, cursor} <- cursor(conn, scope_type, scope_id) do
      case cursor do
        nil ->
          {:ok, []}

        %{committed_hi: committed_hi} ->
          upper = min(hi, committed_hi)

          if upper < lo do
            {:ok, []}
          else
            with {:ok, nodes} <- committed_nodes(conn, scope_type, scope_id, lo, upper) do
              {:ok, maximal_cover(nodes, lo, upper)}
            end
          end
      end
    end
  end

  def covering(_conn, _scope_type, _scope_id, _lo, _hi), do: {:ok, []}

  @doc "Committed child nodes of a node, ordered by `lo`."
  @spec children(Omunculus.Store.Connection.t(), map) :: {:ok, [map]} | {:error, term}
  def children(conn, %{scope_type: scope_type, scope_id: scope_id} = node) do
    ids = Enum.filter([node.child_lo_id, node.child_hi_id], &is_binary/1)

    case ids do
      [] ->
        {:ok, []}

      _ ->
        Query.all(
          conn,
          """
          SELECT n.* FROM summary_nodes n
          JOIN summary_cursors c
            ON c.scope_type = n.scope_type AND c.scope_id = n.scope_id
          WHERE n.scope_type = ? AND n.scope_id = ? AND n.id IN (#{placeholders(ids)})
            AND n.hi <= c.committed_hi
          ORDER BY n.lo, n.created_at DESC, n.id DESC
          """,
          [scope_type, scope_id | ids]
        )
        |> dedupe_ids()
    end
  end

  @doc """
  Inserts a node and advances the cursor in one CAS transaction. `expected_hi`
  is the committed_hi observed by the nap; nil means no cursor row yet.
  Returns `{:ok, :committed, node}`, `{:ok, {:noop, cursor}}` or `{:error, reason}`.
  """
  @spec commit(Omunculus.Store.Connection.t(), map, integer | nil) ::
          {:ok, :committed | :noop, map} | {:error, term}
  def commit(conn, attrs, expected_hi) do
    Query.transaction(conn, fn -> do_commit(conn, attrs, expected_hi) end)
  end

  @doc "All committed nodes for a scope, ordered by lo, hi desc, created_at desc."
  @spec committed_nodes(Omunculus.Store.Connection.t(), String.t(), String.t(), integer, integer) ::
          {:ok, [map]} | {:error, term}
  def committed_nodes(conn, scope_type, scope_id, lo, hi) do
    Query.all(
      conn,
      """
      SELECT n.* FROM summary_nodes n
      JOIN summary_cursors c
        ON c.scope_type = n.scope_type AND c.scope_id = n.scope_id
      WHERE n.scope_type = ? AND n.scope_id = ? AND n.lo >= ? AND n.hi <= ? AND n.hi <= c.committed_hi
      ORDER BY n.lo, n.hi DESC, n.created_at DESC, n.id DESC
      """,
      [scope_type, scope_id, lo, hi]
    )
  end

  defp do_commit(conn, attrs, expected_hi) do
    attrs = normalize_node(attrs)

    with :ok <- validate_node(attrs),
         {:ok, cursor} <- cursor(conn, attrs.scope_type, attrs.scope_id) do
      case check_cas(cursor, expected_hi, attrs.hi) do
        :ok ->
          with {:ok, node, status} <- insert_node(conn, attrs) do
            case status do
              :existing ->
                {:ok, {:noop, cursor}}

              :inserted when is_map(node) ->
                with {:ok, cursor} <- advance_cursor(conn, attrs, node) do
                  {:ok, {:committed, Map.put(node, :committed_cursor, cursor)}}
                end
            end
          end

        {:within, cursor} ->
          with {:ok, node, status} <- insert_node(conn, attrs) do
            if status == :existing or not is_map(node) do
              {:ok, {:noop, cursor}}
            else
              {:ok, {:committed, Map.put(node, :committed_cursor, cursor)}}
            end
          end

        {:noop, cursor} ->
          {:ok, {:noop, cursor}}
      end
    end
  end

  defp check_cas(nil, nil, _hi), do: :ok
  defp check_cas(nil, _expected, _hi), do: {:noop, nil}

  defp check_cas(%{committed_hi: committed_hi} = cursor, expected_hi, hi) do
    cond do
      committed_hi != expected_hi -> {:noop, cursor}
      hi <= committed_hi -> {:within, cursor}
      true -> :ok
    end
  end

  defp insert_node(conn, attrs) do
    row = Map.take(attrs, @node_fields)

    case Query.insert(conn, :summary_nodes, row) do
      :ok ->
        with {:ok, node} <- node(conn, attrs.id), do: {:ok, node, :inserted}

      {:error, reason} = error ->
        if unique_conflict?(reason) do
          case node_by_key(conn, attrs) do
            {:ok, nil} -> error
            {:ok, node} -> {:ok, node, :existing}
            other -> other
          end
        else
          error
        end
    end
  end

  defp node_by_key(conn, attrs) do
    Query.one(
      conn,
      """
      SELECT * FROM summary_nodes
      WHERE scope_type = ? AND scope_id = ? AND lo = ? AND hi = ? AND summarizer_version = ?
      LIMIT 1
      """,
      [attrs.scope_type, attrs.scope_id, attrs.lo, attrs.hi, attrs.summarizer_version]
    )
  end

  defp advance_cursor(conn, attrs, node) do
    row = %{
      scope_type: attrs.scope_type,
      scope_id: attrs.scope_id,
      committed_hi: attrs.hi,
      committed_node_id: node.id,
      summarizer_version: attrs.summarizer_version,
      updated_at: attrs.created_at,
      updated_run_id: attrs.created_run_id
    }

    sql = """
    INSERT INTO summary_cursors (scope_type, scope_id, committed_hi, committed_node_id, summarizer_version, updated_at, updated_run_id)
    VALUES (?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(scope_type, scope_id) DO UPDATE SET
      committed_hi = excluded.committed_hi,
      committed_node_id = excluded.committed_node_id,
      summarizer_version = excluded.summarizer_version,
      updated_at = excluded.updated_at,
      updated_run_id = excluded.updated_run_id
    WHERE summary_cursors.committed_hi < excluded.committed_hi
    """

    with :ok <- Query.exec(conn, sql, Enum.map(@cursor_fields, &Map.fetch!(row, &1))) do
      cursor(conn, attrs.scope_type, attrs.scope_id)
    end
  end

  defp normalize_node(attrs) do
    attrs
    |> Enum.map(fn {k, v} -> {if(is_binary(k), do: String.to_existing_atom(k), else: k), v} end)
    |> Map.new()
  rescue
    ArgumentError -> Map.new(attrs, fn {k, v} -> {k, v} end)
  end

  defp validate_node(%{scope_type: st, scope_id: si, lo: lo, hi: hi})
       when is_binary(st) and st != "" and is_binary(si) and si != "" and is_integer(lo) and
              is_integer(hi) and lo <= hi,
       do: :ok

  defp validate_node(_), do: {:error, :invalid_summary_node}

  # Pick maximal covering nodes: prefer widest, then lowest `lo`, then newest
  # `created_at`; `id` breaks ties. Skip candidates already contained in the
  # merged covered intervals so overlapping or endpoint-sharing nodes do not drop
  # uncovered events.
  defp maximal_cover(nodes, lo, hi) do
    nodes
    |> Enum.filter(&(&1.lo >= lo and &1.hi <= hi))
    # Stable passes: widest first, then lowest lo, then newest. `created_at`
    # is an ISO 8601 string, so compare it directly instead of negating it.
    |> Enum.sort_by(& &1.id)
    |> Enum.sort_by(& &1.created_at, :desc)
    |> Enum.sort_by(&{-(&1.hi - &1.lo), &1.lo})
    |> select_cover([], [])
    |> Enum.sort_by(& &1.lo)
  end

  defp select_cover([], _covered, acc), do: acc

  defp select_cover([node | rest], covered, acc) do
    if covered_contains?(covered, node.lo, node.hi) do
      select_cover(rest, covered, acc)
    else
      select_cover(rest, merge_interval(covered, node.lo, node.hi), [node | acc])
    end
  end

  defp covered_contains?([], _lo, _hi), do: false

  defp covered_contains?([{a, b} | rest], lo, hi) do
    cond do
      b < lo -> covered_contains?(rest, lo, hi)
      a <= lo and hi <= b -> true
      true -> false
    end
  end

  defp merge_interval([], lo, hi), do: [{lo, hi}]

  defp merge_interval([{a, b} | rest] = intervals, lo, hi) do
    cond do
      b + 1 < lo -> [{a, b} | merge_interval(rest, lo, hi)]
      hi + 1 < a -> [{lo, hi} | intervals]
      true -> merge_interval(rest, min(a, lo), max(b, hi))
    end
  end

  defp dedupe_ids({:ok, rows}) do
    {:ok, Enum.uniq_by(rows, & &1.id)}
  end

  defp dedupe_ids(error), do: error

  defp unique_conflict?(reason) when is_binary(reason),
    do: String.contains?(String.downcase(reason), "unique")

  defp unique_conflict?(_), do: false

  defp placeholders(values), do: Enum.map_join(values, ", ", fn _ -> "?" end)
end
