defmodule Omunculus.Tools.Nap do
  @moduledoc """
  Builtin `nap` tool: enqueues hierarchical conversation-memory summarization
  for the current conversation. Manual invocation uses the same owner as the
  post-run background maintenance path.
  """

  alias Omunculus.Tools.Out

  @spec run(map) :: map
  def run(%{args: args}) do
    body =
      %{"scope_type" => "conversation"}
      |> maybe_put("conversation_id", args["conversation_id"])
      |> maybe_put("scope_id", args["scope_id"])

    Out.ok("nap enqueued", [%{"type" => "nap", "body" => body}])
  end

  defp maybe_put(map, _key, value) when not is_binary(value), do: map
  defp maybe_put(map, _key, ""), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)
end
