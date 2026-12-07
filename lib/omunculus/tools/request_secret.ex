defmodule Omunculus.Tools.RequestSecret do
  @moduledoc """
  Builtin `request_secret` tool: emits a `request` carrying `secret_input`
  metadata so the human can supply a confidential value via a masked prompt
  without the secret ever touching the event log, database, or model context.
  Its manifest's `then` appends `end`.
  """

  alias Omunculus.Tools.{Args, Out}

  @name_pattern ~r/^[A-Z][A-Z0-9_]{0,63}$/
  @default_ttl_seconds 300
  @min_ttl_seconds 10
  @max_ttl_seconds 1800

  @spec run(map) :: map
  def run(%{args: args}) do
    with nil <- Args.missing(args, ["name", "reason"]),
         {:ok, name} <- validate_name(args["name"]),
         {:ok, reason} <- validate_reason(args["reason"]),
         {:ok, label} <- validate_label(args["label"], name),
         {:ok, ttl_seconds} <- validate_ttl(args["ttl_seconds"]),
         {:ok, one_shot} <- validate_one_shot(args["one_shot"]),
         {:ok, to} <- validate_to(args["to"]) do
      body = %{
        "reason" => reason,
        "options" => %{"provide" => [], "deny" => []},
        "secret_input" => %{
          "name" => name,
          "label" => label,
          "one_shot" => one_shot,
          "ttl_seconds" => ttl_seconds
        }
      }

      body = if to, do: Map.put(body, "to", to), else: body

      Out.ok("", [%{"type" => "request", "body" => body}])
    else
      {:error, message} -> Out.fail(message)
      message -> Out.fail(message)
    end
  end

  defp validate_name(name) when is_binary(name) do
    if Regex.match?(@name_pattern, name),
      do: {:ok, name},
      else: {:error, "name must match ^[A-Z][A-Z0-9_]{0,63}$ (uppercase env var name)"}
  end

  defp validate_name(_name),
    do: {:error, "name must match ^[A-Z][A-Z0-9_]{0,63}$ (uppercase env var name)"}

  defp validate_reason(reason) when is_binary(reason) do
    if String.trim(reason) != "",
      do: {:ok, reason},
      else: {:error, "reason required"}
  end

  defp validate_reason(_reason), do: {:error, "reason required"}

  defp validate_label(nil, default), do: {:ok, default}
  defp validate_label("", default), do: {:ok, default}

  defp validate_label(label, default) when is_binary(label) do
    trimmed = String.trim(label)
    if trimmed != "", do: {:ok, trimmed}, else: {:ok, default}
  end

  defp validate_label(_label, _default), do: {:error, "label must be a string"}

  defp validate_ttl(nil), do: {:ok, @default_ttl_seconds}

  defp validate_ttl(ttl)
       when is_integer(ttl) and ttl >= @min_ttl_seconds and ttl <= @max_ttl_seconds,
       do: {:ok, ttl}

  defp validate_ttl(_ttl),
    do:
      {:error,
       "ttl_seconds must be an integer between #{@min_ttl_seconds} and #{@max_ttl_seconds}"}

  defp validate_one_shot(nil), do: {:ok, true}
  defp validate_one_shot(value) when is_boolean(value), do: {:ok, value}
  defp validate_one_shot(_value), do: {:error, "one_shot must be a boolean"}

  defp validate_to(nil), do: {:ok, nil}
  defp validate_to(""), do: {:ok, nil}
  defp validate_to(to) when is_binary(to), do: {:ok, to}
  defp validate_to(_to), do: {:error, "to must be a string"}
end
