defmodule Omunculus.Tools.DoneIterationTest do
  use ExUnit.Case, async: false

  alias Omunculus.{Fixtures, Project, Run}
  alias Omunculus.Store.Query

  test "3-depth fake-model run cycle iterates done root and done child without duplicates" do
    dir = Fixtures.tmp_dir()

    Fixtures.write_config(dir, """
    [agents.concierge]
    depth = 0
    text = "hi"
    tools = ["comment", "continue", "done", "end", "forward", "notify", "work"]

    [agents.coordinator]
    depth = 1
    text = "coord"
    tools = ["comment", "continue", "done", "end", "reopen", "work"]

    [agents.implementer]
    depth = 2
    workflow_only = true
    text = "impl"
    tools = ["comment", "continue", "done", "end"]

    [agents.reviewer]
    depth = 2
    workflow_only = true
    text = "rev"
    tools = ["comment", "continue", "done", "end"]

    [workflows.delivery]
    steps = [
      { name = "build", agent = "implementer" },
      { name = "check", agent = "reviewer" }
    ]

    [policy.depth.2]
    workflows = ["delivery"]
    """)

    root_id = Omunculus.Id.new()
    child_id = Omunculus.Id.new()
    grandchild_id = Omunculus.Id.new()
    test_pid = self()
    forwarded = :atomics.new(1, [])
    reopened = :atomics.new(1, [])

    Fixtures.use_model(dir, fn assembled, _tools, call ->
      cond do
        assembled =~ "iterate_root" and :atomics.get(forwarded, 1) == 0 ->
          :atomics.put(forwarded, 1, 1)

          send(
            test_pid,
            {:forwarded, call.("forward", %{"work_id" => root_id, "message" => "iterate root"})}
          )

          call.("notify", %{"body" => "iterated"})
          call.("done", %{"report" => %{"done" => "ok"}})

        :atomics.get(reopened, 1) == 0 and :atomics.get(forwarded, 1) == 1 and
            (assembled =~ "coord" or assembled =~ grandchild_id) ->
          :atomics.put(reopened, 1, 1)

          result =
            try do
              call.("reopen", %{"work_id" => grandchild_id, "instructions" => "again"})
            catch
              :throw, {:run_ended, _} -> {:ok, [%{type: "reopen"}]}
            end

          send(test_pid, {:reopened, result})

        :atomics.get(reopened, 1) == 1 ->
          send(test_pid, {:impl_waiting, self()})

          receive do
            :go -> :noop
          after
            30_000 -> :noop
          end

        true ->
          call.("notify", %{"body" => "noop"})
          call.("done", %{"report" => %{"done" => "ok"}})
      end

      {:ok, "unused"}
    end)

    project = Fixtures.open_project(dir)

    Fixtures.insert(project.conn, :works, %{id: root_id, assignee: "concierge", state: "done"})

    Fixtures.insert(project.conn, :works, %{
      id: child_id,
      parent_id: root_id,
      assignee: "coordinator",
      state: "done"
    })

    Fixtures.insert(project.conn, :works, %{
      id: grandchild_id,
      parent_id: child_id,
      assignee: "reviewer",
      workflow: "delivery",
      stage: "check",
      state: "done"
    })

    # done-root iteration through model/run path
    prompt_id = Fixtures.insert(project.conn, :prompts, %{body: "iterate_root"})

    assert {:ok, _} =
             Run.open(project, Fixtures.opening(prompt_id, root_id, %{message: "iterate_root"}))

    assert_receive {:forwarded, {:ok, _}}, 15_000

    assert {:ok, %{state: "done"}} =
             Query.one(project.conn, "SELECT * FROM works WHERE id = ?", [root_id])

    # done-child iteration through model/run path
    prompt_id2 = Fixtures.insert(project.conn, :prompts, %{body: "reopen_child"})

    task =
      Task.async(fn ->
        Run.open(project, Fixtures.opening(prompt_id2, child_id, %{message: "reopen_child"}))
      end)

    assert_receive {:reopened, reopened_result}, 15_000
    assert {:ok, [%{type: "reopen"} | _]} = reopened_result

    assert {:ok, %{state: "open", stage: "build"}} =
             Query.one(project.conn, "SELECT * FROM works WHERE id = ?", [grandchild_id])

    assert {:ok, %{state: "waiting", waiting: "child"}} =
             Query.one(project.conn, "SELECT * FROM works WHERE id = ?", [child_id])

    assert {:ok, %{count: 3}} = Query.one(project.conn, "SELECT COUNT(*) AS count FROM works")

    for _ <- 1..10 do
      receive do
        {:impl_waiting, pid} -> send(pid, :go)
      after
        200 -> :ok
      end
    end

    _ = Task.await(task, 30_000)
    Project.close(project)
  end
end
