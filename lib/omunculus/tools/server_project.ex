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
  @github_shorthand_pattern ~r/^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/

  @preset_descriptions %{
    "standard" => "Standard multi-agent team preset",
    "default" => "Default concierge + worker preset",
    "central" => "Central orchestrator and administration preset"
  }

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
      "presets" -> presets()
      "github_repos" -> github_repos()
      "create" -> create(args)
      "register" -> register(args)
      _ -> Out.fail("action must be list, presets, github_repos, create, or register")
    end
  end

  def run(_input), do: Out.fail("args required")

  @doc "Lists bundled presets available on the server with short descriptions."
  @spec list_presets() :: [%{name: String.t(), description: String.t()}]
  def list_presets do
    presets_dir = Application.app_dir(:omunculus, Path.join(["priv", "presets"]))

    case File.ls(presets_dir) do
      {:ok, entries} ->
        entries
        |> Enum.filter(fn name ->
          Regex.match?(@preset_pattern, name) and
            File.regular?(Path.join([presets_dir, name, "omunculus.toml"]))
        end)
        |> Enum.map(fn name ->
          %{
            name: name,
            description: Map.get(@preset_descriptions, name, "Bundled #{name} preset")
          }
        end)
        |> Enum.sort_by(fn %{name: name} -> {if(name == "standard", do: 0, else: 1), name} end)

      {:error, _reason} ->
        []
    end
  end

  @doc """
  Optionally lists the authenticated user's GitHub repositories via the host
  `gh` CLI. Returns `{:ok, %{available: false, ...}}` when `gh` is missing or
  unauthenticated so plain folder / manual Git onboarding continues cleanly.
  """
  @spec list_github_repos(keyword) :: {:ok, map}
  def list_github_repos(opts \\ []) do
    find_executable = Keyword.get(opts, :find_executable, &System.find_executable/1)
    cmd = Keyword.get(opts, :cmd, &System.cmd/3)

    case find_executable.("gh") do
      nil ->
        {:ok, %{available: false, reason: "gh_not_installed", items: []}}

      gh_path ->
        gh_args = [
          "repo",
          "list",
          "--limit",
          "100",
          "--json",
          "nameWithOwner,name,url,sshUrl,isPrivate,description,updatedAt"
        ]

        case cmd.(gh_path, gh_args, stderr_to_stdout: true, env: [{"GH_PROMPT_DISABLED", "1"}]) do
          {out, 0} ->
            case Jason.decode(out) do
              {:ok, list} when is_list(list) ->
                items =
                  Enum.map(list, fn item ->
                    %{
                      full_name: item["nameWithOwner"] || "",
                      name: item["name"] || "",
                      url: item["url"] || "",
                      ssh_url: item["sshUrl"] || "",
                      private: item["isPrivate"] == true,
                      description: item["description"] || "",
                      updated_at: item["updatedAt"] || ""
                    }
                  end)

                {:ok, %{available: true, items: items}}

              _ ->
                {:ok,
                 %{
                   available: false,
                   reason: "gh_invalid_output",
                   message: "unexpected output from gh repo list",
                   items: []
                 }}
            end

          {out, _status} ->
            {:ok,
             %{
               available: false,
               reason: "gh_not_authenticated",
               message: String.trim(out),
               items: []
             }}
        end
    end
  end

  @doc """
  Creates, optionally clones, scaffolds or reuses config for a standalone
  project, bootstraps its owner access, and registers it into `server.toml` and
  the running server.
  """
  @spec create_project(String.t(), map, keyword) :: {:ok, map} | {:error, term}
  def create_project(server_config, attrs, opts \\ []) when is_map(attrs) do
    default_git_init = Keyword.get(opts, :default_git_init, true)
    default_reuse_existing = Keyword.get(opts, :default_reuse_existing, false)

    with {:ok, clone_url} <- parse_clone_url(attrs),
         {:ok, project_dir} <- resolve_project_dir(attrs, clone_url),
         {:ok, id} <- resolve_project_id(attrs, project_dir),
         {:ok, preset} <- fetch_preset(attrs),
         {:ok, git_init} <- parse_bool(attrs, "git_init", default_git_init),
         {:ok, reuse_existing} <- parse_bool(attrs, "reuse_existing", default_reuse_existing),
         git_remote = Args.present(attrs, "git_remote"),
         {:ok, owner} <- parse_owner(attrs),
         {:ok, server} <- Server.Config.load(server_config),
         :ok <- ensure_unused_id(server, server_config, id),
         config_path = Path.join(project_dir, "omunculus.toml"),
         :ok <- preflight_target(project_dir, config_path, clone_url, reuse_existing),
         :ok <- maybe_clone(project_dir, clone_url, opts),
         {:ok, reused?} <-
           prepare_project_config(
             project_dir,
             config_path,
             preset,
             git_init,
             git_remote,
             clone_url,
             reuse_existing
           ),
         {:ok, config} <- Config.load(config_path),
         :ok <- Server.Project.require_access(config),
         :ok <- bootstrap_store(config, owner),
         {:ok, live?} <- register_into_server(server_config, id, config_path) do
      {:ok,
       %{
         id: id,
         path: project_dir,
         config_path: config_path,
         preset: preset,
         reused_config: reused?,
         cloned: clone_url != nil,
         registered: true,
         live: live?
       }}
    end
  end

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

  defp presets do
    Out.ok(Jason.encode!(%{items: list_presets()}))
  end

  defp github_repos do
    {:ok, payload} = list_github_repos()
    Out.ok(Jason.encode!(payload))
  end

  defp create(args) do
    server_config = resolve_server_config(args)

    case create_project(server_config, args,
           default_git_init: true,
           default_reuse_existing: false
         ) do
      {:ok, result} ->
        Out.ok(Jason.encode!(result))

      {:error, message} when is_binary(message) ->
        Out.fail(message)

      {:error, reason} ->
        Out.fail(Errors.format(reason))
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

  defp parse_clone_url(attrs) do
    case Args.present(attrs, "clone_url") do
      nil ->
        {:ok, nil}

      raw ->
        trimmed = String.trim(raw)

        cond do
          trimmed == "" -> {:ok, nil}
          String.starts_with?(trimmed, "-") -> {:error, "clone_url cannot start with '-'"}
          true -> {:ok, trimmed}
        end
    end
  end

  defp resolve_project_dir(attrs, clone_url) do
    case Args.present(attrs, "path") do
      path when is_binary(path) ->
        {:ok, Path.expand(path)}

      nil when is_binary(clone_url) ->
        with {:ok, parent} <- Args.fetch(attrs, "parent_dir"),
             {:ok, repo_name} <- repo_basename(clone_url) do
          {:ok, Path.join(Path.expand(parent), repo_name)}
        end

      nil ->
        {:error, "path required"}
    end
  end

  defp repo_basename(clone_url) do
    segment =
      clone_url
      |> String.trim()
      |> String.trim_trailing("/")
      |> String.split(["/", ":"])
      |> List.last()
      |> Kernel.||("")
      |> String.replace_suffix(".git", "")

    if segment in ["", ".", ".."] or String.contains?(segment, ["\0", "/"]) do
      {:error, "cannot determine repository directory name from #{clone_url}"}
    else
      {:ok, segment}
    end
  end

  defp resolve_project_id(attrs, project_dir) do
    case Args.present(attrs, "id") do
      id when is_binary(id) ->
        if Regex.match?(@id_pattern, id) do
          {:ok, id}
        else
          {:error, "id must match ^[a-z0-9][a-z0-9_-]*$"}
        end

      nil ->
        derived =
          project_dir
          |> Path.basename()
          |> String.downcase()
          |> String.replace(~r/[^a-z0-9_-]+/, "-")
          |> String.trim("-_")

        if Regex.match?(@id_pattern, derived) do
          {:ok, derived}
        else
          {:error, "id must match ^[a-z0-9][a-z0-9_-]*$"}
        end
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
    known = Enum.map(list_presets(), & &1.name)

    if Regex.match?(@preset_pattern, preset) and preset in known do
      {:ok, preset}
    else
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

  defp preflight_target(project_dir, _config_path, clone_url, _reuse_existing)
       when is_binary(clone_url) do
    if File.exists?(project_dir) do
      {:error, "#{project_dir} already exists; refusing to clone over an existing path"}
    else
      :ok
    end
  end

  defp preflight_target(_project_dir, config_path, nil, false) do
    if File.exists?(config_path) do
      {:error, "#{config_path} already exists; refusing to overwrite"}
    else
      :ok
    end
  end

  defp preflight_target(_project_dir, _config_path, nil, true), do: :ok

  defp maybe_clone(_project_dir, nil, _opts), do: :ok

  defp maybe_clone(project_dir, clone_url, opts) do
    find_executable = Keyword.get(opts, :find_executable, &System.find_executable/1)
    cmd = Keyword.get(opts, :cmd, &System.cmd/3)
    parent = Path.dirname(project_dir)

    with :ok <- ensure_dir(parent) do
      gh_path =
        if Regex.match?(@github_shorthand_pattern, clone_url) do
          find_executable.("gh")
        else
          nil
        end

      result =
        if is_binary(gh_path) do
          cmd.(
            gh_path,
            ["repo", "clone", clone_url, project_dir],
            stderr_to_stdout: true,
            env: [{"GH_PROMPT_DISABLED", "1"}, {"GIT_TERMINAL_PROMPT", "0"}]
          )
        else
          git_target =
            if Regex.match?(@github_shorthand_pattern, clone_url) do
              "https://github.com/#{clone_url}.git"
            else
              clone_url
            end

          cmd.(
            find_executable.("git") || "git",
            ["clone", "--", git_target, project_dir],
            stderr_to_stdout: true,
            env: [{"GIT_TERMINAL_PROMPT", "0"}]
          )
        end

      case result do
        {_out, 0} ->
          :ok

        {out, _status} ->
          File.rm_rf(project_dir)
          {:error, "git clone failed: #{String.trim(out)}"}
      end
    end
  end

  defp prepare_project_config(
         project_dir,
         config_path,
         preset,
         git_init,
         git_remote,
         clone_url,
         reuse_existing
       ) do
    cond do
      File.regular?(config_path) and reuse_existing ->
        ensure_reused_config(config_path, project_dir)

      File.exists?(config_path) ->
        {:error, "#{config_path} already exists; refusing to overwrite"}

      true ->
        with :ok <- ensure_dir(project_dir),
             :ok <- if(clone_url == nil, do: maybe_git_init(project_dir, git_init), else: :ok),
             :ok <-
               if(clone_url == nil, do: maybe_git_remote(project_dir, git_remote), else: :ok),
             :ok <- apply_preset(preset, config_path),
             :ok <- configure_project(config_path, project_dir) do
          {:ok, false}
        end
    end
  end

  defp ensure_reused_config(config_path, project_dir) do
    with {:ok, data} <- Toml.decode_file(config_path) do
      needs_workspaces =
        case Map.get(data, "workspaces") do
          ws when is_map(ws) and map_size(ws) > 0 -> false
          _ -> true
        end

      needs_access = not is_map(Map.get(data, "access"))

      if needs_workspaces or needs_access do
        with :ok <- configure_project(config_path, project_dir), do: {:ok, true}
      else
        {:ok, true}
      end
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
        |> ensure_auth_store()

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

  defp ensure_auth_store(data) do
    auth = Map.get(data, "auth")

    cond do
      is_map(auth) and is_binary(auth["store"]) and auth["store"] != "" ->
        data

      is_map(auth) ->
        Map.put(data, "auth", Map.put(auth, "store", ".omunculus/auth.json"))

      true ->
        Map.put(data, "auth", %{"store" => ".omunculus/auth.json"})
    end
  end

  defp parse_owner(attrs) do
    case Map.get(attrs, "owner") do
      nil ->
        {:ok, env_present("USER") || "owner"}

      owner when is_binary(owner) ->
        case String.trim(owner) do
          "" -> {:ok, env_present("USER") || "owner"}
          trimmed -> {:ok, trimmed}
        end

      %{"issuer" => issuer, "subject" => subject}
      when is_binary(issuer) and issuer != "" and is_binary(subject) and subject != "" ->
        {:ok, %{issuer: issuer, subject: subject}}

      %{issuer: issuer, subject: subject}
      when is_binary(issuer) and issuer != "" and is_binary(subject) and subject != "" ->
        {:ok, %{issuer: issuer, subject: subject}}

      _ ->
        {:error, "owner must be a non-empty string or {issuer, subject} object"}
    end
  end

  defp bootstrap_store(config, %{issuer: _issuer, subject: _subject} = owner_principal) do
    with {:ok, project} <- Project.open(config) do
      try do
        bootstrap_once(project, owner_principal)
      after
        Project.close(project)
      end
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
