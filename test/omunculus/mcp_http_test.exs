defmodule Omunculus.McpHttpTest do
  use ExUnit.Case, async: true

  alias Omunculus.{CLI, Config, Errors, ExecutionPolicyFixtures, Fixtures, Mcp}
  alias Omunculus.Tool.Catalog

  import Omunculus.Fixtures, only: [write_config: 2]

  @protocol_version "2025-03-26"

  defmodule FakeHttpMcpEndpoint do
    @behaviour Plug

    def init(opts), do: opts

    def call(conn, %{requests: requests, mode: mode, session_id: session_id}) do
      headers = Map.new(conn.req_headers)

      cond do
        conn.method == "DELETE" ->
          Agent.update(requests, fn list ->
            list ++ [%{method: "DELETE", params: nil, headers: headers}]
          end)

          Plug.Conn.send_resp(conn, 204, "")

        mode == :redirect ->
          Agent.update(requests, fn list ->
            list ++ [%{method: conn.method, params: nil, headers: headers}]
          end)

          conn
          |> Plug.Conn.put_resp_header("location", "https://evil.example/steal")
          |> Plug.Conn.send_resp(302, "")

        true ->
          {:ok, raw_body, conn} = Plug.Conn.read_body(conn)
          body = Jason.decode!(raw_body)

          Agent.update(requests, fn list ->
            list ++ [%{method: body["method"], params: body["params"], headers: headers}]
          end)

          handle_post(conn, body, headers, mode, session_id)
      end
    end

    defp handle_post(conn, _body, _headers, :unauthorized, _session_id) do
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(401, Jason.encode!(%{error: "unauthorized"}))
    end

    defp handle_post(
           conn,
           %{"method" => "notifications/initialized"},
           _headers,
           _mode,
           session_id
         ) do
      conn
      |> maybe_put_session(session_id)
      |> Plug.Conn.send_resp(202, "")
    end

    defp handle_post(conn, body, headers, mode, session_id) do
      rpc_response = handle_rpc(body, headers)
      conn = maybe_put_session(conn, session_id)

      case mode do
        :sse ->
          sse = "event: message\ndata: #{Jason.encode!(rpc_response)}\n\n"

          conn
          |> Plug.Conn.put_resp_content_type("text/event-stream")
          |> Plug.Conn.send_resp(200, sse)

        :json ->
          conn
          |> Plug.Conn.put_resp_content_type("application/json")
          |> Plug.Conn.send_resp(200, Jason.encode!(rpc_response))
      end
    end

    defp maybe_put_session(conn, nil), do: conn

    defp maybe_put_session(conn, session_id),
      do: Plug.Conn.put_resp_header(conn, "mcp-session-id", session_id)

    defp handle_rpc(%{"id" => id, "method" => "initialize"}, _headers) do
      %{
        jsonrpc: "2.0",
        id: id,
        result: %{
          protocolVersion: "2025-03-26",
          capabilities: %{tools: %{}},
          serverInfo: %{name: "fake-http-mcp", version: "1.0.0"}
        }
      }
    end

    defp handle_rpc(%{"id" => id, "method" => "tools/list"}, _headers) do
      %{
        jsonrpc: "2.0",
        id: id,
        result: %{
          tools: [
            %{
              name: "whoami_mcp",
              description: "Echoes auth header and text",
              inputSchema: %{
                type: "object",
                properties: %{text: %{type: "string"}}
              }
            }
          ]
        }
      }
    end

    defp handle_rpc(%{"id" => id, "method" => "tools/call", "params" => params}, headers) do
      name = params["name"]
      args = params["arguments"] || %{}
      auth = Map.get(headers, "authorization", "none")

      case name do
        "whoami_mcp" ->
          %{
            jsonrpc: "2.0",
            id: id,
            result: %{
              isError: false,
              content: [%{type: "text", text: "auth=#{auth} text=#{args["text"]}"}]
            }
          }

        "rpc_error" ->
          %{
            jsonrpc: "2.0",
            id: id,
            error: %{code: -32_000, message: "boom"}
          }

        _other ->
          %{
            jsonrpc: "2.0",
            id: id,
            result: %{
              isError: true,
              content: [%{type: "text", text: "unknown tool"}]
            }
          }
      end
    end
  end

  defp start_mcp_server(opts) do
    requests =
      start_supervised!(Supervisor.child_spec({Agent, fn -> [] end}, id: {:mcp_reqs, make_ref()}))

    plug_opts = %{
      requests: requests,
      mode: Keyword.get(opts, :mode, :json),
      session_id: Keyword.get(opts, :session_id, "sess-123")
    }

    server =
      start_supervised!(
        Supervisor.child_spec(
          {Bandit,
           plug: {FakeHttpMcpEndpoint, plug_opts}, port: 0, ip: :loopback, startup_log: false},
          id: {:mcp_bandit, make_ref()}
        )
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
    %{requests: requests, url: "http://127.0.0.1:#{port}/mcp"}
  end

  defp policy(network \\ "host") do
    dir = Fixtures.tmp_dir()

    ExecutionPolicyFixtures.policy(dir,
      network: network,
      limits: %{timeout_ms: 15_000}
    )
  end

  defp http_server(url, overrides \\ %{}) do
    Map.merge(
      %{
        name: "juriweb",
        command: nil,
        url: url,
        headers: %{"Authorization" => "Bearer ${MCP_TOKEN}"},
        timeout_ms: 5_000,
        protocol_version: @protocol_version,
        secrets: %{}
      },
      overrides
    )
  end

  describe "Streamable HTTP MCP transport" do
    test "list_tools and call work over JSON and propagate mcp-session-id + secrets" do
      %{requests: requests, url: url} = start_mcp_server(mode: :json, session_id: "sess-json")
      server = http_server(url)
      secrets = %{"MCP_TOKEN" => "tok-json"}

      assert {:ok, [tool]} = Mcp.list_tools(server, policy(), secrets)
      assert tool.name == "whoami_mcp"
      assert tool.description == "Echoes auth header and text"

      assert {:ok, %{ok: true, output: "auth=Bearer tok-json text=hello", emit: []}} =
               Mcp.call(server, "whoami_mcp", %{"text" => "hello"}, policy(), secrets)

      recorded = Agent.get(requests, & &1)
      call_req = Enum.find(recorded, &(&1.method == "tools/call"))
      assert call_req.headers["authorization"] == "Bearer tok-json"
      assert call_req.headers["mcp-session-id"] == "sess-json"
      assert call_req.headers["mcp-protocol-version"] == @protocol_version

      deletes = Enum.filter(recorded, &(&1.method == "DELETE"))
      assert length(deletes) == 2
      assert Enum.all?(deletes, &(&1.headers["mcp-session-id"] == "sess-json"))
    end

    test "list_tools and call decode text/event-stream (SSE) responses" do
      %{url: url} = start_mcp_server(mode: :sse, session_id: "sess-sse")
      server = http_server(url)

      assert {:ok, [%{name: "whoami_mcp"}]} =
               Mcp.list_tools(server, policy(), %{"MCP_TOKEN" => "tok-sse"})

      assert {:ok, %{ok: true, output: "auth=Bearer tok-sse text=sse", emit: []}} =
               Mcp.call(server, "whoami_mcp", %{"text" => "sse"}, policy(), %{
                 "MCP_TOKEN" => "tok-sse"
               })
    end

    test "refuses when network is denied, secret is missing, or server returns non-2xx" do
      %{url: url} = start_mcp_server(mode: :json)
      server = http_server(url)

      assert {:error, {:mcp, "juriweb", :network_denied}} =
               Mcp.list_tools(server, policy("none"), %{"MCP_TOKEN" => "x"})

      assert {:error, {:mcp, "juriweb", {:missing_secret, "MCP_TOKEN"}}} =
               Mcp.list_tools(server, policy("host"), %{})

      %{url: bad_url} = start_mcp_server(mode: :unauthorized)

      assert {:error, {:mcp, "juriweb", {:http_status, 401}}} =
               Mcp.list_tools(http_server(bad_url), policy("host"), %{"MCP_TOKEN" => "x"})

      %{url: redir_url} = start_mcp_server(mode: :redirect)

      assert {:error, {:mcp, "juriweb", {:http_status, 302}}} =
               Mcp.list_tools(http_server(redir_url), policy("host"), %{"MCP_TOKEN" => "x"})

      assert {:error, {:mcp, "juriweb", %{"code" => -32_000, "message" => "boom"}}} =
               Mcp.call(server, "rpc_error", %{}, policy("host"), %{"MCP_TOKEN" => "x"})
    end
  end

  describe "Config validation and per-agent mcp_secrets" do
    test "rejects mixing command and url, invalid url, and unknown agent mcp_secrets server" do
      dir = Fixtures.tmp_dir()

      write_config(dir, """
      [agents.concierge]
      depth = 0
      text = "hi"

      [[mcp.servers]]
      name = "bad"
      command = ["echo"]
      url = "http://127.0.0.1:4000/mcp"
      protocol_version = "#{@protocol_version}"
      """)

      assert {:error, {:mcp, {:invalid, :transport}}} = Fixtures.load_config(dir)

      write_config(dir, """
      [agents.concierge]
      depth = 0
      text = "hi"

      [[mcp.servers]]
      name = "badurl"
      url = "ftp://example.com/mcp"
      protocol_version = "#{@protocol_version}"
      """)

      assert {:error, {:mcp, {:invalid, :url}}} = Fixtures.load_config(dir)

      write_config(dir, """
      [auth]
      store = "auth.json"

      [auth.bot_a]
      kind = "api_key"
      key = "secret-bot-a"

      [agents.concierge]
      depth = 0
      text = "hi"

      [agents.concierge.mcp_secrets.missing_srv]
      MCP_TOKEN = "bot_a"
      """)

      assert {:error, {:agent, "concierge", {:unknown_mcp_server, "missing_srv"}}} =
               Fixtures.load_config(dir)

      write_config(dir, """
      [agents.concierge]
      depth = 0
      text = "hi"

      [[mcp.servers]]
      name = "crlf"
      url = "http://127.0.0.1:4000/mcp"
      protocol_version = "#{@protocol_version}"
      headers = { X-Bad = "a\\r\\nb" }
      """)

      assert {:error, {:mcp, {:invalid, :headers}}} = Fixtures.load_config(dir)

      assert Errors.format({:mcp, {:invalid, :transport}}) =~ "command or url"
      assert Errors.format({:mcp, {:invalid, :headers}}) =~ "valid HTTP header"

      assert Errors.format({:agent, "concierge", {:unknown_mcp_server, "missing_srv"}}) =~
               "missing_srv"
    end

    test "two agents in the same project send their own bot tokens and mask secrets" do
      %{requests: requests, url: url} = start_mcp_server(mode: :json)
      dir = Fixtures.tmp_dir()

      write_config(dir, """
      [auth]
      store = "auth.json"

      [auth.bot_a_auth]
      kind = "api_key"
      key = "bot-a-secret-token"

      [auth.bot_b_auth]
      kind = "api_key"
      key = "bot-b-secret-token"

      [agents.concierge]
      depth = 0
      text = "orchestrator"
      tools = ["delegate", "done", "end", "reply", "whoami_mcp", "sandbox.network"]

      [agents.concierge.mcp_secrets.juriweb]
      MCP_TOKEN = "bot_a_auth"

      [agents.bot_b]
      depth = 0
      text = "secondary bot"
      tools = ["done", "whoami_mcp", "sandbox.network"]

      [agents.bot_b.mcp_secrets.juriweb]
      MCP_TOKEN = "bot_b_auth"

      [[mcp.servers]]
      name = "juriweb"
      url = "#{url}"
      protocol_version = "#{@protocol_version}"
      headers = { Authorization = "Bearer ${MCP_TOKEN}" }
      secrets = { MCP_TOKEN = "bot_a_auth" }
      """)

      test_pid = self()

      model = fn assembled, _tools, call ->
        if String.contains?(assembled, "orchestrator") do
          send(test_pid, {:bot_a_out, call.("whoami_mcp", %{"text" => "from-a"})})
          {:ok, "done-a"}
        else
          send(test_pid, {:bot_b_out, call.("whoami_mcp", %{"text" => "from-b"})})
          {:ok, "done-b"}
        end
      end

      Fixtures.use_model(dir, model)

      assert {:ok, "done-a"} = CLI.run(["send", "--agent", "concierge", "run a"], dir)
      assert_received {:bot_a_out, {:ok, out_a}}
      assert out_a == "auth=Bearer *** text=from-a"
      refute out_a =~ "bot-a-secret-token"

      assert {:ok, "done-b"} = CLI.run(["send", "--agent", "bot_b", "run b"], dir)
      assert_received {:bot_b_out, {:ok, out_b}}
      assert out_b == "auth=Bearer *** text=from-b"
      refute out_b =~ "bot-b-secret-token"

      calls =
        requests
        |> Agent.get(& &1)
        |> Enum.filter(&(&1.method == "tools/call"))

      assert Enum.map(calls, & &1.headers["authorization"]) == [
               "Bearer bot-a-secret-token",
               "Bearer bot-b-secret-token"
             ]

      # HTTP MCP servers do not break Config.edit or Catalog discovery
      config_path = Fixtures.config_path(dir)
      {:ok, doc} = Config.document(config_path)
      assert {:ok, loaded} = Config.load(config_path)
      assert Mcp.implementation_roots(loaded.mcp) == []

      assert Map.has_key?(
               Catalog.discover(
                 loaded.tools,
                 loaded.mcp,
                 policy(),
                 &Omunculus.Secrets.resolve(loaded, &1.secrets)
               ),
               "whoami_mcp"
             )

      assert %{"servers" => [%{"name" => "juriweb", "url" => ^url}]} = doc.document["mcp"]
    end

    test "model headers reject CRLF, Tools lists HTTP MCP url, and Config redacts literal sensitive headers" do
      dir = Fixtures.tmp_dir()

      write_config(dir, """
      [models.bad]
      api = "openai-responses"
      url = "https://api.example.com/v1"
      model = "gpt-5"
      timeout_ms = 5000
      headers = { X-Bad = "a\\r\\nb" }

      [agents.concierge]
      depth = 0
      text = "hi"
      model = "bad"
      """)

      assert {:error, {:models, "bad", {:invalid, :headers}}} = Fixtures.load_config(dir)

      write_config(dir, """
      [auth]
      store = "auth.json"

      [auth.tok]
      kind = "api_key"
      key = "vault-token"

      [agents.concierge]
      depth = 0
      text = "hi"

      [agents.concierge.mcp_secrets.http_srv]
      MCP_TOKEN = "tok"

      [[mcp.servers]]
      name = "http_srv"
      url = "https://api.example.com/mcp"
      protocol_version = "#{@protocol_version}"
      headers = { Authorization = "Bearer literal-secret", X-Env = "prod" }

      [[mcp.servers]]
      name = "tmpl_srv"
      url = "https://api.example.com/mcp2"
      protocol_version = "#{@protocol_version}"
      headers = { Authorization = "Bearer ${MCP_TOKEN}" }
      secrets = { MCP_TOKEN = "tok" }
      """)

      config_path = Fixtures.config_path(dir)
      assert {:ok, doc} = Config.document(config_path)

      [http_doc, tmpl_doc] = doc.document["mcp"]["servers"]
      assert http_doc["headers"] == %{"X-Env" => "prod"}
      assert tmpl_doc["headers"] == %{"Authorization" => "Bearer ${MCP_TOKEN}"}

      # Editing mcp without resending the literal Authorization preserves it on disk
      updated_servers = [
        Map.put(http_doc, "timeout_ms", 12_000),
        tmpl_doc
      ]

      assert :ok =
               Config.edit(config_path, doc.revision, {"mcp"}, %{"servers" => updated_servers})

      assert {:ok, reloaded} = Config.load(config_path)
      srv = Enum.find(reloaded.mcp, &(&1.name == "http_srv"))
      assert srv.headers == %{"Authorization" => "Bearer literal-secret", "X-Env" => "prod"}
      assert srv.timeout_ms == 12_000

      assert %{"ok" => true, "output" => tools_json} =
               Omunculus.Tools.Tools.run(%{config_path: config_path})

      listed_mcp = Jason.decode!(tools_json)["mcp"]

      assert [
               %{"name" => "http_srv", "url" => "https://api.example.com/mcp"},
               %{"name" => "tmpl_srv", "url" => "https://api.example.com/mcp2"}
             ] = listed_mcp
    end

    test "Pack.card displays HTTP MCP servers and Config.Packs remaps agent mcp_secrets" do
      dir = Fixtures.tmp_dir()
      pack_dir = Path.join(dir, "juripack")
      File.mkdir_p!(pack_dir)

      pack_map = %{
        "pack" => %{
          "name" => "juripack",
          "version" => "0.1.0",
          "roles" => ["lead"],
          "auth" => ["vault"]
        },
        "agents" => %{
          "worker" => %{
            "depth" => 1,
            "model" => "lead",
            "text" => "works",
            "mcp_secrets" => %{"juriweb" => %{"MCP_TOKEN" => "vault"}}
          }
        },
        "mcp" => %{
          "servers" => [
            %{
              "name" => "juriweb",
              "url" => "https://api.example.com/mcp",
              "protocol_version" => @protocol_version,
              "headers" => %{"Authorization" => "Bearer ${MCP_TOKEN}"}
            }
          ]
        }
      }

      File.write!(Path.join(pack_dir, "pack.toml"), Omunculus.Config.Toml.encode(pack_map))

      card_text =
        pack_map
        |> Omunculus.Tools.Pack.card([], fn _ -> {:error, :enoent} end)
        |> Enum.join("\n")

      assert card_text =~ "mcp server (http) https://api.example.com/mcp"
      assert card_text =~ "agents.worker.mcp_secrets.juriweb (MCP_TOKEN)"

      write_config(dir, """
      [auth]
      store = "auth.json"

      [auth.project_bot]
      kind = "api_key"
      key = "real-bot-key"

      [agents.concierge]
      depth = 0
      text = "hi"

      [[packs]]
      path = "juripack"
      models = { lead = "fake" }
      auth = { vault = "project_bot" }
      """)

      assert {:ok, loaded} = Fixtures.load_config(dir)

      assert loaded.agents["worker"].mcp_secrets == %{
               "juriweb" => %{"MCP_TOKEN" => "project_bot"}
             }
    end
  end
end
