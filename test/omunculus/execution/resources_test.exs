defmodule Omunculus.Execution.ResourcesTest do
  use ExUnit.Case, async: true

  alias Omunculus.Execution.{Command, Policy, Process, Resources}
  alias Omunculus.ExecutionPolicyFixtures

  defmodule PidFakeBackend do
    @behaviour Omunculus.Execution.Backend

    @impl true
    def start(_command, _policy, owner, ref) do
      {:ok, %{owner: owner, ref: ref, os_pid: System.pid() |> String.to_integer()}}
    end

    @impl true
    def write(_handle, _data), do: :ok

    @impl true
    def close_input(handle) do
      send(handle.owner, {:execution, handle.ref, {:exit, 0}})
      :ok
    end

    @impl true
    def stop(handle, _reason) do
      send(handle.owner, {:execution, handle.ref, {:exit, 1}})
      :ok
    end

    @impl true
    def interrupt(_handle), do: :ok

    @impl true
    def cleanup(_handle), do: :ok

    @impl true
    def exit_status(_handle, fallback), do: fallback
  end

  test "sample_pid_tree/1 samples the running BEAM OS process" do
    os_pid = System.pid() |> String.to_integer()

    sample = Resources.sample_pid_tree(os_pid)

    assert sample.rss_bytes > 0
    assert is_integer(sample.cpu_ms) and sample.cpu_ms >= 0
    assert os_pid in sample.pids
  end

  test "sample_pid_tree/1 falls back gracefully for missing or invalid PIDs" do
    assert Resources.sample_pid_tree(999_999_999) == %{rss_bytes: 0, cpu_ms: 0, pids: []}
    assert Resources.sample_pid_tree(0) == %{rss_bytes: 0, cpu_ms: 0, pids: []}
    assert Resources.sample_pid_tree(-1) == %{rss_bytes: 0, cpu_ms: 0, pids: []}
    assert Resources.sample_pid_tree(nil) == %{rss_bytes: 0, cpu_ms: 0, pids: []}
  end

  test "register/3, sample/1, unregister/1, and project_summary/1 track active and recent runs" do
    os_pid = System.pid() |> String.to_integer()
    project_id = "proj-" <> Omunculus.Id.new()
    run_id = "run-" <> Omunculus.Id.new()
    work_id = "work-" <> Omunculus.Id.new()
    key = {project_id, run_id, make_ref()}

    on_exit(fn -> Resources.unregister(key) end)

    assert :ok =
             Resources.register(key, os_pid, %{
               project_id: project_id,
               run_id: run_id,
               work_id: work_id
             })

    assert {:ok, sampled} = Resources.sample(key)
    assert sampled.rss_bytes > 0
    assert sampled.peak_rss_bytes >= sampled.rss_bytes
    assert sampled.cpu_ms >= 0
    assert os_pid in sampled.pids

    active_summary = Resources.project_summary(project_id)
    assert active_summary.active_processes == 1
    assert active_summary.rss_bytes > 0
    assert active_summary.peak_rss_bytes >= active_summary.rss_bytes
    assert active_summary.cpu_ms >= 0

    assert [%{run_id: ^run_id, work_id: ^work_id, status: :active, os_pid: ^os_pid}] =
             active_summary.runs

    assert :ok = Resources.unregister(key)
    assert :ok = Resources.unregister(key)
    assert {:error, :not_found} = Resources.sample(key)

    finished_summary = Resources.project_summary(project_id)
    assert finished_summary.active_processes == 0
    assert finished_summary.rss_bytes == 0
    assert finished_summary.peak_rss_bytes >= sampled.peak_rss_bytes

    assert [%{run_id: ^run_id, status: :completed, finished_at: finished_at}] =
             finished_summary.runs

    assert is_integer(finished_at)
  end

  test "all_summaries/0 aggregates metrics independently per project" do
    os_pid = System.pid() |> String.to_integer()
    proj_a = "proj-a-" <> Omunculus.Id.new()
    proj_b = "proj-b-" <> Omunculus.Id.new()
    key_a = {proj_a, make_ref()}
    key_b = {proj_b, make_ref()}

    on_exit(fn ->
      Resources.unregister(key_a)
      Resources.unregister(key_b)
    end)

    assert :ok = Resources.register(key_a, os_pid, %{project_id: proj_a, run_id: "r1"})
    assert :ok = Resources.register(key_b, os_pid, %{project_id: proj_b, run_id: "r2"})

    summaries = Resources.all_summaries()

    assert %{active_processes: 1, rss_bytes: rss_a} = Map.fetch!(summaries, proj_a)
    assert %{active_processes: 1, rss_bytes: rss_b} = Map.fetch!(summaries, proj_b)
    assert rss_a > 0
    assert rss_b > 0
  end

  test "Omunculus.Execution.Process registers and unregisters its OS PID automatically" do
    project_id = "proj-proc-" <> Omunculus.Id.new()
    ref = make_ref()
    {:ok, command} = Command.new("/usr/bin/true")

    policy = %Policy{
      id: "test-policy",
      workspace: %{name: project_id, root: System.tmp_dir!()},
      read_only: [],
      read_write: [],
      hidden: [],
      runtimes: ["/usr"],
      backend: "bubblewrap",
      environment: %{},
      network: "none",
      limits: %{
        timeout_ms: 1_000,
        max_output_bytes: 1_024,
        max_concurrent: 4,
        max_queue: 2,
        queue_timeout_ms: 100
      },
      tools: [],
      sandbox: ExecutionPolicyFixtures.sandbox()
    }

    {:ok, pid} =
      Process.start(command, policy, self(), ref, PidFakeBackend, make_ref(), :tool)

    assert {:ok, entry} = Resources.sample(ref)
    assert entry.project_id == project_id
    assert entry.rss_bytes > 0

    monitor = Elixir.Process.monitor(pid)
    assert :ok = Process.close_input(pid)
    assert_receive {:execution, ^ref, {:exit, 0}}, 2_000
    assert_receive {:DOWN, ^monitor, :process, ^pid, :normal}, 2_000

    assert {:error, :not_found} = Resources.sample(ref)
    summary = Resources.project_summary(project_id)
    assert summary.active_processes == 0
    assert summary.peak_rss_bytes > 0
  end
end
