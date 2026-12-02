defmodule Omunculus.Tools.Zoom do
  @moduledoc """
  Builtin `zoom` tool: expands a committed summary range into child summary
  nodes or raw conversation entries.
  """

  alias Omunculus.Tools.Out

  @spec run(map) :: map
  def run(%{args: args, view: view}) do
    with {:ok, lo, hi} <- range(args),
         {:ok, node} <- find_node(view["summary_nodes"] || [], lo, hi) do
      children = children(node, view["summary_nodes"] || [])

      if children == [] do
        entries = raw_entries(view["history"] || [], lo, hi)
        Out.ok(render_raw(entries, lo, hi))
      else
        Out.ok(render_children(children, lo, hi))
      end
    else
      {:error, message} -> Out.fail(message)
    end
  end

  defp range(%{"lo" => lo, "hi" => hi}) when is_integer(lo) and is_integer(hi) and lo <= hi,
    do: {:ok, lo, hi}

  defp range(_), do: {:error, "lo and hi integers required"}

  defp find_node(nodes, lo, hi) do
    case Enum.find(nodes, &(&1["lo"] == lo and &1["hi"] == hi)) do
      nil -> {:error, "no summary for [#{lo}..#{hi}]"}
      node -> {:ok, node}
    end
  end

  defp children(node, nodes) do
    ids = Enum.filter([node["child_lo_id"], node["child_hi_id"]], &is_binary/1)
    Enum.filter(nodes, &(&1["id"] in ids)) |> Enum.sort_by(& &1["lo"])
  end

  defp raw_entries(history, lo, hi) do
    history
    |> Enum.filter(fn e -> kind(e) != "summary" and in_range?(e, lo, hi) end)
    |> Enum.sort_by(&{&1["sequence"] || 0, &1["at"] || ""})
  end

  defp kind(entry), do: entry["kind"] || entry["type"]
  defp in_range?(%{"sequence" => seq}, lo, hi) when is_integer(seq), do: seq >= lo and seq <= hi
  defp in_range?(_, _lo, _hi), do: false

  defp render_children(children, lo, hi) do
    lines = Enum.map(children, fn c -> "- [#{c["lo"]}..#{c["hi"]}] #{c["summary"]}" end)
    Enum.join(["## Zoom [#{lo}..#{hi}]" | lines], "\n")
  end

  defp render_raw(entries, lo, hi) do
    lines =
      Enum.map(entries, fn e ->
        text = e["text"] || e["body"] || ""
        "- [#{e["sequence"]}] #{kind(e)}: #{String.slice(to_string(text), 0, 300)}"
      end)

    header = "## Zoom [#{lo}..#{hi}]"
    if lines == [], do: header <> "\nnothing in range", else: Enum.join([header | lines], "\n")
  end
end
