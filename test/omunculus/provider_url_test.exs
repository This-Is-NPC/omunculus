defmodule Omunculus.ProviderUrlTest do
  use ExUnit.Case, async: true

  alias Omunculus.{Auth, Config, Fixtures}

  test "HTTP model inherits url from its provider when model url is omitted" do
    dir = Fixtures.tmp_dir()

    Fixtures.write_config(dir, """
    [auth]
    store = "auth.json"

    [auth.anthropic]
    kind = "api_key"
    key = "$ANTHROPIC_API_KEY"
    url = "https://api.anthropic.com/v1"

    [models.sonnet]
    api = "anthropic-messages"
    provider = "anthropic"
    model = "claude-sonnet-4-5"
    timeout_ms = 30000
    body = { max_tokens = 4096 }

    [agents.concierge]
    depth = 0
    model = "sonnet"
    text = "concierge"
    """)

    assert {:ok, config} = Config.load(Fixtures.config_path(dir))
    assert config.auth.providers["anthropic"].url == "https://api.anthropic.com/v1"
    assert config.models["sonnet"].input["url"] == "https://api.anthropic.com/v1"
  end

  test "HTTP model url overrides the provider url when explicitly set" do
    dir = Fixtures.tmp_dir()

    Fixtures.write_config(dir, """
    [auth]
    store = "auth.json"

    [auth.openai]
    kind = "api_key"
    key = "$OPENAI_API_KEY"
    url = "https://api.openai.com/v1/chat/completions"

    [models.codex]
    api = "openai-responses"
    provider = "openai"
    url = "https://api.openai.com/v1/responses"
    model = "gpt-5"
    timeout_ms = 30000

    [agents.concierge]
    depth = 0
    model = "codex"
    text = "concierge"
    """)

    assert {:ok, config} = Config.load(Fixtures.config_path(dir))
    assert config.auth.providers["openai"].url == "https://api.openai.com/v1/chat/completions"
    assert config.models["codex"].input["url"] == "https://api.openai.com/v1/responses"
  end

  test "HTTP model fails with invalid url when neither model nor provider defines url" do
    dir = Fixtures.tmp_dir()

    Fixtures.write_config(dir, """
    [auth]
    store = "auth.json"

    [auth.anthropic]
    kind = "api_key"
    key = "$ANTHROPIC_API_KEY"

    [models.sonnet]
    api = "anthropic-messages"
    provider = "anthropic"
    model = "claude-sonnet-4-5"
    timeout_ms = 30000
    body = { max_tokens = 4096 }

    [agents.concierge]
    depth = 0
    model = "sonnet"
    text = "concierge"
    """)

    assert {:error, {:models, "sonnet", {:invalid, :url}}} =
             Config.load(Fixtures.config_path(dir))
  end

  test "kind = none supports keyless local providers with a shared base url" do
    dir = Fixtures.tmp_dir()

    Fixtures.write_config(dir, """
    [auth]
    store = "auth.json"

    [auth.ollama]
    kind = "none"
    url = "http://127.0.0.1:11434/v1/chat/completions"

    [models.local]
    api = "openai-completions"
    provider = "ollama"
    model = "qwen3:32b"
    timeout_ms = 30000

    [agents.concierge]
    depth = 0
    model = "local"
    text = "concierge"
    """)

    assert {:ok, config} = Config.load(Fixtures.config_path(dir))

    assert config.auth.providers["ollama"] == %{
             kind: "none",
             url: "http://127.0.0.1:11434/v1/chat/completions"
           }

    assert config.models["local"].input["url"] == "http://127.0.0.1:11434/v1/chat/completions"
    assert {:ok, nil} = Auth.credential(config, "ollama")
  end

  test "oauth-device and tool providers also accept optional url" do
    dir = Fixtures.tmp_dir()

    Fixtures.write_config(dir, """
    [auth]
    store = "auth.json"

    [auth.corp]
    kind = "oauth-device"
    device_url = "https://auth.example.test/device"
    token_url = "https://auth.example.test/token"
    client_id = "cli"
    url = "https://llm.example.test/v1/chat/completions"

    [auth.custom]
    kind = "tool"
    login = "custom_login"
    refresh = "custom_refresh"
    url = "https://custom.example.test/v1/chat/completions"

    [models.m1]
    api = "openai-completions"
    provider = "corp"
    model = "corp-1"
    timeout_ms = 30000

    [models.m2]
    api = "openai-completions"
    provider = "custom"
    model = "custom-1"
    timeout_ms = 30000

    [agents.concierge]
    depth = 0
    model = "m1"
    text = "concierge"
    """)

    assert {:ok, config} = Config.load(Fixtures.config_path(dir))
    assert config.models["m1"].input["url"] == "https://llm.example.test/v1/chat/completions"
    assert config.models["m2"].input["url"] == "https://custom.example.test/v1/chat/completions"
  end
end
