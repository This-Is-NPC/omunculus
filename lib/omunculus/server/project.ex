defmodule Omunculus.Server.Project do
  @moduledoc """
  Owns one project's connection and run cycle for the lifetime of the server.
  The process only opens and closes them: it keeps the project as its
  registry value, and every read and command runs in the process that asks
  for it, so none waits behind another but on the store connection itself.
  """

  use GenServer
  require Logger

  alias Omunculus.{
    Artifacts,
    Attachments,
    Auth,
    Config,
    ConversationRoot,
    Cycle,
    Errors,
    Operations,
    Project,
    Run,
    Store,
    Worktree
  }

  alias Omunculus.Execution.Resources
  alias Omunculus.Store.Access

  @gc_interval_ms 3_600_000

  def start_link({id, config_path, global_limits}) do
    GenServer.start_link(__MODULE__, {id, config_path, global_limits}, name: via(id))
  end

  @doc """
  Runs a command in the calling process. Commands with the same
  `command_id` of one principal run one after another, so a repeated one
  replays the receipt the first left.
  """
  def command(id, name, args, principal, conversation_id, command_id) do
    project = project(id)

    :global.trans({{__MODULE__, id, principal, command_id}, self()}, fn ->
      run_command(project, name, args, principal, conversation_id, command_id)
    end)
  end

  def create_conversation(id, principal, command_id),
    do: Access.create_conversation(project(id), principal, command_id)

  def conversations(id, principal), do: Access.conversations(project(id), principal)

  @doc "Whether `principal` sees the project."
  def visible?(id, principal), do: Access.visible?(project(id), principal)

  @doc "Returns true when `principal` holds `project.manage_config` on project `id`."
  @spec can_manage_config?(String.t(), Access.principal()) :: boolean
  def can_manage_config?(id, principal) do
    Access.check(project(id), principal, "project.manage_config") == :ok
  rescue
    _ -> false
  catch
    :exit, _ -> false
  end

  @doc "The project's local socket."
  def socket(id) do
    with {:ok, config} <- Config.load(project(id).config_path),
         do: {:ok, Omunculus.Server.Socket.path(config.store.path)}
  end

  def conversation(id, principal, conversation_id),
    do: Access.conversation(project(id), principal, conversation_id)

  def events(id, principal, conversation_id, cursor),
    do: Access.events(project(id), principal, conversation_id, cursor)

  @doc "The events after `cursor` of every conversation `principal` may read, with their ids."
  def project_events(id, principal, cursor),
    do: Access.project_events(project(id), principal, cursor)

  @doc "The capabilities `principal`'s project role grants."
  def capabilities(id, principal), do: Access.capabilities(project(id), principal)

  @doc "The works of every conversation `principal` may read, those in `state` alone when given."
  def works(id, principal, state), do: Access.works(project(id), principal, state)

  @doc "The runs of every conversation `principal` may read."
  def runs(id, principal), do: Access.runs(project(id), principal)

  @doc "The requests of every conversation `principal` may read."
  def requests(id, principal), do: Access.requests(project(id), principal)

  @doc """
  Keeps the files of a message `principal` may send to `conversation_id`,
  each `{name, media_type, content}`, and gives what describes each.
  """
  def attach(id, principal, conversation_id, files) do
    project = project(id)

    with :ok <- Access.check(project, principal, "conversation.send", conversation_id),
         {:ok, config} <- Config.load(project.config_path) do
      Enum.reduce_while(files, {:ok, []}, fn {name, media_type, content}, {:ok, kept} ->
        case Attachments.put(config.store, name, media_type, content) do
          {:ok, meta} -> {:cont, {:ok, kept ++ [meta]}}
          error -> {:halt, error}
        end
      end)
    end
  end

  @doc "The attachment of `sha256` in `conversation_id`, with the file kept for it."
  def attachment(id, principal, conversation_id, sha256) do
    project = project(id)

    with :ok <- Access.check(project, principal, "conversation.read", conversation_id),
         {:ok, attached} <- Store.attachments(project.conn, conversation_id),
         %{} = meta <- Enum.find(attached, &(&1["sha256"] == sha256)) || {:error, :not_found},
         {:ok, config} <- Config.load(project.config_path),
         {:ok, path} <- Attachments.path(config.store, sha256) do
      {:ok, meta, path}
    end
  end

  @doc "The artifact versions of `conversation_id`, for a principal who may read it."
  def artifacts(id, principal, conversation_id) do
    project = project(id)

    with :ok <- Access.check(project, principal, "conversation.read", conversation_id),
         do: Store.artifacts(project.conn, conversation_id)
  end

  @doc "The artifact versions of every conversation `principal` may read."
  def project_artifacts(id, principal), do: Access.project_artifacts(project(id), principal)

  @doc "The version `number` of artifact `name` in `conversation_id`, with the file kept for it."
  def artifact(id, principal, conversation_id, name, number) do
    with {:ok, versions} <- artifacts(id, principal, conversation_id),
         %{} = meta <- Artifacts.find(versions, name, number) || {:error, :not_found},
         {:ok, config} <- Config.load(project(id).config_path),
         {:ok, path} <- Attachments.path(config.store, meta["sha256"]) do
      {:ok, meta, path}
    end
  end

  @doc "The file of an agent's image, for a principal who sees the project."
  def agent_image(id, principal, agent) do
    project = project(id)

    with {:ok, true} <- Access.visible?(project, principal),
         {:ok, config} <- Config.load(project.config_path),
         %{image: path} when is_binary(path) <- Map.get(config.agents, agent) do
      {:ok, path}
    else
      {:ok, false} -> {:error, :not_found}
      {:error, _reason} = error -> error
      _ -> {:error, :not_found}
    end
  end

  @doc "Subscribes the calling process to the project's store announcements."
  def subscribe(id), do: Store.subscribe(project(id).conn)

  @doc """
  Runs the tool `name` as the local principal in the calling process, as
  one command of the project's cycle, returning once the runs it opened
  have finished.
  """
  def local_command(id, name, args),
    do:
      with(
        {:ok, started} <- Cycle.command(project(id), nil, &Operations.start(&1, name, args)),
        do: {:ok, Operations.reply(project(id), started)}
      )

  @doc "Seeds the first project administrator, for the owner of the project config."
  def bootstrap_access(id, target), do: Operations.bootstrap_access(project(id), target)

  def list(id, principal, conversation_id, kind),
    do: Access.list(project(id), principal, conversation_id, kind)

  def snapshot(id, principal, conversation_id),
    do: Access.snapshot(project(id), principal, conversation_id)

  def read_mark(id, principal, conversation_id),
    do: Access.read_mark(project(id), principal, conversation_id)

  def read_marks(id, principal), do: Access.read_marks(project(id), principal)

  def put_read_mark(id, principal, conversation_id, read_sequence, read_event_id \\ nil),
    do:
      Access.put_read_mark(project(id), principal, conversation_id, read_sequence, read_event_id)

  def put_member(id, actor, target, role, conversation_id),
    do: Access.put_member(project(id), actor, target, role, conversation_id)

  def remove_member(id, actor, target, conversation_id),
    do: Access.remove_member(project(id), actor, target, conversation_id)

  def members(id, principal), do: Access.members(project(id), principal)

  @doc "The jobs `principal` may read."
  def jobs(id, principal), do: Access.jobs(project(id), principal)

  @doc "The job `ref`, for a principal who may read it."
  def job(id, principal, ref), do: Access.job(project(id), principal, ref)

  @doc """
  What a job with the `params` (`schedule`, `timezone`, `target`) would do
  (`Omunculus.Jobs.Preview`), for a principal who may create jobs.
  """
  def job_preview(id, principal, params) do
    project = project(id)

    with :ok <- Access.check(project, principal, "job.create"),
         {:ok, config} <- Config.load(project.config_path),
         do: Omunculus.Jobs.Preview.build(project.conn, config, params)
  end

  @doc "The thread of the job `ref`, for a principal who may read it."
  def job_messages(id, principal, ref), do: Access.job_messages(project(id), principal, ref)

  @doc "The messages of the jobs that deliver to `principal` as their owner."
  def owner_messages(id, principal), do: Access.owner_messages(project(id), principal)

  @doc "The newest `limit` events of the job `ref`, all without it, for a principal who may read it."
  def job_history(id, principal, ref, limit),
    do: Access.job_history(project(id), principal, ref, limit)

  @doc """
  The usage of the project's recorded model replies, or of one conversation's,
  per agent and per work, each with the models its calls used and what they
  cost at the models' prices.
  """
  def usage(id, principal, conversation_id \\ nil) do
    project = project(id)

    with {:ok, %{calls: calls, parents: parents}} <-
           Access.usage(project, principal, conversation_id),
         {:ok, config} <- Config.load(project.config_path) do
      {:ok, Omunculus.Server.Contract.usage(calls, parents, config)}
    end
  end

  @doc "What the `config` tool shows for `args`, for a principal who manages the project's config."
  def config(id, principal, args) do
    project = project(id)

    with :ok <- Access.check(project, principal, "project.manage_config"),
         do: Omunculus.Tools.Config.show(project.config_path, args)
  end

  @doc "Writes or, for a nil `value`, removes one config item as `Config.edit/5` does."
  def edit_config(id, principal, revision, item, value, from) do
    project = project(id)

    with :ok <- Access.check(project, principal, "project.manage_config") do
      case Config.edit(project.config_path, revision, item, value, from) do
        :ok -> :ok
        {:error, {:config, :stale}} = stale -> stale
        {:error, reason} -> {:error, {:config_refused, reason}}
      end
    end
  end

  @doc "Stops an active run in `id`'s cycle after verifying `principal` may stop it."
  def stop_run(id, principal, run_id) do
    Operations.stop_run(project(id), run_id, principal)
  end

  @doc "Live and recent sandbox process resource usage for `id`, for a principal who sees the project."
  def resources(id, principal) do
    project = project(id)

    case Access.visible?(project, principal) do
      {:ok, true} -> {:ok, Resources.project_summary(id)}
      {:ok, false} -> {:error, :forbidden}
      error -> error
    end
  end

  @doc "Inspects potential merge conflicts for `work_id` without modifying the working tree."
  def inspect_conflicts(id, principal, work_id) do
    project = project(id)

    with {:ok, work} <- fetch_work(project, work_id),
         :ok <- Access.check(project, principal, "conversation.read", work.conversation_id),
         {:ok, config} <- Config.load(project.config_path) do
      root = workspace_root(config, work)
      Worktree.inspect_conflicts(root, work_id)
    end
  end

  @doc "Resolves merge conflicts for `work_id` (or aborts) after enforcing write/manage capability."
  def resolve_conflict(id, principal, work_id, resolutions, opts \\ []) do
    project = project(id)

    with {:ok, work} <- fetch_work(project, work_id),
         :ok <- check_write_capability(project, principal, work.conversation_id),
         {:ok, config} <- Config.load(project.config_path) do
      root = workspace_root(config, work)
      Worktree.resolve_conflict(root, work_id, resolutions, opts)
    end
  end

  @doc "Sequentially merges `work_ids` into their workspace root after enforcing write/manage capability."
  def merge_batch(id, principal, work_ids, opts \\ []) when is_list(work_ids) do
    project = project(id)

    with {:ok, config} <- Config.load(project.config_path),
         {:ok, works} <- fetch_and_authorize_works(project, principal, work_ids) do
      grouped =
        works
        |> Enum.reduce([], fn work, acc ->
          root = workspace_root(config, work)

          case acc do
            [{^root, ids} | rest] -> [{root, ids ++ [work.id]} | rest]
            _ -> [{root, [work.id]} | acc]
          end
        end)
        |> Enum.reverse()

      combined =
        Enum.reduce(grouped, %{merged: [], conflicts: [], errors: []}, fn {root, ids}, acc ->
          {:ok, part} = Worktree.merge_batch(root, ids, opts)

          %{
            merged: acc.merged ++ part.merged,
            conflicts: acc.conflicts ++ part.conflicts,
            errors: acc.errors ++ part.errors
          }
        end)

      {:ok, combined}
    end
  end

  @doc """
  Starts an OAuth 2.0 Device Authorization flow for `provider_id` (requiring
  `project.manage_config` or `:local`), spawns a background poll task that
  publishes `{:device_auth, ...}` to store subscribers on completion, and
  returns the device session metadata.
  """
  def start_device_auth(id, principal, provider_id, opts \\ []) do
    project = project(id)

    with :ok <- check_manage_config_or_local(project, principal),
         {:ok, config} <- Config.load(project.config_path),
         {:ok, session} <- Auth.start_device(config, provider_id, opts) do
      spawn_device_poll(project, config, provider_id, session, opts)
      {:ok, Map.put(session, :provider, provider_id)}
    end
  end

  @doc """
  Stores an ephemeral secret in memory for a pending `secret_input` request
  without ever persisting or logging the secret value, then answers the request
  through the normal `reply` command path.
  """
  def provide_secret(id, principal, request_id, params, command_id \\ nil) do
    project = project(id)

    with {:ok, conversation_id} <- Access.conversation_for(project, :request, request_id),
         :ok <- Access.check(project, principal, "conversation.reply", conversation_id),
         {:ok, request} <- fetch_request(project, request_id),
         :ok <- ensure_request_pending(request),
         {:ok, secret_spec} <- fetch_secret_input(project, request),
         {:ok, value} <- resolve_secret_value(params) do
      scope_key = {Path.expand(project.config_path), request.work_id || request.conversation_id}

      :ok =
        Omunculus.EphemeralSecrets.put(scope_key, secret_spec.name, value,
          ttl_ms: secret_spec.ttl_seconds * 1000,
          one_shot: secret_spec.one_shot
        )

      reply_body =
        "Ephemeral secret provided in memory as $#{secret_spec.name} (never persisted or shown to the model)."

      reply_args =
        %{"request_id" => request_id, "body" => reply_body}
        |> maybe_put_provide_option(request)

      effective_command_id =
        if is_binary(command_id) and command_id != "",
          do: command_id,
          else: Omunculus.Id.new()

      with {:ok, _accepted} <-
             command(id, "reply", reply_args, principal, conversation_id, effective_command_id) do
        {:ok,
         %{
           ok: true,
           request_id: request_id,
           secret_name: secret_spec.name,
           one_shot: secret_spec.one_shot
         }}
      end
    end
  end

  defp via(id), do: {:via, Registry, {Omunculus.Server.Registry, id}}

  @doc "The project the process of `id` opened, which it keeps as its registry value."
  def project(id) do
    [{_pid, %Project{} = project}] = Registry.lookup(Omunculus.Server.Registry, id)
    project
  end

  @impl true
  def init({id, config_path, global_limits}) do
    with {:ok, config} <- Config.load(config_path),
         :ok <- require_access(config),
         {:ok, project} <- Project.open(config, lock: true),
         project = %{project | global_limits: global_limits},
         {:ok, cycle} <- Cycle.start_link(project),
         project = %{project | cycle: cycle},
         :ok <- Run.recover(project) do
      {_project, _nil} = Registry.update_value(Omunculus.Server.Registry, id, fn _ -> project end)
      maybe_schedule_gc(config)
      {:ok, project}
    else
      {:error, reason} -> {:stop, reason}
    end
  end

  @impl true
  def handle_info(:gc_artifacts, project) do
    run_artifact_gc(project)
    {:noreply, project}
  end

  def handle_info(_message, project), do: {:noreply, project}

  defp maybe_schedule_gc(%{store: %{temp_ttl_days: ttl}})
       when is_integer(ttl) and ttl > 0 do
    Process.send_after(self(), :gc_artifacts, @gc_interval_ms)
  end

  defp maybe_schedule_gc(_config), do: :ok

  defp run_artifact_gc(project) do
    case Config.load(project.config_path) do
      {:ok, %{store: %{temp_ttl_days: ttl}} = config} when is_integer(ttl) and ttl > 0 ->
        case Artifacts.GC.sweep(project.conn, config) do
          {:ok, _summary} ->
            :ok

          {:error, reason} ->
            Logger.warning(
              "artifact GC sweep failed for #{project.config_path}: #{inspect(reason)}"
            )
        end

        Process.send_after(self(), :gc_artifacts, @gc_interval_ms)

      {:ok, _config} ->
        :ok

      {:error, reason} ->
        Logger.warning(
          "artifact GC skipped; config load failed for #{project.config_path}: #{inspect(reason)}"
        )

        Process.send_after(self(), :gc_artifacts, @gc_interval_ms)
    end
  rescue
    exception ->
      Logger.warning(
        "artifact GC crashed for #{project.config_path}: #{Exception.message(exception)}"
      )

      Process.send_after(self(), :gc_artifacts, @gc_interval_ms)
  catch
    kind, reason ->
      Logger.warning("artifact GC exited for #{project.config_path}: #{inspect({kind, reason})}")
      Process.send_after(self(), :gc_artifacts, @gc_interval_ms)
  end

  defp fetch_work(project, work_id) do
    case Store.view(project.conn, "work", work_id) do
      {:ok, nil} -> {:error, :not_found}
      {:ok, work} -> {:ok, work}
      error -> error
    end
  end

  defp fetch_request(project, request_id) do
    case Store.view(project.conn, "request", request_id) do
      {:ok, nil} -> {:error, :not_found}
      {:ok, request} -> {:ok, request}
      error -> error
    end
  end

  defp ensure_request_pending(%{status: "pending"}), do: :ok
  defp ensure_request_pending(%{status: "escalated"}), do: {:error, {:reply, :escalated}}
  defp ensure_request_pending(_request), do: {:error, {:reply, :closed}}

  defp fetch_secret_input(project, %{event_id: event_id}) when is_binary(event_id) do
    case Store.view(project.conn, "event", event_id) do
      {:ok, %{body: body}} when is_binary(body) ->
        case Jason.decode(body) do
          {:ok, %{"secret_input" => %{"name" => name} = spec}}
          when is_binary(name) and name != "" ->
            ttl_seconds =
              case Map.get(spec, "ttl_seconds") do
                n when is_integer(n) and n > 0 -> n
                _ -> 300
              end

            one_shot =
              case Map.get(spec, "one_shot") do
                b when is_boolean(b) -> b
                _ -> true
              end

            {:ok, %{name: name, ttl_seconds: ttl_seconds, one_shot: one_shot}}

          _ ->
            {:error, :invalid}
        end

      _ ->
        {:error, :invalid}
    end
  end

  defp fetch_secret_input(_project, _request), do: {:error, :invalid}

  defp resolve_secret_value(params) when is_map(params) do
    value =
      case Map.get(params, "value") do
        v when is_binary(v) and v != "" -> v
        _ -> nil
      end

    account =
      case Map.get(params, "omapass_account") do
        a when is_binary(a) and a != "" -> a
        _ -> nil
      end

    case {value, account} do
      {v, nil} when is_binary(v) ->
        {:ok, v}

      {nil, acct} when is_binary(acct) ->
        case Omunculus.Tools.Omapass.resolve(acct) do
          {:ok, resolved} when is_binary(resolved) and resolved != "" ->
            {:ok, resolved}

          {:ok, _empty} ->
            {:error, {:tool_failed, "omapass returned an empty secret"}}

          {:error, reason} ->
            {:error, {:tool_failed, "omapass secret resolution failed: #{inspect(reason)}"}}
        end

      _ ->
        {:error, :invalid}
    end
  end

  defp resolve_secret_value(_params), do: {:error, :invalid}

  defp maybe_put_provide_option(args, %{options: options}) when is_binary(options) do
    case Jason.decode(options) do
      {:ok, %{"provide" => _}} -> Map.put(args, "option", "provide")
      _ -> args
    end
  end

  defp maybe_put_provide_option(args, _request), do: args

  defp fetch_and_authorize_works(project, principal, work_ids) do
    Enum.reduce_while(work_ids, {:ok, []}, fn work_id, {:ok, acc} ->
      with {:ok, work} <- fetch_work(project, work_id),
           :ok <- check_write_capability(project, principal, work.conversation_id) do
        {:cont, {:ok, acc ++ [work]}}
      else
        error -> {:halt, error}
      end
    end)
  end

  defp check_write_capability(project, principal, nil) do
    Access.check(project, principal, "project.manage_config", nil)
  end

  defp check_write_capability(project, principal, conversation_id) do
    ["conversation.send", "conversation.manage", "project.manage_config"]
    |> Enum.reduce_while({:error, :forbidden}, fn capability, _acc ->
      case Access.check(project, principal, capability, conversation_id) do
        :ok -> {:halt, :ok}
        {:error, :forbidden} -> {:cont, {:error, :forbidden}}
        error -> {:halt, error}
      end
    end)
  end

  defp check_manage_config_or_local(_project, %{issuer: "local"}), do: :ok

  defp check_manage_config_or_local(project, principal) do
    Access.check(project, principal, "project.manage_config")
  end

  defp workspace_root(config, work) do
    name = Config.effective_workspace(config, work)
    base = Config.workspace_root(config, name) || config.root

    if config.conversations && work && work.conversation_id do
      ConversationRoot.root(config, base, work.conversation_id)
    else
      base
    end
  end

  defp spawn_device_poll(project, config, provider_id, session, opts) do
    Task.start(fn ->
      payload =
        case Auth.poll_device(config, provider_id, session, opts) do
          {:ok, _record} ->
            %{
              provider: provider_id,
              status: "authorized",
              user_code: session.user_code
            }

          {:error, reason} ->
            %{
              provider: provider_id,
              status: "failed",
              user_code: session.user_code,
              error: Errors.format(reason)
            }
        end

      try do
        Store.publish(project.conn, {:device_auth, payload})
      rescue
        _ -> :ok
      catch
        :exit, _ -> :ok
      end
    end)
  end

  @doc "Whether a project config holds the `[access]` table the server needs."
  def require_access(%{access: access}) when is_map(access), do: :ok
  def require_access(_), do: {:error, :access_required}

  defp run_command(project, name, args, principal, conversation_id, command_id) do
    hash =
      :crypto.hash(
        :sha256,
        :erlang.term_to_binary({name, args, conversation_id}, [:deterministic])
      )
      |> Base.encode16(case: :lower)

    with :ok <- check_capability(project, principal, name, conversation_id),
         :ok <- ensure_target_conversation(project, name, args, conversation_id),
         {:ok, receipt} <- Access.receipt(project, principal, command_id),
         {:ok, result} <-
           dispatch_or_replay(
             project,
             name,
             args,
             principal,
             conversation_id,
             command_id,
             hash,
             receipt
           ) do
      {:ok, result}
    end
  end

  # What a job call needs depends on the action and the job's conversation:
  # `Operations.call/5` checks it, on the principal.
  defp check_capability(_project, _principal, "jobs", _conversation_id), do: :ok

  defp check_capability(project, principal, name, conversation_id),
    do: Access.check(project, principal, capability(name), conversation_id)

  defp capability("ask"), do: "conversation.send"
  defp capability("escalate"), do: "conversation.reply"
  defp capability("send"), do: "conversation.send"
  defp capability("reply"), do: "conversation.reply"
  defp capability("comment"), do: "conversation.comment"
  defp capability("inbox_read"), do: "conversation.read"
  defp capability("revert"), do: "project.manage_config"

  defp ensure_target_conversation(_project, name, _args, _conversation_id)
       when name in ~w(revert jobs),
       do: :ok

  defp ensure_target_conversation(project, "escalate", args, conversation_id) do
    with {:ok, origins} <- Omunculus.Tools.Args.object(args, "origins") do
      Enum.reduce_while(Map.values(origins), :ok, fn id, :ok ->
        case target_conversation(project, :request, id, conversation_id) do
          :ok -> {:cont, :ok}
          error -> {:halt, error}
        end
      end)
    end
  end

  defp ensure_target_conversation(project, name, args, conversation_id) do
    target =
      case name do
        "ask" ->
          nil

        "send" ->
          if(args["work_id"], do: {:work, args["work_id"]})

        "reply" ->
          {:request, args["request_id"]}

        "comment" ->
          cond do
            args["work_id"] -> {:work, args["work_id"]}
            args["request_id"] -> {:request, args["request_id"]}
            args["inbox_id"] -> {:inbox, args["inbox_id"]}
          end

        "inbox_read" ->
          {:inbox, args["inbox_id"]}
      end

    case target do
      nil ->
        :ok

      {type, id} ->
        target_conversation(project, type, id, conversation_id)
    end
  end

  defp target_conversation(project, type, id, conversation_id) do
    case Access.conversation_for(project, type, id) do
      {:ok, ^conversation_id} -> :ok
      _ -> {:error, :not_found}
    end
  end

  defp dispatch_or_replay(
         _project,
         _name,
         _args,
         _principal,
         _conversation_id,
         _command_id,
         hash,
         %{operation: hash} = receipt
       ),
       do: receipt_result(receipt)

  defp dispatch_or_replay(
         _project,
         _name,
         _args,
         _principal,
         _conversation_id,
         _command_id,
         _hash,
         %{}
       ),
       do: {:error, :command_id_conflict}

  defp dispatch_or_replay(project, name, args, principal, conversation_id, command_id, hash, nil) do
    actor = %{
      principal: principal,
      conversation_id: conversation_id,
      command_id: command_id,
      command_hash: hash
    }

    with {:ok, _out, _events} <- Operations.call(project, name, args, actor),
         {:ok, receipt} <- Access.receipt(project, principal, command_id) do
      case receipt do
        nil -> {:error, :missing_command_receipt}
        receipt -> receipt_result(receipt)
      end
    else
      error -> error
    end
  end

  defp receipt_result(%{result: result}) do
    case Jason.decode!(result) do
      %{"ok" => true} = response -> {:ok, Map.delete(response, "ok")}
      %{"ok" => false, "message" => message} -> {:error, {:tool_failed, message}}
    end
  end

  @impl true
  def terminate(_reason, project) do
    GenServer.call(project.cycle, :await, :infinity)
    GenServer.stop(project.cycle)
    Project.close(project)
  end
end
