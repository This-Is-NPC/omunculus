defmodule Omunculus.Providers do
  @moduledoc """
  Deploy-bundled (`priv/providers/*.toml`) and user-defined
  (`~/.config/omunculus/providers/*.toml`) provider templates, local endpoint
  autodetection, and live `/models` discovery using `Omunculus.Auth`.
  """

  require Logger

  alias Omunculus.Auth

  @default_local_timeout_ms 250
  @default_discover_timeout_ms 8_000
  @allowed_kinds ~w(api_key none)

  @type catalog_entry :: %{
          id: String.t(),
          label: String.t(),
          kind: String.t(),
          url: String.t(),
          key_hint: String.t(),
          default_api: String.t(),
          default_body: map,
          models_path: String.t(),
          local: boolean,
          order: integer,
          source: String.t(),
          detected: boolean,
          models: [map]
        }

  @spec bundled_dir() :: String.t()
  def bundled_dir, do: Application.app_dir(:omunculus, "priv/providers")

  @spec user_dir() :: String.t()
  def user_dir do
    config_home = System.get_env("XDG_CONFIG_HOME") || Path.expand("~/.config")
    Path.join([config_home, "omunculus", "providers"])
  end

  @doc """
  Loads provider manifests from `bundled_dir` overlaid by `user_dir`, sorted
  by `{order, id}`. When `probe_local: true` (the default), concurrently probes
  `local = true` endpoints for live status and available models.
  """
  @spec catalog(keyword) :: [catalog_entry]
  def catalog(opts \\ []) when is_list(opts) do
    bundled = load_dir(Keyword.get(opts, :bundled_dir, bundled_dir()), "bundled")
    user = load_dir(Keyword.get(opts, :user_dir, user_dir()), "user")

    entries =
      bundled
      |> Kernel.++(user)
      |> Enum.reduce(%{}, fn entry, acc -> Map.put(acc, entry.id, entry) end)
      |> Map.values()
      |> Enum.sort_by(&{&1.order, &1.id})

    if Keyword.get(opts, :probe_local, true) do
      timeout = Keyword.get(opts, :local_timeout_ms, @default_local_timeout_ms)
      probe_local_entries(entries, timeout)
    else
      entries
    end
  end

  @doc """
  Queries a provider's `/models` endpoint using an explicit `:url` override, the
  configured `[auth.<provider>]` entry, or a matching catalog template URL.
  """
  @spec discover_models(map | nil, String.t(), keyword) ::
          {:ok, %{provider: String.t(), url: String.t(), models: [map]}} | {:error, term}
  def discover_models(config, provider_name, opts \\ []) when is_list(opts) do
    name = normalize_string(provider_name)
    entries = catalog(Keyword.put(opts, :probe_local, false))
    configured = configured_provider(config, name)

    with {:ok, base_url} <- resolve_base_url(opts[:url], configured, entries, name),
         {:ok, credential} <- resolve_credential(config, configured, name) do
      matched = match_catalog_entry(entries, base_url, name)
      models_path = (matched && matched.models_path) || "/models"
      endpoint = join_url(base_url, models_path)
      anthropic? = anthropic_endpoint?(opts[:api], matched, base_url)
      headers = request_headers(credential, anthropic?)
      timeout = Keyword.get(opts, :receive_timeout, @default_discover_timeout_ms)

      case fetch_models_http(endpoint, headers, timeout) do
        {:ok, models} -> {:ok, %{provider: name, url: endpoint, models: models}}
        {:error, _reason} = error -> error
      end
    end
  end

  defp load_dir(dir, source) when is_binary(dir) do
    if File.dir?(dir) do
      dir
      |> Path.join("*.toml")
      |> Path.wildcard()
      |> Enum.sort()
      |> Enum.flat_map(&load_file(&1, source))
    else
      []
    end
  end

  defp load_dir(_dir, _source), do: []

  defp load_file(path, source) do
    case Toml.decode_file(path) do
      {:ok, data} when is_map(data) ->
        case validate_manifest(data, source) do
          {:ok, entry} ->
            [entry]

          {:error, reason} ->
            Logger.warning("skipping provider manifest at #{path}: #{inspect(reason)}")
            []
        end

      {:error, reason} ->
        Logger.warning("skipping invalid provider TOML at #{path}: #{inspect(reason)}")
        []
    end
  end

  defp validate_manifest(data, source) do
    with {:ok, id} <- req_string(data, "id"),
         {:ok, label} <- req_string(data, "label"),
         {:ok, kind} <- req_kind(data),
         {:ok, url} <- req_http_url(data, "url") do
      id_norm = String.downcase(id)

      {:ok,
       %{
         id: id_norm,
         label: label,
         kind: kind,
         url: url,
         key_hint: opt_string(data, "key_hint", ""),
         default_api: opt_string(data, "default_api", "openai-completions"),
         default_body: opt_map(data, "default_body"),
         models_path: normalize_models_path(opt_string(data, "models_path", "/models")),
         local: data["local"] == true,
         order: opt_integer(data, "order", 100),
         source: source,
         detected: false,
         models: []
       }}
    end
  end

  defp req_string(data, key) do
    case Map.get(data, key) do
      value when is_binary(value) ->
        trimmed = String.trim(value)
        if trimmed != "", do: {:ok, trimmed}, else: {:error, {:invalid, key}}

      _ ->
        {:error, {:missing, key}}
    end
  end

  defp req_kind(data) do
    case Map.get(data, "kind") do
      kind when kind in @allowed_kinds -> {:ok, kind}
      _ -> {:error, {:invalid, :kind}}
    end
  end

  defp req_http_url(data, key) do
    with {:ok, url} <- req_string(data, key),
         %URI{scheme: scheme, host: host} when scheme in ["http", "https"] and is_binary(host) <-
           URI.parse(url) do
      {:ok, url}
    else
      _ -> {:error, {:invalid, key}}
    end
  end

  defp opt_string(data, key, default) do
    case Map.get(data, key) do
      value when is_binary(value) -> String.trim(value)
      _ -> default
    end
  end

  defp opt_map(data, key) do
    case Map.get(data, key) do
      value when is_map(value) -> value
      _ -> %{}
    end
  end

  defp opt_integer(data, key, default) do
    case Map.get(data, key) do
      value when is_integer(value) -> value
      _ -> default
    end
  end

  defp normalize_models_path(""), do: "/models"
  defp normalize_models_path("/" <> _ = path), do: path
  defp normalize_models_path(path), do: "/" <> path

  defp probe_local_entries(entries, timeout) do
    local_entries = Enum.filter(entries, & &1.local)

    if local_entries == [] do
      entries
    else
      results =
        local_entries
        |> Task.async_stream(&probe_one(&1, timeout),
          timeout: timeout + 500,
          on_timeout: :kill_task,
          ordered: false
        )
        |> Enum.reduce(%{}, fn
          {:ok, {id, result}}, acc -> Map.put(acc, id, result)
          {:exit, _reason}, acc -> acc
        end)

      Enum.map(entries, fn entry ->
        case Map.get(results, entry.id) do
          {:ok, models} -> %{entry | detected: true, models: models}
          _ -> entry
        end
      end)
    end
  end

  defp probe_one(entry, timeout) do
    endpoint = join_url(entry.url, entry.models_path)
    {entry.id, fetch_models_http(endpoint, [{"accept", "application/json"}], timeout)}
  end

  defp configured_provider(_config, ""), do: nil

  defp configured_provider(%{auth: %{providers: providers}}, name) when is_map(providers),
    do: Map.get(providers, name)

  defp configured_provider(_config, _name), do: nil

  defp resolve_base_url(override, configured, entries, name) do
    cond do
      is_binary(override) and String.trim(override) != "" ->
        {:ok, String.trim(override)}

      configured && is_binary(Map.get(configured, :url)) and String.trim(configured.url) != "" ->
        {:ok, String.trim(configured.url)}

      entry = find_by_id(entries, name) ->
        {:ok, entry.url}

      true ->
        {:error, :missing_url}
    end
  end

  defp resolve_credential(_config, nil, _name), do: {:ok, nil}
  defp resolve_credential(_config, %{kind: "none"}, _name), do: {:ok, nil}
  defp resolve_credential(config, _configured, name), do: Auth.credential(config, name)

  defp match_catalog_entry(entries, url, name),
    do: find_by_url(entries, url) || find_by_id(entries, name)

  defp find_by_id(_entries, ""), do: nil

  defp find_by_id(entries, name) do
    needle = String.downcase(name)
    Enum.find(entries, &(&1.id == needle))
  end

  defp find_by_url(entries, url) do
    target = normalize_url(url)
    Enum.find(entries, &(normalize_url(&1.url) == target))
  end

  defp normalize_url(url),
    do: url |> String.trim() |> String.trim_trailing("/") |> String.downcase()

  defp join_url(base, path),
    do: String.trim_trailing(base, "/") <> normalize_models_path(path)

  defp anthropic_endpoint?(api, matched, base_url) do
    api == "anthropic-messages" ||
      (matched && matched.default_api == "anthropic-messages") ||
      host_contains?(base_url, "anthropic.com")
  end

  defp host_contains?(url, needle) do
    case URI.parse(url) do
      %URI{host: host} when is_binary(host) -> String.contains?(String.downcase(host), needle)
      _ -> false
    end
  end

  defp request_headers(credential, anthropic?) do
    base = [{"accept", "application/json"}]
    base = if anthropic?, do: [{"anthropic-version", "2023-06-01"} | base], else: base

    cred_headers =
      case credential do
        %{access: access} when is_binary(access) and access != "" ->
          if anthropic? do
            [{"x-api-key", access}, {"authorization", "Bearer " <> access}]
          else
            [{"authorization", "Bearer " <> access}]
          end

        _ ->
          []
      end

    Enum.reverse(base) ++ cred_headers
  end

  defp fetch_models_http(endpoint, headers, timeout) do
    case Req.get(endpoint,
           headers: headers,
           receive_timeout: timeout,
           redirect: false,
           retry: false
         ) do
      {:ok, %Req.Response{status: status, body: body}} when status in 200..299 ->
        parse_models_body(body)

      {:ok, %Req.Response{status: status, body: body}} ->
        {:error, {:http, status, extract_error_message(body)}}

      {:error, reason} ->
        {:error, {:transport, reason}}
    end
  end

  defp parse_models_body(body) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, decoded} -> parse_models_body(decoded)
      {:error, _reason} -> {:error, :invalid_response}
    end
  end

  defp parse_models_body(%{"data" => items}) when is_list(items),
    do: {:ok, normalize_model_list(items)}

  defp parse_models_body(%{"models" => items}) when is_list(items),
    do: {:ok, normalize_model_list(items)}

  defp parse_models_body(items) when is_list(items),
    do: {:ok, normalize_model_list(items)}

  defp parse_models_body(_other), do: {:error, :invalid_response}

  defp normalize_model_list(items) do
    items
    |> Enum.flat_map(&normalize_model_item/1)
    |> Enum.uniq_by(& &1.id)
    |> Enum.sort_by(& &1.id)
  end

  defp normalize_model_item(id) when is_binary(id) do
    trimmed = String.trim(id)
    if trimmed == "", do: [], else: [%{id: trimmed, label: trimmed, owned_by: ""}]
  end

  defp normalize_model_item(%{} = item) do
    id = first_non_empty([item["id"], item["name"], item["model"]])

    if id == "" do
      []
    else
      label = first_non_empty([item["display_name"], item["label"], item["name"], id])
      owned_by = opt_string(item, "owned_by", "")
      [%{id: id, label: label, owned_by: owned_by}]
    end
  end

  defp normalize_model_item(_other), do: []

  defp first_non_empty(values) do
    Enum.find_value(values, "", fn
      val when is_binary(val) ->
        trimmed = String.trim(val)
        if trimmed != "", do: trimmed

      _ ->
        nil
    end)
  end

  defp extract_error_message(%{"error" => %{"message" => msg}}) when is_binary(msg), do: msg
  defp extract_error_message(%{"message" => msg}) when is_binary(msg), do: msg

  defp extract_error_message(body) when is_binary(body),
    do: String.slice(String.trim(body), 0, 200)

  defp extract_error_message(_body), do: ""

  defp normalize_string(val) when is_binary(val), do: String.trim(val)
  defp normalize_string(_val), do: ""
end
