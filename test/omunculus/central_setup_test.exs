defmodule Omunculus.CentralSetupTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Omunculus.{Config, Fixtures, Operations, Project, Skills}
  alias Omunculus.Config.Packs
  alias Omunculus.Server.Config, as: ServerConfig
  alias Omunculus.Server.Project, as: ServerProject
  alias Omunculus.Store.Access
  alias Omunculus.Tool.Catalog
  alias Omunculus.Tools.{Preset, Setup, Steps}

  defmodule FakeRunner do
    def run("systemctl", ["--user", "enable", "--now", "omunculus"]), do: {"", 0}
    def run("systemctl", ["--user", "is-active", "--quiet", "omunculus"]), do: {"", 0}
    def run(_command, _args), do: {"", 0}
  end

  setup do
    dir = Fixtures.tmp_dir()
    previous_xdg = System.get_env("XDG_CONFIG_HOME")
    previous_runner = Application.get_env(:omunculus, :runner)

    System.put_env("XDG_CONFIG_HOME", dir)
    Application.put_env(:omunculus, :runner, FakeRunner)

    on_exit(fn ->
      if previous_xdg,
        do: System.put_env("XDG_CONFIG_HOME", previous_xdg),
        else: System.delete_env("XDG_CONFIG_HOME")

      if previous_runner,
        do: Application.put_env(:omunculus, :runner, previous_runner),
        else: Application.delete_env(:omunculus, :runner)
    end)

    %{dir: dir}
  end

  test "central pack header is valid and all bundled skills load without warnings" do
    pack_dir = Application.app_dir(:omunculus, Path.join(["priv", "packs", "central"]))
    assert {:ok, pack} = Packs.read(pack_dir)
    assert {:ok, header} = Packs.header(pack)
    assert header["name"] == "central"
    assert header["version"] == "0.1.0"

    skills_dir = Path.join(pack_dir, "skills")

    {discovered, log} =
      with_log(fn ->
        Skills.discover([skills_dir])
      end)

    assert log == ""

    assert Map.keys(discovered) |> Enum.sort() == [
             "skill.central-ops",
             "skill.omarchy-maintenance",
             "skill.omunculus-admin"
           ]

    for {_name, manifest} <- discovered do
      assert manifest.kind == "skill"
      assert "skills" in manifest.groups
      assert String.length(manifest.description) in 1..1024
    end
  end

  test "central preset applies cleanly and loads central, system agents, host workspace, and skills",
       %{dir: dir} do
    config_path = Path.join([dir, "preset-central", "omunculus.toml"])

    assert %{"ok" => true} = Preset.run(%{args: %{"name" => "central"}, config_path: config_path})
    assert {:ok, config} = Config.load(config_path)

    assert config.default_agent == "central"
    assert config.policy_workspace == "host"
    assert Map.has_key?(config.workspaces, "host")
    assert config.workspaces["host"].root == Path.expand("~")

    for agent <- ~w(central steward auditor refiner) do
      assert Map.has_key?(config.agents, agent)
      assert config.agents[agent].depth == 0
    end

    catalog = Catalog.discover(config.tools)
    assert Map.has_key?(catalog, "bash")
    assert Map.has_key?(catalog, "skill.central-ops")
    assert Map.has_key?(catalog, "skill.omarchy-maintenance")
    assert Map.has_key?(catalog, "skill.omunculus-admin")
    assert Steps.missing(config, ["central"]) == []
  end

  test "setup provisions central project with bootstrapped access, registers it in server.toml, and is idempotent",
       %{dir: dir} do
    server_path = Path.join([dir, "omunculus", "server.toml"])
    central_path = Path.join([dir, "omunculus", "projects", "central", "omunculus.toml"])

    assert %{"ok" => true, "output" => first} = Setup.run(%{})
    assert first =~ "Provisioned central project"
    assert first =~ "Wrote #{server_path}"
    assert first =~ "omunculus-chat"

    assert File.regular?(server_path)
    assert File.regular?(central_path)

    assert {:ok, server_config} = ServerConfig.load(server_path)
    assert server_config.projects["central"] == central_path

    assert {:ok, central_config} = Config.load(central_path)
    assert :ok = ServerProject.require_access(central_config)
    assert central_config.default_agent == "central"
    assert Map.has_key?(central_config.accounts, "owner")

    principal = Operations.local_principal()
    assert {:ok, project} = Project.open(central_config, lock: true)

    try do
      assert {:ok, [member]} = Access.members(project, principal)
      assert member.issuer == principal.issuer
      assert member.subject == principal.subject
      assert member.role == "admin"
    after
      Project.close(project)
    end

    # Second run is idempotent and preserves existing server.toml contents verbatim.
    File.write!(server_path, File.read!(server_path) <> "# custom comment\n")
    central_before = File.read!(central_path)

    assert %{"ok" => true, "output" => second} = Setup.run(%{})
    assert second =~ "already exists"
    assert File.read!(server_path) =~ "# custom comment"
    assert File.read!(central_path) == central_before
  end

  test "setup preserves existing projects when adding central to an existing server.toml", %{
    dir: dir
  } do
    server_path = Path.join([dir, "omunculus", "server.toml"])
    demo_path = Path.join([dir, "demo", "omunculus.toml"])
    central_path = Path.join([dir, "omunculus", "projects", "central", "omunculus.toml"])

    assert %{"ok" => true} = Preset.run(%{args: %{"name" => "default"}, config_path: demo_path})

    File.mkdir_p!(Path.dirname(server_path))

    File.write!(
      server_path,
      """
      [server]
      max_concurrent = 8
      max_queue = 64
      queue_timeout_ms = 30000
      max_connections = 64

      [projects.demo]
      config = #{Jason.encode!(demo_path)}
      """
    )

    assert %{"ok" => true, "output" => output} = Setup.run(%{})
    assert output =~ "registered [projects.central]"

    assert {:ok, server_config} = ServerConfig.load(server_path)
    assert server_config.projects["demo"] == demo_path
    assert server_config.projects["central"] == central_path
  end
end
