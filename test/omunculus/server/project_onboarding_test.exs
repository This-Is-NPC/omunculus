defmodule Omunculus.Server.ProjectOnboardingTest do
  use ExUnit.Case, async: false

  alias Omunculus.{CLI, Config, Fixtures, Git, Server}
  alias Omunculus.Server.Socket
  alias Omunculus.Tools.ServerProject

  @access """
  [access]
  creator_role = "participant"
  bootstrap_role = "admin"

  [access.roles.admin]
  scope = "project"
  capabilities = ["project.manage_access", "project.manage_config", "conversation.create", "conversation.read"]

  [access.roles.participant]
  scope = "conversation"
  capabilities = ["conversation.read", "conversation.send", "conversation.comment", "conversation.reply", "conversation.manage_access"]
  """

  defp free_port do
    {:ok, socket} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(socket)
    :gen_tcp.close(socket)
    port
  end

  defp jwt(key, subject) do
    claims = %{
      "iss" => "test",
      "aud" => "omunculus",
      "sub" => subject,
      "exp" => System.system_time(:second) + 300
    }

    key |> JOSE.JWT.sign(%{"alg" => "RS256"}, claims) |> JOSE.JWS.compact() |> elem(1)
  end

  defp make_bare_repo!(root, name, files \\ %{"README.md" => "# sample\n"}) do
    bare = Path.join(root, "#{name}.git")
    seed = Path.join(root, "#{name}-seed")
    File.mkdir_p!(bare)
    File.mkdir_p!(seed)
    assert {:ok, _} = Git.run(["init", "--bare", bare], root)
    assert {:ok, _} = Git.run(["init"], seed)

    for {rel, content} <- files do
      dest = Path.join(seed, rel)
      File.mkdir_p!(Path.dirname(dest))
      File.write!(dest, content)
    end

    assert {:ok, _} = Git.run(["add", "-A"], seed)

    assert {:ok, _} =
             Git.run(
               [
                 "-c",
                 "user.name=Test",
                 "-c",
                 "user.email=test@example.test",
                 "commit",
                 "-m",
                 "init"
               ],
               seed
             )

    assert {:ok, branch_out} = Git.run(["rev-parse", "--abbrev-ref", "HEAD"], seed)
    branch = String.trim(branch_out)
    assert {:ok, _} = Git.run(["push", bare, "HEAD:#{branch}"], seed)
    bare
  end

  describe "ServerProject presets and GitHub repository listing" do
    test "list_presets returns bundled standard, default, and central presets" do
      presets = ServerProject.list_presets()
      names = Enum.map(presets, & &1.name)
      assert "standard" in names
      assert "default" in names
      assert "central" in names
      assert Enum.all?(presets, &(is_binary(&1.description) and &1.description != ""))
    end

    test "list_github_repos handles missing, unauthenticated, and authenticated gh states" do
      assert {:ok, %{available: false, reason: "gh_not_installed", items: []}} =
               ServerProject.list_github_repos(find_executable: fn _ -> nil end)

      assert {:ok,
              %{
                available: false,
                reason: "gh_not_authenticated",
                message: "not logged in",
                items: []
              }} =
               ServerProject.list_github_repos(
                 find_executable: fn "gh" -> "/usr/bin/gh" end,
                 cmd: fn "/usr/bin/gh", _args, _opts -> {"not logged in\n", 1} end
               )

      payload =
        Jason.encode!([
          %{
            "nameWithOwner" => "acme/widget",
            "name" => "widget",
            "url" => "https://github.com/acme/widget",
            "sshUrl" => "git@github.com:acme/widget.git",
            "isPrivate" => true,
            "description" => "Widget service",
            "updatedAt" => "2026-12-01T10:00:00Z"
          }
        ])

      assert {:ok, %{available: true, items: [repo]}} =
               ServerProject.list_github_repos(
                 find_executable: fn "gh" -> "/usr/bin/gh" end,
                 cmd: fn "/usr/bin/gh", _args, _opts -> {payload, 0} end
               )

      assert repo.full_name == "acme/widget"
      assert repo.name == "widget"
      assert repo.ssh_url == "git@github.com:acme/widget.git"
      assert repo.private == true
      assert repo.description == "Widget service"
    end
  end

  @minimal_server_toml """
  [server]
  max_concurrent = 4
  max_queue = 16
  queue_timeout_ms = 30000
  max_connections = 16
  """

  describe "ServerProject.create_project/3 onboarding modes" do
    test "creates a plain folder project without Git when default_git_init is false" do
      dir = Fixtures.tmp_dir()
      server_toml = Path.join(dir, "server.toml")
      File.write!(server_toml, @minimal_server_toml)

      notes_dir = Path.join(dir, "plain-notes")

      assert {:ok, created} =
               ServerProject.create_project(
                 server_toml,
                 %{"id" => "notes", "path" => notes_dir, "preset" => "default"},
                 default_git_init: false,
                 default_reuse_existing: true
               )

      assert created.id == "notes"
      assert created.path == notes_dir
      assert created.cloned == false
      assert created.reused_config == false
      assert File.regular?(Path.join(notes_dir, "omunculus.toml"))
      refute File.dir?(Path.join(notes_dir, ".git"))
    end

    test "reuses existing omunculus.toml inside a folder when default_reuse_existing is true" do
      dir = Fixtures.tmp_dir()
      server_toml = Path.join(dir, "server.toml")
      File.write!(server_toml, @minimal_server_toml)

      proj_dir = Path.join(dir, "existing-folder")
      Fixtures.install_default(proj_dir)
      cfg_path = Fixtures.config_path(proj_dir)

      File.write!(
        cfg_path,
        File.read!(cfg_path) <>
          "\n[models.folder_custom]\napi = \"module\"\nmodule = \"Omunculus.Model.Fake\"\n" <>
          @access
      )

      assert {:ok, created} =
               ServerProject.create_project(
                 server_toml,
                 %{"path" => proj_dir},
                 default_git_init: false,
                 default_reuse_existing: true
               )

      assert created.id == "existing-folder"
      assert created.reused_config == true
      assert File.read!(cfg_path) =~ "folder_custom"
    end

    test "clones bare git repos with and without existing omunculus.toml and rejects flag injection" do
      dir = Fixtures.tmp_dir()
      server_toml = Path.join(dir, "server.toml")
      File.write!(server_toml, @minimal_server_toml)

      assert {:error, msg} =
               ServerProject.create_project(
                 server_toml,
                 %{"clone_url" => "--upload-pack=evil", "parent_dir" => dir},
                 default_git_init: false,
                 default_reuse_existing: true
               )

      assert msg =~ "cannot start with '-'"

      bare_plain = make_bare_repo!(dir, "sample-repo")
      workspace_root = Path.join(dir, "clones")

      assert {:ok, cloned} =
               ServerProject.create_project(
                 server_toml,
                 %{
                   "clone_url" => bare_plain,
                   "parent_dir" => workspace_root,
                   "preset" => "standard"
                 },
                 default_git_init: false,
                 default_reuse_existing: true
               )

      assert cloned.id == "sample-repo"
      assert cloned.cloned == true
      assert cloned.reused_config == false
      assert cloned.path == Path.join(workspace_root, "sample-repo")
      assert File.regular?(Path.join(cloned.path, "README.md"))
      assert File.regular?(Path.join(cloned.path, "omunculus.toml"))

      seed_cfg = Fixtures.tmp_dir()
      Fixtures.install_default(seed_cfg)

      existing_toml =
        File.read!(Fixtures.config_path(seed_cfg)) <>
          "\n[models.repo_custom]\napi = \"module\"\nmodule = \"Omunculus.Model.Fake\"\n" <>
          @access

      bare_with_cfg =
        make_bare_repo!(dir, "preconfigured-repo", %{"omunculus.toml" => existing_toml})

      assert {:ok, cloned_existing} =
               ServerProject.create_project(
                 server_toml,
                 %{
                   "id" => "precfg",
                   "clone_url" => bare_with_cfg,
                   "parent_dir" => workspace_root
                 },
                 default_git_init: false,
                 default_reuse_existing: true
               )

      assert cloned_existing.id == "precfg"
      assert cloned_existing.cloned == true
      assert cloned_existing.reused_config == true
      assert File.read!(cloned_existing.config_path) =~ "repo_custom"
    end
  end

  describe "Local HTTP onboarding endpoints" do
    test "presets, github-repos, and create work on local socket only" do
      dir = Fixtures.tmp_dir()
      Fixtures.install_default(dir)
      project_path = Fixtures.config_path(dir)
      File.write!(project_path, File.read!(project_path) <> "\n" <> @access)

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
      """)

      {:ok, server} = Server.start_link(server_path)

      on_exit(fn ->
        try do
          if Process.alive?(server), do: Supervisor.stop(server)
        catch
          :exit, _ -> :ok
        end
      end)

      {:ok, cfg} = Config.load(project_path)
      local_socket = Socket.path(cfg.store.path)
      admin_headers = [{"authorization", "Bearer " <> jwt(private_key, "admin")}]

      # Non-local TCP endpoints must refuse all onboarding routes
      assert Req.get!("http://127.0.0.1:#{port}/v1/projects/presets",
               headers: admin_headers,
               retry: false
             ).status == 404

      assert Req.get!("http://127.0.0.1:#{port}/v1/projects/github-repos",
               headers: admin_headers,
               retry: false
             ).status == 404

      assert Req.post!("http://127.0.0.1:#{port}/v1/projects/create",
               headers: admin_headers,
               json: %{id: "tcp-fail", path: Path.join(dir, "tcp-fail")},
               retry: false
             ).status == 404

      # Presets endpoint on local socket
      presets_res =
        Req.get!("http://localhost/v1/projects/presets", unix_socket: local_socket, retry: false)

      assert presets_res.status == 200
      assert Enum.any?(presets_res.body["items"], &(&1["name"] == "standard"))

      # GitHub repos endpoint on local socket returns valid structure regardless of gh login
      gh_res =
        Req.get!("http://localhost/v1/projects/github-repos",
          unix_socket: local_socket,
          retry: false
        )

      assert gh_res.status == 200
      assert is_boolean(gh_res.body["available"])
      assert is_list(gh_res.body["items"])

      # Create plain folder project live via HTTP
      plain_dir = Path.join(dir, "live-folder")

      create_res =
        Req.post!("http://localhost/v1/projects/create",
          unix_socket: local_socket,
          json: %{id: "live-folder", path: plain_dir, preset: "default"},
          retry: false
        )

      assert create_res.status == 201
      assert create_res.body["id"] == "live-folder"
      assert create_res.body["live"] == true
      assert create_res.body["registered"] == true
      refute File.dir?(Path.join(plain_dir, ".git"))

      # Newly created project is visible in /v1/projects
      listed =
        Req.get!("http://localhost/v1/projects", unix_socket: local_socket, retry: false).body[
          "items"
        ]

      assert Enum.any?(listed, &(&1["id"] == "live-folder"))

      # Clone bare repo live via HTTP
      bare = make_bare_repo!(dir, "http-clone")
      parent = Path.join(dir, "http-clones")

      clone_res =
        Req.post!("http://localhost/v1/projects/create",
          unix_socket: local_socket,
          json: %{clone_url: bare, parent_dir: parent, preset: "standard"},
          retry: false
        )

      assert clone_res.status == 201
      assert clone_res.body["id"] == "http-clone"
      assert clone_res.body["cloned"] == true
      assert clone_res.body["live"] == true
      assert File.regular?(Path.join([parent, "http-clone", "README.md"]))
    end
  end
end
