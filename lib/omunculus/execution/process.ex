defmodule Omunculus.Execution.Process do
  @moduledoc false

  use GenServer

  alias Omunculus.Execution.{Command, Limiter, Policy, Resources}

  @sample_interval_ms 1_000

  @spec start(Command.t(), Policy.t(), pid, reference, module, reference, Limiter.class()) ::
          {:ok, pid} | {:error, term}
  def start(command, policy, owner, ref, backend, lease, class) do
    DynamicSupervisor.start_child(
      Omunculus.Execution.ProcessSupervisor,
      {__MODULE__, {command, policy, owner, ref, backend, lease, class}}
    )
  end

  def start_link(args), do: GenServer.start_link(__MODULE__, args)

  def child_spec(args) do
    %{
      id: __MODULE__,
      start: {__MODULE__, :start_link, [args]},
      restart: :temporary
    }
  end

  # A process that already ended has sent how it ended: there is no input
  # left to give it.
  @spec write(pid, iodata) :: :ok | {:error, term}
  def write(pid, data), do: call_unless_ended(pid, {:write, data})

  @spec close_input(pid) :: :ok | {:error, term}
  def close_input(pid), do: call_unless_ended(pid, :close_input)

  # For a shell kept across commands: a timeout ends what runs below it.
  @spec interrupt(pid) :: :ok
  def interrupt(pid), do: GenServer.call(pid, :interrupt)

  # Stopping waits for the process, busy as it may be with output, however
  # long: its stop only kills and cleans up. One that already ended is
  # stopped.
  @spec stop(pid, term) :: :ok | {:error, term}
  def stop(pid, reason) do
    GenServer.call(pid, {:stop, reason}, :infinity)
  catch
    :exit, {reason, _call} when reason in [:noproc, :normal] -> :ok
  end

  defp call_unless_ended(pid, message) do
    GenServer.call(pid, message)
  catch
    :exit, {reason, _call} when reason in [:noproc, :normal] -> :ok
  end

  @impl true
  def init({command, policy, owner, ref, backend, lease, class}) do
    Process.flag(:trap_exit, true)

    with {:ok, handle} <- backend.start(command, policy, self(), ref) do
      resource_key = register_resources(handle, policy, ref)

      {:ok,
       %{
         backend: backend,
         handle: handle,
         limits: policy.limits,
         lease: lease,
         class: class,
         owner: owner,
         owner_monitor: Process.monitor(owner),
         ref: ref,
         resource_key: resource_key,
         sample_timer: schedule_sample(resource_key),
         output_bytes: 0,
         terminal_error: nil,
         exit_status: nil,
         stderr_closed: not Map.has_key?(handle, :stderr_reader),
         released: false
       }}
    else
      {:error, reason} ->
        {:stop, reason}
    end
  end

  @impl true
  def handle_call({:write, data}, _from, state) do
    reply =
      if state.terminal_error,
        do: {:error, state.terminal_error},
        else: state.backend.write(state.handle, data)

    {:reply, reply, state}
  end

  def handle_call(:close_input, _from, state) do
    reply = state.backend.close_input(state.handle)
    {:reply, reply, state}
  end

  def handle_call(:interrupt, _from, state) do
    {:reply, state.backend.interrupt(state.handle), state}
  end

  def handle_call({:stop, reason}, _from, state) do
    {:reply, :ok, stop_execution(state, reason)}
  end

  @impl true
  def handle_info({port, {:data, data}}, %{handle: %{port: port}} = state) do
    {:noreply, emit(state, {:stdout, data})}
  end

  def handle_info({port, {:data, data}}, %{handle: %{stderr_reader: port}} = state) do
    {:noreply, emit(state, {:stderr, data})}
  end

  def handle_info({port, {:exit_status, status}}, %{handle: %{port: port}} = state) do
    await_exit_status(state, state.backend.exit_status(state.handle, status))
  end

  def handle_info({port, {:exit_status, _status}}, %{handle: %{stderr_reader: port}} = state) do
    finish(%{state | stderr_closed: true})
  end

  def handle_info({:execution, ref, {:stdout, _bytes} = event}, %{ref: ref} = state),
    do: {:noreply, emit(state, event)}

  def handle_info({:execution, ref, {:stderr, _bytes} = event}, %{ref: ref} = state),
    do: {:noreply, emit(state, event)}

  def handle_info({:execution, ref, {:exit, status}}, %{ref: ref} = state) do
    finish(%{state | exit_status: status})
  end

  def handle_info({:execution, ref, {:error, reason}}, %{ref: ref} = state),
    do: {:noreply, stop_execution(state, reason)}

  def handle_info({:DOWN, monitor, :process, _owner, _reason}, %{owner_monitor: monitor} = state) do
    {:noreply, stop_execution(state, :owner_down)}
  end

  def handle_info({:EXIT, port, reason}, %{handle: %{port: port}} = state) do
    await_exit_status(state, state.backend.exit_status(state.handle, exit_status(reason)))
  end

  def handle_info({:execution_stderr_timeout, ref}, %{ref: ref} = state) do
    finish(%{state | stderr_closed: true})
  end

  def handle_info(:sample_resources, %{released: false, resource_key: key} = state)
      when not is_nil(key) do
    _ = Resources.sample(key)
    {:noreply, %{state | sample_timer: schedule_sample(key)}}
  end

  def handle_info(:sample_resources, state), do: {:noreply, %{state | sample_timer: nil}}

  def handle_info(_message, state), do: {:noreply, state}

  @impl true
  def terminate(_reason, state) do
    if is_map(state) and not state.released do
      cancel_timer(Map.get(state, :sample_timer))
      unregister_resources(Map.get(state, :resource_key))
      state.backend.stop(state.handle, :owner_stopped)
      state.backend.cleanup(state.handle)
      Limiter.release(state.limits, state.lease, state.class)
    end

    :ok
  end

  defp emit(state, {stream, bytes}) do
    bytes = IO.iodata_to_binary(bytes)
    output_bytes = state.output_bytes + byte_size(bytes)

    if output_bytes > state.limits.max_output_bytes do
      stop_execution(state, :max_output_bytes)
    else
      send(state.owner, {:execution, state.ref, {stream, bytes}})
      %{state | output_bytes: output_bytes}
    end
  end

  defp stop_execution(%{terminal_error: nil} = state, reason) do
    if state.resource_key, do: Resources.sample(state.resource_key)
    :ok = state.backend.stop(state.handle, reason)
    send(state.owner, {:execution, state.ref, {:error, reason}})
    %{state | terminal_error: reason}
  end

  defp stop_execution(state, _reason), do: state

  defp finish(%{exit_status: nil} = state), do: {:noreply, state}

  defp finish(%{stderr_closed: false} = state), do: {:noreply, state}

  # Cleaned up before the owner hears it ended, so what the owner looks at
  # next is as the command left it.
  defp finish(state) do
    cancel_timer(state.sample_timer)
    unregister_resources(state.resource_key)
    state.backend.cleanup(state.handle)
    Limiter.release(state.limits, state.lease, state.class)

    if is_nil(state.terminal_error) do
      send(state.owner, {:execution, state.ref, {:exit, state.exit_status}})
    end

    {:stop, :normal, %{state | released: true, sample_timer: nil, resource_key: nil}}
  end

  defp await_stderr(%{stderr_closed: true} = state), do: finish(state)

  defp await_stderr(state) do
    Process.send_after(self(), {:execution_stderr_timeout, state.ref}, 100)
    {:noreply, state}
  end

  defp await_exit_status(state, {:error, reason}) do
    state
    |> stop_execution(reason)
    |> Map.merge(%{exit_status: 1, stderr_closed: true})
    |> finish()
  end

  defp await_exit_status(state, status), do: await_stderr(%{state | exit_status: status})

  defp exit_status(:normal), do: 0
  defp exit_status({:exit_status, status}) when is_integer(status), do: status
  defp exit_status(_reason), do: 1

  defp register_resources(handle, policy, ref) do
    case handle_os_pid(handle) do
      pid when is_integer(pid) and pid > 0 ->
        Resources.register(ref, pid, resource_meta(policy))
        ref

      _ ->
        nil
    end
  end

  defp unregister_resources(nil), do: :ok
  defp unregister_resources(key), do: Resources.unregister(key)

  defp schedule_sample(nil), do: nil

  defp schedule_sample(_key),
    do: Process.send_after(self(), :sample_resources, @sample_interval_ms)

  defp cancel_timer(nil), do: :ok

  defp cancel_timer(timer) do
    _ = Process.cancel_timer(timer)
    :ok
  end

  defp handle_os_pid(%{os_pid: pid}) when is_integer(pid) and pid > 0, do: pid

  defp handle_os_pid(%{port: port}) when is_port(port) do
    case Port.info(port, :os_pid) do
      {:os_pid, pid} when is_integer(pid) and pid > 0 -> pid
      _ -> nil
    end
  rescue
    ArgumentError -> nil
  end

  defp handle_os_pid(_handle), do: nil

  defp resource_meta(policy) do
    %{
      project_id:
        Map.get(policy.limits, :project_id) ||
          Map.get(policy.limits, :scope) ||
          policy.workspace.name ||
          policy.workspace.root,
      run_id: Map.get(policy.limits, :run_id),
      work_id: Map.get(policy.limits, :work_id)
    }
  end
end
