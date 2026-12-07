defmodule Omunculus.Tools.Setup do
  @moduledoc """
  `setup` tool: provisions the default `central` project under
  `$XDG_CONFIG_HOME/omunculus/projects/central/omunculus.toml` with local
  admin `[access]`, writes or updates `$XDG_CONFIG_HOME/omunculus/server.toml`
  to register `[projects.central]`, enables and starts the user unit, and says
  what to do next. Rerunning keeps what exists.
  """

  alias Omunculus.{Config, Operations, Participant, Project}
  alias Omunculus.Server.Config, as: ServerConfig
  alias Omunculus.Tools.{Out, Preset}

  @server """
  [server]
  max_concurrent = 8
  max_queue = 64
  queue_timeout_ms = 30000
  max_connections = 64
  """

  @default_access %{
    "creator_role" => "participant",
    "bootstrap_role" => "admin",
    "roles" => %{
      "admin" => %{
        "scope" => "project",
        "capabilities" => ~w(
          project.manage_access project.manage_config conversation.create
          conversation.read conversation.send conversation.comment
          conversation.reply conversation.manage_access conversation.manage
          job.create job.manage job.read
        )
      },
      "participant" => %{
        "scope" => "conversation",
        "capabilities" => ~w(
          conversation.read conversation.send conversation.comment
          conversation.reply conversation.manage_access
          job.create job.manage job.read
        )
      },
      "reader" => %{
        "scope" => "conversation",
        "capabilities" => ~w(conversation.read job.read)
      }
    }
  }

  @unit ["--user", "enable", "--now", "omunculus"]

  @spec run(map) :: map
  def run(_input) do
    base = Path.join(config_home(), "omunculus")
    server_path = Path.join(base, "server.toml")
    default_central = Path.join([base, "projects", "central", "omunculus.toml"])

    with {:ok, central_path} <- resolve_central_path(server_path, default_central),
         {:ok, central} <- ensure_central(central_path),
         {:ok, written} <- write_server(server_path, central_path),
         {:ok, unit} <- enable() do
      Out.ok(Enum.join([central, written, unit, next()], "\n"))
    else
      {:error, message} -> Out.fail(message)
    end
  end

  defp config_home do
    case System.get_env("XDG_CONFIG_HOME") do
      dir when is_binary(dir) and dir != "" -> dir
      _unset -> Path.join(System.user_home!(), ".config")
    end
  end

  defp resolve_central_path(server_path, default_central) do
    if File.regular?(server_path) do
      case Toml.decode_file(server_path) do
        {:ok, data} ->
          case get_in(data, ["projects", "central", "config"]) do
            config when is_binary(config) and config != "" ->
              {:ok, Path.expand(config, Path.dirname(server_path))}

            _other ->
              {:ok, default_central}
          end

        {:error, reason} ->
          {:error, "cannot read #{server_path}: #{inspect(reason)}"}
      end
    else
      {:ok, default_central}
    end
  end

  defp ensure_central(central_path) do
    if File.regular?(central_path) do
      with :ok <- bootstrap_existing(central_path) do
        {:ok, "Central project #{central_path} already exists; kept as it is."}
      end
    else
      with :ok <- apply_central_preset(central_path),
           {:ok, config} <- add_access_and_owner(central_path),
           :ok <- bootstrap_access(config) do
        {:ok, "Provisioned central project at #{central_path} with local admin access."}
      end
    end
  end

  defp apply_central_preset(central_path) do
    case Preset.run(%{args: %{"name" => "central"}, config_path: central_path}) do
      %{"ok" => true} ->
        :ok

      %{"output" => message} ->
        {:error, "cannot apply central preset to #{central_path}: #{message}"}
    end
  end

  defp add_access_and_owner(central_path) do
    principal = Operations.local_principal()
    owner = Participant.human(principal.issuer, principal.subject)

    with {:ok, data} <- Toml.decode_file(central_path),
         accounts = data |> Map.get("accounts", %{}) |> Map.put("owner", owner),
         updated = data |> Map.put("access", @default_access) |> Map.put("accounts", accounts),
         :ok <- Config.replace(central_path, updated),
         {:ok, config} <- Config.load(central_path) do
      {:ok, config}
    else
      {:error, reason} ->
        {:error, "cannot configure access for #{central_path}: #{inspect(reason)}"}
    end
  end

  defp bootstrap_existing(central_path) do
    case Config.load(central_path) do
      {:ok, %{access: access} = config} when is_map(access) ->
        bootstrap_access(config)

      {:ok, _config} ->
        :ok

      {:error, reason} ->
        {:error, "cannot load #{central_path}: #{inspect(reason)}"}
    end
  end

  defp bootstrap_access(config) do
    principal = Operations.local_principal()

    case Project.open(config, lock: true) do
      {:ok, project} ->
        try do
          case Operations.bootstrap_access(project, principal) do
            :ok -> :ok
            {:error, :already_bootstrapped} -> :ok
            {:error, :access_disabled} -> :ok
            {:error, reason} -> {:error, "cannot bootstrap central access: #{inspect(reason)}"}
          end
        after
          Project.close(project)
        end

      {:error, :project_in_use} ->
        :ok

      {:error, reason} ->
        {:error, "cannot open central project store: #{inspect(reason)}"}
    end
  end

  defp write_server(path, central_path) do
    if File.exists?(path) do
      case Toml.decode_file(path) do
        {:ok, data} ->
          if is_map(get_in(data, ["projects", "central"])) do
            {:ok, "#{path} already exists; kept as it is."}
          else
            case ServerConfig.add_project(path, "central", central_path) do
              :ok ->
                {:ok,
                 "#{path} already exists; registered [projects.central] pointing to #{central_path}."}

              {:error, reason} ->
                {:error, "cannot register central in #{path}: #{inspect(reason)}"}
            end
          end

        {:error, reason} ->
          {:error, "cannot read #{path}: #{inspect(reason)}"}
      end
    else
      content = server_toml(central_path)

      with :ok <- File.mkdir_p(Path.dirname(path)),
           :ok <- File.write(path, content) do
        {:ok, "Wrote #{path}:\n\n#{content}"}
      else
        {:error, reason} ->
          {:error, "cannot write #{path}: #{:file.format_error(reason)}"}
      end
    end
  end

  defp server_toml(central_path) do
    @server <> "\n[projects.central]\nconfig = #{Jason.encode!(central_path)}\n"
  end

  defp enable do
    case runner().run("systemctl", @unit) do
      {output, 0} ->
        started(output)

      {output, _status} ->
        {:error, "systemctl --user enable --now omunculus failed: #{String.trim(output)}"}
    end
  end

  # systemctl exits 0 and only warns when no systemd runs the session.
  defp started(output) do
    case runner().run("systemctl", ["--user", "is-active", "--quiet", "omunculus"]) do
      {_, 0} ->
        {:ok, "The user unit omunculus is enabled and started."}

      _inactive ->
        {:ok,
         "The user unit omunculus is enabled but not running: " <>
           if(String.trim(output) == "",
             do: "systemctl reports it inactive.",
             else: String.trim(output)
           )}
    end
  end

  defp next do
    """

    The central project is ready and registered in server.toml, and appears at
    the top of omunculus-chat. Ask Central to create and register additional
    projects, or add another `[projects.<id>]` table with an `[access]` table
    and bootstrap (`omunculus access bootstrap`) before restarting the server
    (`systemctl --user restart omunculus`):
    https://github.com/This-Is-NPC/omunculus/blob/master/docs/server.md#project-access
    The guide goes from an empty folder to a first message:
    https://github.com/This-Is-NPC/omunculus/blob/master/docs/how-to-start-a-project.md
    """
    |> String.trim_trailing()
  end

  defp runner, do: Application.get_env(:omunculus, :runner, Omunculus.Runner)
end
