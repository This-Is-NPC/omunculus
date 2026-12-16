defmodule Omunculus.Auth do
  @moduledoc """
  Resolves a model's provider credential from `[auth]` and the JSON store
  at `[auth] store` (mode 0600). `api_key` reads the TOML `key` (`$VAR`,
  `omapass://account`, `!cmd`, or literal); an empty key falls back to a stored login.
  `oauth-code`, `oauth-device`, and `tool` read the store and refresh under
  a file lock.
  """

  alias Omunculus.Config
  alias Omunculus.Tool.{Catalog, Invoke}

  @device_grant_type "urn:ietf:params:oauth:grant-type:device_code"

  @type credential :: %{access: String.t(), expires_at: String.t() | nil}
  @type device_session :: %{
          device_code: String.t(),
          user_code: String.t(),
          verification_uri: String.t(),
          verification_uri_complete: String.t() | nil,
          interval: pos_integer(),
          expires_in: pos_integer()
        }

  @spec credential(Config.t(), String.t()) ::
          {:ok, credential() | nil} | {:error, term}
  def credential(%Config{} = config, provider_id) when is_binary(provider_id) do
    case Map.fetch(config.auth.providers, provider_id) do
      :error ->
        {:error, {:auth, :unknown_provider, provider_id}}

      {:ok, provider} ->
        resolve_credential(config, provider_id, provider)
    end
  end

  @spec put(Config.t(), String.t(), map) :: :ok | {:error, term}
  def put(%Config{auth: %{store: store}}, provider_id, record)
      when is_binary(store) and is_map(record) do
    with_store_lock(store, fn -> write_record(store, provider_id, record) end)
  end

  def put(%Config{}, _provider_id, _record), do: {:error, {:auth, :missing_store}}

  @spec delete(Config.t(), String.t()) :: :ok | {:error, term}
  def delete(%Config{auth: %{store: store}}, provider_id) when is_binary(store) do
    with_store_lock(store, fn ->
      contents = read_store_file(store)
      write_store_file(store, Map.delete(contents, provider_id))
      :ok
    end)
  end

  def delete(%Config{}, _provider_id), do: {:error, {:auth, :missing_store}}

  @doc """
  Starts an RFC 8628 OAuth 2.0 Device Authorization request against the
  `oauth-device` provider's `device_url`.
  """
  @spec start_device(Config.t(), String.t(), keyword) ::
          {:ok, device_session()} | {:error, {:oauth_device, String.t(), term}}
  def start_device(%Config{} = config, provider_id, opts \\ [])
      when is_binary(provider_id) and is_list(opts) do
    with {:ok, provider} <- fetch_device_provider(config, provider_id) do
      form =
        [client_id: provider.client_id]
        |> maybe_put_form(:scope, provider.scope)
        |> maybe_put_form(:audience, provider.audience)

      case Req.post(provider.device_url,
             form: form,
             headers: [{"accept", "application/json"}],
             receive_timeout: Keyword.get(opts, :receive_timeout, 30_000),
             redirect: false,
             retry: Keyword.get(opts, :retry, false)
           ) do
        {:ok, %{status: status, body: body}} when status in 200..299 ->
          with {:ok, decoded} <- decode_json_body(body),
               {:ok, session} <- parse_device_session(decoded) do
            {:ok, session}
          else
            {:error, reason} -> {:error, {:oauth_device, provider_id, reason}}
          end

        {:ok, %{status: status, body: body}} ->
          {:error, {:oauth_device, provider_id, {:http, status, body}}}

        {:error, reason} ->
          {:error, {:oauth_device, provider_id, reason}}
      end
    end
  end

  @doc """
  Performs a single RFC 8628 device access token poll against the provider's
  `token_url`. On authorization success, persists the credential record to
  `[auth] store` (mode 0600) under the store lock.
  """
  @spec poll_device_once(Config.t(), String.t(), String.t(), keyword) ::
          {:ok, map}
          | {:pending, :authorization_pending | :slow_down}
          | {:error, {:oauth_device, String.t(), term}}
  def poll_device_once(%Config{} = config, provider_id, device_code, opts \\ [])
      when is_binary(provider_id) and is_binary(device_code) and is_list(opts) do
    with {:ok, provider} <- fetch_device_provider(config, provider_id),
         {:ok, store} <- fetch_device_store(config, provider_id) do
      form = [
        grant_type: @device_grant_type,
        device_code: device_code,
        client_id: provider.client_id
      ]

      case Req.post(provider.token_url,
             form: form,
             headers: [{"accept", "application/json"}],
             receive_timeout: Keyword.get(opts, :receive_timeout, 30_000),
             redirect: false,
             retry: Keyword.get(opts, :retry, false)
           ) do
        {:ok, %{status: status, body: body}} ->
          handle_device_token_response(store, provider_id, provider, status, body)

        {:error, reason} ->
          {:error, {:oauth_device, provider_id, reason}}
      end
    end
  end

  @doc """
  Polls `poll_device_once/4` in a loop honoring `device_session.interval`
  (+5s on `:slow_down`) until authorization succeeds, fails with a terminal
  error (`:expired_token`, `:access_denied`, or HTTP/transport error), or
  reaches the `expires_in` deadline. Accepts `:sleep_fn` (receives milliseconds)
  and `:now_fn` for deterministic testing.
  """
  @spec poll_device(Config.t(), String.t(), device_session() | map, keyword) ::
          {:ok, map} | {:error, {:oauth_device, String.t(), term}}
  def poll_device(config, provider_id, device_session, opts \\ [])

  def poll_device(
        %Config{} = config,
        provider_id,
        %{device_code: device_code} = session,
        opts
      )
      when is_binary(provider_id) and is_binary(device_code) and is_list(opts) do
    sleep_fn = Keyword.get(opts, :sleep_fn, &Process.sleep/1)
    now_fn = Keyword.get(opts, :now_fn, fn -> System.monotonic_time(:millisecond) end)
    interval = positive_or(Keyword.get(opts, :interval, Map.get(session, :interval)), 5)
    expires_in = non_neg_or(Map.get(session, :expires_in), 600)
    expires_ms = expires_in * 1_000
    start_ms = now_fn.()

    do_poll_device(
      config,
      provider_id,
      device_code,
      interval,
      start_ms,
      expires_ms,
      0,
      sleep_fn,
      now_fn,
      opts
    )
  end

  def poll_device(%Config{}, provider_id, _session, opts)
      when is_binary(provider_id) and is_list(opts) do
    {:error, {:oauth_device, provider_id, :invalid_device_session}}
  end

  defp resolve_credential(_config, _provider_id, %{kind: "none"}), do: {:ok, nil}

  defp resolve_credential(config, provider_id, %{kind: "api_key", key: key}) do
    case resolve_key(key) do
      {:ok, ""} -> stored_api_key(config, provider_id)
      {:ok, access} -> {:ok, %{access: access, expires_at: nil}}
      {:error, reason} -> {:error, reason}
    end
  end

  defp resolve_credential(config, provider_id, %{kind: kind} = provider)
       when kind in ["oauth-code", "oauth-device", "tool"] do
    case config.auth.store do
      store when is_binary(store) ->
        with_store_lock(store, fn ->
          with {:ok, record} <- load_store_record(config, provider_id),
               {:ok, record} <- ensure_fresh(config, store, provider_id, provider, record) do
            {:ok, to_credential(record)}
          end
        end)

      _missing ->
        {:error, {:auth, :not_logged_in, provider_id}}
    end
  end

  defp resolve_credential(_config, provider_id, %{kind: kind}) do
    {:error, {:auth, provider_id, {:unknown_kind, kind}}}
  end

  defp load_store_record(%Config{auth: %{store: store}}, provider_id) when is_binary(store) do
    contents = read_store_file(store)

    case Map.fetch(contents, provider_id) do
      :error -> {:error, {:auth, :not_logged_in, provider_id}}
      {:ok, record} when is_map(record) -> {:ok, record}
      _ -> {:error, {:auth, :not_logged_in, provider_id}}
    end
  end

  defp load_store_record(%Config{}, provider_id),
    do: {:error, {:auth, :not_logged_in, provider_id}}

  defp stored_api_key(config, provider_id) do
    case load_store_record(config, provider_id) do
      {:ok, %{"type" => "api_key", "key" => key}} when is_binary(key) and key != "" ->
        {:ok, %{access: key, expires_at: nil}}

      {:ok, _record} ->
        {:ok, nil}

      {:error, {:auth, :not_logged_in, _}} ->
        {:ok, nil}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp to_credential(record) do
    %{
      access: Map.get(record, "access", ""),
      expires_at: Map.get(record, "expires_at")
    }
  end

  defp ensure_fresh(_config, store, provider_id, %{kind: kind} = provider, record)
       when kind in ["oauth-code", "oauth-device"] do
    if expired?(record),
      do: refresh_oauth(store, provider_id, provider, record),
      else: {:ok, record}
  end

  defp ensure_fresh(config, store, provider_id, %{kind: "tool"} = provider, record) do
    if expired?(record),
      do: refresh_tool(config, store, provider_id, provider, record),
      else: {:ok, record}
  end

  defp expired?(%{"expires_at" => "never"}), do: false

  defp expired?(%{"expires_at" => expires_at}) when is_binary(expires_at) do
    case DateTime.from_iso8601(expires_at) do
      {:ok, dt, _} -> DateTime.compare(dt, DateTime.utc_now(:second)) == :lt
      _ -> true
    end
  end

  defp expired?(_record), do: true

  defp refresh_oauth(store, provider_id, provider, record) do
    refresh_token = Map.get(record, "refresh")
    token_url = refresh_token_url(provider)

    if is_binary(refresh_token) and refresh_token != "" and is_binary(token_url) and
         token_url != "" do
      client_id = provider.client_id

      case Req.post(token_url,
             form: [
               grant_type: "refresh_token",
               refresh_token: refresh_token,
               client_id: client_id
             ],
             headers: [{"accept", "application/json"}],
             receive_timeout: 30_000,
             redirect: false
           ) do
        {:ok, %{status: status, body: body}} when status in 200..299 and is_map(body) ->
          with {:ok, updated} <- map_token_response(body, provider, record),
               :ok <- write_record(store, provider_id, updated) do
            {:ok, updated}
          end

        {:ok, %{status: status, body: body}} ->
          {:error, {:auth, :refresh_failed, provider_id, status, body}}

        {:error, reason} ->
          {:error, {:auth, :refresh_failed, provider_id, reason}}
      end
    else
      {:error, {:auth, :not_logged_in, provider_id}}
    end
  end

  defp refresh_token_url(%{kind: "oauth-device", token_url: token_url}), do: token_url
  defp refresh_token_url(%{refresh: %{token_url: token_url}}), do: token_url
  defp refresh_token_url(_provider), do: nil

  defp refresh_tool(config, store, provider_id, %{refresh: refresh_name} = _provider, record) do
    catalog = Catalog.discover(config.tools, config.mcp, nil)

    case Map.fetch(catalog, refresh_name) do
      :error ->
        {:error, {:auth, :missing_refresh_tool, refresh_name}}

      {:ok, manifest} ->
        input = %{
          name: refresh_name,
          args: %{},
          view: %{"credential" => record},
          run_id: nil,
          work_id: nil,
          workspace: nil,
          roots: [config.root],
          config_path: config.path
        }

        workspace = %{name: nil, root: config.root}

        with {:ok, policy} <-
               Omunculus.Execution.Policy.restricted(
                 config,
                 workspace,
                 config.root,
                 Catalog.implementation_roots(catalog)
               ),
             policy = %{policy | network: "host"},
             {:ok, out} <- Invoke.call(manifest, input, policy),
             true <- out.ok,
             {:ok, parsed} <- Jason.decode(out.output),
             {:ok, updated} <- tool_store_record(parsed, record),
             :ok <- write_record(store, provider_id, updated) do
          {:ok, updated}
        else
          false ->
            {:error, {:auth, :refresh_failed, provider_id, :tool_failed}}

          {:error, %Jason.DecodeError{}} ->
            {:error, {:auth, :refresh_failed, provider_id, :invalid_json}}

          {:error, reason} ->
            {:error, reason}
        end
    end
  end

  defp tool_store_record(parsed, record) when is_map(parsed) do
    access = Map.get(parsed, "access")

    if is_binary(access) and access != "" do
      updated =
        record
        |> Map.put("access", access)
        |> maybe_copy(parsed, "refresh")
        |> maybe_copy(parsed, "expires_at")

      {:ok, updated}
    else
      {:error, {:auth, :invalid_token_response, parsed}}
    end
  end

  defp tool_store_record(parsed, _record), do: {:error, {:auth, :invalid_token_response, parsed}}

  defp maybe_copy(record, source, key) do
    case Map.get(source, key) do
      value when is_binary(value) and value != "" -> Map.put(record, key, value)
      _ -> record
    end
  end

  @doc false
  @spec map_token_response(map, map, map) :: {:ok, map} | {:error, term}
  def map_token_response(body, %{kind: "oauth-device"}, record) when is_map(body) do
    access = Map.get(body, "access_token")

    if is_binary(access) and access != "" do
      updated =
        record
        |> Map.put("type", "oauth")
        |> Map.put("access", access)
        |> Map.put("expires_at", device_expires_at(body))
        |> maybe_put_refresh(body, "refresh_token")

      {:ok, updated}
    else
      {:error, {:auth, :invalid_token_response, body}}
    end
  end

  def map_token_response(body, provider, record) do
    access_field = provider.credential.access
    expires_field = provider.credential.expires
    refresh_field = Map.get(provider.credential, :refresh)

    access = Map.get(body, access_field)

    if is_binary(access) and access != "" do
      expires_at = expires_at_from(body, expires_field)

      updated =
        record
        |> Map.put("type", "oauth")
        |> Map.put("access", access)
        |> Map.put("expires_at", expires_at)
        |> maybe_put_refresh(body, refresh_field)

      {:ok, updated}
    else
      {:error, {:auth, :invalid_token_response, body}}
    end
  end

  defp maybe_put_refresh(record, _body, nil), do: record

  defp maybe_put_refresh(record, body, refresh_field) do
    case Map.get(body, refresh_field) do
      token when is_binary(token) and token != "" -> Map.put(record, "refresh", token)
      _ -> record
    end
  end

  defp expires_at_from(body, expires_field) do
    case Map.get(body, expires_field) do
      "never" ->
        "never"

      value when is_integer(value) ->
        DateTime.utc_now(:second)
        |> DateTime.add(value, :second)
        |> DateTime.to_iso8601()

      value when is_binary(value) ->
        value

      _ ->
        nil
    end
  end

  defp device_expires_at(body) do
    case Map.get(body, "expires_in") do
      "never" ->
        "never"

      value when is_integer(value) and value >= 0 ->
        DateTime.utc_now(:second)
        |> DateTime.add(value, :second)
        |> DateTime.to_iso8601()

      value when is_binary(value) and value != "" ->
        value

      _ ->
        case Map.get(body, "expires_at") do
          value when is_binary(value) and value != "" -> value
          _ -> "never"
        end
    end
  end

  defp fetch_device_provider(%Config{auth: %{providers: providers}}, provider_id) do
    case Map.fetch(providers, provider_id) do
      {:ok, %{kind: "oauth-device"} = provider} ->
        {:ok, provider}

      {:ok, %{kind: kind}} ->
        {:error, {:oauth_device, provider_id, {:invalid_kind, kind}}}

      :error ->
        {:error, {:oauth_device, provider_id, :unknown_provider}}
    end
  end

  defp fetch_device_store(%Config{auth: %{store: store}}, _provider_id)
       when is_binary(store) and store != "" do
    {:ok, store}
  end

  defp fetch_device_store(%Config{}, provider_id) do
    {:error, {:oauth_device, provider_id, :missing_store}}
  end

  defp maybe_put_form(form, _key, value) when value in [nil, ""], do: form
  defp maybe_put_form(form, key, value) when is_binary(value), do: Keyword.put(form, key, value)

  defp decode_json_body(body) when is_map(body), do: {:ok, body}

  defp decode_json_body(body) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, decoded} when is_map(decoded) -> {:ok, decoded}
      _ -> {:error, {:invalid_json, body}}
    end
  end

  defp decode_json_body(body), do: {:error, {:invalid_response, body}}

  defp parse_device_session(body) when is_map(body) do
    device_code = Map.get(body, "device_code")
    user_code = Map.get(body, "user_code")
    verification_uri = Map.get(body, "verification_uri") || Map.get(body, "verification_url")

    verification_uri_complete =
      case Map.get(body, "verification_uri_complete") ||
             Map.get(body, "verification_url_complete") do
        uri when is_binary(uri) and uri != "" -> uri
        _ -> nil
      end

    with true <- is_binary(device_code) and device_code != "",
         true <- is_binary(user_code) and user_code != "",
         true <- is_binary(verification_uri) and verification_uri != "",
         {:ok, interval} <- parse_positive_int(Map.get(body, "interval"), 5),
         {:ok, expires_in} <- parse_positive_int(Map.get(body, "expires_in"), 600) do
      {:ok,
       %{
         device_code: device_code,
         user_code: user_code,
         verification_uri: verification_uri,
         verification_uri_complete: verification_uri_complete,
         interval: interval,
         expires_in: expires_in
       }}
    else
      _ -> {:error, {:invalid_device_response, body}}
    end
  end

  defp parse_positive_int(nil, default), do: {:ok, default}
  defp parse_positive_int(value, _default) when is_integer(value) and value > 0, do: {:ok, value}
  defp parse_positive_int(_value, _default), do: :error

  defp positive_or(value, _default) when is_integer(value) and value > 0, do: value
  defp positive_or(_value, default), do: default

  defp non_neg_or(value, _default) when is_integer(value) and value >= 0, do: value
  defp non_neg_or(_value, default), do: default

  defp handle_device_token_response(store, provider_id, provider, status, body) do
    case decode_json_body(body) do
      {:ok, %{"error" => "authorization_pending"}} ->
        {:pending, :authorization_pending}

      {:ok, %{"error" => "slow_down"}} ->
        {:pending, :slow_down}

      {:ok, %{"error" => "expired_token"}} ->
        {:error, {:oauth_device, provider_id, :expired_token}}

      {:ok, %{"error" => "access_denied"}} ->
        {:error, {:oauth_device, provider_id, :access_denied}}

      {:ok, %{"error" => error} = decoded} when is_binary(error) ->
        if status in 200..299 do
          {:error,
           {:oauth_device, provider_id,
            {:oauth_error, error, Map.get(decoded, "error_description")}}}
        else
          {:error, {:oauth_device, provider_id, {:http, status, decoded}}}
        end

      {:ok, decoded} when status in 200..299 ->
        with {:ok, record} <- map_token_response(decoded, provider, %{"type" => "oauth"}),
             :ok <- with_store_lock(store, fn -> write_record(store, provider_id, record) end) do
          {:ok, record}
        else
          {:error, reason} -> {:error, {:oauth_device, provider_id, reason}}
        end

      _other ->
        {:error, {:oauth_device, provider_id, {:http, status, body}}}
    end
  end

  defp do_poll_device(
         config,
         provider_id,
         device_code,
         interval,
         start_ms,
         expires_ms,
         slept_ms,
         sleep_fn,
         now_fn,
         opts
       ) do
    elapsed_ms = max(now_fn.() - start_ms, slept_ms)

    if elapsed_ms >= expires_ms do
      {:error, {:oauth_device, provider_id, :expired_token}}
    else
      case poll_device_once(config, provider_id, device_code, opts) do
        {:ok, record} ->
          {:ok, record}

        {:pending, kind} when kind in [:authorization_pending, :slow_down] ->
          next_interval = if kind == :slow_down, do: interval + 5, else: interval
          wait_ms = next_interval * 1_000
          after_elapsed = max(now_fn.() - start_ms, slept_ms)

          if after_elapsed + wait_ms >= expires_ms do
            {:error, {:oauth_device, provider_id, :expired_token}}
          else
            sleep_fn.(wait_ms)

            do_poll_device(
              config,
              provider_id,
              device_code,
              next_interval,
              start_ms,
              expires_ms,
              slept_ms + wait_ms,
              sleep_fn,
              now_fn,
              opts
            )
          end

        {:error, _reason} = error ->
          error
      end
    end
  end

  defp resolve_key(""), do: {:ok, ""}

  defp resolve_key("$" <> var) do
    case System.get_env(var) do
      nil -> {:error, {:auth, :missing_env, var}}
      value -> {:ok, value}
    end
  end

  defp resolve_key("omapass://" <> account) do
    Omunculus.Tools.Omapass.resolve(String.trim(account))
  end

  defp resolve_key("!" <> cmd) do
    cache_key = {:auth_cmd, cmd}

    case Process.get(cache_key) do
      nil ->
        {output, status} = System.cmd("sh", ["-c", cmd], stderr_to_stdout: true)

        if status == 0 do
          value = String.trim(output)
          Process.put(cache_key, value)
          {:ok, value}
        else
          {:error, {:auth, :command_failed, cmd, status, String.trim(output)}}
        end

      value ->
        {:ok, value}
    end
  end

  defp resolve_key(key), do: {:ok, key}

  defp read_store_file(path) do
    if File.regular?(path) do
      case File.read(path) do
        {:ok, ""} -> %{}
        {:ok, contents} -> Jason.decode!(contents)
        {:error, _} -> %{}
      end
    else
      %{}
    end
  end

  defp write_store_file(path, contents) do
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, Jason.encode!(contents))
    File.chmod!(path, 0o600)
  end

  defp write_record(store, provider_id, record) do
    contents = read_store_file(store)
    write_store_file(store, Map.put(contents, provider_id, record))
    :ok
  end

  defp with_store_lock(store_path, fun) do
    lock_path = store_path <> ".lock"
    File.mkdir_p!(Path.dirname(lock_path))

    case acquire_lock_fd(lock_path) do
      {:ok, fd} ->
        try do
          fun.()
        after
          :file.close(fd)
          File.rm(lock_path)
        end

      {:error, reason} ->
        {:error, {:auth, :lock_failed, reason}}
    end
  end

  defp acquire_lock_fd(path, attempts \\ 100) do
    case :file.open(String.to_charlist(path), [:write, :raw, :exclusive]) do
      {:ok, fd} ->
        {:ok, fd}

      {:error, :eexist} when attempts > 0 ->
        Process.sleep(20)
        acquire_lock_fd(path, attempts - 1)

      {:error, reason} ->
        {:error, reason}
    end
  end
end
