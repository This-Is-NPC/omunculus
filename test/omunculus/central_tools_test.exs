defmodule Omunculus.CentralToolsTest do
  use ExUnit.Case, async: false

  alias Omunculus.{Config, EphemeralSecrets, Fixtures, Id, Operations, Project, Server, Store}
  alias Omunculus.Server.{OpenAPI, Router}
  alias Omunculus.Store.{Access, Events, Query}
  alias Omunculus.Tool.Catalog
  alias Omunculus.Tools.{ProjectDispatch, ServerProject, SshKey}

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
  """

  defmodule RemoteNodeStubPlug do
    @behaviour Plug

    @impl true
    def init(opts), do: opts

    @impl true
    def call(conn, opts) do
      parent = Keyword.fetch!(opts, :parent)
      expected_token = Keyword.fetch!(opts, :token)
      {:ok, raw_body, conn} = Plug.Conn.read_body(conn)
      body = if raw_body == "", do: %{}, else: Jason.decode!(raw_body)
      auth = Plug.Conn.get_req_header(conn, "authorization")
      send(parent, {:remote_request, conn.method, conn.request_path, auth, body})

      cond do
        auth != ["Bearer " <> expected_token] ->
          json_resp(conn, 401, %{error: "unauthorized"})

        conn.method == "GET" and conn.request_path == "/v1/projects/worker/conversations" ->
          json_resp(conn, 200, %{items: []})

        conn.method == "POST" and conn.request_path == "/v1/projects/worker/conversations" ->
          json_resp(conn, 201, %{id: "remote-conv-1", cursor: "AAAAAAAAAAE"})

        conn.method == "POST" and
            conn.request_path == "/v1/projects/worker/conversations/remote-conv-1/messages" ->
          json_resp(conn, 202, %{status: "accepted", cursor: "AAAAAAAAAAI"})

        conn.method == "GET" and
            conn.request_path == "/v1/projects/worker/conversations/remote-conv-1/snapshot" ->
          json_resp(conn, 200, %{
            runs: [
              %{
                id: "run-r1",
                agent: "concierge",
                status: "done",
                work_id: nil,
                started_at: "2026-01-01T00:00:00Z",
                finished_at: "2026-01-01T00:00:01Z"
              }
            ],
            works: [],
            requests: []
          })

        conn.method == "GET" and
            conn.request_path == "/v1/projects/worker/conversations/remote-conv-1/events" ->
          json_resp(conn, 200, %{
            events: [
              %{
                type: "model",
                body: %{"content" => "Remote worker completed task"}
              }
            ]
          })

        true ->
          json_resp(conn, 404, %{error: "not_found"})
      end
    end

    defp json_resp(conn, status, payload) do
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(status, Jason.encode!(payload))
    end
  end

  describe "builtin tool catalog" do
    test "discovers server_project, ssh_key, and project_dispatch manifests" do
      catalog = Catalog.unconfigured()

      assert catalog["server_project"].module == "Omunculus.Tools.ServerProject"
      assert catalog["ssh_key"].module == "Omunculus.Tools.SshKey"
      assert catalog["project_dispatch"].module == "Omunculus.Tools.ProjectDispatch"
    end
  end

  describe "Omunculus.Tools.SshKey" do
    test "generates Ed25519 key with 0600 permissions, never leaks private key, refuses overwrite, and lists it" do
      dir = Fixtures.tmp_dir()
      ssh_dir = Path.join(dir, "ssh")

      assert %{"ok" => true, "output" => empty_json} =
               SshKey.run(%{args: %{"action" => "list", "ssh_dir" => ssh_dir}})

      assert Jason.decode!(empty_json) == []

      assert %{"ok" => true, "output" => gen_json} =
               SshKey.run(%{
                 args: %{
                   "action" => "generate",
                   "ssh_dir" => ssh_dir,
                   "name" => "id_ed25519_deploy",
                   "comment" => "test-deploy"
                 }
               })

      generated = Jason.decode!(gen_json)
      key_path = Path.join(ssh_dir, "id_ed25519_deploy")
      pub_path = key_path <> ".pub"

      assert generated["name"] == "id_ed25519_deploy"
      assert generated["key_path"] == key_path
      assert generated["public_key_path"] == pub_path
      assert String.starts_with?(generated["public_key"], "ssh-ed25519 ")
      assert String.contains?(generated["public_key"], "test-deploy")
      assert is_binary(generated["fingerprint"]) and generated["fingerprint"] != ""

      # Verify file permissions: 0700 dir, 0600 private key, 0644 public key.
      assert Bitwise.band(File.stat!(ssh_dir).mode, 0o777) == 0o700
      assert Bitwise.band(File.stat!(key_path).mode, 0o777) == 0o600
      assert Bitwise.band(File.stat!(pub_path).mode, 0o777) == 0o644

      # Verify private key content NEVER appears in tool output.
      private_key_bytes = File.read!(key_path)
      assert private_key_bytes =~ "BEGIN OPENSSH PRIVATE KEY"
      refute gen_json =~ "BEGIN OPENSSH PRIVATE KEY"
      refute gen_json =~ private_key_bytes

      # Refuses overwrite.
      assert %{"ok" => false, "output" => err} =
               SshKey.run(%{
                 args: %{
                   "action" => "generate",
                   "ssh_dir" => ssh_dir,
                   "name" => "id_ed25519_deploy"
                 }
               })

      assert err =~ "already exists"

      # Lists generated key without leaking private key.
      assert %{"ok" => true, "output" => list_json} =
               SshKey.run(%{args: %{"action" => "list", "ssh_dir" => ssh_dir}})

      refute list_json =~ "BEGIN OPENSSH PRIVATE KEY"
      refute list_json =~ private_key_bytes

      assert [
               %{
                 "name" => "id_ed25519_deploy",
                 "public_key_path" => ^pub_path,
                 "public_key" => pub_key,
                 "fingerprint" => fp
               }
             ] = Jason.decode!(list_json)

      assert pub_key == generated["public_key"]
      assert fp == generated["fingerprint"]
    end

    test "rejects invalid key names" do
      dir = Fixtures.tmp_dir()

      assert %{"ok" => false} =
               SshKey.run(%{
                 args: %{"action" => "generate", "ssh_dir" => dir, "name" => "../escape"}
               })
    end
  end

  describe "Omunculus.Tools.ServerProject" do
    test "creates a preset project with [access], registers in server.toml, lists it, and refuses duplicates/overwrites" do
      dir = Fixtures.tmp_dir()
      server_toml = Path.join(dir, "server.toml")

      File.write!(server_toml, """
      [server]
      max_concurrent = 4
      max_queue = 16
      queue_timeout_ms = 30000
      max_connections = 16

      [[nodes]]
      id = "gpu-box"
      url = "https://gpu.example.test:4000"
      token = "top-secret-node-token"
      """)

      proj_dir = Path.join(dir, "my-app")

      assert %{"ok" => true, "output" => create_json} =
               ServerProject.run(%{
                 args: %{
                   "action" => "create",
                   "server_config" => server_toml,
                   "id" => "my-app",
                   "path" => proj_dir,
                   "preset" => "standard",
                   "git_init" => true,
                   "git_remote" => "git@example.test:org/my-app.git",
                   "owner" => "alice"
                 }
               })

      created = Jason.decode!(create_json)
      config_path = Path.join(proj_dir, "omunculus.toml")

      assert created["id"] == "my-app"
      assert created["path"] == proj_dir
      assert created["config_path"] == config_path
      assert created["preset"] == "standard"
      assert created["registered"] == true
      assert created["live"] == false

      assert File.regular?(config_path)
      assert File.dir?(Path.join(proj_dir, ".git"))
      assert {:ok, config} = Config.load(config_path)
      assert :ok = Server.Project.require_access(config)
      assert Map.has_key?(config.workspaces, "main")

      # Verify git remote origin was configured.
      assert {:ok, remote_url} = Omunculus.Git.run(["remote", "get-url", "origin"], proj_dir)
      assert String.trim(remote_url) == "git@example.test:org/my-app.git"

      # Verify list shows project and nodes (without leaking node token!).
      assert %{"ok" => true, "output" => list_json} =
               ServerProject.run(%{
                 args: %{"action" => "list", "server_config" => server_toml}
               })

      refute list_json =~ "top-secret-node-token"
      listed = Jason.decode!(list_json)

      assert [
               %{
                 "id" => "my-app",
                 "config_path" => ^config_path,
                 "workspace_root" => ^proj_dir,
                 "running" => false,
                 "default_agent" => "concierge"
               }
             ] = listed["projects"]

      assert [%{"id" => "gpu-box", "url" => "https://gpu.example.test:4000", "socket" => nil}] =
               listed["nodes"]

      # Refuses duplicate project id.
      assert %{"ok" => false, "output" => dup_err} =
               ServerProject.run(%{
                 args: %{
                   "action" => "create",
                   "server_config" => server_toml,
                   "id" => "my-app",
                   "path" => Path.join(dir, "another-dir")
                 }
               })

      assert dup_err =~ "already registered"

      # Refuses overwriting existing omunculus.toml even with a new id.
      assert %{"ok" => false, "output" => overwrite_err} =
               ServerProject.run(%{
                 args: %{
                   "action" => "create",
                   "server_config" => server_toml,
                   "id" => "my-app-2",
                   "path" => proj_dir
                 }
               })

      assert overwrite_err =~ "already exists"
    end

    test "registers an existing project with [access] and refuses one without [access]" do
      dir = Fixtures.tmp_dir()
      server_toml = Path.join(dir, "server.toml")

      File.write!(server_toml, """
      [server]
      max_concurrent = 4
      max_queue = 16
      queue_timeout_ms = 30000
      max_connections = 16
      """)

      no_access_dir = Fixtures.tmp_dir()
      Fixtures.install_default(no_access_dir)

      assert %{"ok" => false} =
               ServerProject.run(%{
                 args: %{
                   "action" => "register",
                   "server_config" => server_toml,
                   "id" => "no-access",
                   "config_path" => Fixtures.config_path(no_access_dir)
                 }
               })

      valid_dir = Fixtures.tmp_dir()
      valid_config = setup_access_project!(valid_dir)

      assert %{"ok" => true, "output" => reg_json} =
               ServerProject.run(%{
                 args: %{
                   "action" => "register",
                   "server_config" => server_toml,
                   "id" => "existing-proj",
                   "config_path" => valid_config
                 }
               })

      assert %{"id" => "existing-proj", "config_path" => ^valid_config, "registered" => true} =
               Jason.decode!(reg_json)
    end
  end

  describe "Omunculus.Tools.ProjectDispatch" do
    test "refuses self-dispatch and routes send + status across live supervised projects" do
      central_dir = Fixtures.tmp_dir()
      target_dir = Fixtures.tmp_dir()
      server_dir = Fixtures.tmp_dir()

      central_config = setup_access_project!(central_dir)
      target_config = setup_access_project!(target_dir)

      Fixtures.use_model(target_dir, fn _assembled, _tools, _call, record, _delta, _execution ->
        :ok = record.("Target project handled the request cleanly.")
        {:ok, "Target project handled the request cleanly."}
      end)

      server_toml = Path.join(server_dir, "server.toml")

      File.write!(server_toml, """
      [server]
      max_concurrent = 4
      max_queue = 32
      queue_timeout_ms = 30000
      max_connections = 16

      [projects.central]
      config = #{Jason.encode!(central_config)}

      [projects.target]
      config = #{Jason.encode!(target_config)}
      """)

      _server = start_server_supervised!(server_toml)

      # Refuses self-dispatch when caller config_path matches target project.
      assert %{"ok" => false, "output" => self_err} =
               ProjectDispatch.run(%{
                 config_path: central_config,
                 args: %{
                   "action" => "send",
                   "server_config" => server_toml,
                   "project" => "central",
                   "message" => "loop back to myself"
                 }
               })

      assert self_err =~ "own project"

      # Dispatches prompt from central to target and waits for completion.
      assert %{"ok" => true, "output" => send_json} =
               ProjectDispatch.run(%{
                 config_path: central_config,
                 args: %{
                   "action" => "send",
                   "server_config" => server_toml,
                   "project" => "target",
                   "message" => "Please build the landing page",
                   "subject" => "Landing page",
                   "wait_ms" => 5_000
                 }
               })

      sent = Jason.decode!(send_json)
      assert sent["project"] == "target"
      assert sent["node"] == nil
      assert sent["dispatched"] == true
      assert is_binary(sent["conversation_id"]) and sent["conversation_id"] != ""
      assert sent["status"]["last_reply"] =~ "Target project handled the request cleanly."

      # Subsequent send without conversation_id reuses target's primary conversation.
      assert %{"ok" => true, "output" => send2_json} =
               ProjectDispatch.run(%{
                 config_path: central_config,
                 args: %{
                   "action" => "send",
                   "server_config" => server_toml,
                   "project" => "target",
                   "message" => "Follow-up question",
                   "wait_ms" => 5_000
                 }
               })

      sent2 = Jason.decode!(send2_json)
      assert sent2["conversation_id"] == sent["conversation_id"]

      # Status returns bounded runs, works, pending_requests, and last_reply.
      assert %{"ok" => true, "output" => status_json} =
               ProjectDispatch.run(%{
                 config_path: central_config,
                 args: %{
                   "action" => "status",
                   "server_config" => server_toml,
                   "project" => "target"
                 }
               })

      status = Jason.decode!(status_json)
      assert status["project"] == "target"
      assert status["conversation_id"] == sent["conversation_id"]
      assert is_list(status["runs"]) and length(status["runs"]) >= 2
      assert status["pending_requests"] == 0
      assert status["last_reply"] =~ "Target project handled the request cleanly."
    end

    test "dispatches send and status to a remote HTTP peer node" do
      port = free_port()
      token = "remote-peer-bearer-token"

      _stub =
        start_supervised!(
          {Bandit,
           plug: {RemoteNodeStubPlug, parent: self(), token: token},
           ip: {127, 0, 0, 1},
           port: port,
           startup_log: false}
        )

      dir = Fixtures.tmp_dir()
      server_toml = Path.join(dir, "server.toml")

      File.write!(server_toml, """
      [server]
      max_concurrent = 4
      max_queue = 16
      queue_timeout_ms = 30000
      max_connections = 16

      [[nodes]]
      id = "peer-1"
      url = "http://127.0.0.1:#{port}"
      token = #{Jason.encode!(token)}
      """)

      assert %{"ok" => true, "output" => out_json} =
               ProjectDispatch.run(%{
                 args: %{
                   "action" => "send",
                   "server_config" => server_toml,
                   "node" => "peer-1",
                   "project" => "worker",
                   "message" => "Run remote build"
                 }
               })

      sent = Jason.decode!(out_json)
      assert sent["project"] == "worker"
      assert sent["node"] == "peer-1"
      assert sent["conversation_id"] == "remote-conv-1"
      assert sent["dispatched"] == true
      assert sent["status"]["last_reply"] == "Remote worker completed task"

      assert_received {:remote_request, "POST",
                       "/v1/projects/worker/conversations/remote-conv-1/messages",
                       ["Bearer " <> ^token], %{"message" => "Run remote build"}}
    end
  end

  describe "POST /v1/projects/:project_id/requests/:request_id/secret" do
    test "stores secret in EphemeralSecrets RAM, replies provide cleanly, never persists to SQLite, and registers in OpenAPI" do
      dir = Fixtures.tmp_dir()
      config_path = setup_access_project!(dir, bootstrap_http_admin: true)

      Fixtures.use_model(dir, fn _assembled, _tools, _call, record, _delta, _execution ->
        :ok = record.("Acknowledged.")
        {:ok, "Acknowledged."}
      end)

      private_key = JOSE.JWK.generate_key({:rsa, 2048})
      {_fields, public_pem} = JOSE.JWK.to_pem(JOSE.JWK.to_public(private_key))
      public_path = Path.join(dir, "public.pem")
      File.write!(public_path, public_pem)

      port = free_port()
      server_toml = Path.join(dir, "server.toml")

      File.write!(server_toml, """
      [server]
      host = "127.0.0.1"
      port = #{port}
      max_concurrent = 4
      max_queue = 32
      queue_timeout_ms = 30000
      max_connections = 16

      [auth]
      issuer = "test"
      audience = "omunculus"
      algorithm = "RS256"
      public_key = "public.pem"

      [projects.alpha]
      config = #{Jason.encode!(config_path)}
      """)

      _server = start_server_supervised!(server_toml)

      # OpenAPI includes the new endpoint with valid schema references.
      document =
        Router.openapi_routes() |> OpenAPI.document() |> Jason.encode!() |> Jason.decode!()

      secret_op =
        document["paths"]["/v1/projects/{project_id}/requests/{request_id}/secret"]["post"]

      assert secret_op["operationId"] == "provide_request_secret"
      assert Map.has_key?(document["components"]["schemas"], "ProvideSecretRequest")
      assert Map.has_key?(document["components"]["schemas"], "ProvideSecretResponse")

      admin_token = sign_jwt(private_key, "admin")
      outsider_token = sign_jwt(private_key, "outsider")
      base = "http://127.0.0.1:#{port}/v1/projects/alpha"

      # Create a conversation as admin.
      conv_resp =
        Req.post!(
          "#{base}/conversations",
          json: %{},
          headers: [
            {"authorization", "Bearer " <> admin_token},
            {"idempotency-key", Id.new()}
          ]
        )

      assert conv_resp.status == 201
      conversation_id = conv_resp.body["id"]

      # Insert a pending secret_input request into the project store.
      project = Server.Project.project("alpha")

      request_id =
        insert_secret_request!(project.conn, conversation_id, %{
          "name" => "DEPLOY_TOKEN",
          "label" => "Deploy Token",
          "one_shot" => true,
          "ttl_seconds" => 120
        })

      secret_value = "super-sensitive-ephemeral-value-998877"
      scope_key = {Path.expand(config_path), conversation_id}
      on_exit(fn -> EphemeralSecrets.clear(scope_key) end)

      # Unauthorized / forbidden user is rejected.
      forbidden_resp =
        Req.post!(
          "#{base}/requests/#{request_id}/secret",
          json: %{"value" => secret_value},
          headers: [{"authorization", "Bearer " <> outsider_token}]
        )

      assert forbidden_resp.status in [403, 404]
      assert EphemeralSecrets.for_scope(scope_key) == %{}

      # Invalid empty payload is rejected with 400.
      bad_resp =
        Req.post!(
          "#{base}/requests/#{request_id}/secret",
          json: %{},
          headers: [{"authorization", "Bearer " <> admin_token}]
        )

      assert bad_resp.status == 400

      # Valid direct secret submission succeeds.
      ok_resp =
        Req.post!(
          "#{base}/requests/#{request_id}/secret",
          json: %{"value" => secret_value},
          headers: [
            {"authorization", "Bearer " <> admin_token},
            {"idempotency-key", Id.new()}
          ]
        )

      assert ok_resp.status == 200

      assert ok_resp.body == %{
               "ok" => true,
               "request_id" => request_id,
               "secret_name" => "DEPLOY_TOKEN",
               "one_shot" => true
             }

      # Secret value is NEVER echoed in HTTP response.
      refute Jason.encode!(ok_resp.body) =~ secret_value

      # Secret IS stored in RAM in EphemeralSecrets under the exact scope key.
      stored = EphemeralSecrets.for_scope(scope_key)
      assert stored["DEPLOY_TOKEN"] == secret_value
      assert stored["OMUNCULUS_SECRET_DEPLOY_TOKEN"] == secret_value

      # Request is closed with answer "provide".
      assert {:ok, req_view} = Store.view(project.conn, "request", request_id)
      assert req_view.status == "closed"
      assert req_view.answer == "provide"
      assert req_view.reply =~ "$DEPLOY_TOKEN"
      refute req_view.reply =~ secret_value

      # Secret value is NEVER persisted anywhere in SQLite events or comments tables!
      {:ok, event_rows} = Query.all(project.conn, "SELECT body FROM events")
      {:ok, comment_rows} = Query.all(project.conn, "SELECT body FROM comments")

      for %{body: body} <- event_rows do
        refute to_string(body) =~ secret_value
      end

      for %{body: body} <- comment_rows do
        refute to_string(body) =~ secret_value
      end

      # Re-submitting to the now-closed request returns 409 conflict.
      closed_resp =
        Req.post!(
          "#{base}/requests/#{request_id}/secret",
          json: %{"value" => "another-value"},
          headers: [{"authorization", "Bearer " <> admin_token}]
        )

      assert closed_resp.status == 409

      # Also verify omapass_account resolution path end-to-end.
      omapass_secret = "resolved-from-omapass-secret-554433"
      fake_omapass = Path.join(dir, "fake-omapass")

      File.write!(fake_omapass, """
      #!/bin/sh
      if [ "$1" = "get" ] && [ "$2" = "--" ] && [ "$3" = "github-pat" ]; then
        printf '%s\\n' '#{omapass_secret}'
        exit 0
      fi
      exit 1
      """)

      File.chmod!(fake_omapass, 0o755)
      prev_omapass = Application.get_env(:omunculus, :omapass_program)
      Application.put_env(:omunculus, :omapass_program, fake_omapass)

      on_exit(fn ->
        if is_nil(prev_omapass),
          do: Application.delete_env(:omunculus, :omapass_program),
          else: Application.put_env(:omunculus, :omapass_program, prev_omapass)
      end)

      request_id_2 =
        insert_secret_request!(project.conn, conversation_id, %{
          "name" => "GH_TOKEN",
          "label" => "GitHub PAT",
          "one_shot" => false,
          "ttl_seconds" => 180
        })

      omapass_resp =
        Req.post!(
          "#{base}/requests/#{request_id_2}/secret",
          json: %{"omapass_account" => "github-pat"},
          headers: [{"authorization", "Bearer " <> admin_token}]
        )

      assert omapass_resp.status == 200

      assert omapass_resp.body == %{
               "ok" => true,
               "request_id" => request_id_2,
               "secret_name" => "GH_TOKEN",
               "one_shot" => false
             }

      refute Jason.encode!(omapass_resp.body) =~ omapass_secret
      assert EphemeralSecrets.for_scope(scope_key)["GH_TOKEN"] == omapass_secret

      {:ok, all_events} = Query.all(project.conn, "SELECT body FROM events")
      {:ok, all_comments} = Query.all(project.conn, "SELECT body FROM comments")

      for %{body: body} <- all_events ++ all_comments do
        refute to_string(body) =~ omapass_secret
      end
    end
  end

  defp setup_access_project!(dir, opts \\ []) do
    Fixtures.install_default(dir)
    config_path = Fixtures.config_path(dir)
    File.write!(config_path, File.read!(config_path) <> "\n" <> @access)

    {:ok, config} = Config.load(config_path)
    {:ok, project} = Project.open(config)

    try do
      local = Operations.local_principal()
      :ok = Access.bootstrap(project, local)

      if Keyword.get(opts, :bootstrap_http_admin, false) do
        :ok =
          Access.put_member(
            project,
            local,
            %{issuer: "test", subject: "admin"},
            "admin",
            nil
          )
      end
    after
      Project.close(project)
    end

    config_path
  end

  defp insert_secret_request!(conn, conversation_id, secret_input) do
    request_id = Id.new()
    comment_id = Id.new()
    options = %{"provide" => [], "deny" => []}
    requester = %{"kind" => "agent", "agent" => "concierge"}
    arbiter = %{"kind" => "human", "issuer" => "test", "subject" => "admin"}

    body = %{
      "reason" => "Need #{secret_input["name"]} to continue",
      "options" => options,
      "requester" => requester,
      "arbiter" => arbiter,
      "secret_input" => secret_input
    }

    {:ok, ^request_id} =
      Query.transaction(conn, fn ->
        {:ok, event} =
          Events.append(conn, %{
            type: "request",
            actor_kind: "agent",
            actor_id: "concierge",
            conversation_id: conversation_id,
            request_id: request_id,
            comment_id: comment_id,
            body: Jason.encode!(body)
          })

        :ok =
          Query.insert(conn, :requests, %{
            id: request_id,
            run_id: nil,
            requester: Jason.encode!(requester),
            work_id: nil,
            options: Jason.encode!(options),
            arbiter: Jason.encode!(arbiter),
            status: "pending",
            event_id: event.id,
            created_at: event.at
          })

        :ok =
          Query.insert(conn, :comments, %{
            id: comment_id,
            request_id: request_id,
            author: "agent",
            kind: "note",
            body: body["reason"],
            event_id: event.id,
            created_at: event.at
          })

        {:ok, request_id}
      end)

    request_id
  end

  defp sign_jwt(private_key, subject) do
    claims = %{
      "iss" => "test",
      "aud" => "omunculus",
      "sub" => subject,
      "exp" => System.system_time(:second) + 3600
    }

    {_, token} = JOSE.JWT.sign(private_key, %{"alg" => "RS256"}, claims) |> JOSE.JWS.compact()
    token
  end

  defp start_server_supervised!(server_toml) do
    start_supervised!(%{
      id: {:server, server_toml},
      start: {Server, :start_link, [server_toml]},
      type: :supervisor
    })
  end

  defp free_port do
    {:ok, socket} = :gen_tcp.listen(0, [:binary, ip: {127, 0, 0, 1}, active: false])
    {:ok, port} = :inet.port(socket)
    :gen_tcp.close(socket)
    port
  end
end
