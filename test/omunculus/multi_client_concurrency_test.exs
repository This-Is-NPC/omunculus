defmodule Omunculus.MultiClientConcurrencyTest do
  use ExUnit.Case, async: false

  alias Omunculus.{Config, Cycle, Fixtures, Operations}
  alias Omunculus.Execution.Limiter
  alias Omunculus.Server.Project, as: ServerProject
  alias Omunculus.Store.Query

  @toml """
  [project]
  conversations = "clients"

  [agents.concierge]
  depth = 0
  text = "concierge"
  tools = ["read", "write", "end", "sandbox.write"]

  [access]
  creator_role = "participant"
  bootstrap_role = "admin"

  [access.roles.admin]
  scope = "project"
  capabilities = ["project.manage_access", "project.manage_config", "conversation.create", "conversation.read", "conversation.send", "conversation.manage_access"]

  [access.roles.participant]
  scope = "conversation"
  capabilities = ["conversation.read", "conversation.send", "conversation.manage_access"]
  """

  @admin %{issuer: "test", subject: "admin"}

  # A project served by `Server.Project` whose runs take `execution` limits:
  # `{id, project}` with the model `fun` and a local administrator.
  defp serve(execution, fun) do
    dir = Fixtures.tmp_dir()
    Fixtures.write_config(dir, @toml)
    File.mkdir_p!(Path.join(dir, "templates"))
    File.write!(Path.join([dir, "templates", "brief.txt"]), "brief")

    path = Fixtures.config_path(dir)

    File.write!(
      path,
      Enum.reduce(execution, File.read!(path), fn {key, value}, toml ->
        String.replace(toml, ~r/^#{key} = .*$/m, "#{key} = #{value}")
      end)
    )

    Fixtures.use_model(dir, fun)

    id = "mc-#{System.unique_integer([:positive])}"
    {:ok, server} = ServerProject.start_link({id, path, nil})

    on_exit(fn ->
      if Process.alive?(server), do: GenServer.stop(server, :normal, 10_000)
    end)

    assert :ok = ServerProject.bootstrap_access(id, @admin)
    {id, dir}
  end

  # A client with a conversation of their own, of which they are the only participant.
  defp client(id, subject) do
    principal = %{issuer: "test", subject: subject}
    assert {:ok, %{id: conversation}} = ServerProject.create_conversation(id, @admin, nil)
    assert :ok = ServerProject.put_member(id, @admin, principal, "participant", conversation)
    %{principal: principal, conversation: conversation}
  end

  # One command of the project's cycle, as the client's own: returns once every
  # run it opened has finished.
  defp send_as(id, client, message) do
    project = ServerProject.project(id)
    actor = %{principal: client.principal, conversation_id: client.conversation}

    Cycle.command(project, nil, &Operations.start(&1, "send", %{"message" => message}, actor))
  end

  defp send_async(id, client, message), do: Task.async(fn -> send_as(id, client, message) end)

  # The model blocks each run until the test releases it, telling the test what it was given.
  defp gated(test) do
    fn assembled, _tools, call ->
      token = Regex.run(~r/(ALPHA|BETA|GAMMA)-\d+/, assembled) |> hd()
      send(test, {:entered, token, self(), assembled})

      receive do
        :release -> :ok
      after
        10_000 -> raise "run of #{token} was never released"
      end

      assert {:ok, "brief"} = call.("read", %{"path" => "templates/brief.txt"})
      assert {:ok, missing} = call.("read", %{"path" => "deliverable.txt"})
      refute missing =~ ~r/(ALPHA|BETA|GAMMA)-/
      assert {:ok, ""} = call.("write", %{"path" => "deliverable.txt", "content" => token})
      {:ok, "done #{token}"}
    end
  end

  defp limiter(id) do
    project = ServerProject.project(id)
    {:ok, config} = Config.load(project.config_path)
    limits = Map.put(config.execution, :scope, {:project, config.store.path})
    [{server, _value}] = Registry.lookup(Omunculus.Execution.Registry, Limiter.key(limits, :run))
    server
  end

  # Waits, for at most five seconds, until `count` runs wait for a slot.
  defp await_waiting(id, count) do
    server = limiter(id)
    deadline = System.monotonic_time(:millisecond) + 5_000

    Stream.repeatedly(fn -> :queue.len(:sys.get_state(server).waiting) end)
    |> Enum.reduce_while(nil, fn waiting, _acc ->
      cond do
        waiting >= count ->
          {:halt, :ok}

        System.monotonic_time(:millisecond) > deadline ->
          flunk("only #{waiting} of #{count} runs wait for a slot")

        true ->
          Process.sleep(5)
          {:cont, nil}
      end
    end)
  end

  defp state(id), do: :sys.get_state(limiter(id))

  defp starts(id, conversation) do
    {:ok, rows} =
      Query.all(
        ServerProject.project(id).conn,
        "SELECT body FROM events WHERE type = 'start-run' AND conversation_id = ? ORDER BY rowid",
        [conversation]
      )

    Enum.map(rows, &(&1.body |> Jason.decode!() |> Map.fetch!("queue")))
  end

  test "two clients share one slot in turn, each in a folder and a context of their own" do
    {id, dir} = serve([max_concurrent: 1, max_queue: 8], gated(self()))
    alpha = client(id, "alpha")
    beta = client(id, "beta")

    first = send_async(id, alpha, "ALPHA-111")
    assert_receive {:entered, "ALPHA-111", alpha_run, alpha_prompt}, 5_000

    second = send_async(id, beta, "BETA-222")
    await_waiting(id, 1)
    refute_received {:entered, "BETA-222", _run, _prompt}

    # Beta has waited a measurable time by the time alpha is released.
    Process.sleep(5)
    release(alpha_run, first)
    assert_receive {:entered, "BETA-222", beta_run, beta_prompt}, 5_000
    release(beta_run, second)

    refute alpha_prompt =~ "BETA-222"
    refute beta_prompt =~ "ALPHA-111"

    assert [%{"wait_ms" => 0, "depth" => 0, "running" => 1}] = starts(id, alpha.conversation)

    assert [%{"wait_ms" => waited, "depth" => 1, "running" => 1}] =
             starts(id, beta.conversation)

    assert waited > 0

    for {mine, theirs} <- [{{alpha, "ALPHA-111"}, "BETA-222"}, {{beta, "BETA-222"}, "ALPHA-111"}] do
      {client, token} = mine
      file = Path.join([dir, "clients", client.conversation, "deliverable.txt"])
      assert File.read!(file) == token
      refute File.read!(file) =~ theirs
    end

    refute File.exists?(Path.join(dir, "deliverable.txt"))
    assert {:error, _reason} = ServerProject.conversation(id, alpha.principal, beta.conversation)
    assert {:error, _reason} = ServerProject.conversation(id, beta.principal, alpha.conversation)

    assert %{running: running, waiting: waiting} = state(id)
    assert map_size(running) == 0
    assert :queue.len(waiting) == 0
  end

  test "a run past a full queue is refused while those admitted and queued finish" do
    {id, _dir} = serve([max_concurrent: 1, max_queue: 1], gated(self()))
    [alpha, beta, gamma] = for name <- ~w(alpha beta gamma), do: client(id, name)

    first = send_async(id, alpha, "ALPHA-111")
    assert_receive {:entered, "ALPHA-111", alpha_run, _prompt}, 5_000
    second = send_async(id, beta, "BETA-222")
    await_waiting(id, 1)

    assert {:error, :queue_full} = send_as(id, gamma, "GAMMA-333")

    release(alpha_run, first)
    assert_receive {:entered, "BETA-222", beta_run, _prompt}, 5_000
    release(beta_run, second)

    assert [%{"depth" => 1}] = starts(id, beta.conversation)
    assert starts(id, gamma.conversation) == []
  end

  test "a run that waits past the timeout is refused and leaks no slot" do
    {id, _dir} = serve([max_concurrent: 1, max_queue: 2, queue_timeout_ms: 200], gated(self()))
    [alpha, beta, gamma] = for name <- ~w(alpha beta gamma), do: client(id, name)

    first = send_async(id, alpha, "ALPHA-111")
    assert_receive {:entered, "ALPHA-111", alpha_run, _prompt}, 5_000

    assert {:error, :queue_timeout} = send_as(id, beta, "BETA-222")
    assert :queue.len(state(id).waiting) == 0

    release(alpha_run, first)

    third = send_async(id, gamma, "GAMMA-333")
    assert_receive {:entered, "GAMMA-333", gamma_run, _prompt}, 5_000
    release(gamma_run, third)

    assert [%{"wait_ms" => 0, "depth" => 0}] = starts(id, gamma.conversation)
    assert starts(id, beta.conversation) == []
    assert map_size(state(id).running) == 0
  end

  defp release(run, task) do
    send(run, :release)
    assert {:ok, _reply} = Task.await(task, 10_000)
  end
end
