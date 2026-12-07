defmodule Omunculus.AuthDeviceTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO
  import Plug.Conn

  alias Omunculus.{Auth, CLI, Config, Errors, Fixtures}

  # In-memory OAuth 2.0 RFC 8628 stub handling /device and /token endpoints.
  defmodule DeviceStub do
    @behaviour Plug

    @impl Plug
    def init(agent), do: agent

    @impl Plug
    def call(conn, agent) do
      {:ok, raw_body, conn} = read_body(conn)
      params = URI.decode_query(raw_body)
      content_type = get_req_header(conn, "content-type") |> List.first()

      {status, body} =
        Agent.get_and_update(agent, fn state ->
          entry = %{
            method: conn.method,
            path: conn.request_path,
            params: params,
            content_type: content_type
          }

          state = Map.update!(state, :requests, &(&1 ++ [entry]))

          case conn.request_path do
            "/device" ->
              {reply, state} = pop_response(state, :device)
              {reply, state}

            "/token" ->
              {reply, state} = pop_response(state, :token)
              {reply, state}

            other ->
              {{404, %{"error" => "not_found", "path" => other}}, state}
          end
        end)

      encoded = if is_binary(body), do: body, else: Jason.encode!(body)

      conn
      |> put_resp_content_type("application/json")
      |> send_resp(status, encoded)
    end

    defp pop_response(state, key) do
      case Map.get(state, key, []) do
        [reply] -> {reply, state}
        [reply | rest] -> {reply, Map.put(state, key, rest)}
        [] -> {{500, %{"error" => "unconfigured_stub"}}, state}
      end
    end
  end

  setup do
    dir = Fixtures.tmp_dir()
    {:ok, agent} = Agent.start_link(fn -> %{device: [], token: [], requests: []} end)

    {:ok, server} =
      Bandit.start_link(plug: {DeviceStub, agent}, port: 0, ip: :loopback, startup_log: false)

    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)

    %{dir: dir, agent: agent, port: port}
  end

  defp stub_responses(agent, opts) do
    Agent.update(agent, fn state ->
      state
      |> maybe_put_stub(:device, Keyword.get(opts, :device))
      |> maybe_put_stub(:token, Keyword.get(opts, :token))
    end)
  end

  defp maybe_put_stub(state, _key, nil), do: state
  defp maybe_put_stub(state, key, responses), do: Map.put(state, key, responses)

  defp requests(agent), do: Agent.get(agent, & &1.requests)

  defp write_device_config(dir, port, opts \\ []) do
    scope_line =
      case Keyword.get(opts, :scope) do
        nil -> ""
        value -> ~s(scope = "#{value}"\n)
      end

    audience_line =
      case Keyword.get(opts, :audience) do
        nil -> ""
        value -> ~s(audience = "#{value}"\n)
      end

    extra_providers = Keyword.get(opts, :extra_providers, "")

    toml = """
    [auth]
    store = ".auth.json"

    [auth.dev]
    kind = "oauth-device"
    device_url = "http://127.0.0.1:#{port}/device"
    token_url = "http://127.0.0.1:#{port}/token"
    client_id = "dev-client"
    #{scope_line}#{audience_line}
    #{extra_providers}

    [models.fake]
    api = "module"
    module = "Omunculus.Model.Fake"

    [agents.concierge]
    depth = 0
    model = "fake"
    text = "hi"
    """

    Fixtures.write_config(dir, toml)
    {:ok, config} = Config.load(Fixtures.config_path(dir))
    config
  end

  test "start_device posts client_id, scope, and audience and parses response", %{
    dir: dir,
    agent: agent,
    port: port
  } do
    config = write_device_config(dir, port, scope: "read write", audience: "https://api.example")

    stub_responses(agent,
      device: [
        {200,
         %{
           "device_code" => "dc-123",
           "user_code" => "ABCD-EFGH",
           "verification_uri" => "https://auth.example/device",
           "verification_uri_complete" => "https://auth.example/device?user_code=ABCD-EFGH",
           "interval" => 7,
           "expires_in" => 900
         }}
      ]
    )

    assert {:ok, session} = Auth.start_device(config, "dev")

    assert session == %{
             device_code: "dc-123",
             user_code: "ABCD-EFGH",
             verification_uri: "https://auth.example/device",
             verification_uri_complete: "https://auth.example/device?user_code=ABCD-EFGH",
             interval: 7,
             expires_in: 900
           }

    assert [req] = requests(agent)
    assert req.method == "POST"
    assert req.path == "/device"
    assert String.starts_with?(req.content_type, "application/x-www-form-urlencoded")

    assert req.params == %{
             "client_id" => "dev-client",
             "scope" => "read write",
             "audience" => "https://api.example"
           }
  end

  test "start_device omits nil optional params, defaults interval, and reports errors", %{
    dir: dir,
    agent: agent,
    port: port
  } do
    config =
      write_device_config(dir, port,
        extra_providers: """
        [auth.keyed]
        kind = "api_key"
        key = "secret"
        """
      )

    stub_responses(agent,
      device: [
        {200,
         %{
           "device_code" => "dc-min",
           "user_code" => "1234-5678",
           "verification_uri" => "https://auth.example/activate",
           "expires_in" => 300
         }},
        {500, %{"error" => "server_error"}}
      ]
    )

    assert {:ok, session} = Auth.start_device(config, "dev")
    assert session.interval == 5
    assert session.expires_in == 300
    assert session.verification_uri_complete == nil

    assert [req] = requests(agent)
    assert req.params == %{"client_id" => "dev-client"}

    assert {:error, {:oauth_device, "dev", {:http, 500, %{"error" => "server_error"}}}} =
             Auth.start_device(config, "dev")

    assert {:error, {:oauth_device, "missing", :unknown_provider}} =
             Auth.start_device(config, "missing")

    assert {:error, {:oauth_device, "keyed", {:invalid_kind, "api_key"}}} =
             Auth.start_device(config, "keyed")
  end

  test "poll_device_once returns pending statuses and persists mode 0600 on success", %{
    dir: dir,
    agent: agent,
    port: port
  } do
    config = write_device_config(dir, port)
    store = Path.join(dir, ".auth.json")

    stub_responses(agent,
      token: [
        {400, %{"error" => "authorization_pending"}},
        {400, %{"error" => "slow_down"}},
        {200,
         %{
           "access_token" => "device-access-1",
           "refresh_token" => "device-refresh-1",
           "token_type" => "Bearer",
           "expires_in" => 3600
         }}
      ]
    )

    assert {:pending, :authorization_pending} = Auth.poll_device_once(config, "dev", "dc-1")
    refute File.exists?(store)

    assert {:pending, :slow_down} = Auth.poll_device_once(config, "dev", "dc-1")
    refute File.exists?(store)

    assert {:ok, record} = Auth.poll_device_once(config, "dev", "dc-1")
    assert record["type"] == "oauth"
    assert record["access"] == "device-access-1"
    assert record["refresh"] == "device-refresh-1"
    assert is_binary(record["expires_at"])

    assert File.regular?(store)
    assert File.stat!(store).mode |> rem(0o1000) == 0o600

    assert {:ok, %{access: "device-access-1", expires_at: expires_at}} =
             Auth.credential(config, "dev")

    assert expires_at == record["expires_at"]

    assert [req1 | _] = requests(agent)
    assert req1.path == "/token"

    assert req1.params == %{
             "grant_type" => "urn:ietf:params:oauth:grant-type:device_code",
             "device_code" => "dc-1",
             "client_id" => "dev-client"
           }
  end

  test "poll_device honors interval and +5s slow_down backoff until success", %{
    dir: dir,
    agent: agent,
    port: port
  } do
    config = write_device_config(dir, port)
    store = Path.join(dir, ".auth.json")

    stub_responses(agent,
      token: [
        {400, %{"error" => "authorization_pending"}},
        {400, %{"error" => "slow_down"}},
        {400, %{"error" => "authorization_pending"}},
        {200,
         %{
           "access_token" => "polled-access",
           "refresh_token" => "polled-refresh",
           "expires_in" => 1800
         }}
      ]
    )

    session = %{
      device_code: "dc-loop",
      user_code: "LOOP-0001",
      verification_uri: "https://auth.example/device",
      verification_uri_complete: nil,
      interval: 3,
      expires_in: 600
    }

    parent = self()
    sleep_fn = fn ms -> send(parent, {:slept, ms}) end

    assert {:ok, record} = Auth.poll_device(config, "dev", session, sleep_fn: sleep_fn)
    assert record["access"] == "polled-access"
    assert record["refresh"] == "polled-refresh"

    assert_received {:slept, 3_000}
    assert_received {:slept, 8_000}
    assert_received {:slept, 8_000}
    refute_received {:slept, _}

    assert File.stat!(store).mode |> rem(0o1000) == 0o600
    assert {:ok, %{access: "polled-access"}} = Auth.credential(config, "dev")
  end

  test "poll_device stops immediately on expired_token and access_denied", %{
    dir: dir,
    agent: agent,
    port: port
  } do
    config = write_device_config(dir, port)

    session = %{
      device_code: "dc-term",
      user_code: "TERM-1234",
      verification_uri: "https://auth.example/device",
      verification_uri_complete: nil,
      interval: 5,
      expires_in: 600
    }

    parent = self()
    sleep_fn = fn ms -> send(parent, {:slept, ms}) end

    stub_responses(agent, token: [{400, %{"error" => "expired_token"}}])

    assert {:error, {:oauth_device, "dev", :expired_token}} =
             err1 = Auth.poll_device(config, "dev", session, sleep_fn: sleep_fn)

    assert Errors.format(elem(err1, 1)) =~ "expired"
    refute_received {:slept, _}

    stub_responses(agent, token: [{400, %{"error" => "access_denied"}}])

    assert {:error, {:oauth_device, "dev", :access_denied}} =
             err2 = Auth.poll_device(config, "dev", session, sleep_fn: sleep_fn)

    assert Errors.format(elem(err2, 1)) =~ "denied"
    refute_received {:slept, _}
  end

  test "poll_device returns expired_token when expires_in deadline is reached", %{
    dir: dir,
    agent: agent,
    port: port
  } do
    config = write_device_config(dir, port)

    stub_responses(agent, token: [{400, %{"error" => "authorization_pending"}}])

    session = %{
      device_code: "dc-deadline",
      user_code: "DEAD-0001",
      verification_uri: "https://auth.example/device",
      verification_uri_complete: nil,
      interval: 5,
      expires_in: 12
    }

    parent = self()
    sleep_fn = fn ms -> send(parent, {:slept, ms}) end

    assert {:error, {:oauth_device, "dev", :expired_token}} =
             Auth.poll_device(config, "dev", session, sleep_fn: sleep_fn)

    assert_received {:slept, 5_000}
    assert_received {:slept, 5_000}
    refute_received {:slept, _}
    assert length(requests(agent)) == 3
  end

  test "credential refreshes expired oauth-device token under store lock", %{
    dir: dir,
    agent: agent,
    port: port
  } do
    config = write_device_config(dir, port)
    store = Path.join(dir, ".auth.json")

    assert {:error, {:auth, :not_logged_in, "dev"}} = Auth.credential(config, "dev")

    expired =
      DateTime.utc_now(:second)
      |> DateTime.add(-120, :second)
      |> DateTime.to_iso8601()

    assert :ok =
             Auth.put(config, "dev", %{
               "type" => "oauth",
               "access" => "stale-access",
               "refresh" => "old-refresh",
               "expires_at" => expired
             })

    stub_responses(agent,
      token: [
        {200,
         %{
           "access_token" => "refreshed-access",
           "refresh_token" => "rotated-refresh",
           "expires_in" => 7200
         }}
      ]
    )

    assert {:ok, %{access: "refreshed-access", expires_at: new_expires_at}} =
             Auth.credential(config, "dev")

    assert is_binary(new_expires_at)
    assert new_expires_at != expired

    assert File.stat!(store).mode |> rem(0o1000) == 0o600
    saved = Jason.decode!(File.read!(store))
    assert saved["dev"]["access"] == "refreshed-access"
    assert saved["dev"]["refresh"] == "rotated-refresh"

    assert [req] = requests(agent)
    assert req.path == "/token"

    assert req.params == %{
             "grant_type" => "refresh_token",
             "refresh_token" => "old-refresh",
             "client_id" => "dev-client"
           }
  end

  test "cli login tool prints verification_uri and user_code, polls, and stores token", %{
    dir: dir,
    agent: agent,
    port: port
  } do
    config = write_device_config(dir, port, scope: "openid")
    store = Path.join(dir, ".auth.json")

    stub_responses(agent,
      device: [
        {200,
         %{
           "device_code" => "dc-cli",
           "user_code" => "WXYZ-9876",
           "verification_uri" => "https://auth.example/device",
           "verification_uri_complete" => "https://auth.example/device?user_code=WXYZ-9876",
           "interval" => 1,
           "expires_in" => 60
         }}
      ],
      token: [
        {200,
         %{
           "access_token" => "cli-device-token",
           "refresh_token" => "cli-device-refresh",
           "expires_in" => 3600
         }}
      ]
    )

    {result, io} = with_io(fn -> CLI.run(["login", "--provider", "dev"], dir) end)

    assert io =~ "https://auth.example/device"
    assert io =~ "WXYZ-9876"
    assert {:ok, output} = result
    assert output =~ "logged in to dev"

    assert File.stat!(store).mode |> rem(0o1000) == 0o600
    assert {:ok, %{access: "cli-device-token"}} = Auth.credential(config, "dev")
  end

  test "cli login tool formats oauth-device denial cleanly", %{
    dir: dir,
    agent: agent,
    port: port
  } do
    _config = write_device_config(dir, port)

    stub_responses(agent,
      device: [
        {200,
         %{
           "device_code" => "dc-deny",
           "user_code" => "DENY-0001",
           "verification_uri" => "https://auth.example/device",
           "interval" => 1,
           "expires_in" => 60
         }}
      ],
      token: [{400, %{"error" => "access_denied"}}]
    )

    {result, io} = with_io(fn -> CLI.run(["login", "--provider", "dev"], dir) end)

    assert io =~ "https://auth.example/device"
    assert io =~ "DENY-0001"

    assert {:error, {:tool_failed, message}} = result
    assert message == Errors.format({:oauth_device, "dev", :access_denied})
  end
end
