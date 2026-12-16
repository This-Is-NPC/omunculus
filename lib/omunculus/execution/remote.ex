defmodule Omunculus.Execution.Remote do
  @moduledoc """
  Runs commands on a remote worker node over either HTTP+Bearer (`POST /v1/exec`)
  or BEAM Erlang distribution (`:rpc.call/5` to the remote node's Bubblewrap
  backend), delivering output and exit status using the same `{:execution, ref, ...}`
  message protocol expected by `Omunculus.Execution.Process`.
  """

  @behaviour Omunculus.Execution.Backend

  alias Omunculus.{Auth, Config, Execution}
  alias Omunculus.Execution.{Command, Policy}

  @stream_state :omunculus_remote_stream
  @default_timeout_ms 30_000
  @stdin_grace_ms 20

  defmodule Handle do
    @moduledoc false
    @enforce_keys [:coordinator, :owner, :ref, :node, :transport, :state]
    defstruct @enforce_keys
  end

  @impl true
  def start(%Command{} = command, %Policy{} = policy, owner, ref)
      when is_pid(owner) and is_reference(ref) do
    with :ok <- validate_command(command),
         {:ok, node_spec} <- resolve_node_spec(policy),
         {:ok, transport} <- detect_transport(node_spec),
         {:ok, token} <- resolve_token(node_spec, policy) do
      # Slot 1: exit_sent (0 | 1); slot 2: exit_code (-1 until exited).
      atomic = :atomics.new(2, signed: true)
      :atomics.put(atomic, 2, -1)

      coordinator =
        spawn_coordinator(command, policy, node_spec, transport, token, owner, ref, atomic)

      {:ok,
       %Handle{
         coordinator: coordinator,
         owner: owner,
         ref: ref,
         node: node_spec.name,
         transport: transport,
         state: atomic
       }}
    end
  end

  def start(_command, _policy, _owner, _ref), do: {:error, :invalid_command}

  @impl true
  def write(%Handle{coordinator: pid}, data) do
    call_coordinator(pid, {:write, IO.iodata_to_binary(data)})
  end

  @impl true
  def close_input(%Handle{coordinator: pid}) do
    call_coordinator(pid, :close_input)
  end

  @impl true
  def stop(%Handle{coordinator: pid, owner: owner, ref: ref, state: atomic}, _reason) do
    stop_coordinator(pid)
    maybe_send_exit(owner, ref, atomic, 1)
    :ok
  end

  @impl true
  def interrupt(%Handle{}), do: :ok

  @impl true
  def cleanup(%Handle{coordinator: pid}) do
    stop_coordinator(pid)
    :ok
  end

  @impl true
  def exit_status(%Handle{state: atomic}, fallback) do
    case :atomics.get(atomic, 2) do
      code when code >= 0 -> code
      _ -> fallback
    end
  end

  defp validate_command(%Command{} = command) do
    if Command.valid?(command), do: :ok, else: {:error, :invalid_command}
  end

  defp resolve_node_spec(policy) do
    config = resolve_config(policy)
    nodes = resolve_nodes_map(policy, config)
    target = resolve_target(policy, config)

    case target do
      nil ->
        {:error, {:remote_node, "default", :unknown}}

      name when is_binary(name) and name != "" ->
        case Map.fetch(nodes, name) do
          {:ok, spec} when is_map(spec) -> {:ok, normalize_spec(name, spec)}
          _ -> {:error, {:remote_node, name, :unknown}}
        end

      spec when is_map(spec) ->
        name =
          fetch_string(spec, :name) ||
            fetch_string(spec, :url) ||
            fetch_node_name(spec) ||
            "remote"

        {:ok, normalize_spec(name, spec)}

      other ->
        {:error, {:remote_node, to_string(other), :unknown}}
    end
  end

  defp resolve_config(policy) do
    candidates = [
      Map.get(policy, :config),
      map_get(policy.limits, :config),
      app_env_get(:config)
    ]

    Enum.find(candidates, &match?(%Config{}, &1))
  end

  defp resolve_nodes_map(policy, config) do
    [
      app_env_map(:remote_nodes),
      app_env_get(:nodes),
      config && config.nodes,
      map_get(policy.limits, :nodes),
      Map.get(policy, :nodes)
    ]
    |> Enum.filter(&is_map/1)
    |> Enum.reduce(%{}, &Map.merge(&2, &1))
  end

  defp resolve_target(policy, config) do
    workspace_node =
      case {config, policy.workspace} do
        {%Config{workspaces: workspaces}, %{name: name}} when is_binary(name) ->
          case Map.get(workspaces, name) do
            %{node: node} when is_binary(node) -> node
            _ -> nil
          end

        _ ->
          nil
      end

    Map.get(policy, :remote_node) ||
      Map.get(policy, :node) ||
      map_get(policy.limits, :remote_node) ||
      map_get(policy.limits, :node) ||
      map_get(policy.workspace, :node) ||
      workspace_node ||
      (config && config.execution.node) ||
      app_env_get(:node)
  end

  defp normalize_spec(name, spec) do
    %{
      name: name,
      url: fetch_string(spec, :url),
      node: fetch_node_field(spec),
      token_env: fetch_string(spec, :token_env),
      token: fetch_string(spec, :token),
      auth: fetch_string(spec, :auth)
    }
  end

  defp detect_transport(%{name: name, url: url}) when is_binary(url) and url != "" do
    case URI.parse(url) do
      %URI{scheme: scheme, host: host}
      when scheme in ["http", "https"] and is_binary(host) and host != "" ->
        {:ok, :http}

      _ ->
        {:error, {:remote_node, name, :unreachable}}
    end
  end

  defp detect_transport(%{node: node}) when is_binary(node) and node != "", do: {:ok, :beam}

  defp detect_transport(%{node: node}) when is_atom(node) and node not in [nil, true, false],
    do: {:ok, :beam}

  defp detect_transport(%{name: name}), do: {:error, {:remote_node, name, :unknown}}

  defp resolve_token(%{token: token}, _policy) when is_binary(token) and token != "",
    do: {:ok, token}

  defp resolve_token(%{token_env: env_var}, _policy) when is_binary(env_var) and env_var != "" do
    case System.get_env(env_var) do
      value when is_binary(value) and value != "" -> {:ok, value}
      _ -> {:ok, nil}
    end
  end

  defp resolve_token(%{name: name, auth: provider}, policy)
       when is_binary(provider) and provider != "" do
    case resolve_config(policy) do
      %Config{} = config ->
        case Auth.credential(config, provider) do
          {:ok, %{access: access}} when is_binary(access) and access != "" -> {:ok, access}
          {:ok, _} -> {:ok, nil}
          {:error, _reason} -> {:error, {:remote_node, name, :unauthorized}}
        end

      nil ->
        {:error, {:remote_node, name, :unauthorized}}
    end
  end

  defp resolve_token(_spec, _policy), do: {:ok, nil}

  defp spawn_coordinator(command, policy, node_spec, transport, token, owner, ref, atomic) do
    caller = self()

    fun = fn ->
      Process.flag(:trap_exit, true)
      owner_monitor = if owner == caller, do: nil, else: Process.monitor(owner)

      coordinator_buffering(
        command,
        policy,
        node_spec,
        transport,
        token,
        owner,
        owner_monitor,
        ref,
        atomic,
        [],
        false
      )
    end

    if owner == caller, do: spawn_link(fun), else: spawn(fun)
  end

  defp coordinator_buffering(
         command,
         policy,
         node_spec,
         transport,
         token,
         owner,
         owner_monitor,
         ref,
         atomic,
         chunks,
         written?
       ) do
    timeout = if written?, do: :infinity, else: @stdin_grace_ms

    receive do
      {:call, call_ref, from, {:write, chunk}} ->
        send(from, {call_ref, :ok})

        coordinator_buffering(
          command,
          policy,
          node_spec,
          transport,
          token,
          owner,
          owner_monitor,
          ref,
          atomic,
          [chunk | chunks],
          true
        )

      {:call, call_ref, from, :close_input} ->
        send(from, {call_ref, :ok})
        stdin = chunks |> Enum.reverse() |> IO.iodata_to_binary()

        start_runner(
          command,
          policy,
          node_spec,
          transport,
          token,
          stdin,
          owner,
          owner_monitor,
          ref,
          atomic
        )

      {:stop, stop_ref, from} ->
        send(from, {stop_ref, :ok})
        :ok

      {:EXIT, ^owner, _reason} ->
        :ok

      {:DOWN, ^owner_monitor, :process, ^owner, _reason} when not is_nil(owner_monitor) ->
        :ok
    after
      timeout ->
        start_runner(
          command,
          policy,
          node_spec,
          transport,
          token,
          "",
          owner,
          owner_monitor,
          ref,
          atomic
        )
    end
  end

  defp start_runner(
         command,
         policy,
         node_spec,
         transport,
         token,
         stdin,
         owner,
         owner_monitor,
         ref,
         atomic
       ) do
    runner =
      spawn_link(fn ->
        case transport do
          :http -> execute_http(command, policy, node_spec, token, stdin, owner, ref, atomic)
          :beam -> execute_beam(command, policy, node_spec, stdin, owner, ref, atomic)
        end
      end)

    coordinator_running(runner, node_spec.name, owner, owner_monitor, ref, atomic)
  end

  defp coordinator_running(runner, node_name, owner, owner_monitor, ref, atomic) do
    receive do
      {:call, call_ref, from, _message} ->
        send(from, {call_ref, {:error, :input_closed}})
        coordinator_running(runner, node_name, owner, owner_monitor, ref, atomic)

      {:stop, stop_ref, from} ->
        kill_runner(runner)
        send(from, {stop_ref, :ok})
        :ok

      {:EXIT, ^runner, :normal} ->
        :ok

      {:EXIT, ^runner, reason} ->
        send_error(owner, ref, atomic, {:remote_node, node_name, reason})
        :ok

      {:EXIT, ^owner, _reason} ->
        kill_runner(runner)
        :ok

      {:DOWN, ^owner_monitor, :process, ^owner, _reason} when not is_nil(owner_monitor) ->
        kill_runner(runner)
        :ok
    end
  end

  defp kill_runner(runner) do
    Process.exit(runner, :kill)

    receive do
      {:EXIT, ^runner, _reason} -> :ok
    after
      200 -> :ok
    end
  end

  defp execute_http(command, policy, node_spec, token, stdin, owner, ref, atomic) do
    timeout_ms = timeout_ms(policy)
    endpoint = String.trim_trailing(node_spec.url, "/") <> "/v1/exec"

    payload =
      %{
        "command" => command.program,
        "args" => command.args,
        "stdin" => stdin,
        "cwd" => command.cwd || map_get(policy.workspace, :root),
        "timeout_ms" => timeout_ms
      }
      |> maybe_put("script", command.script)

    headers =
      case token do
        value when is_binary(value) and value != "" -> [{"authorization", "Bearer " <> value}]
        _ -> []
      end

    initial_state = %{buffer: "", exit_code: nil, error: nil, streamed: false}

    into = fn {:data, chunk}, {req, resp} ->
      state = Req.Response.get_private(resp, @stream_state, initial_state)
      next = consume_http_chunk(resp, state, chunk, owner, ref)
      {:cont, {req, Req.Response.put_private(resp, @stream_state, next)}}
    end

    case Req.post(
           endpoint,
           json: payload,
           headers: headers,
           receive_timeout: timeout_ms,
           connect_options: [timeout: min(timeout_ms, 5_000)],
           redirect: false,
           retry: false,
           compressed: false,
           into: into
         ) do
      {:ok, %Req.Response{status: status} = resp} when status in 200..299 ->
        state = Req.Response.get_private(resp, @stream_state, initial_state)
        finish_http_ok(resp, state, node_spec.name, owner, ref, atomic)

      {:ok, %Req.Response{status: status}} when status in [401, 403] ->
        send_error(owner, ref, atomic, {:remote_node, node_spec.name, :unauthorized})

      {:ok, %Req.Response{status: status} = resp} ->
        %{buffer: body} = Req.Response.get_private(resp, @stream_state, initial_state)
        send_error(owner, ref, atomic, {:remote_node, node_spec.name, {:http, status, body}})

      {:error, :timeout} ->
        send_error(owner, ref, atomic, {:remote_node, node_spec.name, :timeout})

      {:error, %{reason: :timeout}} ->
        send_error(owner, ref, atomic, {:remote_node, node_spec.name, :timeout})

      {:error, _reason} ->
        send_error(owner, ref, atomic, {:remote_node, node_spec.name, :unreachable})
    end
  end

  defp consume_http_chunk(%Req.Response{status: status} = resp, state, chunk, owner, ref)
       when status in 200..299 do
    if streaming_content_type?(resp) do
      buffer = String.replace(state.buffer <> chunk, "\r\n", "\n")

      case String.split(buffer, "\n") do
        [partial] ->
          %{state | buffer: partial, streamed: true}

        parts ->
          {complete, [partial]} = Enum.split(parts, -1)

          next =
            Enum.reduce(complete, %{state | streamed: true}, fn line, acc ->
              process_stream_line(line, acc, owner, ref)
            end)

          %{next | buffer: partial}
      end
    else
      %{state | buffer: state.buffer <> chunk}
    end
  end

  defp consume_http_chunk(_resp, state, chunk, _owner, _ref) do
    %{state | buffer: state.buffer <> chunk}
  end

  defp finish_http_ok(resp, %{streamed: true} = state, node_name, owner, ref, atomic) do
    state =
      state.buffer
      |> String.replace("\r\n", "\n")
      |> String.split("\n")
      |> Enum.reduce(state, &process_stream_line(&1, &2, owner, ref))

    finalize_http_state(state, resp.status, node_name, owner, ref, atomic)
  end

  defp finish_http_ok(resp, state, node_name, owner, ref, atomic) do
    body = String.trim(state.buffer)

    if body == "" do
      finalize_http_state(state, resp.status, node_name, owner, ref, atomic)
    else
      case Jason.decode(body) do
        {:ok, decoded} when is_map(decoded) ->
          next = apply_event(decoded, state, owner, ref)
          finalize_http_state(next, resp.status, node_name, owner, ref, atomic)

        _ ->
          lines = body |> String.replace("\r\n", "\n") |> String.split("\n")

          if Enum.any?(lines, &json_line?/1) do
            next = Enum.reduce(lines, state, &process_stream_line(&1, &2, owner, ref))
            finalize_http_state(next, resp.status, node_name, owner, ref, atomic)
          else
            send_error(owner, ref, atomic, {:remote_node, node_name, {:http, resp.status, body}})
          end
      end
    end
  end

  defp finalize_http_state(%{error: error}, _status, node_name, owner, ref, atomic)
       when not is_nil(error) do
    send_error(owner, ref, atomic, {:remote_node, node_name, error})
  end

  defp finalize_http_state(%{exit_code: exit_code}, _status, _node_name, owner, ref, atomic) do
    status = if is_integer(exit_code) and exit_code >= 0, do: exit_code, else: 0
    maybe_send_exit(owner, ref, atomic, status)
  end

  defp streaming_content_type?(resp) do
    resp
    |> Req.Response.get_header("content-type")
    |> Enum.any?(fn value ->
      down = String.downcase(value)

      String.contains?(down, "ndjson") or String.contains?(down, "jsonl") or
        String.contains?(down, "event-stream")
    end)
  end

  defp process_stream_line(line, state, owner, ref) do
    trimmed =
      line
      |> String.trim()
      |> strip_sse_prefix()

    case trimmed do
      "" ->
        state

      "[DONE]" ->
        state

      json ->
        case Jason.decode(json) do
          {:ok, decoded} when is_map(decoded) -> apply_event(decoded, state, owner, ref)
          _ -> state
        end
    end
  end

  defp strip_sse_prefix("data:" <> rest), do: String.trim_leading(rest, " ")
  defp strip_sse_prefix(line), do: line

  defp json_line?(line) do
    case line |> String.trim() |> strip_sse_prefix() |> Jason.decode() do
      {:ok, decoded} when is_map(decoded) -> true
      _ -> false
    end
  end

  defp apply_event(%{"type" => "stdout", "data" => data}, state, owner, ref)
       when is_binary(data) do
    emit_chunk(owner, ref, :stdout, data)
    state
  end

  defp apply_event(%{"stream" => "stdout", "data" => data}, state, owner, ref)
       when is_binary(data) do
    emit_chunk(owner, ref, :stdout, data)
    state
  end

  defp apply_event(%{"type" => "stderr", "data" => data}, state, owner, ref)
       when is_binary(data) do
    emit_chunk(owner, ref, :stderr, data)
    state
  end

  defp apply_event(%{"stream" => "stderr", "data" => data}, state, owner, ref)
       when is_binary(data) do
    emit_chunk(owner, ref, :stderr, data)
    state
  end

  defp apply_event(%{"type" => "exit"} = event, state, _owner, _ref) do
    record_exit(state, event)
  end

  defp apply_event(%{"type" => "error", "error" => error}, state, _owner, _ref) do
    %{state | error: error}
  end

  defp apply_event(event, state, owner, ref) when is_map(event) do
    if is_binary(event["stdout"]), do: emit_chunk(owner, ref, :stdout, event["stdout"])
    if is_binary(event["stderr"]), do: emit_chunk(owner, ref, :stderr, event["stderr"])

    state =
      case Map.get(event, "error") do
        nil -> state
        error -> %{state | error: error}
      end

    record_exit(state, event)
  end

  defp record_exit(state, event) do
    status = event["status"] || event["exit_status"] || event["exit"]

    if is_integer(status) and status >= 0 do
      %{state | exit_code: status}
    else
      state
    end
  end

  defp execute_beam(command, policy, node_spec, stdin, owner, ref, atomic) do
    target_node =
      if is_atom(node_spec.node),
        do: node_spec.node,
        else: String.to_atom(node_spec.node)

    connected? = target_node == Node.self() or Node.connect(target_node) == true

    if connected? do
      local_policy = %{policy | backend: "bubblewrap"}
      timeout_ms = timeout_ms(policy)

      case :rpc.call(target_node, Execution, :run, [command, local_policy, stdin], timeout_ms) do
        {:ok, %{stdout: stdout, stderr: stderr, status: status}} ->
          emit_chunk(owner, ref, :stdout, stdout)
          emit_chunk(owner, ref, :stderr, stderr)
          maybe_send_exit(owner, ref, atomic, status)

        {:error, {:exit, status, stdout, stderr}} ->
          emit_chunk(owner, ref, :stdout, stdout)
          emit_chunk(owner, ref, :stderr, stderr)
          maybe_send_exit(owner, ref, atomic, status)

        {:error, :timeout} ->
          send_error(owner, ref, atomic, {:remote_node, node_spec.name, :timeout})

        {:error, reason} ->
          send_error(owner, ref, atomic, {:remote_node, node_spec.name, reason})

        {:badrpc, :nodedown} ->
          send_error(owner, ref, atomic, {:remote_node, node_spec.name, :unreachable})

        {:badrpc, :timeout} ->
          send_error(owner, ref, atomic, {:remote_node, node_spec.name, :timeout})

        {:badrpc, {:EXIT, reason}} ->
          send_error(owner, ref, atomic, {:remote_node, node_spec.name, reason})

        {:badrpc, reason} ->
          send_error(owner, ref, atomic, {:remote_node, node_spec.name, reason})
      end
    else
      send_error(owner, ref, atomic, {:remote_node, node_spec.name, :unreachable})
    end
  end

  defp emit_chunk(_owner, _ref, _stream, ""), do: :ok

  defp emit_chunk(owner, ref, stream, bytes) when is_binary(bytes) do
    send(owner, {:execution, ref, {stream, bytes}})
    :ok
  end

  defp emit_chunk(_owner, _ref, _stream, _other), do: :ok

  defp maybe_send_exit(owner, ref, atomic, status) when is_integer(status) and status >= 0 do
    if :atomics.compare_exchange(atomic, 1, 0, 1) == :ok do
      :atomics.put(atomic, 2, status)
      send(owner, {:execution, ref, {:exit, status}})
    end

    :ok
  end

  defp send_error(owner, ref, atomic, reason) do
    if :atomics.get(atomic, 1) == 0 do
      send(owner, {:execution, ref, {:error, reason}})
    end

    :ok
  end

  defp call_coordinator(pid, message) do
    if Process.alive?(pid) do
      mref = Process.monitor(pid)
      call_ref = make_ref()
      send(pid, {:call, call_ref, self(), message})

      receive do
        {^call_ref, reply} ->
          Process.demonitor(mref, [:flush])
          reply

        {:DOWN, ^mref, :process, ^pid, _reason} ->
          {:error, :input_closed}
      after
        5_000 ->
          Process.demonitor(mref, [:flush])
          {:error, :input_closed}
      end
    else
      {:error, :input_closed}
    end
  end

  defp stop_coordinator(pid) do
    if Process.alive?(pid) do
      mref = Process.monitor(pid)
      stop_ref = make_ref()
      send(pid, {:stop, stop_ref, self()})

      receive do
        {^stop_ref, :ok} ->
          receive do
            {:DOWN, ^mref, :process, ^pid, _reason} -> :ok
          after
            200 ->
              Process.demonitor(mref, [:flush])
              :ok
          end

        {:DOWN, ^mref, :process, ^pid, _reason} ->
          :ok
      after
        500 ->
          Process.demonitor(mref, [:flush])
          Process.exit(pid, :kill)
          :ok
      end
    else
      :ok
    end
  end

  defp timeout_ms(%Policy{limits: limits}) when is_map(limits) do
    case Map.get(limits, :timeout_ms) do
      ms when is_integer(ms) and ms > 0 -> ms
      _ -> @default_timeout_ms
    end
  end

  defp timeout_ms(_policy), do: @default_timeout_ms

  defp app_env_get(key) do
    case Application.get_env(:omunculus, __MODULE__) do
      env when is_list(env) -> Keyword.get(env, key)
      env when is_map(env) -> Map.get(env, key)
      _ -> nil
    end
  end

  defp app_env_map(key) do
    case Application.get_env(:omunculus, key) do
      map when is_map(map) -> map
      _ -> nil
    end
  end

  defp fetch_string(map, key) when is_map(map) do
    case Map.get(map, key) || Map.get(map, Atom.to_string(key)) do
      value when is_binary(value) and value != "" -> value
      _ -> nil
    end
  end

  defp fetch_node_field(map) when is_map(map) do
    case Map.get(map, :node) || Map.get(map, "node") do
      value when is_binary(value) and value != "" -> value
      value when is_atom(value) and value not in [nil, true, false] -> value
      _ -> nil
    end
  end

  defp fetch_node_name(map) do
    case fetch_node_field(map) do
      value when is_binary(value) -> value
      value when is_atom(value) -> Atom.to_string(value)
      _ -> nil
    end
  end

  defp map_get(map, key) when is_map(map), do: Map.get(map, key)
  defp map_get(_other, _key), do: nil

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)
end
