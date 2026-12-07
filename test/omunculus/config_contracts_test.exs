defmodule Omunculus.ConfigContractsTest do
  use ExUnit.Case, async: true

  alias Omunculus.{Config, Errors, Fixtures}
  alias Omunculus.Config.Toml, as: ConfigToml
  alias Omunculus.Server.Config, as: ServerConfig
  alias Omunculus.Store.Actions.Contract

  setup do
    %{dir: Fixtures.tmp_dir()}
  end

  defp toml_path(dir), do: Path.join(dir, "omunculus.toml")

  defp write_config(dir, contents) do
    Fixtures.write_config(dir, contents)
    toml_path(dir)
  end

  defp load(dir), do: Config.load(toml_path(dir))

  @server_limits """
  max_concurrent = 4
  max_queue = 64
  queue_timeout_ms = 30000
  max_connections = 8
  """

  defp write_server(dir, extra) do
    File.write!(Path.join(dir, "omunculus.toml"), "")
    path = Path.join(dir, "server.toml")

    File.write!(path, """
    [server]
    #{@server_limits}

    [projects.alpha]
    config = "omunculus.toml"

    #{extra}
    """)

    path
  end

  defp base_models_and_agent do
    """
    [models.primary]
    api = "module"
    module = "Omunculus.Model.Fake"

    [models.backup]
    api = "module"
    module = "Omunculus.Model.Fake"

    [models.local]
    api = "module"
    module = "Omunculus.Model.Fake"

    [agents.concierge]
    depth = 0
    model = "primary"
    text = "hi"
    """
  end

  describe "[models.<name>] fallback" do
    test "defaults to empty list when omitted and supports declared model chains", %{dir: dir} do
      write_config(dir, base_models_and_agent())
      assert {:ok, %Config{} = config} = load(dir)
      assert config.models["primary"].fallback == []
      assert Config.fallbacks(config, "primary") == []
      refute Map.has_key?(config.models["primary"].input, "fallback")

      write_config(dir, """
      [models.primary]
      api = "module"
      module = "Omunculus.Model.Fake"
      fallback = ["backup", "local", "backup"]

      [models.backup]
      api = "openai-completions"
      url = "http://localhost:8080/v1"
      model = "backup"
      timeout_ms = 30000
      fallback = []

      [models.local]
      api = "module"
      module = "Omunculus.Model.Fake"

      [agents.concierge]
      depth = 0
      model = "primary"
      text = "hi"
      """)

      assert {:ok, %Config{} = config} = load(dir)
      assert config.models["primary"].fallback == ["backup", "local"]
      assert Config.fallbacks(config, "primary") == ["backup", "local"]
      assert config.models["backup"].fallback == []
      refute Map.has_key?(config.models["primary"].input, "fallback")
      refute Map.has_key?(config.models["backup"].input, "fallback")
    end

    test "rejects self-referential, unknown, and malformed fallback lists", %{dir: dir} do
      write_config(dir, """
      [models.primary]
      api = "module"
      module = "Omunculus.Model.Fake"
      fallback = ["primary"]

      [agents.concierge]
      depth = 0
      model = "primary"
      text = "hi"
      """)

      assert {:error, {:models, "primary", {:self_fallback, "primary"}} = error} = load(dir)
      assert Errors.format(error) =~ "may not name itself"

      write_config(dir, """
      [models.primary]
      api = "module"
      module = "Omunculus.Model.Fake"
      fallback = ["backup", "primary"]

      [models.backup]
      api = "module"
      module = "Omunculus.Model.Fake"

      [agents.concierge]
      depth = 0
      model = "primary"
      text = "hi"
      """)

      assert {:error, {:models, "primary", {:self_fallback, "primary"}}} = load(dir)

      write_config(dir, """
      [models.primary]
      api = "module"
      module = "Omunculus.Model.Fake"
      fallback = ["ghost"]

      [agents.concierge]
      depth = 0
      model = "primary"
      text = "hi"
      """)

      assert {:error, {:models, "primary", {:unknown_fallback, "ghost"}} = error} = load(dir)
      assert Errors.format(error) =~ "unknown model ghost"

      for bad <- [~s(fallback = "backup"), ~s(fallback = [""]), ~s(fallback = [123])] do
        write_config(dir, """
        [models.primary]
        api = "module"
        module = "Omunculus.Model.Fake"
        #{bad}

        [agents.concierge]
        depth = 0
        model = "primary"
        text = "hi"
        """)

        assert {:error, {:models, "primary", {:invalid, :fallback}}} = load(dir)
      end
    end
  end

  describe "[policy.budget]" do
    test "is nil when omitted and parses valid block and fallback_local configs", %{dir: dir} do
      write_config(dir, base_models_and_agent())
      assert {:ok, %Config{budget: nil}} = load(dir)

      write_config(
        dir,
        base_models_and_agent() <>
          """

          [policy.budget]
          limit_usd = 25
          on_exceed = "block"
          """
      )

      assert {:ok,
              %Config{
                budget: %{
                  limit_usd: 25,
                  warn_pct: nil,
                  on_exceed: "block",
                  fallback_model: nil
                }
              }} = load(dir)

      write_config(
        dir,
        base_models_and_agent() <>
          """

          [policy.budget]
          limit_usd = 12.5
          warn_pct = 85.5
          on_exceed = "fallback_local"
          fallback_model = "local"
          """
      )

      assert {:ok,
              %Config{
                budget: %{
                  limit_usd: 12.5,
                  warn_pct: 85.5,
                  on_exceed: "fallback_local",
                  fallback_model: "local"
                }
              }} = load(dir)

      write_config(
        dir,
        base_models_and_agent() <>
          """

          [policy.budget]
          limit_usd = 5.0
          warn_pct = 100
          on_exceed = "fallback_local"
          """
      )

      assert {:ok,
              %Config{
                budget: %{
                  limit_usd: 5.0,
                  warn_pct: 100,
                  on_exceed: "fallback_local",
                  fallback_model: nil
                }
              }} = load(dir)
    end

    test "rejects invalid budget fields and combinations", %{dir: dir} do
      cases = [
        {~s(on_exceed = "block"), {:budget, {:invalid, :limit_usd}}},
        {~s(limit_usd = 0\non_exceed = "block"), {:budget, {:invalid, :limit_usd}}},
        {~s(limit_usd = -1.5\non_exceed = "block"), {:budget, {:invalid, :limit_usd}}},
        {~s(limit_usd = "10"\non_exceed = "block"), {:budget, {:invalid, :limit_usd}}},
        {~s(limit_usd = 10\nwarn_pct = 0\non_exceed = "block"), {:budget, {:invalid, :warn_pct}}},
        {~s(limit_usd = 10\nwarn_pct = 0.5\non_exceed = "block"),
         {:budget, {:invalid, :warn_pct}}},
        {~s(limit_usd = 10\nwarn_pct = 100.1\non_exceed = "block"),
         {:budget, {:invalid, :warn_pct}}},
        {~s(limit_usd = 10\nwarn_pct = "80"\non_exceed = "block"),
         {:budget, {:invalid, :warn_pct}}},
        {~s(limit_usd = 10), {:budget, {:invalid, :on_exceed}}},
        {~s(limit_usd = 10\non_exceed = "warn"), {:budget, {:invalid, :on_exceed}}},
        {~s(limit_usd = 10\non_exceed = "block"\nfallback_model = "local"),
         {:budget, {:invalid, :fallback_model}}},
        {~s(limit_usd = 10\non_exceed = "fallback_local"\nfallback_model = ""),
         {:budget, {:invalid, :fallback_model}}},
        {~s(limit_usd = 10\non_exceed = "fallback_local"\nfallback_model = "ghost"),
         {:budget, {:unknown_model, "ghost"}}},
        {~s(limit_usd = 10\non_exceed = "block"\nextra = 1), {:budget, {:unknown_key, "extra"}}}
      ]

      for {body, expected} <- cases do
        write_config(
          dir,
          base_models_and_agent() <> "\n[policy.budget]\n" <> body <> "\n"
        )

        assert {:error, {:policy, ^expected} = error} = load(dir), body
        assert is_binary(Errors.format(error))
      end

      write_config(
        dir,
        base_models_and_agent() <> "\n[policy]\nmax_retries = 0\nbudget = \"invalid\"\n"
      )

      assert {:error, {:policy, {:invalid, :budget}}} = load(dir)
    end
  end

  describe "[store] temp_ttl_days" do
    test "defaults to nil when omitted and accepts positive integers", %{dir: dir} do
      write_config(dir, base_models_and_agent())
      assert {:ok, %Config{store: %{temp_ttl_days: nil}}} = load(dir)

      write_config(
        dir,
        base_models_and_agent() <>
          """

          [store]
          path = "store.sqlite3"
          temp_ttl_days = 14
          """
      )

      assert {:ok, %Config{store: %{temp_ttl_days: 14}}} = load(dir)
    end

    test "rejects non-positive and non-integer temp_ttl_days", %{dir: dir} do
      for bad <- ["0", "-7", "1.5", ~s("7")] do
        write_config(
          dir,
          base_models_and_agent() <>
            """

            [store]
            path = "store.sqlite3"
            temp_ttl_days = #{bad}
            """
        )

        assert {:error, {:store, {:invalid, :temp_ttl_days}} = error} = load(dir)
        assert Errors.format(error) =~ "temp_ttl_days"
      end
    end
  end

  describe "[worktree]" do
    test "is nil when omitted and parses valid worktree settings", %{dir: dir} do
      write_config(dir, base_models_and_agent())
      assert {:ok, %Config{worktree: nil}} = load(dir)

      write_config(
        dir,
        base_models_and_agent() <>
          """

          [worktree]
          prefix = "feat/"
          setup_hook = "scripts/setup.sh"
          port_start = 4100
          port_end = 4200
          """
      )

      assert {:ok,
              %Config{
                worktree: %{
                  prefix: "feat/",
                  setup_hook: "scripts/setup.sh",
                  port_start: 4100,
                  port_end: 4200
                }
              }} = load(dir)

      write_config(
        dir,
        base_models_and_agent() <>
          """

          [worktree]
          port_start = 1024
          port_end = 1024
          """
      )

      assert {:ok,
              %Config{
                worktree: %{
                  prefix: nil,
                  setup_hook: nil,
                  port_start: 1024,
                  port_end: 1024
                }
              }} = load(dir)
    end

    test "rejects invalid worktree fields and port ranges", %{dir: dir} do
      cases = [
        {~s(prefix = ""), {:invalid, :prefix}},
        {~s(prefix = 123), {:invalid, :prefix}},
        {~s(setup_hook = ""), {:invalid, :setup_hook}},
        {~s(setup_hook = "/abs/setup.sh"), {:invalid, :setup_hook}},
        {~s(setup_hook = "../escape.sh"), {:invalid, :setup_hook}},
        {~s(setup_hook = "."), {:invalid, :setup_hook}},
        {~s(setup_hook = "~/setup.sh"), {:invalid, :setup_hook}},
        {~s(port_start = 1023\nport_end = 2000), {:invalid, :port_start}},
        {~s(port_start = 65536\nport_end = 65536), {:invalid, :port_start}},
        {~s(port_start = 5000\nport_end = 4999), {:invalid, :port_end}},
        {~s(port_start = 5000\nport_end = 70000), {:invalid, :port_end}},
        {~s(port_start = 5000), {:invalid, :port_end}},
        {~s(port_end = 5000), {:invalid, :port_start}},
        {~s(extra = true), {:unknown_key, "extra"}}
      ]

      for {body, expected} <- cases do
        write_config(dir, base_models_and_agent() <> "\n[worktree]\n" <> body <> "\n")
        assert {:error, {:worktree, ^expected} = error} = load(dir), body
        assert is_binary(Errors.format(error))
      end

      write_config(dir, ~s(worktree = "bad"\n\n) <> base_models_and_agent())
      assert {:error, {:worktree, {:invalid, :table}}} = load(dir)
    end
  end

  describe "[auth.<name>] oauth-device" do
    test "parses minimal and full oauth-device provider", %{dir: dir} do
      write_config(
        dir,
        base_models_and_agent() <>
          """

          [auth]
          store = "auth.json"

          [auth.github]
          kind = "oauth-device"
          device_url = "https://github.com/login/device/code"
          token_url = "https://github.com/login/oauth/access_token"
          client_id = "Iv1.123456"

          [auth.corp]
          kind = "oauth-device"
          device_url = "https://idp.example.com/oauth/device"
          token_url = "https://idp.example.com/oauth/token"
          client_id = "client-1"
          scope = "openid profile"
          audience = "https://api.example.com"
          """
      )

      assert {:ok, %Config{auth: %{providers: providers}}} = load(dir)

      assert providers["github"] == %{
               kind: "oauth-device",
               device_url: "https://github.com/login/device/code",
               token_url: "https://github.com/login/oauth/access_token",
               client_id: "Iv1.123456",
               scope: nil,
               audience: nil
             }

      assert providers["corp"] == %{
               kind: "oauth-device",
               device_url: "https://idp.example.com/oauth/device",
               token_url: "https://idp.example.com/oauth/token",
               client_id: "client-1",
               scope: "openid profile",
               audience: "https://api.example.com"
             }
    end

    test "rejects invalid or incomplete oauth-device providers", %{dir: dir} do
      cases = [
        {~s(token_url = "https://t"\nclient_id = "c"), {:invalid, :device_url}},
        {~s(device_url = "https://d"\nclient_id = "c"), {:invalid, :token_url}},
        {~s(device_url = "https://d"\ntoken_url = "https://t"), {:invalid, :client_id}},
        {~s(device_url = "https://d"\ntoken_url = "https://t"\nclient_id = "c"\nscope = ""),
         {:invalid, :scope}},
        {~s(device_url = "https://d"\ntoken_url = "https://t"\nclient_id = "c"\naudience = 123),
         {:invalid, :audience}},
        {~s(device_url = "https://d"\ntoken_url = "https://t"\nclient_id = "c"\nextra = "x"),
         {:unknown_key, "extra"}}
      ]

      for {body, expected} <- cases do
        write_config(
          dir,
          base_models_and_agent() <>
            """

            [auth]
            store = "auth.json"

            [auth.dev]
            kind = "oauth-device"
            #{body}
            """
        )

        assert {:error, {:auth, "dev", ^expected}} = load(dir), body
      end
    end
  end

  describe "[nodes.<name>], remote execution backend, and node references" do
    test "defaults nodes to empty map and parses url/beam nodes with auth or token_env", %{
      dir: dir
    } do
      write_config(dir, base_models_and_agent())
      assert {:ok, %Config{nodes: %{}, execution: %{node: nil}}} = load(dir)

      write_config(
        dir,
        base_models_and_agent() <>
          """

          [auth]
          store = "auth.json"

          [auth.worker_auth]
          kind = "api_key"
          key = "$WORKER_KEY"

          [nodes.http_worker]
          url = "https://worker-1.example.com:4000"
          token_env = "WORKER_TOKEN"

          [nodes.auth_worker]
          url = "http://127.0.0.1:4100"
          auth = "worker_auth"

          [nodes.beam_worker]
          node = "worker@10.0.0.5"

          [workspaces.app]
          root = "."
          node = "http_worker"

          [policy]
          max_retries = 0
          workspace = "app"

          [agents.remote_worker]
          depth = 1
          model = "local"
          text = "remote"
          node = "beam_worker"
          """
      )

      assert {:ok, %Config{} = config} = load(dir)

      assert config.nodes == %{
               "http_worker" => %{
                 url: "https://worker-1.example.com:4000",
                 node: nil,
                 token_env: "WORKER_TOKEN",
                 auth: nil
               },
               "auth_worker" => %{
                 url: "http://127.0.0.1:4100",
                 node: nil,
                 token_env: nil,
                 auth: "worker_auth"
               },
               "beam_worker" => %{
                 url: nil,
                 node: "worker@10.0.0.5",
                 token_env: nil,
                 auth: nil
               }
             }

      assert config.workspaces["app"].node == "http_worker"
      assert config.agents["remote_worker"].node == "beam_worker"
      assert config.agents["concierge"].node == nil
    end

    test "allows execution backend = remote with or without sandbox and optional node", %{
      dir: dir
    } do
      path = toml_path(dir)

      File.write!(path, """
      [models.primary]
      api = "module"
      module = "Omunculus.Model.Fake"

      [agents.concierge]
      depth = 0
      model = "primary"
      text = "hi"

      [policy]
      max_retries = 0

      [store]
      path = "store.sqlite3"

      [nodes.runner]
      url = "https://runner.example.com"

      [execution]
      backend = "remote"
      node = "runner"
      runtimes = ["/usr"]
      environment = ["LANG"]
      timeout_ms = 30000
      max_output_bytes = 1048576
      max_concurrent = 4
      max_queue = 64
      queue_timeout_ms = 30000
      resources = ["sandbox.write"]
      """)

      assert {:ok, %Config{execution: execution}} = Config.load(path)
      assert execution.backend == "remote"
      assert execution.node == "runner"
      assert execution.sandbox == nil

      # Bubblewrap still requires [execution.sandbox].
      File.write!(path, """
      [models.primary]
      api = "module"
      module = "Omunculus.Model.Fake"

      [agents.concierge]
      depth = 0
      model = "primary"
      text = "hi"

      [policy]
      max_retries = 0

      [store]
      path = "store.sqlite3"

      [execution]
      backend = "bubblewrap"
      runtimes = ["/usr"]
      environment = ["LANG"]
      timeout_ms = 30000
      max_output_bytes = 1048576
      max_concurrent = 4
      max_queue = 64
      queue_timeout_ms = 30000
      resources = ["sandbox.write"]
      """)

      assert {:error, {:execution, {:sandbox, :missing}}} = Config.load(path)
    end

    test "rejects invalid node specs and unknown node references", %{dir: dir} do
      cases = [
        {"", {:invalid, :endpoint}},
        {~s(url = "https://a.example.com"\nnode = "a@host"), {:invalid, :endpoint}},
        {~s(url = "ftp://a.example.com"), {:invalid, :url}},
        {~s(url = "https://"), {:invalid, :url}},
        {~s(node = "not_a_beam_node"), {:invalid, :node}},
        {~s(node = "bad@host with space"), {:invalid, :node}},
        {~s(url = "https://a.example.com"\ntoken_env = "123BAD"), {:invalid, :token_env}},
        {~s(url = "https://a.example.com"\nauth = "missing"), {:unknown_provider, "missing"}},
        {~s(url = "https://a.example.com"\ntoken_env = "TOK"\nauth = "known"), {:invalid, :auth}},
        {~s(url = "https://a.example.com"\nextra = 1), {:unknown_key, "extra"}}
      ]

      for {body, expected} <- cases do
        write_config(
          dir,
          base_models_and_agent() <>
            """

            [auth]
            store = "auth.json"

            [auth.known]
            kind = "api_key"
            key = "secret"

            [nodes.n1]
            #{body}
            """
        )

        assert {:error, {:nodes, "n1", ^expected} = error} = load(dir), body
        assert is_binary(Errors.format(error))
      end

      # Unknown node on workspace
      write_config(
        dir,
        base_models_and_agent() <>
          """

          [workspaces.app]
          root = "."
          node = "ghost"

          [policy]
          max_retries = 0
          workspace = "app"
          """
      )

      assert {:error, {:workspace, "app", {:unknown_node, "ghost"}}} = load(dir)

      # Unknown node on agent
      write_config(
        dir,
        base_models_and_agent() <>
          """

          [agents.worker]
          depth = 1
          model = "local"
          text = "w"
          node = "ghost"
          """
      )

      assert {:error, {:agent, "worker", {:unknown_node, "ghost"}}} = load(dir)

      # Unknown node on execution
      path = toml_path(dir)

      File.write!(path, """
      [models.primary]
      api = "module"
      module = "Omunculus.Model.Fake"

      [agents.concierge]
      depth = 0
      model = "primary"
      text = "hi"

      [policy]
      max_retries = 0

      [store]
      path = "store.sqlite3"

      [execution]
      backend = "remote"
      node = "ghost"
      runtimes = ["/usr"]
      environment = ["LANG"]
      timeout_ms = 30000
      max_output_bytes = 1048576
      max_concurrent = 4
      max_queue = 64
      queue_timeout_ms = 30000
      resources = ["sandbox.write"]
      """)

      assert {:error, {:execution, {:unknown_node, "ghost"}} = error} = Config.load(path)
      assert Errors.format(error) =~ "unknown node ghost"
    end
  end

  describe "Config.Toml.encode/1 round-tripping" do
    test "round-trips all new optional tables, nested tables, lists, and inline tables", %{
      dir: dir
    } do
      data = %{
        "models" => %{
          "primary" => %{
            "api" => "module",
            "module" => "Omunculus.Model.Fake",
            "fallback" => ["local"]
          },
          "local" => %{
            "api" => "module",
            "module" => "Omunculus.Model.Fake",
            "fallback" => []
          }
        },
        "agents" => %{
          "concierge" => %{
            "depth" => 0,
            "model" => "primary",
            "text" => "line one\nline two",
            "node" => "worker_a"
          }
        },
        "policy" => %{
          "max_retries" => 1,
          "budget" => %{
            "limit_usd" => 15.75,
            "warn_pct" => 80,
            "on_exceed" => "fallback_local",
            "fallback_model" => "local"
          }
        },
        "store" => %{
          "path" => "store.sqlite3",
          "temp_ttl_days" => 7
        },
        "worktree" => %{
          "prefix" => "feat/",
          "setup_hook" => "scripts/setup.sh",
          "port_start" => 4000,
          "port_end" => 4100
        },
        "auth" => %{
          "store" => "auth.json",
          "device" => %{
            "kind" => "oauth-device",
            "device_url" => "https://idp.example.com/device",
            "token_url" => "https://idp.example.com/token",
            "client_id" => "cid-1",
            "scope" => "read write",
            "audience" => "https://api.example.com"
          }
        },
        "nodes" => %{
          "worker_a" => %{
            "url" => "https://worker-a.example.com",
            "token_env" => "WORKER_A_TOKEN"
          },
          "worker_b" => %{
            "node" => "worker@10.0.0.2",
            "auth" => "device"
          }
        },
        "execution" => %{
          "backend" => "remote",
          "node" => "worker_a",
          "runtimes" => ["/usr"],
          "environment" => ["LANG"],
          "timeout_ms" => 30_000,
          "max_output_bytes" => 1_048_576,
          "max_concurrent" => 4,
          "max_queue" => 64,
          "queue_timeout_ms" => 30_000,
          "resources" => ["sandbox.write"]
        }
      }

      encoded = ConfigToml.encode(data)
      assert Toml.decode!(encoded) == data

      path = toml_path(dir)
      File.write!(path, encoded)
      assert {:ok, %Config{} = config} = Config.load(path)
      assert config.models["primary"].fallback == ["local"]
      assert config.budget.limit_usd == 15.75
      assert config.budget.fallback_model == "local"
      assert config.store.temp_ttl_days == 7
      assert config.worktree.prefix == "feat/"
      assert config.auth.providers["device"].kind == "oauth-device"
      assert config.nodes["worker_a"].url == "https://worker-a.example.com"
      assert config.nodes["worker_b"].node == "worker@10.0.0.2"
      assert config.execution.backend == "remote"
      assert config.execution.node == "worker_a"
    end

    test "handles empty inline tables, empty lists, and newlines inside inline tables" do
      data = %{
        "nodes" => [
          %{"id" => "n1", "url" => "https://n1.example.com", "token_env" => "TOK"},
          %{"id" => "n2", "socket" => "/run/omunculus.sock"}
        ],
        "empty_list" => [],
        "steps" => [
          %{"name" => "s1", "note" => "line1\nline2", "meta" => %{}}
        ]
      }

      encoded = ConfigToml.encode(data)
      assert Toml.decode!(encoded) == data
    end
  end

  describe "Omunculus.Server.Config nodes" do
    test "defaults nodes to empty list when omitted and parses [[nodes]] entries", %{dir: dir} do
      path = write_server(dir, "")
      assert {:ok, %ServerConfig{nodes: []}} = ServerConfig.load(path)

      path =
        write_server(dir, """
        [[nodes]]
        id = "east"
        url = "https://east.example.com:4000"
        token_env = "EAST_TOKEN"

        [[nodes]]
        id = "local-peer"
        socket = "peer.sock"
        token = "inline-secret"

        [[nodes]]
        id = "open"
        url = "http://127.0.0.1:4200"
        """)

      assert {:ok, %ServerConfig{nodes: [east, local_peer, open]}} = ServerConfig.load(path)

      assert east == %{
               id: "east",
               url: "https://east.example.com:4000",
               socket: nil,
               token_env: "EAST_TOKEN",
               token: nil
             }

      assert local_peer == %{
               id: "local-peer",
               url: nil,
               socket: Path.join(dir, "peer.sock"),
               token_env: nil,
               token: "inline-secret"
             }

      assert open == %{
               id: "open",
               url: "http://127.0.0.1:4200",
               socket: nil,
               token_env: nil,
               token: nil
             }

      # add_project preserves [[nodes]] across Config.Toml.encode round-trip.
      File.write!(Path.join(dir, "beta.toml"), "")
      assert :ok = ServerConfig.add_project(path, "beta", "beta.toml")

      assert {:ok, %ServerConfig{nodes: reloaded_nodes, projects: projects}} =
               ServerConfig.load(path)

      assert reloaded_nodes == [east, local_peer, open]
      assert Map.has_key?(projects, "beta")
    end

    test "rejects invalid and duplicate [[nodes]] entries", %{dir: dir} do
      invalid_cases = [
        """
        [[nodes]]
        url = "https://a.example.com"
        """,
        """
        [[nodes]]
        id = "n1"
        """,
        """
        [[nodes]]
        id = "n1"
        url = "https://a.example.com"
        socket = "/tmp/a.sock"
        """,
        """
        [[nodes]]
        id = "n1"
        url = "ftp://a.example.com"
        """,
        """
        [[nodes]]
        id = "n1"
        url = "https://a.example.com"
        token_env = "TOK"
        token = "secret"
        """,
        """
        [[nodes]]
        id = "n1"
        url = "https://a.example.com"
        token_env = "123BAD"
        """,
        """
        [[nodes]]
        id = "n1"
        url = "https://a.example.com"
        extra = "nope"
        """
      ]

      for block <- invalid_cases do
        path = write_server(dir, block)
        assert {:error, {:server, :invalid_node, _}} = ServerConfig.load(path), block
      end

      dup_path =
        write_server(dir, """
        [[nodes]]
        id = "dup"
        url = "https://a.example.com"

        [[nodes]]
        id = "dup"
        socket = "/tmp/b.sock"
        """)

      assert {:error, {:server, :duplicate_node, "dup"}} = ServerConfig.load(dup_path)

      bad_type = Path.join(dir, "server_bad_nodes.toml")

      File.write!(bad_type, """
      nodes = "not-a-list"

      [server]
      #{@server_limits}

      [projects.alpha]
      config = "omunculus.toml"
      """)

      assert {:error, {:server, :invalid_nodes}} = ServerConfig.load(bad_type)
    end
  end

  describe "Store.Actions.Contract artifact retention" do
    test "allows omitted, nil, saved, and temp retention on artifact" do
      base = %{"name" => "out.txt", "kind" => "text", "content" => "hello"}

      assert :ok == Contract.validate(%{"type" => "artifact", "body" => base})

      assert :ok ==
               Contract.validate(%{
                 "type" => "artifact",
                 "body" => Map.put(base, "retention", nil)
               })

      assert :ok ==
               Contract.validate(%{
                 "type" => "artifact",
                 "body" => Map.put(base, "retention", "saved")
               })

      assert :ok ==
               Contract.validate(%{
                 "type" => "artifact",
                 "body" => Map.put(base, "retention", "temp")
               })
    end

    test "rejects invalid retention values and retention on non-artifact actions" do
      base = %{"name" => "out.txt", "kind" => "text", "content" => "hello"}

      for bad <- ["archive", "", 123, true] do
        assert {:error, {:invalid_emit, "artifact", {:invalid, "retention"}}} ==
                 Contract.validate(%{
                   "type" => "artifact",
                   "body" => Map.put(base, "retention", bad)
                 })
      end

      assert {:error, {:invalid_emit, "comment", {:unknown_field, "retention"}}} ==
               Contract.validate(%{
                 "type" => "comment",
                 "body" => %{"body" => "hi", "retention" => "temp"}
               })
    end
  end

  describe "Errors.format/1 new domain clauses" do
    test "formats budget_exceeded errors" do
      assert Errors.format({:budget_exceeded, 12.5, 10}) ==
               "budget limit exceeded: spent $12.50 of $10.00 limit"

      assert Errors.format({:budget_exceeded, %{spent_usd: 0.005, limit_usd: 1.0}}) ==
               "budget limit exceeded: spent $0.0050 of $1.00 limit"

      assert Errors.format({:budget_exceeded, "monthly cap hit"}) ==
               "budget limit exceeded: monthly cap hit"
    end

    test "formats run_stopped errors" do
      assert Errors.format({:run_stopped, "run-1", :user}) ==
               "run run-1 was stopped (stopped by user)"

      assert Errors.format({:run_stopped, :cancelled}) == "run stopped: cancelled"
      assert Errors.format({:run_stopped, "operator request"}) == "run stopped: operator request"
    end

    test "formats worktree_conflict errors" do
      assert Errors.format({:worktree_conflict, ["lib/a.ex", "lib/b.ex"]}) ==
               "worktree merge conflict in: lib/a.ex, lib/b.ex"

      assert Errors.format({:worktree_conflict, []}) == "worktree merge conflict"

      assert Errors.format({:worktree_conflict, "work-1", ["README.md"]}) ==
               "worktree conflict for work-1: README.md"

      assert Errors.format({:worktree_conflict, "dirty checkout"}) ==
               "worktree conflict: dirty checkout"
    end

    test "formats remote_node errors" do
      assert Errors.format({:remote_node, "east", :unreachable}) ==
               "remote node east is unreachable"

      assert Errors.format({:remote_node, "east", :unauthorized}) ==
               "remote node east rejected credentials"

      assert Errors.format({:remote_node, "east", :timeout}) == "remote node east timed out"

      assert Errors.format({:remote_node, "east", {:http, 503, "down"}}) ==
               "remote node east returned HTTP 503"

      assert Errors.format({:remote_node, :unknown, "ghost"}) == "unknown remote node ghost"
      assert Errors.format({:remote_node, "ghost", :unknown}) == "unknown remote node ghost"

      assert Errors.format({:remote_node, "connection reset"}) ==
               "remote node error: connection reset"
    end

    test "formats oauth_device errors" do
      assert Errors.format({:oauth_device, :expired_token}) ==
               "oauth device code expired; start login again"

      assert Errors.format({:oauth_device, :access_denied}) ==
               "oauth device authorization was denied"

      assert Errors.format({:oauth_device, :slow_down}) ==
               "oauth device polling is too fast; slow down"

      assert Errors.format({:oauth_device, :authorization_pending}) ==
               "oauth device authorization is still pending"

      assert Errors.format({:oauth_device, "github", :expired_token}) ==
               "oauth device code for github expired; start login again"

      assert Errors.format({:oauth_device, "github", {:http, 400, "bad"}}) ==
               "oauth device login for github failed with HTTP 400"

      assert Errors.format({:oauth_device, "github", "network down"}) ==
               "oauth device login for github failed: network down"
    end
  end
end
