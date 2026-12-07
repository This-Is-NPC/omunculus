defmodule Omunculus.Tools.ServerProject do
  @moduledoc """
  Builtin `server_project` tool: manages full Omunculus projects registered in
  `server.toml` and the live `Omunculus.Server` supervisor.

  Unlike the workspace-level `project` tool (which creates workspaces inside a
  single `omunculus.toml`), `server_project` lists registered projects and
  configured remote nodes, scaffolds standalone projects from a bundled preset
  with `[access]` bootstrapped, and registers existing projects into the server.
  """

  alias Omunculus.{Config, Errors, Git, Operations, Project, Server}
  alias Omunculus.Store.Access
  alias Omunculus.Tools.{Args, Out, Preset}

  @id_pattern ~r/^[a-z0-9][a-z0-9_-]*$/
  @preset_pattern ~r/^[a-z0-9][a-z0-9_-]*$/

  @default_access %{
    "creator_role" => "participant",
    "bootstrap_role" => "admin",
    "roles" => %{
      "admin" => %{
        "scope" => "project",
        "capabilities" => [
          "project.manage_access",
          "project.manage_config",
          "conversation.create",
          "conversation.read",
          "conversation.send",
          "conversation.comment",
          "conversation.reply",
          "conversation.manage_access",
          "conversation.manage",
          "job.create",
          "job.manage",
          "job.read"
        ]
      },
      "participant" => %{
        "scope" => "conversation",
        "capabilities" => [
          "conversation.read",
          "conversation.send",
          "conversation.comment",
          "conversation.reply",
          "conversation.manage_access"
        ]
      },
      "reader" => %{
        "scope" => "conversation",
        "capabilities" => ["conversation.read"]
      }
    }
  }

  @spec run(map) :: map
  def run(%{args: args}) when is_map(args) do
    case args["action"] do
      "list" -> list(args)
      "create" -> create(args)
      "register" -> register(args)
      _ -> Out.fail("action must be list, create, or register")
    end
  end

  def run(_input), do: Out.fail("args required")

  @doc "Resolves the `server.toml` path from args, `OMUNCULUS_SERVER_CONFIG`, or XDG config home."
  @spec resolve_server_config(map) :: String.t()
  def resolve_server_config(args \\ %{}) do
    raw =
      Args.present(args, "server_config") ||
        env_present("OMUNCULUS_SERVER_CONFIG") ||
        Path.join([xdg_config_home(), "omunculus", "server.toml"])

    Path.expand(raw)
  end

  defp list(args) do
    server_config = resolve_server_config(args)

    case Server.Config.load(server_config) do
      {:ok, server} ->
        live_ids = MapSet.new(live_project_ids(server_config))

        projects =
          server.projects
          |> Enum.sort_by(fn {id, _path} -> id end)
          |> Enum.map(fn {id, config_path} ->
            {workspace_root, default_agent} = inspect_project(config_path)

            %{
              id: id,
              config_path: config_path,
              workspace_root: workspace_root,
              running: MapSet.member?(live_ids, id),
              default_agent: default_agent
            }
          end)

        nodes =
          Enum.map(server.nodes, fn node ->
            %{id: node.id, url: node.url, socket: node.socket}
          end)

        Out.ok(Jason.encode!(%{projects: projects, nodes: nodes}))

      {:error, reason} ->
        Out.fail(Errors.format(reason))
    end
  end

  defp create(args) do
    server_config = resolve_server_config(args)

    with {:ok, id} <- fetch_id(args),
         {:ok, raw_path} <- Args.fetch(args, "path"),
         project_dir = Path.expand(raw_path),
         {:ok, preset} <- fetch_preset(args),
         {:ok, git_init} <- parse_bool(args, "git_init", true),
         git_remote = Args.present(args, "git_remote"),
         owner = Args.present(args, "owner") || env_present("USER") || "owner",
         {:ok, server} <- Server.Config.load(server_config),
         :ok <- ensure_unused_id(server, server_config, id),
         config_path = Path.join(project_dir, "omunculus.toml"),
         :ok <- ensure_no_existing_config(config_path),
         :ok <- ensure_dir(project_dir),
         :ok <- maybe_git_init(project_dir, git_init),
         :ok <- maybe_git_remote(project_dir, git_remote),
         :ok <- apply_preset(preset, config_path),
         :ok <- configure_project(config_path, project_dir),
         {:ok, config} <- Config.load(config_path),
         :ok <- Server.Project.require_access(config),
         :ok <- bootstrap_store(config, owner),
         {:ok, live?} <- register_into_server(server_config, id, config_path) do
      Out.ok(
        Jason.encode!(%{
          id: id,
          path: project_dir,
          config_path: config_path,
          preset: preset,
          registered: true,
          live: live?
        })
      )
    else
      {:error, message} when is_binary(message) -> Out.fail(message)
      {:error, reason} -> Out.fail(Errors.format(reason))
    end
  end

  defp register(args) do
    server_config = resolve_server_config(args)

    with {:ok, id} <- fetch_id(args),
         {:ok, raw_config_path} <- Args.fetch(args, "config_path"),
         config_path = Path.expand(raw_config_path),
         :ok <- ensure_config_exists(config_path),
         {:ok, config} <- Config.load(config_path),
         :ok <- Server.Project.require_access(config),
         {:ok, server} <- Server.Config.load(server_config),
         :ok <- ensure_unused_id(server, server_config, id),
         {:ok, live?} <- register_into_server(server_config, id, config_path) do
      Out.ok(
        Jason.encode!(%{
          id: id,
          config_path: config_path,
          registered: true,
          live: live?
        })
      )
    else
      {:error, message} when is_binary(message) -> Out.fail(message)
      {:error, reason} -> Out.fail(Errors.format(reason))
    end
  end

  defp fetch_id(args) do
    with {:ok, id} <- Args.fetch(args, "id") do
      if Regex.match?(@id_pattern, id) do
        {:ok, id}
      else
        {:error, "id must match ^[a-z0-9][a-z0-9_-]*$"}
      end
    end
  end

  defp fetch_preset(args) do
    preset = Args.present(args, "preset") || "standard"

    cond do
      not Regex.match?(@preset_pattern, preset) ->
        {:error, "unknown preset: #{preset}"}

      File.regular?(
        Application.app_dir(:omunculus, Path.join(["priv", "presets", preset, "omunculus.toml"]))
      ) ->
        {:ok, preset}

      true ->
        {:error, "unknown preset: #{preset}"}
    end
  end

  defp parse_bool(args, key, default) do
    case Map.get(args, key) do
      nil -> {:ok, default}
      value when is_boolean(value) -> {:ok, value}
      "true" -> {:ok, true}
      "false" -> {:ok, false}
      _ -> {:error, "#{key} must be a boolean"}
    end
  end

  defp ensure_unused_id(server, server_config, id) do
    if Map.has_key?(server.projects, id) or id in live_project_ids(server_config) do
      {:error, "project #{id} is already registered"}
    else
      :ok
    end
  end

  defp ensure_no_existing_config(config_path) do
    if File.exists?(config_path) do
      {:error, "#{config_path} already exists; refusing to overwrite"}
    else
      :ok
    end
  end

  defp ensure_config_exists(config_path) do
    if File.regular?(config_path) do
      :ok
    else
      {:error, "config_path does not exist: #{config_path}"}
    end
  end

  defp ensure_dir(dir) do
    case File.mkdir_p(dir) do
      :ok -> :ok
      {:error, reason} -> {:error, "cannot create #{dir}: #{:file.format_error(reason)}"}
    end
  end

  defp maybe_git_init(_dir, false), do: :ok

  defp maybe_git_init(dir, true) do
    if File.exists?(Path.join(dir, ".git")) do
      :ok
    else
      case Git.run(["init"], dir) do
        {:ok, _out} -> :ok
        {:error, _status, out} -> {:error, "git init failed: #{String.trim(out)}"}
      end
    end
  end

  defp maybe_git_remote(_dir, nil), do: :ok

  defp maybe_git_remote(dir, remote_url) do
    if File.exists?(Path.join(dir, ".git")) do
      cmd =
        case Git.run(["remote", "get-url", "origin"], dir) do
          {:ok, _existing} -> ["remote", "set-url", "origin", remote_url]
          {:error, _status, _out} -> ["remote", "add", "origin", remote_url]
        end

      case Git.run(cmd, dir) do
        {:ok, _out} -> :ok
        {:error, _status, out} -> {:error, "git remote configuration failed: #{String.trim(out)}"}
      end
    else
      :ok
    end
  end

  defp apply_preset(preset, config_path) do
    case Preset.run(%{args: %{"name" => preset}, config_path: config_path}) do
      %{"ok" => true} -> :ok
      %{"output" => message} -> {:error, message}
    end
  end

  defp configure_project(config_path, project_dir) do
    with {:ok, data} <- Toml.decode_file(config_path) do
      data =
        data
        |> ensure_main_workspace(project_dir)
        |> ensure_access_table()

      Config.replace(config_path, data)
    end
  end

  defp ensure_main_workspace(data, project_dir) do
    workspaces = Map.get(data, "workspaces")

    if is_map(workspaces) and map_size(workspaces) > 0 do
      data
    else
      policy = Map.get(data, "policy") || %{}
      policy = Map.put_new(policy, "workspace", "main")

      data
      |> Map.put("workspaces", %{"main" => %{"root" => project_dir}})
      |> Map.put("policy", policy)
    end
  end

  defp ensure_access_table(data) do
    if is_map(Map.get(data, "access")) do
      data
    else
      Map.put(data, "access", @default_access)
    end
  end

  defp bootstrap_store(config, owner) do
    with {:ok, project} <- Project.open(config) do
      try do
        local = Operations.local_principal()

        with :ok <- bootstrap_once(project, local) do
          maybe_add_owner(project, local, owner)
        end
      after
        Project.close(project)
      end
    end
  end

  defp bootstrap_once(project, principal) do
    case Access.bootstrap(project, principal) do
      :ok -> :ok
      {:error, :already_bootstrapped} -> :ok
      error -> error
    end
  end

  defp maybe_add_owner(_project, %{subject: subject}, owner)
       when not is_binary(owner) or owner == "" or owner == subject,
       do: :ok

  defp maybe_add_owner(project, local, owner) do
    Access.put_member(project, local, %{issuer: "local", subject: owner}, "admin", nil)
  end

  defp register_into_server(server_config, id, config_path) do
    if server_running?(server_config) do
      with :ok <- Server.register(server_config, id, config_path) do
        {:ok, true}
      end
    else
      with :ok <- Server.Config.add_project(server_config, id, config_path) do
        {:ok, false}
      end
    end
  end

  defp server_running?(stream_key) do
    case Registry.lookup(Omunculus.Server.Registry, {:server, stream_key}) do
      [{pid, _}] when is_pid(pid) -> Process.alive?(pid)
      _ -> false
    end
  rescue
    ArgumentError -> false
  end

  defp live_project_ids(stream_key) do
    if server_running?(stream_key) do
      try do
        Server.project_ids(stream_key)
      catch
        :exit, _ -> []
      end
    else
      []
    end
  end

  defp inspect_project(config_path) do
    case Config.load(config_path) do
      {:ok, config} ->
        workspace_root =
          case Map.get(config.workspaces, "main") do
            %{root: root} when is_binary(root) ->
              root

            _ ->
              case Enum.sort(config.workspaces) do
                [{_name, %{root: root}} | _] when is_binary(root) -> root
                _ -> config.root
              end
          end

        {workspace_root, config.default_agent}

      {:error, _reason} ->
        {Path.dirname(config_path), nil}
    end
  end

  defp xdg_config_home do
    env_present("XDG_CONFIG_HOME") || Path.join(System.user_home!(), ".config")
  end

  defp env_present(var) do
    case System.get_env(var) do
      value when is_binary(value) and value != "" -> value
      _ -> nil
    end
  end
end
