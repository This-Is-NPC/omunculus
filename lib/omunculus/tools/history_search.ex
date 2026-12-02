defmodule Omunculus.Tools.HistorySearch do
  @moduledoc """
  Builtin `history_search` tool: lexical search over conversation history
  entries and committed summaries. It does not search memory entries; use
  `recall` for memory.
  """

  alias Omunculus.Tools.{Args, Out}

  @default_limit 10
  @max_limit 50

  @spec run(map) :: map
  def run(%{args: args, view: view}) do
    with {:ok, limit} <- Args.count(args, "limit") do
      limit = min(limit || @default_limit, @max_limit)
      terms = words(Args.present(args, "query") || "")
      kinds = kinds(args["kinds"])

      entries =
        (view["history"] || [])
        |> Enum.filter(&match?(&1, args, terms, kinds))
        |> Enum.map(&{score(&1, terms), &1})
        |> Enum.filter(fn {score, _} -> terms == [] or score > 0 end)
        |> Enum.sort_by(fn {score, e} -> {score, e["sequence"] || 0, e["at"] || ""} end, :desc)
        |> Enum.take(limit)
        |> Enum.map(fn {_score, e} -> row(e) end)

      if entries == [],
        do: Out.ok("nothing found"),
        else: Out.ok(Jason.encode!(entries))
    else
      {:error, message} -> Out.fail(message)
    end
  end

  defp match?(entry, args, terms, kinds) do
    kind = entry["kind"] || entry["type"]
    text = String.downcase(to_string(entry["text"] || entry["body"] || ""))

    (kinds == nil or kind in kinds) and
      (is_nil(Args.present(args, "work_id")) or entry["work_id"] == args["work_id"]) and
      (is_nil(Args.present(args, "conversation_id")) or
         entry["conversation_id"] == args["conversation_id"]) and
      in_seq_range?(entry, args) and
      in_at_range?(entry, args) and
      (terms == [] or Enum.any?(terms, &String.contains?(text, &1)))
  end

  defp in_seq_range?(entry, args) do
    seq = entry["sequence"]
    from = args["from_sequence"]
    to = args["to_sequence"]

    (not is_integer(from) or (is_integer(seq) and seq >= from)) and
      (not is_integer(to) or (is_integer(seq) and seq <= to))
  end

  defp in_at_range?(entry, args) do
    at = entry["at"]
    from = Args.present(args, "from_at")
    to = Args.present(args, "to_at")

    (is_nil(from) or (is_binary(at) and at >= from)) and
      (is_nil(to) or (is_binary(at) and at <= to))
  end

  defp score(_entry, []), do: 1

  defp score(entry, terms) do
    text = String.downcase(to_string(entry["text"] || entry["body"] || ""))
    Enum.count(terms, &String.contains?(text, &1))
  end

  defp words(text) do
    ~r/[\p{L}\p{N}]+/u |> Regex.scan(String.downcase(text)) |> List.flatten() |> Enum.uniq()
  end

  defp kinds(list) when is_list(list), do: MapSet.new(Enum.filter(list, &is_binary/1))
  defp kinds(_), do: nil

  defp row(entry) do
    %{
      "id" => entry["id"],
      "kind" => entry["kind"] || entry["type"],
      "sequence" => entry["sequence"],
      "at" => entry["at"],
      "conversation_id" => entry["conversation_id"],
      "work_id" => entry["work_id"],
      "run_id" => entry["run_id"],
      "snippet" => snippet(entry["text"] || entry["body"] || "")
    }
    |> maybe_put("source_range", entry["source_range"])
  end

  defp snippet(text) do
    text |> to_string() |> String.replace(~r/\s+/, " ") |> String.trim() |> String.slice(0, 240)
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)
end
