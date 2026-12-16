defmodule Omunculus.Server.HeadlessProvisioningTest do
  use ExUnit.Case, async: false

  alias Omunculus.{Config, Fixtures, Server}
  alias Omunculus.Server.Config, as: ServerConfig

  @access """
  [access]
  creator_role = "participant"
  bootstrap_role = "admin"

  [access.roles.admin]
  scope = "project"
  capabilities = [
    "project.manage_access",
    "project.manage_config",
    "conversation.create",
    "conversation.read",
    "conversation.send",
    "conversation.comment",
    "conversation.reply",
    "conversation.manage_access",
    "conversation.manage"
  ]

  [access.roles.participant]
  scope = "conversation"
  capabilities = [
    "conversation.read",
    "conversation.send",
    "conversation.comment",
    "conversation.reply",
    "conversation.manage_access"
  ]
  """

  defp free_port do
    {:ok, socket} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(socket)
    :gen_tcp.close(socket)
    port
  end

  defp jwt(key, subject) do
    claims = %{
      "iss" => "juriweb",
      "aud" => "omunculus",
      "sub" => subject,
      "exp" => System.system_time(:second) + 300
    }

    key |> JOSE.JWT.sign(%{"alg" => "RS256"}, claims) |> JOSE.JWS.compact() |> elem(1)
  end

  describe "ServerConfig [auth] admin_subjects" do
    test "parses valid admin_subjects and rejects invalid entries" do
      dir = Fixtures.tmp_dir()
      File.write!(Path.join(dir, "omunculus.toml"), "")
      File.write!(Path.join(dir, "public.pem"), "")

      base = """
      [server]
      host = "127.0.0.1"
      port = 4000
      max_concurrent = 4
      max_queue = 16
      queue_timeout_ms = 30000
      max_connections = 8

      [auth]
      issuer = "juriweb"
      audience = "omunculus"
      algorithm = "RS256"
      public_key = "public.pem"
      """

      path = Path.join(dir, "server.toml")
      File.write!(path, base <> ~s(admin_subjects = ["svc-1", "svc-1", "svc-2"]\n))

      assert {:ok, %ServerConfig{auth: %{admin_subjects: ["svc-1", "svc-2"]}}} =
               ServerConfig.load(path)

      File.write!(path, base <> ~s(admin_subjects = [""]\n))
      assert {:error, {:server, :invalid_auth}} = ServerConfig.load(path)

      File.write!(path, base <> ~s(admin_subjects = "svc-1"\n))
      assert {:error, {:server, :invalid_auth}} = ServerConfig.load(path)
    end
  end

  describe "TCP headless project provisioning" do
    setup do
      dir = Fixtures.tmp_dir()
      Fixtures.install_default(dir)
      seed_cfg = Fixtures.config_path(dir)
      File.write!(seed_cfg, File.read!(seed_cfg) <> "\n" <> @access)

      private_key = JOSE.JWK.generate_key({:rsa, 2048})
      {_fields, public_pem} = JOSE.JWK.to_pem(JOSE.JWK.to_public(private_key))
      File.write!(Path.join(dir, "public.pem"), public_pem)

      port = free_port()
      server_path = Path.join(dir, "server.toml")

      File.write!(server_path, """
      [server]
      host = "127.0.0.1"
      port = #{port}
      max_concurrent = 4
      max_queue = 64
      queue_timeout_ms = 30000
      max_connections = 8

      [auth]
      issuer = "juriweb"
      audience = "omunculus"
      algorithm = "RS256"
      public_key = "public.pem"
      admin_subjects = ["juriweb-service"]

      [projects.seed]
      config = "omunculus.toml"
      """)

      {:ok, server} = Server.start_link(server_path)

      on_exit(fn ->
        try do
          if Process.alive?(server), do: Supervisor.stop(server)
        catch
          :exit, _ -> :ok
        end
      end)

      %{
        dir: dir,
        base_url: "http://127.0.0.1:#{port}",
        service_headers: [{"authorization", "Bearer " <> jwt(private_key, "juriweb-service")}],
        lawyer_headers: [{"authorization", "Bearer " <> jwt(private_key, "lawyer-42")}],
        private_key: private_key
      }
    end

    test "creates a project, edits mcp/agent config, assigns a member, and runs a user conversation over TCP",
         %{
           dir: dir,
           base_url: base_url,
           service_headers: service_headers,
           lawyer_headers: lawyer_headers
         } do
      # Unauthenticated and non-admin callers are refused
      assert Req.get!("#{base_url}/v1/projects/presets", retry: false).status == 401

      assert Req.get!("#{base_url}/v1/projects/presets", headers: lawyer_headers, retry: false).status ==
               404

      assert Req.post!("#{base_url}/v1/projects/create",
               headers: lawyer_headers,
               json: %{id: "denied", path: Path.join(dir, "denied")},
               retry: false
             ).status == 404

      # Service admin lists presets and creates a tenant project over TCP
      presets =
        Req.get!("#{base_url}/v1/projects/presets", headers: service_headers, retry: false)

      assert presets.status == 200
      assert Enum.any?(presets.body["items"], &(&1["name"] == "standard"))

      org_dir = Path.join(dir, "org-1")

      created =
        Req.post!("#{base_url}/v1/projects/create",
          headers: service_headers,
          json: %{id: "org-1", path: org_dir, preset: "default"},
          retry: false
        )

      assert created.status == 201
      assert created.body["id"] == "org-1"
      assert created.body["live"] == true

      # Service admin is automatically the bootstrap admin of org-1 and can configure it via TCP
      cfg_resp =
        Req.get!("#{base_url}/v1/projects/org-1/config?whole=true",
          headers: service_headers,
          retry: false
        )

      assert cfg_resp.status == 200
      revision = cfg_resp.body["revision"]

      # Newly created project includes [auth] store so bot credentials, MCP, and per-agent mcp_secrets
      # can all be configured end-to-end over TCP.
      put_auth =
        Req.put!("#{base_url}/v1/projects/org-1/config/auth/bot_token",
          headers: service_headers,
          json: %{revision: revision, value: %{kind: "api_key", key: "tok-bot-1"}},
          retry: false
        )

      assert put_auth.status == 200

      rev2 =
        Req.get!("#{base_url}/v1/projects/org-1/config", headers: service_headers, retry: false).body[
          "revision"
        ]

      put_mcp =
        Req.put!("#{base_url}/v1/projects/org-1/config/mcp",
          headers: service_headers,
          json: %{
            revision: rev2,
            value: %{
              servers: [
                %{
                  name: "juriweb",
                  url: "https://api.juriweb.example/mcp/advanced",
                  protocol_version: "2025-03-26",
                  headers: %{"Authorization" => "Bearer ${MCP_TOKEN}"},
                  secrets: %{"MCP_TOKEN" => "bot_token"}
                }
              ]
            }
          },
          retry: false
        )

      assert put_mcp.status == 200

      rev3 =
        Req.get!("#{base_url}/v1/projects/org-1/config", headers: service_headers, retry: false).body[
          "revision"
        ]

      put_agent =
        Req.put!("#{base_url}/v1/projects/org-1/config/agents/bot_a",
          headers: service_headers,
          json: %{
            revision: rev3,
            value: %{
              depth: 0,
              model: "fake",
              text: "Juriweb bot A",
              tools: ["done", "reply", "sandbox.network"],
              mcp_secrets: %{"juriweb" => %{"MCP_TOKEN" => "bot_token"}}
            }
          },
          retry: false
        )

      assert put_agent.status == 200

      mcp_section =
        Req.get!("#{base_url}/v1/projects/org-1/config/mcp",
          headers: service_headers,
          retry: false
        )

      assert mcp_section.status == 200
      assert %{"servers" => [%{"name" => "juriweb"}]} = mcp_section.body["items"]["file"]

      # Add end-user lawyer as a member and verify they can create a conversation
      add_member =
        Req.post!("#{base_url}/v1/projects/org-1/members",
          headers: service_headers,
          json: %{issuer: "juriweb", subject: "lawyer-42", role: "admin"},
          retry: false
        )

      assert add_member.status == 200

      conv =
        Req.post!("#{base_url}/v1/projects/org-1/conversations",
          headers: lawyer_headers ++ [{"idempotency-key", "conv-1"}],
          json: %{},
          retry: false
        )

      assert conv.status == 201

      # Verify DELETE /config/mcp removes the mcp table cleanly once no agent references it
      rev4 =
        Req.get!("#{base_url}/v1/projects/org-1/config", headers: service_headers, retry: false).body[
          "revision"
        ]

      assert Req.delete!("#{base_url}/v1/projects/org-1/config/agents/bot_a?revision=#{rev4}",
               headers: service_headers,
               retry: false
             ).status == 200

      rev5 =
        Req.get!("#{base_url}/v1/projects/org-1/config", headers: service_headers, retry: false).body[
          "revision"
        ]

      assert Req.delete!("#{base_url}/v1/projects/org-1/config/mcp?revision=#{rev5}",
               headers: service_headers,
               retry: false
             ).status == 200

      assert Req.get!("#{base_url}/v1/projects/org-1/config/mcp",
               headers: service_headers,
               retry: false
             ).body["items"]["file"] == nil
    end

    test "registers an existing project and bootstraps access over TCP", %{
      dir: dir,
      base_url: base_url,
      service_headers: service_headers,
      lawyer_headers: lawyer_headers
    } do
      ext_dir = Fixtures.tmp_dir()
      Fixtures.install_default(ext_dir)
      ext_cfg = Fixtures.config_path(ext_dir)
      File.write!(ext_cfg, File.read!(ext_cfg) <> "\n" <> @access)

      reg =
        Req.post!("#{base_url}/v1/projects",
          headers: service_headers,
          json: %{id: "ext-org", config: ext_cfg},
          retry: false
        )

      assert reg.status == 201

      boot =
        Req.post!("#{base_url}/v1/projects/ext-org/access/bootstrap",
          headers: service_headers,
          json: %{issuer: "juriweb", subject: "lawyer-42"},
          retry: false
        )

      assert boot.status == 200
      assert boot.body == %{"status" => "bootstrapped"}

      # Second bootstrap returns 422, non-admin gets 404
      assert Req.post!("#{base_url}/v1/projects/ext-org/access/bootstrap",
               headers: service_headers,
               json: %{issuer: "juriweb", subject: "another"},
               retry: false
             ).status == 422

      assert Req.post!("#{base_url}/v1/projects/ext-org/access/bootstrap",
               headers: lawyer_headers,
               json: %{issuer: "juriweb", subject: "lawyer-42"},
               retry: false
             ).status == 404

      # Lawyer-42 can immediately use ext-org
      assert Req.post!("#{base_url}/v1/projects/ext-org/conversations",
               headers: lawyer_headers ++ [{"idempotency-key", "ext-conv-1"}],
               json: %{},
               retry: false
             ).status == 201

      # Verify config reloads cleanly on disk
      assert {:ok, %Config{}} = Config.load(Path.join(dir, "omunculus.toml"))
    end

    test "GET /v1/nodes requires local socket, admin_subjects, or project.manage_config", %{
      base_url: base_url,
      service_headers: service_headers,
      lawyer_headers: lawyer_headers,
      private_key: private_key
    } do
      assert Req.get!("#{base_url}/v1/nodes", retry: false).status == 401

      assert Req.get!("#{base_url}/v1/nodes", headers: service_headers, retry: false).status ==
               200

      assert Req.get!("#{base_url}/v1/nodes", headers: lawyer_headers, retry: false).status == 404

      outsider_headers = [{"authorization", "Bearer " <> jwt(private_key, "outsider")}]

      assert Req.get!("#{base_url}/v1/nodes", headers: outsider_headers, retry: false).status ==
               404
    end
  end

  describe "TCP [server] projects_root confinement" do
    test "confines TCP project creation and registration inside projects_root" do
      dir = Fixtures.tmp_dir()
      root = Path.join(dir, "tenants")
      File.mkdir_p!(root)

      seed_dir = Path.join(dir, "seed")
      File.mkdir_p!(seed_dir)
      Fixtures.install_default(seed_dir)
      seed_cfg = Fixtures.config_path(seed_dir)
      File.write!(seed_cfg, File.read!(seed_cfg) <> "\n" <> @access)

      private_key = JOSE.JWK.generate_key({:rsa, 2048})
      {_fields, public_pem} = JOSE.JWK.to_pem(JOSE.JWK.to_public(private_key))
      File.write!(Path.join(dir, "public.pem"), public_pem)

      port = free_port()
      server_path = Path.join(dir, "server.toml")

      File.write!(server_path, """
      [server]
      host = "127.0.0.1"
      port = #{port}
      projects_root = "#{root}"
      max_concurrent = 4
      max_queue = 64
      queue_timeout_ms = 30000
      max_connections = 8

      [auth]
      issuer = "juriweb"
      audience = "omunculus"
      algorithm = "RS256"
      public_key = "public.pem"
      admin_subjects = ["juriweb-service"]

      [projects.seed]
      config = "seed/omunculus.toml"
      """)

      {:ok, server} = Server.start_link(server_path)

      on_exit(fn ->
        try do
          if Process.alive?(server), do: Supervisor.stop(server)
        catch
          :exit, _ -> :ok
        end
      end)

      base_url = "http://127.0.0.1:#{port}"
      service_headers = [{"authorization", "Bearer " <> jwt(private_key, "juriweb-service")}]

      # Omitting path auto-derives <projects_root>/<id>
      created =
        Req.post!("#{base_url}/v1/projects/create",
          headers: service_headers,
          json: %{id: "office-1", preset: "default"},
          retry: false
        )

      assert created.status == 201
      assert created.body["path"] == Path.join(root, "office-1")

      # Path outside projects_root is refused with 422
      outside =
        Req.post!("#{base_url}/v1/projects/create",
          headers: service_headers,
          json: %{id: "escape", path: Path.join(dir, "outside"), preset: "default"},
          retry: false
        )

      assert outside.status == 422
      assert outside.body["message"] =~ "projects_root"

      # Sibling prefix trap (/tenants-evil vs /tenants) is also refused
      sibling =
        Req.post!("#{base_url}/v1/projects/create",
          headers: service_headers,
          json: %{id: "sibling", path: root <> "-evil/proj", preset: "default"},
          retry: false
        )

      assert sibling.status == 422

      # Registering an existing config outside projects_root is refused
      ext_dir = Fixtures.tmp_dir()
      Fixtures.install_default(ext_dir)
      ext_cfg = Fixtures.config_path(ext_dir)
      File.write!(ext_cfg, File.read!(ext_cfg) <> "\n" <> @access)

      reg_outside =
        Req.post!("#{base_url}/v1/projects",
          headers: service_headers,
          json: %{id: "ext-outside", config: ext_cfg},
          retry: false
        )

      assert reg_outside.status == 422
      assert reg_outside.body["message"] =~ "projects_root"
    end
  end
end
