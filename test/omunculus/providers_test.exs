defmodule Omunculus.ProvidersTest do
  use ExUnit.Case, async: true

  alias Omunculus.{Config, Fixtures, Providers}
  alias Omunculus.Tools.Providers, as: ProvidersTool

  defmodule FakeModelsEndpoint do
    @behaviour Plug

    def init(agent), do: agent

    def call(conn, agent) do
      Agent.update(agent, fn list ->
        list ++ [%{path: conn.request_path, headers: Map.new(conn.req_headers)}]
      end)

      body =
        case conn.request_path do
          "/v1/models" ->
            %{
              "data" => [
                %{"id" => "model-b", "owned_by" => "org"},
                %{"id" => "model-a", "display_name" => "Model A"}
              ]
            }

          "/api/tags" ->
            %{
              "models" => [
                %{"name" => "qwen2.5-coder:32b"},
                %{"model" => "llama3.3"}
              ]
            }

          _other ->
            nil
        end

      if body do
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.send_resp(200, Jason.encode!(body))
      else
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.send_resp(404, Jason.encode!(%{"error" => %{"message" => "not found"}}))
      end
    end
  end

  defp start_fake_server do
    requests =
      start_supervised!(Supervisor.child_spec({Agent, fn -> [] end}, id: {:requests, make_ref()}))

    server =
      start_supervised!(
        Supervisor.child_spec(
          {Bandit,
           plug: {FakeModelsEndpoint, requests}, port: 0, ip: :loopback, startup_log: false},
          id: {:bandit, make_ref()}
        )
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)

    %{
      requests: requests,
      url: "http://127.0.0.1:#{port}/v1",
      root_url: "http://127.0.0.1:#{port}"
    }
  end

  test "bundled catalog loads all manifests cleanly with safe auth kinds" do
    entries = Providers.catalog(probe_local: false)
    ids = Enum.map(entries, & &1.id)

    assert ids == ~w(anthropic openai xai gemini openrouter ollama lmstudio vllm)

    for entry <- entries do
      assert entry.kind in ~w(api_key none)
      assert entry.source == "bundled"
      refute entry.detected
      assert entry.models == []
    end

    anthropic = Enum.find(entries, &(&1.id == "anthropic"))
    assert anthropic.default_api == "anthropic-messages"
    assert anthropic.default_body == %{"max_tokens" => 16384}
  end

  test "user provider directory overrides and extends bundled manifests" do
    dir = Fixtures.tmp_dir()
    user_dir = Path.join(dir, "user_providers")
    File.mkdir_p!(user_dir)

    File.write!(Path.join(user_dir, "xai.toml"), """
    id = "xai"
    label = "xAI Custom Mirror"
    kind = "api_key"
    url = "https://xai.internal.test/v1"
    key_hint = "$XAI_MIRROR_KEY"
    order = 5
    """)

    File.write!(Path.join(user_dir, "internal.toml"), """
    id = "internal"
    label = "Internal Gateway"
    kind = "api_key"
    url = "https://llm.internal.test/v1"
    order = 90
    """)

    entries = Providers.catalog(probe_local: false, user_dir: user_dir)
    first = hd(entries)
    assert first.id == "xai"
    assert first.label == "xAI Custom Mirror"
    assert first.source == "user"
    assert first.key_hint == "$XAI_MIRROR_KEY"

    internal = Enum.find(entries, &(&1.id == "internal"))
    assert internal.source == "user"
    assert internal.url == "https://llm.internal.test/v1"
  end

  test "catalog probes local providers concurrently and populates live models" do
    %{url: url} = start_fake_server()
    dir = Fixtures.tmp_dir()
    bundled = Path.join(dir, "bundled")
    File.mkdir_p!(bundled)

    File.write!(Path.join(bundled, "ollama.toml"), """
    id = "ollama"
    label = "Ollama"
    kind = "none"
    local = true
    url = "#{url}"
    models_path = "/models"
    order = 10
    """)

    File.write!(Path.join(bundled, "vllm.toml"), """
    id = "vllm"
    label = "vLLM"
    kind = "none"
    local = true
    url = "http://127.0.0.1:1/v1"
    models_path = "/models"
    order = 20
    """)

    [live, down] =
      Providers.catalog(
        bundled_dir: bundled,
        user_dir: Path.join(dir, "empty"),
        local_timeout_ms: 5_000
      )

    assert live.id == "ollama"
    assert live.detected
    assert Enum.map(live.models, & &1.id) == ["model-a", "model-b"]
    refute down.detected
    assert down.models == []
  end

  test "discover_models sends bearer auth for OpenAI-compatible endpoints" do
    %{requests: requests, url: url} = start_fake_server()
    dir = Fixtures.tmp_dir()

    Fixtures.write_config(dir, """
    [auth]
    store = "auth.json"

    [auth.custom_xai]
    kind = "api_key"
    key = "sk-live-test"
    url = "#{url}"

    [models.grok]
    provider = "custom_xai"
    api = "openai-completions"
    model = "model-a"
    timeout_ms = 30000

    [agents.concierge]
    depth = 0
    model = "grok"
    text = "hi"
    """)

    assert {:ok, config} = Config.load(Fixtures.config_path(dir))
    assert {:ok, result} = Providers.discover_models(config, "custom_xai")

    assert result.provider == "custom_xai"
    assert Enum.map(result.models, & &1.id) == ["model-a", "model-b"]

    [req] = Agent.get(requests, & &1)
    assert req.path == "/v1/models"
    assert req.headers["authorization"] == "Bearer sk-live-test"
  end

  test "discover_models sends x-api-key and anthropic-version headers for anthropic-messages" do
    %{requests: requests, url: url} = start_fake_server()
    dir = Fixtures.tmp_dir()

    Fixtures.write_config(dir, """
    [auth]
    store = "auth.json"

    [auth.anthropic]
    kind = "api_key"
    key = "sk-ant-test"
    url = "#{url}"

    [models.claude]
    provider = "anthropic"
    api = "anthropic-messages"
    model = "model-a"
    timeout_ms = 30000
    body = { max_tokens = 1024 }

    [agents.concierge]
    depth = 0
    model = "claude"
    text = "hi"
    """)

    assert {:ok, config} = Config.load(Fixtures.config_path(dir))

    assert {:ok, _result} =
             Providers.discover_models(config, "anthropic", api: "anthropic-messages")

    [req] = Agent.get(requests, & &1)
    assert req.headers["x-api-key"] == "sk-ant-test"
    assert req.headers["anthropic-version"] == "2023-06-01"
  end

  test "Providers tool outputs catalog and live discovered models as JSON" do
    %{url: url, root_url: root_url} = start_fake_server()
    dir = Fixtures.tmp_dir()

    Fixtures.write_config(dir, """
    [auth]
    store = "auth.json"

    [auth.local_gw]
    kind = "none"
    url = "#{url}"

    [models.m]
    provider = "local_gw"
    api = "openai-completions"
    model = "model-a"
    timeout_ms = 30000

    [agents.concierge]
    depth = 0
    model = "m"
    text = "hi"
    """)

    catalog_res = ProvidersTool.run(%{args: %{"probe" => false}})
    assert catalog_res["ok"]
    decoded = Jason.decode!(catalog_res["output"])
    assert Enum.any?(decoded["providers"], &(&1["id"] == "xai"))

    live_res =
      ProvidersTool.run(%{
        config_path: Fixtures.config_path(dir),
        args: %{"provider" => "local_gw"}
      })

    assert live_res["ok"]

    assert Enum.map(Jason.decode!(live_res["output"])["models"], & &1["id"]) == [
             "model-a",
             "model-b"
           ]

    missing_res =
      ProvidersTool.run(%{
        config_path: Fixtures.config_path(dir),
        args: %{"url" => "#{root_url}/missing"}
      })

    refute missing_res["ok"]
    assert missing_res["output"] =~ "404"
  end
end
