defmodule Omunculus.Tools.ProjectDispatch do
  @moduledoc """
  Builtin `project_dispatch` tool: routes prompts from a central coordinator
  agent to depth-0 agents of other registered projects (local or remote peer
  nodes) while preserving store, sandbox, and memory isolation.
  """

  alias Omunculus.{Config, Errors, Id, Operations, Project, Server}
  alias Omunculus.Store.Access
  alias Omunculus.Tools.{Args, Out, Record, ServerProject}

  @max_wait_ms 15_000
  @max_reply_bytes 2_000
  @max_runs 10
  @max_works 20
  @remote_poll_ms 100

  @spec run(map) :: map
  def run(%{args: args} = input) when is_map(args) do
    caller_config_path = Map.get(input, :config_path)

    case args["action"] do
      "send" -> dispatch_send(args, caller_config_path)
      "status" -> dispatch_status(args, caller_config_path)
      _ -> Out.fail("action must be send or status")
    end
  end

  def run(_input), do: Out.fail("args required")

  defp dispatch_send(args, caller_config_path) do
    server_config = ServerProject.resolve_server_config(args)

    with {:ok, target_project} <- Args.fetch(args, "project"),
         {:ok, message} <- Args.fetch(args, "message"),
         {:ok, wait_ms} <- parse_wait_ms(args),
         node_id = Args.present(args, "node"),
         {:ok, server} <- Server.Config.load(server_config) do
      if is_binary(node_id) do
        send_remote(server, node_id, target_project, message, args, wait_ms)
      else
        send_local(server, target_project, message, args, wait_ms, caller_config_path)
      end
    else
      {:error, message} when is_binary(message) -> Out.fail(message)
      {:error, reason} -> Out.fail(Errors.format(reason))
    end
  end

  defp dispatch_status(args, caller_config_path) do
    server_config = ServerProject.resolve_server_config(args)

    with {:ok, target_project} <- Args.fetch(args, "project"),
         node_id = Args.present(args, "node"),
         {:ok, server} <- Server.Config.load(server_config) do
      if is_binary(node_id) do
        status_remote(server, node_id, target_project, Args.present(args, "conversation_id"))
      else
        status_local(
          server,
          target_project,
          Args.present(args, "conversation_id"),
          caller_config_path
        )
      end
    else
      {:error, message} when is_binary(message) -> Out.fail(message)
      {:error, reason} -> Out.fail(Errors.format(reason))
    end
  end

  defp send_local(server, target_id, message, args, wait_ms, caller_config_path) do
    with {:ok, target_config_path} <- fetch_local_project(server, target_id),
         :ok <- reject_self_dispatch(target_id, target_config_path, caller_config_path),
         {:ok, target_config} <- Config.load(target_config_path),
         {:ok, agent} <- resolve_target_agent(target_config, args, target_id) do
      send_args =
        %{"message" => message, "agent" => agent}
        |> Args.put_present("subject", args)

      if live_project?(target_id) do
        send_local_live(
          target_id,
          send_args,
          Args.present(args, "conversation_id"),
          wait_ms
        )
      else
        send_local_offline(
          target_id,
          target_config,
          send_args,
          Args.present(args, "conversation_id")
        )
      end
    else
      {:error, message} when is_binary(message) -> Out.fail(message)
      {:error, reason} -> Out.fail(Errors.format(reason))
    end
  end

  defp send_local_live(target_id, send_args, requested_cid, wait_ms) do
    principal = Operations.local_principal()

    if wait_ms > 0 do
      Server.Project.subscribe(target_id)
    end

    with {:ok, conversation_id} <-
           resolve_live_conversation(target_id, principal, requested_cid, true),
         prior_run_ids = live_run_ids(target_id, principal, conversation_id, wait_ms),
         {:ok, _accepted} <-
           Server.Project.command(
             target_id,
             "send",
             send_args,
             principal,
             conversation_id,
             Id.new()
           ) do
      if wait_ms > 0 do
        deadline = System.monotonic_time(:millisecond) + wait_ms
        wait_live_runs(target_id, principal, conversation_id, prior_run_ids, deadline)
      end

      status =
        case read_live_status(target_id, principal, conversation_id) do
          {:ok, summary} -> summary
          {:error, _reason} -> %{conversation_id: conversation_id}
        end

      Out.ok(
        Jason.encode!(%{
          project: target_id,
          node: nil,
          conversation_id: conversation_id,
          dispatched: true,
          status: status
        })
      )
    else
      {:error, message} when is_binary(message) -> Out.fail(message)
      {:error, reason} -> Out.fail(Errors.format(reason))
    end
  end

  defp send_local_offline(target_id, target_config, send_args, requested_cid) do
    principal = Operations.local_principal()

    case Project.open(target_config) do
      {:ok, project} ->
        try do
          with {:ok, conversation_id} <-
                 resolve_offline_conversation(
                   project,
                   target_config,
                   principal,
                   requested_cid,
                   true
                 ),
               {:ok, _out, _events} <-
                 Operations.call(
                   project,
                   "send",
                   send_args,
                   %{principal: principal, conversation_id: conversation_id}
                 ) do
            status =
              case read_offline_status(project, principal, conversation_id) do
                {:ok, summary} -> summary
                {:error, _reason} -> %{conversation_id: conversation_id}
              end

            Out.ok(
              Jason.encode!(%{
                project: target_id,
                node: nil,
                conversation_id: conversation_id,
                dispatched: true,
                status: status
              })
            )
          else
            {:error, message} when is_binary(message) -> Out.fail(message)
            {:error, reason} -> Out.fail(Errors.format(reason))
          end
        after
          Project.close(project)
        end

      {:error, reason} ->
        Out.fail(Errors.format(reason))
    end
  end

  defp status_local(server, target_id, requested_cid, caller_config_path) do
    with {:ok, target_config_path} <- fetch_local_project(server, target_id),
         :ok <- reject_self_dispatch(target_id, target_config_path, caller_config_path) do
      principal = Operations.local_principal()

      if live_project?(target_id) do
        with {:ok, conversation_id} <-
               resolve_live_conversation(target_id, principal, requested_cid, false),
             {:ok, summary} <- read_live_status(target_id, principal, conversation_id) do
          Out.ok(
            Jason.encode!(
              Map.merge(summary, %{
                project: target_id,
                node: nil,
                conversation_id: conversation_id
              })
            )
          )
        else
          {:error, message} when is_binary(message) -> Out.fail(message)
          {:error, reason} -> Out.fail(Errors.format(reason))
        end
      else
        with {:ok, target_config} <- Config.load(target_config_path),
             {:ok, project} <- Project.open(target_config) do
          try do
            with {:ok, conversation_id} <-
                   resolve_offline_conversation(
                     project,
                     target_config,
                     principal,
                     requested_cid,
                     false
                   ),
                 {:ok, summary} <- read_offline_status(project, principal, conversation_id) do
              Out.ok(
                Jason.encode!(
                  Map.merge(summary, %{
                    project: target_id,
                    node: nil,
                    conversation_id: conversation_id
                  })
                )
              )
            end
          after
            Project.close(project)
          end
        else
          {:error, message} when is_binary(message) -> Out.fail(message)
          {:error, reason} -> Out.fail(Errors.format(reason))
        end
      end
    else
      {:error, message} when is_binary(message) -> Out.fail(message)
      {:error, reason} -> Out.fail(Errors.format(reason))
    end
  end

  defp send_remote(server, node_id, target_id, message, args, wait_ms) do
    with {:ok, node} <- fetch_remote_node(server, node_id),
         base_url = String.trim_trailing(node.url, "/"),
         headers = remote_headers(node),
         {:ok, conversation_id} <-
           resolve_remote_conversation(
             base_url,
             headers,
             target_id,
             Args.present(args, "conversation_id"),
             true
           ),
         payload =
           %{"message" => message, "agent" => Args.present(args, "agent") || "concierge"}
           |> Args.put_present("subject", args),
         :ok <-
           remote_post_message(base_url, headers, target_id, conversation_id, payload) do
      if wait_ms > 0 do
        deadline = System.monotonic_time(:millisecond) + wait_ms
        wait_remote_runs(base_url, headers, target_id, conversation_id, deadline)
      end

      status =
        case read_remote_status(base_url, headers, target_id, conversation_id) do
          {:ok, summary} -> summary
          {:error, _reason} -> %{conversation_id: conversation_id}
        end

      Out.ok(
        Jason.encode!(%{
          project: target_id,
          node: node_id,
          conversation_id: conversation_id,
          dispatched: true,
          status: status
        })
      )
    else
      {:error, message} when is_binary(message) -> Out.fail(message)
      {:error, reason} -> Out.fail(Errors.format(reason))
    end
  end

  defp status_remote(server, node_id, target_id, requested_cid) do
    with {:ok, node} <- fetch_remote_node(server, node_id),
         base_url = String.trim_trailing(node.url, "/"),
         headers = remote_headers(node),
         {:ok, conversation_id} <-
           resolve_remote_conversation(base_url, headers, target_id, requested_cid, false),
         {:ok, summary} <- read_remote_status(base_url, headers, target_id, conversation_id) do
      Out.ok(
        Jason.encode!(
          Map.merge(summary, %{
            project: target_id,
            node: node_id,
            conversation_id: conversation_id
          })
        )
      )
    else
      {:error, message} when is_binary(message) -> Out.fail(message)
      {:error, reason} -> Out.fail(Errors.format(reason))
    end
  end

  defp fetch_local_project(server, target_id) do
    case Map.fetch(server.projects, target_id) do
      {:ok, config_path} -> {:ok, Path.expand(config_path)}
      :error -> {:error, "unknown project: #{target_id}"}
    end
  end

  defp reject_self_dispatch(target_id, target_config_path, caller_config_path)
       when is_binary(caller_config_path) do
    if Path.expand(target_config_path) == Path.expand(caller_config_path) do
      {:error, "refused: cannot dispatch to caller's own project (#{target_id})"}
    else
      :ok
    end
  end

  defp reject_self_dispatch(_target_id, _target_config_path, _caller_config_path), do: :ok

  defp resolve_target_agent(config, args, target_id) do
    agent = Args.present(args, "agent") || config.default_agent || first_depth0_agent(config)

    if is_binary(agent) and agent != "" do
      {:ok, agent}
    else
      {:error, "no depth-0 agent configured in project #{target_id}"}
    end
  end

  defp first_depth0_agent(%{agents: agents}) when is_map(agents) do
    agents
    |> Enum.sort_by(fn {name, _spec} -> name end)
    |> Enum.find_value(fn {name, spec} ->
      if spec.depth == 0 and not Map.get(spec, :workflow_only, false), do: name
    end)
  end

  defp first_depth0_agent(_config), do: nil

  defp live_project?(project_id) do
    case Registry.lookup(Omunculus.Server.Registry, project_id) do
      [{_pid, %Project{}}] -> true
      _ -> false
    end
  rescue
    ArgumentError -> false
  end

  defp resolve_live_conversation(target_id, principal, cid, _create?) when is_binary(cid) do
    with {:ok, _conversation} <- Server.Project.conversation(target_id, principal, cid) do
      {:ok, cid}
    end
  end

  defp resolve_live_conversation(target_id, principal, nil, create?) do
    with {:ok, conversations} <- Server.Project.conversations(target_id, principal) do
      case conversations do
        [primary | _] ->
          {:ok, primary.id}

        [] when create? ->
          with {:ok, %{id: id}} <-
                 Server.Project.create_conversation(target_id, principal, Id.new()) do
            {:ok, id}
          end

        [] ->
          {:ok, nil}
      end
    end
  end

  defp resolve_offline_conversation(project, _config, principal, cid, _create?)
       when is_binary(cid) do
    with {:ok, _conversation} <- Access.conversation(project, principal, cid) do
      {:ok, cid}
    end
  end

  defp resolve_offline_conversation(_project, %{access: nil}, _principal, nil, _create?),
    do: {:ok, nil}

  defp resolve_offline_conversation(project, _config, principal, nil, create?) do
    with {:ok, conversations} <- Access.conversations(project, principal) do
      case conversations do
        [primary | _] ->
          {:ok, primary.id}

        [] when create? ->
          with {:ok, %{id: id}} <- Access.create_conversation(project, principal, Id.new()) do
            {:ok, id}
          end

        [] ->
          {:ok, nil}
      end
    end
  end

  defp live_run_ids(_target_id, _principal, _conversation_id, 0), do: MapSet.new()

  defp live_run_ids(target_id, principal, conversation_id, _wait_ms) do
    case Server.Project.list(target_id, principal, conversation_id, :runs) do
      {:ok, runs} -> MapSet.new(runs, & &1.id)
      _ -> MapSet.new()
    end
  end

  defp wait_live_runs(target_id, principal, conversation_id, prior_run_ids, deadline) do
    now = System.monotonic_time(:millisecond)

    if now >= deadline do
      :ok
    else
      case Server.Project.list(target_id, principal, conversation_id, :runs) do
        {:ok, runs} ->
          has_new_run? = Enum.any?(runs, &(not MapSet.member?(prior_run_ids, &1.id)))
          any_open? = Enum.any?(runs, &(&1.status == "open"))

          if has_new_run? and not any_open? do
            :ok
          else
            await_store_event(min(deadline - now, 100))
            wait_live_runs(target_id, principal, conversation_id, prior_run_ids, deadline)
          end

        _ ->
          await_store_event(min(deadline - now, 100))
          wait_live_runs(target_id, principal, conversation_id, prior_run_ids, deadline)
      end
    end
  end

  defp await_store_event(timeout_ms) when timeout_ms > 0 do
    receive do
      {:store, _owner, _msg} -> :ok
    after
      timeout_ms -> :ok
    end
  end

  defp await_store_event(_timeout_ms), do: :ok

  defp read_live_status(_target_id, _principal, nil) do
    {:ok, %{runs: [], works: [], pending_requests: 0, last_reply: nil}}
  end

  defp read_live_status(target_id, principal, conversation_id) do
    with {:ok, snapshot} <- Server.Project.snapshot(target_id, principal, conversation_id),
         {:ok, events} <- Server.Project.events(target_id, principal, conversation_id, 0) do
      {:ok, summarize_local(snapshot.items, events)}
    end
  end

  defp read_offline_status(_project, _principal, nil) do
    {:ok, %{runs: [], works: [], pending_requests: 0, last_reply: nil}}
  end

  defp read_offline_status(project, principal, conversation_id) do
    with {:ok, snapshot} <- Access.snapshot(project, principal, conversation_id),
         {:ok, events} <- Access.events(project, principal, conversation_id, 0) do
      {:ok, summarize_local(snapshot.items, events)}
    end
  end

  defp summarize_local(items, events) do
    runs =
      items
      |> Map.get(:runs, [])
      |> Enum.take(-@max_runs)
      |> Enum.map(fn run ->
        %{
          id: run.id,
          agent: run.agent,
          status: run.status,
          work_id: run.work_id,
          started_at: run.started_at,
          finished_at: run.finished_at
        }
      end)

    works =
      items
      |> Map.get(:works, [])
      |> Enum.take(-@max_works)
      |> Enum.map(fn work ->
        %{
          id: work.id,
          title: work.title,
          state: work.state,
          assignee: work.assignee,
          stage: work.stage
        }
      end)

    pending_requests =
      items
      |> Map.get(:requests, [])
      |> Enum.count(&(&1.status == "pending"))

    last_reply =
      events
      |> Enum.reverse()
      |> Enum.find_value(fn
        %{type: "model", body: body} ->
          text = body |> Record.answer() |> String.trim()
          if text != "", do: Out.cut(text, @max_reply_bytes)

        _ ->
          nil
      end)

    %{
      runs: runs,
      works: works,
      pending_requests: pending_requests,
      last_reply: last_reply
    }
  end

  defp fetch_remote_node(server, node_id) do
    case Enum.find(server.nodes, &(&1.id == node_id)) do
      nil ->
        {:error, "unknown remote node: #{node_id}"}

      %{url: url} = node when is_binary(url) and url != "" ->
        {:ok, node}

      _socket_only ->
        {:error, "remote node #{node_id} has no HTTP url configured"}
    end
  end

  defp remote_headers(node) do
    token =
      cond do
        is_binary(node.token) and node.token != "" -> node.token
        is_binary(node.token_env) and node.token_env != "" -> System.get_env(node.token_env)
        true -> nil
      end

    if is_binary(token) and token != "" do
      [{"authorization", "Bearer " <> token}]
    else
      []
    end
  end

  defp resolve_remote_conversation(_base_url, _headers, _project_id, cid, _create?)
       when is_binary(cid),
       do: {:ok, cid}

  defp resolve_remote_conversation(base_url, headers, project_id, nil, create?) do
    url = "#{base_url}/v1/projects/#{URI.encode(project_id)}/conversations"

    case Req.get(url, headers: headers, redirect: false, retry: false, receive_timeout: 10_000) do
      {:ok, %Req.Response{status: 200, body: %{"items" => [%{"id" => cid} | _]}}} ->
        {:ok, cid}

      {:ok, %Req.Response{status: 200, body: %{"items" => []}}} when create? ->
        create_headers = [{"idempotency-key", Id.new()} | headers]

        case Req.post(url,
               json: %{},
               headers: create_headers,
               redirect: false,
               retry: false,
               receive_timeout: 10_000
             ) do
          {:ok, %Req.Response{status: status, body: %{"id" => cid}}} when status in 200..299 ->
            {:ok, cid}

          {:ok, %Req.Response{status: status}} ->
            {:error, "remote conversation creation failed with HTTP #{status}"}

          {:error, reason} ->
            {:error, "remote node unreachable: #{inspect(reason)}"}
        end

      {:ok, %Req.Response{status: 200, body: %{"items" => []}}} ->
        {:ok, nil}

      {:ok, %Req.Response{status: status}} ->
        {:error, "remote conversation lookup failed with HTTP #{status}"}

      {:error, reason} ->
        {:error, "remote node unreachable: #{inspect(reason)}"}
    end
  end

  defp remote_post_message(base_url, headers, project_id, conversation_id, payload) do
    url =
      "#{base_url}/v1/projects/#{URI.encode(project_id)}/conversations/#{URI.encode(conversation_id)}/messages"

    post_headers = [{"idempotency-key", Id.new()} | headers]

    case Req.post(url,
           json: payload,
           headers: post_headers,
           redirect: false,
           retry: false,
           receive_timeout: 10_000
         ) do
      {:ok, %Req.Response{status: status}} when status in 200..299 ->
        :ok

      {:ok, %Req.Response{status: status, body: body}} ->
        {:error, "remote dispatch failed with HTTP #{status}: #{inspect(body)}"}

      {:error, reason} ->
        {:error, "remote node unreachable: #{inspect(reason)}"}
    end
  end

  defp wait_remote_runs(base_url, headers, project_id, conversation_id, deadline) do
    now = System.monotonic_time(:millisecond)

    if now >= deadline do
      :ok
    else
      timeout_ms = min(deadline - now, 10_000)

      case fetch_remote_snapshot(base_url, headers, project_id, conversation_id, timeout_ms) do
        {:ok, %{"runs" => [_ | _] = runs}} ->
          if Enum.any?(runs, &(&1["status"] == "open")) do
            receive do
            after
              min(@remote_poll_ms, deadline - now) -> :ok
            end

            wait_remote_runs(base_url, headers, project_id, conversation_id, deadline)
          else
            :ok
          end

        _ ->
          receive do
          after
            min(@remote_poll_ms, deadline - now) -> :ok
          end

          wait_remote_runs(base_url, headers, project_id, conversation_id, deadline)
      end
    end
  end

  defp read_remote_status(_base_url, _headers, _project_id, nil) do
    {:ok, %{runs: [], works: [], pending_requests: 0, last_reply: nil}}
  end

  defp read_remote_status(base_url, headers, project_id, conversation_id) do
    with {:ok, snapshot} <- fetch_remote_snapshot(base_url, headers, project_id, conversation_id),
         {:ok, events} <- fetch_remote_events(base_url, headers, project_id, conversation_id) do
      runs =
        snapshot
        |> Map.get("runs", [])
        |> Enum.take(-@max_runs)
        |> Enum.map(fn run ->
          %{
            id: run["id"],
            agent: run["agent"],
            status: run["status"],
            work_id: run["work_id"],
            started_at: run["started_at"],
            finished_at: run["finished_at"]
          }
        end)

      works =
        snapshot
        |> Map.get("works", [])
        |> Enum.take(-@max_works)
        |> Enum.map(fn work ->
          %{
            id: work["id"],
            title: work["title"],
            state: work["state"],
            assignee: work["assignee"],
            stage: work["stage"]
          }
        end)

      pending_requests =
        snapshot
        |> Map.get("requests", [])
        |> Enum.count(&(&1["status"] == "pending"))

      last_reply =
        events
        |> Enum.reverse()
        |> Enum.find_value(fn
          %{"type" => "model", "body" => body} ->
            text = body |> Record.answer() |> String.trim()
            if text != "", do: Out.cut(text, @max_reply_bytes)

          _ ->
            nil
        end)

      {:ok,
       %{
         runs: runs,
         works: works,
         pending_requests: pending_requests,
         last_reply: last_reply
       }}
    end
  end

  defp fetch_remote_snapshot(base_url, headers, project_id, conversation_id, timeout_ms \\ 10_000) do
    url =
      "#{base_url}/v1/projects/#{URI.encode(project_id)}/conversations/#{URI.encode(conversation_id)}/snapshot"

    case Req.get(url,
           headers: headers,
           redirect: false,
           retry: false,
           receive_timeout: max(timeout_ms, 1)
         ) do
      {:ok, %Req.Response{status: 200, body: body}} when is_map(body) ->
        {:ok, body}

      {:ok, %Req.Response{status: status}} ->
        {:error, "remote snapshot failed with HTTP #{status}"}

      {:error, reason} ->
        {:error, "remote node unreachable: #{inspect(reason)}"}
    end
  end

  defp fetch_remote_events(base_url, headers, project_id, conversation_id, timeout_ms \\ 10_000) do
    url =
      "#{base_url}/v1/projects/#{URI.encode(project_id)}/conversations/#{URI.encode(conversation_id)}/events"

    case Req.get(url,
           headers: headers,
           redirect: false,
           retry: false,
           receive_timeout: max(timeout_ms, 1)
         ) do
      {:ok, %Req.Response{status: 200, body: %{"events" => events}}} when is_list(events) ->
        {:ok, events}

      {:ok, %Req.Response{status: status}} ->
        {:error, "remote events failed with HTTP #{status}"}

      {:error, reason} ->
        {:error, "remote node unreachable: #{inspect(reason)}"}
    end
  end

  defp parse_wait_ms(args) do
    case Map.get(args, "wait_ms") do
      nil ->
        {:ok, 0}

      ms when is_integer(ms) and ms >= 0 and ms <= @max_wait_ms ->
        {:ok, ms}

      text when is_binary(text) ->
        case Integer.parse(text) do
          {ms, ""} when ms >= 0 and ms <= @max_wait_ms -> {:ok, ms}
          _ -> {:error, "wait_ms must be an integer between 0 and #{@max_wait_ms}"}
        end

      _ ->
        {:error, "wait_ms must be an integer between 0 and #{@max_wait_ms}"}
    end
  end
end
