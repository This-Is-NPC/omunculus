defmodule Omunculus.Tools.Providers do
  @moduledoc """
  Builtin `providers` tool: returns deploy-bundled and user-configured provider
  templates (`priv/providers/*.toml` + `~/.config/omunculus/providers/*.toml`),
  or discovers live model IDs from a provider's `/models` endpoint when
  `provider` or `url` is supplied.
  """

  alias Omunculus.{Config, Errors, Providers}
  alias Omunculus.Tools.{Args, Out}

  @spec run(map) :: map
  def run(input) when is_map(input) do
    args = Map.get(input, :args) || %{}
    config_path = Map.get(input, :config_path)
    provider = Args.present(args, "provider")
    url = Args.present(args, "url")

    if provider || url do
      discover(config_path, provider || "", url, Args.present(args, "api"))
    else
      probe = Map.get(args, "probe") != false
      entries = Providers.catalog(probe_local: probe)
      Out.ok(Jason.encode!(%{providers: entries, user_dir: Providers.user_dir()}))
    end
  end

  defp discover(config_path, provider, url, api) do
    with {:ok, config} <- load_optional_config(config_path, url),
         {:ok, result} <- Providers.discover_models(config, provider, url: url, api: api) do
      Out.ok(Jason.encode!(result))
    else
      {:error, reason} -> Out.fail(format_error(reason))
    end
  end

  defp load_optional_config(path, url) when is_binary(path) and path != "" do
    case Config.load(path) do
      {:ok, config} -> {:ok, config}
      {:error, _reason} when is_binary(url) and url != "" -> {:ok, %{auth: %{providers: %{}}}}
      {:error, _reason} = error -> error
    end
  end

  defp load_optional_config(_path, _url), do: {:ok, %{auth: %{providers: %{}}}}

  defp format_error(:missing_url), do: "provider URL is missing"
  defp format_error(:invalid_response), do: "provider /models returned an unexpected payload"
  defp format_error({:http, status, ""}), do: "HTTP #{status} from provider /models"
  defp format_error({:http, status, msg}), do: "HTTP #{status}: #{msg}"
  defp format_error({:transport, reason}), do: "network error: #{inspect(reason)}"
  defp format_error(reason), do: Errors.format(reason)
end
