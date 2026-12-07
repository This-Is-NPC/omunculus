defmodule Omunculus.Server.V1ExpansionTest do
  use ExUnit.Case, async: false

  alias Omunculus.{
    Artifacts,
    Attachments,
    CLI,
    Config,
    Cycle,
    Fixtures,
    Git,
    Project,
    Server
  }

  alias Omunculus.Execution.Resources
  alias Omunculus.Server.{Analytics, Contract, EventStream, OpenAPI, Router, Socket}
  alias Omunculus.Store.{Access, Events, Query}

  @access """
  [access]
  creator_role = "participant"
  bootstrap_role = "admin"

  [access.roles.admin]
  scope = "project"
  capabilities = ["project.manage_access", "project.manage_config", "conversation.create", "conversation.read", "conversation.send", "conversation.comment", "conversation.reply", "conversation.manage_access", "conversation.manage", "job.create", "job.manage", "job.read"]

  [access.roles.participant]
  scope = "conversation"
  capabilities = ["conversation.read", "conversation.send", "conversation.comment", "conversation.reply", "conversation.manage_access"]

  [access.roles.reader]
  scope = "conversation"
  capabilities = ["conversation.read"]

  [access.roles.viewer]
  scope = "project"
  capabilities = ["conversation.read"]
  """

  defmodule DeviceStubPlug do
    @behaviour Plug

    @impl true
    def init(opts), do: opts

    @impl true
    def call(conn, _opts) do
      case {conn.method, conn.request_path} do
        {"POST", "/device"} ->
          body =
            Jason.encode!(%{
              "device_code" => "secret-device-code-xyz",
              "user_code" => "WDJB-MJHT",
              "verification_uri" => "https://example.test/device",
              "verification_uri_complete" => "https://example.test/device?user_code=WDJB-MJHT",
              "interval" => 1,
              "expires_in" => 60
            })

          conn
          |> Plug.Conn.put_resp_content_type("application/json")
          |> Plug.Conn.send_resp(200, body)

        {"POST", "/token"} ->
          body =
            Jason.encode!(%{
              "access_token" => "device-access-token-123",
              "token_type" => "bearer",
              "expires_in" => 3600
            })

          conn
          |> Plug.Conn.put_resp_content_type("application/json")
          |> Plug.Conn.send_resp(200, body)

        _ ->
          Plug.Conn.send_resp(conn, 404, "not found")
      end
    end
  end

  describe "OpenAPI parity and Contract serializers" do
    test "OpenAPI documents all 8 new endpoints with valid local schema references" do
      document =
        Router.openapi_routes()
        |> OpenAPI.document()
        |> Jason.encode!()
        |> Jason.decode!()

      paths = document["paths"]
      schemas = document["components"]["schemas"]

      assert paths["/v1/projects/{project_id}/runs/{run_id}/stop"]["post"]["operationId"] ==
               "stop_run"

      assert paths["/v1/projects/{project_id}/resources"]["get"]["operationId"] ==
               "project_resources"

      assert paths["/v1/projects/{project_id}/works/{work_id}/conflicts"]["get"]["operationId"] ==
               "inspect_work_conflicts"

      assert paths["/v1/projects/{project_id}/works/{work_id}/conflicts/resolve"]["post"][
               "operationId"
             ] == "resolve_work_conflicts"

      assert paths["/v1/projects/{project_id}/works/merge-batch"]["post"]["operationId"] ==
               "merge_works_batch"

      assert paths["/v1/projects/{project_id}/auth/{provider}/device"]["post"]["operationId"] ==
               "start_device_auth"

      assert paths["/v1/nodes"]["get"]["operationId"] == "list_nodes"
      assert paths["/v1/analytics"]["get"]["operationId"] == "get_analytics"

      analytics_params =
        Enum.map(paths["/v1/analytics"]["get"]["parameters"], & &1["name"])

      assert "days" in analytics_params
      assert "project_id" in analytics_params

      assert schemas["Artifact"]["properties"]["retention"]["enum"] == Artifacts.retentions()

      assert schemas["ArtifactVersion"]["properties"]["retention"]["enum"] ==
               Artifacts.retentions()

      for name <- local_references(document) do
        assert Map.has_key?(schemas, name), "missing schema #{name}"
      end
    end

    test "Contract.artifacts includes retention on both artifacts and versions" do
      versions = [
        %{
          "name" => "legacy.md",
          "kind" => "report",
          "version" => 1,
          "media_type" => "text/markdown",
          "bytes" => 10,
          "sha256" => "abc",
          "note" => "v1",
          "at" => "2026-01-01T00:00:00Z",
          "by" => "concierge",
          "work_id" => nil
        },
        %{
          "name" => "scratch.txt",
          "kind" => "note",
          "version" => 1,
          "media_type" => "text/plain",
          "bytes" => 5,
          "sha256" => "def",
          "note" => "tmp",
          "retention" => "temp",
          "at" => "2026-01-01T00:00:00Z",
          "by" => "concierge",
          "work_id" => "w1"
        }
      ]

      assert [
               %{
                 "name" => "legacy.md",
                 "retention" => "saved",
                 "versions" => [%{"version" => 1, "retention" => "saved"}]
               },
               %{
                 "name" => "scratch.txt",
                 "retention" => "temp",
                 "versions" => [%{"version" => 1, "retention" => "temp"}]
               }
             ] = Contract.artifacts(versions)
    end

    test "Contract.nodes redacts secrets and classifies http vs socket nodes" do
      serialized =
        Contract.nodes([
          %{
            id: "remote-a",
            url: "https://node-a.example.com",
            socket: nil,
            token: "raw-secret-123",
            token_env: nil
          },
          %{
            id: "remote-b",
            url: "https://node-b.example.com",
            socket: nil,
            token: nil,
            token_env: "SECRET_TOKEN_VAR"
          },
          %{
            id: "local-peer",
            url: nil,
            socket: "/tmp/peer.sock",
            token: nil,
            token_env: nil
          }
        ])

      assert serialized == [
               %{
                 id: "remote-a",
                 kind: "http",
                 url: "https://node-a.example.com",
                 socket: nil,
                 auth_configured: true
               },
               %{
                 id: "remote-b",
                 kind: "http",
                 url: "https://node-b.example.com",
                 socket: nil,
                 auth_configured: true
               },
               %{
                 id: "local-peer",
                 kind: "socket",
                 url: nil,
                 socket: "/tmp/peer.sock",
                 auth_configured: false
               }
             ]

      encoded = Jason.encode!(serialized)
      refute encoded =~ "raw-secret-123"
      refute encoded =~ "SECRET_TOKEN_VAR"
      refute encoded =~ "token_env"
    end
  end

  describe "HTTP v1 expansion endpoints, RBAC, and device auth" do
    test "stop run, project resources, nodes redaction, and device auth work with RBAC" do
      device_port = free_port()

      _stub =
        start_supervised!(
          {Bandit,
           plug: DeviceStubPlug, ip: {127, 0, 0, 1}, port: device_port, startup_log: false}
        )

      dir = Fixtures.tmp_dir()
      Fixtures.install_default(dir)
      project_path = Fixtures.config_path(dir)

      device_toml = """

      [auth]
      store = ".auth.json"

      [auth.mock_device]
      kind = "oauth-device"
      device_url = "http://127.0.0.1:#{device_port}/device"
      token_url = "http://127.0.0.1:#{device_port}/token"
      client_id = "test-client"
      """

      File.write!(project_path, File.read!(project_path) <> "\n" <> @access <> device_toml)

      bootstrap_admin!(project_path, dir)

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
      max_connections = 4

      [auth]
      issuer = "test"
      audience = "omunculus"
      algorithm = "RS256"
      public_key = "public.pem"

      [projects.alpha]
      config = "omunculus.toml"

      [[nodes]]
      id = "gpu-node"
      url = "https://gpu.example.test"
      token = "top-secret-bearer-token"

      [[nodes]]
      id = "peer-sock"
      socket = "peer.sock"
      """)

      server = start_server!(server_path)

      on_exit(fn ->
        try do
          if Process.alive?(server), do: Supervisor.stop(server)
        catch
          :exit, _ -> :ok
        end
      end)

      admin_h = auth(token(private_key, "admin"))
      viewer_h = auth(token(private_key, "viewer"))
      outsider_h = auth(token(private_key, "outsider"))
      base = "http://127.0.0.1:#{port}/v1/projects/alpha"

      # Add project viewer
      assert Req.post!(base <> "/members",
               headers: admin_h,
               json: %{issuer: "test", subject: "viewer", role: "viewer"}
             ).status == 200

      # 1. GET /v1/nodes (unauthenticated rejected, authenticated redacts secrets)
      assert Req.get!("http://127.0.0.1:#{port}/v1/nodes", retry: false).status == 401

      nodes_resp = Req.get!("http://127.0.0.1:#{port}/v1/nodes", headers: admin_h, retry: false)
      assert nodes_resp.status == 200
      assert length(nodes_resp.body["items"]) == 2
      raw_nodes = Jason.encode!(nodes_resp.body)
      refute raw_nodes =~ "top-secret-bearer-token"

      assert [
               %{
                 "id" => "gpu-node",
                 "kind" => "http",
                 "url" => "https://gpu.example.test",
                 "socket" => nil,
                 "auth_configured" => true
               },
               %{
                 "id" => "peer-sock",
                 "kind" => "socket",
                 "url" => nil,
                 "socket" => socket_path,
                 "auth_configured" => false
               }
             ] = nodes_resp.body["items"]

      assert String.ends_with?(socket_path, "peer.sock")

      # Also verify GET /v1/nodes on local Unix socket
      {:ok, cfg} = Config.load(project_path)
      local_socket = Socket.path(cfg.store.path)

      local_nodes =
        Req.get!("http://localhost/v1/nodes", unix_socket: local_socket, retry: false)

      assert local_nodes.status == 200
      assert length(local_nodes.body["items"]) == 2

      # 2. GET /v1/projects/:id/resources
      res_key = {:test_v1_expansion, System.unique_integer([:positive])}
      os_pid = String.to_integer(System.pid())
      :ok = Resources.register(res_key, os_pid, %{project_id: "alpha", run_id: "r-res"})
      on_exit(fn -> Resources.unregister(res_key) end)

      assert Req.get!(base <> "/resources", headers: outsider_h, retry: false).status == 403

      res_viewer = Req.get!(base <> "/resources", headers: viewer_h, retry: false)
      assert res_viewer.status == 200
      assert res_viewer.body["active_processes"] >= 1
      assert is_integer(res_viewer.body["rss_bytes"])
      assert is_integer(res_viewer.body["peak_rss_bytes"])
      assert is_integer(res_viewer.body["cpu_ms"])

      assert Enum.any?(
               res_viewer.body["runs"],
               &(&1["run_id"] == "r-res" and &1["status"] == "active")
             )

      # 3. POST /v1/projects/:id/runs/:run_id/stop
      conv_id =
        Req.post!(base <> "/conversations",
          headers: [{"idempotency-key", "stop-conv"} | admin_h],
          json: %{}
        ).body["id"]

      proj = Server.Project.project("alpha")

      run_id =
        Fixtures.insert(proj.conn, :runs, %{
          conversation_id: conv_id,
          agent: "concierge",
          status: "open",
          started_at: Events.now()
        })

      run_pid =
        spawn(fn ->
          receive do
            :never -> :ok
          end
        end)

      :ok = Cycle.register_run(proj.cycle, run_id, run_pid)

      # Viewer lacks send/manage capability -> 403 and process stays alive
      denied_stop =
        Req.post!(base <> "/runs/#{run_id}/stop", headers: viewer_h, json: %{}, retry: false)

      assert denied_stop.status == 403
      assert Process.alive?(run_pid)

      # Admin stops run -> 200 %{"stopped" => true, "run_id" => run_id}
      stopped =
        Req.post!(base <> "/runs/#{run_id}/stop", headers: admin_h, json: %{}, retry: false)

      assert stopped.status == 200
      assert stopped.body == %{"stopped" => true, "run_id" => run_id}
      refute Process.alive?(run_pid)

      # Stopping again -> 404
      assert Req.post!(base <> "/runs/#{run_id}/stop", headers: admin_h, json: %{}, retry: false).status ==
               404

      # 4. POST /v1/projects/:id/auth/:provider/device
      assert Req.post!(base <> "/auth/mock_device/device",
               headers: viewer_h,
               json: %{},
               retry: false
             ).status == 403

      assert Req.post!(base <> "/auth/unknown_provider/device",
               headers: admin_h,
               json: %{},
               retry: false
             ).status == 404

      :ok = Server.Project.subscribe("alpha")

      device_resp =
        Req.post!(base <> "/auth/mock_device/device",
          headers: admin_h,
          json: %{},
          retry: false
        )

      assert device_resp.status == 200

      assert device_resp.body == %{
               "provider" => "mock_device",
               "user_code" => "WDJB-MJHT",
               "verification_uri" => "https://example.test/device",
               "verification_uri_complete" => "https://example.test/device?user_code=WDJB-MJHT",
               "interval" => 1,
               "expires_in" => 60
             }

      refute Map.has_key?(device_resp.body, "device_code")

      assert_receive {:store, _owner,
                      {:device_auth,
                       %{
                         provider: "mock_device",
                         status: "authorized",
                         user_code: "WDJB-MJHT"
                       }}},
                     5_000

      auth_store = Path.join(dir, ".auth.json")
      assert File.regular?(auth_store)
      stored = auth_store |> File.read!() |> Jason.decode!()
      assert stored["mock_device"]["access"] == "device-access-token-123"
    end
  end

  describe "worktree conflict inspection, resolution, and batch merge endpoints" do
    test "inspect conflicts, merge-batch, and resolve conflicts enforce RBAC and work cleanly" do
      dir = Fixtures.tmp_dir()
      repo = Path.join(dir, "repo")
      File.mkdir_p!(repo)
      init_git_repo!(repo)

      Fixtures.write_config(
        dir,
        """
        [workspaces.main]
        root = #{Jason.encode!(repo)}

        [policy]
        workspace = "main"

        [agents.concierge]
        depth = 0
        text = "concierge"
        tools = ["end"]

        [store]
        path = ".omunculus/store.sqlite3"
        """ <> "\n" <> @access
      )

      project_path = Fixtures.config_path(dir)
      bootstrap_admin!(project_path, dir)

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
      max_connections = 4

      [auth]
      issuer = "test"
      audience = "omunculus"
      algorithm = "RS256"
      public_key = "public.pem"

      [projects.gitproj]
      config = "omunculus.toml"
      """)

      server = start_server!(server_path)

      on_exit(fn ->
        try do
          if Process.alive?(server), do: Supervisor.stop(server)
        catch
          :exit, _ -> :ok
        end
      end)

      admin_h = auth(token(private_key, "admin"))
      reader_h = auth(token(private_key, "reader"))
      outsider_h = auth(token(private_key, "outsider"))
      base = "http://127.0.0.1:#{port}/v1/projects/gitproj"

      conv_id =
        Req.post!(base <> "/conversations",
          headers: [{"idempotency-key", "git-conv"} | admin_h],
          json: %{}
        ).body["id"]

      assert Req.post!(base <> "/conversations/#{conv_id}/members",
               headers: admin_h,
               json: %{issuer: "test", subject: "reader", role: "reader"}
             ).status == 200

      proj = Server.Project.project("gitproj")

      work_clean =
        Fixtures.insert(proj.conn, :works, %{
          conversation_id: conv_id,
          workspace: "main",
          title: "clean work",
          state: "done"
        })

      work_conflict =
        Fixtures.insert(proj.conn, :works, %{
          conversation_id: conv_id,
          workspace: "main",
          title: "conflicting work",
          state: "done"
        })

      # Create clean branch modifying clean.txt
      git!(repo, ["checkout", "-b", "work/#{work_clean}"])
      File.write!(Path.join(repo, "clean.txt"), "clean branch content\n")
      git!(repo, ["add", "clean.txt"])
      git!(repo, ["commit", "-m", "clean change"])

      # Create conflicting branch modifying shared.txt
      git!(repo, ["checkout", "main"])
      git!(repo, ["checkout", "-b", "work/#{work_conflict}"])
      File.write!(Path.join(repo, "shared.txt"), "incoming line\n")
      git!(repo, ["add", "shared.txt"])
      git!(repo, ["commit", "-m", "incoming change"])

      # Advance main on shared.txt to create a real conflict
      git!(repo, ["checkout", "main"])
      File.write!(Path.join(repo, "shared.txt"), "current line\n")
      git!(repo, ["add", "shared.txt"])
      git!(repo, ["commit", "-m", "main change"])

      # GET conflicts: reader allowed, outsider denied (403), unknown work -> 404
      assert Req.get!(base <> "/works/#{work_conflict}/conflicts",
               headers: outsider_h,
               retry: false
             ).status == 403

      assert Req.get!(base <> "/works/does-not-exist/conflicts",
               headers: admin_h,
               retry: false
             ).status == 404

      inspect_resp =
        Req.get!(base <> "/works/#{work_conflict}/conflicts",
          headers: reader_h,
          retry: false
        )

      assert inspect_resp.status == 200
      assert inspect_resp.body["work_id"] == work_conflict
      assert inspect_resp.body["branch"] == "work/#{work_conflict}"
      assert is_binary(inspect_resp.body["base"])
      assert inspect_resp.body["conflicted"] == true

      assert [
               %{
                 "path" => "shared.txt",
                 "hunks" => [
                   %{
                     "index" => 0,
                     "current" => "current line",
                     "incoming" => "incoming line",
                     "raw" => raw
                   }
                 ]
               }
             ] = inspect_resp.body["files"]

      assert raw =~ "<<<<<<<"

      # POST merge-batch: reader denied (403), invalid payload -> 400
      assert Req.post!(base <> "/works/merge-batch",
               headers: reader_h,
               json: %{work_ids: [work_clean]},
               retry: false
             ).status == 403

      assert Req.post!(base <> "/works/merge-batch",
               headers: admin_h,
               json: %{work_ids: []},
               retry: false
             ).status == 400

      batch_resp =
        Req.post!(base <> "/works/merge-batch",
          headers: admin_h,
          json: %{work_ids: [work_clean, work_conflict], stop_on_conflict: false},
          retry: false
        )

      assert batch_resp.status == 200
      assert batch_resp.body["merged"] == [work_clean]

      assert batch_resp.body["conflicts"] == [
               %{"work_id" => work_conflict, "paths" => ["shared.txt"]}
             ]

      assert batch_resp.body["errors"] == []
      assert File.read!(Path.join(repo, "clean.txt")) == "clean branch content\n"

      # POST conflicts/resolve: reader denied (403)
      assert Req.post!(base <> "/works/#{work_conflict}/conflicts/resolve",
               headers: reader_h,
               json: %{resolutions: %{"shared.txt" => "incoming"}},
               retry: false
             ).status == 403

      # Abort returns 200 with aborted: true and leaves repo clean
      abort_resp =
        Req.post!(base <> "/works/#{work_conflict}/conflicts/resolve",
          headers: admin_h,
          json: %{resolutions: "abort"},
          retry: false
        )

      assert abort_resp.status == 200

      assert abort_resp.body == %{
               "work_id" => work_conflict,
               "commit" => nil,
               "resolved_files" => [],
               "aborted" => true
             }

      # Resolve with incoming strategy commits cleanly
      resolve_resp =
        Req.post!(base <> "/works/#{work_conflict}/conflicts/resolve",
          headers: admin_h,
          json: %{resolutions: %{"shared.txt" => "incoming"}},
          retry: false
        )

      assert resolve_resp.status == 200
      assert resolve_resp.body["work_id"] == work_conflict
      assert is_binary(resolve_resp.body["commit"])
      assert resolve_resp.body["resolved_files"] == ["shared.txt"]
      assert resolve_resp.body["aborted"] == false
      assert File.read!(Path.join(repo, "shared.txt")) == "incoming line\n"
    end
  end

  describe "cross-project analytics aggregation and /v1/analytics" do
    test "aggregates metrics across projects, filters by days/project_id, respects RBAC, and skips closed stores" do
      now = DateTime.utc_now() |> DateTime.truncate(:second)
      today_iso = DateTime.to_iso8601(now)
      old_iso = now |> DateTime.add(-15 * 86_400, :second) |> DateTime.to_iso8601()

      dir_a = Fixtures.tmp_dir()
      Fixtures.install_default(dir_a)
      path_a = Fixtures.config_path(dir_a)
      File.write!(path_a, File.read!(path_a) <> "\n" <> @access)
      bootstrap_admin!(path_a, dir_a)

      dir_b = Fixtures.tmp_dir()
      Fixtures.install_default(dir_b)
      path_b = Fixtures.config_path(dir_b)
      File.write!(path_b, File.read!(path_b) <> "\n" <> @access)
      bootstrap_admin!(path_b, dir_b)

      # Seed project alpha (two conversations: shared with reader, hidden from reader)
      admin_p = %{issuer: "test", subject: "admin"}
      reader_p = %{issuer: "test", subject: "reader"}

      proj_a = Fixtures.open_project(dir_a)
      {:ok, %{id: conv_shared}} = Access.create_conversation(proj_a, admin_p)
      {:ok, %{id: conv_hidden}} = Access.create_conversation(proj_a, admin_p)
      :ok = Access.put_member(proj_a, admin_p, reader_p, "reader", conv_shared)

      work_shared =
        Fixtures.insert(proj_a.conn, :works, %{
          conversation_id: conv_shared,
          assignee: "concierge",
          state: "done",
          created_at: today_iso
        })

      run_shared =
        Fixtures.insert(proj_a.conn, :runs, %{
          conversation_id: conv_shared,
          work_id: work_shared,
          agent: "concierge",
          status: "done",
          started_at: today_iso
        })

      insert_event!(proj_a.conn, %{
        type: "model",
        conversation_id: conv_shared,
        run_id: run_shared,
        work_id: work_shared,
        at: today_iso,
        body:
          Jason.encode!(%{
            "model" => "claude-sonnet-4",
            "usage" => %{
              "input_tokens" => 600,
              "cache_read_input_tokens" => 400,
              "output_tokens" => 200,
              "cost" => 0.25
            }
          })
      })

      insert_event!(proj_a.conn, %{
        type: "artifact",
        conversation_id: conv_shared,
        work_id: work_shared,
        at: today_iso,
        body:
          Jason.encode!(%{
            "name" => "summary.md",
            "kind" => "report",
            "version" => 1,
            "media_type" => "text/markdown",
            "bytes" => 42,
            "sha256" => "sha-saved",
            "retention" => "saved"
          })
      })

      insert_event!(proj_a.conn, %{
        type: "tool",
        conversation_id: conv_shared,
        run_id: run_shared,
        work_id: work_shared,
        at: today_iso,
        body:
          Jason.encode!(%{
            "name" => "write",
            "changes" => %{
              "before" => "t0",
              "after" => "t1",
              "files" => [%{"path" => "a.ex", "op" => "M", "added" => 12, "deleted" => 3}]
            }
          })
      })

      # Hidden conversation in alpha with an older (15d ago) run & temp artifact
      run_hidden =
        Fixtures.insert(proj_a.conn, :runs, %{
          conversation_id: conv_hidden,
          agent: "concierge",
          status: "done",
          started_at: old_iso
        })

      insert_event!(proj_a.conn, %{
        type: "model",
        conversation_id: conv_hidden,
        run_id: run_hidden,
        at: old_iso,
        body:
          Jason.encode!(%{
            "model" => "claude-sonnet-4",
            "usage" => %{
              "input_tokens" => 500,
              "output_tokens" => 100,
              "cost" => 1.50
            }
          })
      })

      insert_event!(proj_a.conn, %{
        type: "artifact",
        conversation_id: conv_hidden,
        at: today_iso,
        body:
          Jason.encode!(%{
            "name" => "scratch.log",
            "kind" => "log",
            "version" => 1,
            "media_type" => "text/plain",
            "bytes" => 12,
            "sha256" => "sha-temp",
            "retention" => "temp"
          })
      })

      Project.close(proj_a)

      # Seed project beta
      proj_b = Fixtures.open_project(dir_b)
      {:ok, %{id: conv_b}} = Access.create_conversation(proj_b, admin_p)

      run_b =
        Fixtures.insert(proj_b.conn, :runs, %{
          conversation_id: conv_b,
          agent: "concierge",
          status: "done",
          started_at: today_iso
        })

      insert_event!(proj_b.conn, %{
        type: "model",
        conversation_id: conv_b,
        run_id: run_b,
        at: today_iso,
        body:
          Jason.encode!(%{
            "model" => "gpt-5",
            "usage" => %{
              "prompt_tokens" => 1000,
              "completion_tokens" => 300,
              "cost" => 0.75
            }
          })
      })

      Project.close(proj_b)

      # Verify Analytics.aggregate/2 safely skips a closed/unreachable project handle
      closed_dir = Fixtures.tmp_dir()
      Fixtures.install_default(closed_dir)
      closed_proj = Fixtures.open_project(closed_dir)
      Project.close(closed_proj)

      live_b = Fixtures.open_project(dir_b)
      direct = Analytics.aggregate([{"closed", closed_proj}, {"beta", live_b}])
      assert direct.totals.runs == 1
      assert direct.totals.spend_usd == 0.75
      assert Enum.map(direct.top_projects, & &1.project_id) == ["beta"]
      Project.close(live_b)

      # Start HTTP server with both alpha and beta
      private_key = JOSE.JWK.generate_key({:rsa, 2048})
      {_fields, public_pem} = JOSE.JWK.to_pem(JOSE.JWK.to_public(private_key))
      File.write!(Path.join(dir_a, "public.pem"), public_pem)

      port = free_port()
      server_path = Path.join(dir_a, "server.toml")

      File.write!(server_path, """
      [server]
      host = "127.0.0.1"
      port = #{port}
      max_concurrent = 4
      max_queue = 64
      queue_timeout_ms = 30000
      max_connections = 4

      [auth]
      issuer = "test"
      audience = "omunculus"
      algorithm = "RS256"
      public_key = "public.pem"

      [projects.alpha]
      config = "omunculus.toml"

      [projects.beta]
      config = #{Jason.encode!(path_b)}
      """)

      server = start_server!(server_path)

      on_exit(fn ->
        try do
          if Process.alive?(server), do: Supervisor.stop(server)
        catch
          :exit, _ -> :ok
        end
      end)

      admin_h = auth(token(private_key, "admin"))
      reader_h = auth(token(private_key, "reader"))
      outsider_h = auth(token(private_key, "outsider"))
      url = "http://127.0.0.1:#{port}/v1/analytics"

      # Unauthenticated -> 401; invalid days -> 400
      assert Req.get!(url, retry: false).status == 401
      assert Req.get!(url <> "?days=0", headers: admin_h, retry: false).status == 400
      assert Req.get!(url <> "?days=abc", headers: admin_h, retry: false).status == 400

      # Admin sees all-time totals across alpha + beta
      all = Req.get!(url, headers: admin_h, retry: false)
      assert all.status == 200
      totals = all.body["totals"]
      assert totals["runs"] == 3
      assert totals["works"] == 1
      assert totals["done_works"] == 1
      assert totals["artifacts"] == 2
      assert totals["saved_artifacts"] == 1
      assert totals["temp_artifacts"] == 1
      assert totals["commits"] == 1
      assert totals["lines_added"] == 12
      assert totals["lines_removed"] == 3
      assert_in_delta totals["spend_usd"], 2.5, 0.0001
      assert totals["cache_read_tokens"] == 400
      assert length(all.body["top_projects"]) == 2
      assert length(all.body["resources"]) == 2
      assert Enum.any?(all.body["top_models"], &(&1["provider"] == "claude-sonnet-4"))
      assert Enum.any?(all.body["top_models"], &(&1["provider"] == "gpt-5"))

      # ?days=7 excludes the 15-day-old run/spend and returns 7 daily buckets
      week = Req.get!(url <> "?days=7", headers: admin_h, retry: false)
      assert week.status == 200
      assert week.body["totals"]["runs"] == 2
      assert_in_delta week.body["totals"]["spend_usd"], 1.0, 0.0001
      assert length(week.body["daily"]) == 7

      # ?project_id=beta scopes only to beta
      beta_only = Req.get!(url <> "?project_id=beta", headers: admin_h, retry: false)
      assert beta_only.status == 200
      assert beta_only.body["totals"]["runs"] == 1
      assert_in_delta beta_only.body["totals"]["spend_usd"], 0.75, 0.0001
      assert Enum.map(beta_only.body["top_projects"], & &1["project_id"]) == ["beta"]

      # Reader only sees their readable conversation in alpha (never beta or hidden conv)
      reader_view = Req.get!(url, headers: reader_h, retry: false)
      assert reader_view.status == 200
      assert reader_view.body["totals"]["runs"] == 1
      assert reader_view.body["totals"]["artifacts"] == 1
      assert reader_view.body["totals"]["saved_artifacts"] == 1
      assert reader_view.body["totals"]["temp_artifacts"] == 0
      assert_in_delta reader_view.body["totals"]["spend_usd"], 0.25, 0.0001
      assert Enum.map(reader_view.body["top_projects"], & &1["project_id"]) == ["alpha"]

      # Outsider sees empty zeroed analytics
      outsider_view = Req.get!(url, headers: outsider_h, retry: false)
      assert outsider_view.status == 200
      assert outsider_view.body["totals"]["runs"] == 0
      assert outsider_view.body["top_projects"] == []
    end
  end

  describe "EventStream forwarding and Server.Project artifact GC" do
    test "EventStream forwards device_auth, budget_warning, and ignores unknown messages without dropping" do
      state = %{
        project: "alpha",
        principal: %{issuer: "local", subject: "1000"},
        conversation_id: nil,
        cursor: 0,
        readable: ["conv-1"],
        stream_key: "test"
      }

      assert {:push, {:text, raw_device}, ^state} =
               EventStream.handle_info(
                 {:store, self(),
                  {:device_auth, %{provider: "github", status: "authorized", user_code: "ABCD"}}},
                 state
               )

      device_frame = Jason.decode!(raw_device)
      assert device_frame["type"] == "device_auth"
      assert device_frame["project"] == "alpha"
      assert device_frame["body"]["status"] == "authorized"

      assert {:push, {:text, raw_budget}, ^state} =
               EventStream.handle_info(
                 {:store, self(),
                  {:budget_warning,
                   %{conversation_id: "conv-1", spent_usd: 8.5, limit_usd: 10.0, warn_pct: 80}}},
                 state
               )

      budget_frame = Jason.decode!(raw_budget)
      assert budget_frame["type"] == "budget_warning"
      assert budget_frame["body"]["spent_usd"] == 8.5

      # Unknown pubsub announcement does not drop the connection
      assert {:ok, ^state} =
               EventStream.handle_info({:store, self(), {:future_notice, %{}}}, state)

      # Cancelled end-run event serializes cleanly
      cancelled_event = %{
        sequence: 9,
        conversation_id: "conv-1",
        type: "end-run",
        at: "2026-01-01T00:00:00Z",
        actor_kind: "harness",
        actor_id: nil,
        run_id: "run-1",
        work_id: nil,
        request_id: nil,
        released_by: nil,
        inbox_id: nil,
        prompt_id: nil,
        comment_id: nil,
        body: Jason.encode!(%{"cancelled" => true, "reason" => "stopped_by_user"})
      }

      encoded = Contract.event("alpha", cancelled_event)
      assert encoded.type == "end-run"
      assert encoded.body == %{"cancelled" => true, "reason" => "stopped_by_user"}
    end

    test "Server.Project handles :gc_artifacts and sweeps expired temp blobs without crashing" do
      dir = Fixtures.tmp_dir()
      attachments_dir = Path.join(dir, ".omunculus/attachments")

      Fixtures.write_config(
        dir,
        """
        [agents.concierge]
        depth = 0
        text = "concierge"
        tools = ["end"]

        [store]
        path = ".omunculus/store.sqlite3"
        attachments = #{Jason.encode!(attachments_dir)}
        attachment_bytes = 1048576
        temp_ttl_days = 1
        """ <> "\n" <> @access
      )

      project_path = Fixtures.config_path(dir)
      {:ok, config} = Config.load(project_path)

      project = Fixtures.open_project(dir)
      {:ok, meta} = Attachments.put(config.store, "tmp.txt", "text/plain", "ephemeral bytes")
      {:ok, blob_path} = Attachments.path(config.store, meta["sha256"])
      assert File.regular?(blob_path)

      expired_at =
        DateTime.utc_now() |> DateTime.add(-3 * 86_400, :second) |> DateTime.to_iso8601()

      insert_event!(project.conn, %{
        type: "artifact",
        at: expired_at,
        body:
          Jason.encode!(
            Map.merge(meta, %{
              "kind" => "note",
              "version" => 1,
              "retention" => "temp"
            })
          )
      })

      Project.close(project)

      server_path = Path.join(dir, "server.toml")

      File.write!(server_path, """
      [server]
      max_concurrent = 4
      max_queue = 64
      queue_timeout_ms = 30000
      max_connections = 4

      [projects.gcproj]
      config = "omunculus.toml"
      """)

      server = start_server!(server_path)

      on_exit(fn ->
        try do
          if Process.alive?(server), do: Supervisor.stop(server)
        catch
          :exit, _ -> :ok
        end
      end)

      [{pid, _project}] = Registry.lookup(Omunculus.Server.Registry, "gcproj")
      send(pid, :gc_artifacts)

      # Synchronize with the GenServer mailbox via :sys.get_state/1
      _state = :sys.get_state(pid)
      assert Process.alive?(pid)
      refute File.exists?(blob_path)
    end
  end

  # --- Helpers ---

  defp insert_event!(conn, attrs) do
    {:ok, %{max: max}} = Query.one(conn, "SELECT COALESCE(MAX(sequence), 0) AS max FROM events")

    row =
      %{
        id: Omunculus.Id.new(),
        sequence: max + 1,
        type: "comment",
        actor_kind: "harness",
        body: "{}",
        at: Events.now()
      }
      |> Map.merge(attrs)

    :ok = Query.insert(conn, :events, row)
    row.id
  end

  defp bootstrap_admin!(project_path, dir) do
    assert {:ok, "access bootstrapped"} =
             CLI.run(
               [
                 "--config",
                 project_path,
                 "access",
                 "bootstrap",
                 "--issuer",
                 "test",
                 "--subject",
                 "admin"
               ],
               dir
             )
  end

  defp start_server!(server_path) do
    {:ok, server} = Server.start_link(server_path)
    server
  end

  defp token(key, subject) do
    claims = %{
      "iss" => "test",
      "aud" => "omunculus",
      "sub" => subject,
      "exp" => System.system_time(:second) + 300
    }

    key
    |> JOSE.JWT.sign(%{"alg" => "RS256"}, claims)
    |> JOSE.JWS.compact()
    |> elem(1)
  end

  defp auth(jwt), do: [{"authorization", "Bearer " <> jwt}]

  defp free_port do
    {:ok, socket} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(socket)
    :gen_tcp.close(socket)
    port
  end

  defp init_git_repo!(repo) do
    git!(repo, ["init", "-b", "main"])
    git!(repo, ["config", "user.email", "test@example.com"])
    git!(repo, ["config", "user.name", "Test User"])
    git!(repo, ["config", "commit.gpgsign", "false"])
    File.write!(Path.join(repo, "shared.txt"), "base line\n")
    git!(repo, ["add", "shared.txt"])
    git!(repo, ["commit", "-m", "initial commit"])
  end

  defp git!(repo, args) do
    assert {:ok, out} = Git.run(args, repo)
    out
  end

  defp local_references(%{"$ref" => "#/components/schemas/" <> name} = map),
    do: [name | nested_references(Map.delete(map, "$ref"))]

  defp local_references(map) when is_map(map), do: nested_references(map)
  defp local_references(list) when is_list(list), do: Enum.flat_map(list, &local_references/1)
  defp local_references(_), do: []

  defp nested_references(map), do: map |> Map.values() |> Enum.flat_map(&local_references/1)
end
