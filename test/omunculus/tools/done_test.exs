defmodule Omunculus.Tools.DoneTest do
  use ExUnit.Case, async: true

  alias Omunculus.{Fixtures, Project, Run, Store}
  alias Omunculus.Store.Query
  alias Omunculus.Tool.Catalog
  alias Omunculus.Tools.Done

  test "chains a comment with the report and continue" do
    assert Done.run(%{args: %{"report" => %{"done" => "counted"}}, view: %{}}) == %{
             "ok" => true,
             "output" => "",
             "emit" => [],
             "chain" => [
               %{"name" => "comment", "args" => %{"body" => "**done:** counted"}},
               %{"name" => "continue", "args" => %{}}
             ]
           }
  end

  test "fails without a report" do
    assert %{"ok" => false, "output" => "report required"} = Done.run(%{args: %{}, view: %{}})
  end

  test "the builtin manifest chains comment, continue and end, with end as its then" do
    assert %{"done" => manifest} = Catalog.unconfigured()
    assert manifest.triggers == ["model"]
    assert manifest.groups == ["sequence"]
    assert manifest.chains == ["comment", "continue", "end"]
    assert manifest.then == ["end"]
  end

  test "in a run it comments, continues and ends in one call, before the hooks react" do
    dir = Fixtures.tmp_dir()

    Fixtures.write_config(dir, """
    [agents.concierge]
    depth = 0
    text = "hi"
    tools = ["comment", "continue", "done", "end"]
    """)

    test_pid = self()

    Fixtures.use_model(dir, fn _assembled, _tools, call ->
      call.("done", %{"report" => %{"done" => "all counted"}})
      send(test_pid, :reached_after_done)
      {:ok, "unused"}
    end)

    project = Fixtures.open_project(dir)
    work_id = Fixtures.insert(project.conn, :works)
    message_id = Fixtures.insert(project.conn, :prompts)
    opening = Fixtures.opening(message_id, work_id)

    assert {:ok, run} = Run.open(project, opening)
    refute_received :reached_after_done

    assert {:ok, events} = Store.replay(project.conn, {:run, run.id})

    assert Enum.map(events, & &1.type) == [
             "start-run",
             "tool",
             "tool",
             "tool",
             "comment",
             "tool",
             "continue",
             "tool",
             "end",
             "tool",
             "end-run"
           ]

    calls = for %{type: "tool", body: body} <- events, do: Jason.decode!(body)

    assert Enum.map(calls, &{&1["name"], &1["via"]}) == [
             {"assemble", nil},
             {"done", nil},
             {"comment", "done"},
             {"continue", "done"},
             {"end", "done"},
             {"on-continue", nil}
           ]

    assert {:ok, [%{body: "**done:** all counted"}]} =
             Store.comments(project.conn, :work, work_id)

    assert {:ok, %{state: "done"}} =
             Query.one(project.conn, "SELECT * FROM works WHERE id = ?", [work_id])

    Project.close(project)
  end

  test "a report without a field [policy] report_required lists is refused in the run" do
    dir = Fixtures.tmp_dir()

    Fixtures.write_config(dir, """
    [policy]
    max_retries = 0
    report_required = ["done", "pending"]

    [agents.concierge]
    depth = 0
    text = "hi"
    tools = ["comment", "continue", "done", "end"]
    """)

    test_pid = self()

    Fixtures.use_model(dir, fn _assembled, _tools, call ->
      send(test_pid, {:first, call.("done", %{"report" => %{"done" => "counted"}})})
      call.("done", %{"report" => %{"done" => "counted", "pending" => "nothing"}})
      {:ok, "unused"}
    end)

    project = Fixtures.open_project(dir)
    work_id = Fixtures.insert(project.conn, :works)
    message_id = Fixtures.insert(project.conn, :prompts)

    assert {:ok, _run} = Run.open(project, Fixtures.opening(message_id, work_id))
    assert_received {:first, {:ok, "report.pending required"}}

    assert {:ok, [%{body: "**done:** counted\n**pending:** nothing"}]} =
             Store.comments(project.conn, :work, work_id)

    Project.close(project)
  end

  test "reply_before_done gate refuses before notify, allows after notify, exempts job and context_full" do
    dir = Fixtures.tmp_dir()

    Fixtures.write_config(dir, """
    [policy]
    reply_before_done = true

    [agents.concierge]
    depth = 0
    text = "hi"
    tools = ["comment", "continue", "done", "end", "notify"]
    """)

    project = Fixtures.open_project(dir)
    {:ok, config} = Fixtures.load_config(dir)

    # work 1: refused, then allowed after notify
    work_id = Fixtures.insert(project.conn, :works)
    run_id = Fixtures.insert(project.conn, :runs, %{work_id: work_id, agent: "concierge"})

    ctx = %{
      run_id: run_id,
      work_id: work_id,
      agent: "concierge",
      author: "agent",
      config: config
    }

    child_id = Fixtures.insert(project.conn, :works, %{parent_id: work_id})

    Fixtures.insert(project.conn, :events, %{
      type: "continue",
      work_id: child_id,
      sequence: 1000,
      body: Jason.encode!(%{from: nil, to: nil, parent_id: work_id})
    })

    assert {:error, {:continue, :reply_before_done}} =
             Omunculus.Store.Actions.Sequence.continue(project.conn, ctx)

    Fixtures.insert(project.conn, :events, %{
      type: "notify",
      work_id: work_id,
      sequence: 2000,
      body: "{}"
    })

    assert {:ok, _} = Omunculus.Store.Actions.Sequence.continue(project.conn, ctx)

    # work 2: job via exempt
    work2 = Fixtures.insert(project.conn, :works)
    run2 = Fixtures.insert(project.conn, :runs, %{work_id: work2, agent: "concierge"})
    child2 = Fixtures.insert(project.conn, :works, %{parent_id: work2})

    Fixtures.insert(project.conn, :events, %{
      type: "continue",
      work_id: child2,
      sequence: 3000,
      body: Jason.encode!(%{from: nil, to: nil, parent_id: work2})
    })

    assert {:ok, _} =
             Omunculus.Store.Actions.Sequence.continue(
               project.conn,
               ctx |> Map.merge(%{run_id: run2, work_id: work2, via: "job"})
             )

    # work 3: context_full handoff exempt
    work3 = Fixtures.insert(project.conn, :works)
    run3 = Fixtures.insert(project.conn, :runs, %{work_id: work3, agent: "concierge"})
    child3 = Fixtures.insert(project.conn, :works, %{parent_id: work3})

    Fixtures.insert(project.conn, :events, %{
      type: "continue",
      work_id: child3,
      sequence: 4000,
      body: Jason.encode!(%{from: nil, to: nil, parent_id: work3})
    })

    assert {:ok, _} =
             Omunculus.Store.Actions.Sequence.continue(
               project.conn,
               ctx |> Map.merge(%{run_id: run3, work_id: work3, context_full: true})
             )

    Project.close(project)
  end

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

        :atomics.get(reopened, 1) == 0 and
          (assembled =~ "You are the coord" or assembled =~ grandchild_id) and
            :atomics.get(forwarded, 1) == 1 ->
          :atomics.put(reopened, 1, 1)

          send(
            test_pid,
            {:reopened, call.("reopen", %{"work_id" => grandchild_id, "instructions" => "again"})}
          )

          call.("done", %{"report" => %{"done" => "ok"}})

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

    assert_received {:forwarded, {:ok, _}}

    assert {:ok, %{state: "done"}} =
             Query.one(project.conn, "SELECT * FROM works WHERE id = ?", [root_id])

    # done-child iteration through model/run path
    prompt_id2 = Fixtures.insert(project.conn, :prompts, %{body: "reopen_child"})

    assert {:ok, _} =
             Run.open(project, Fixtures.opening(prompt_id2, child_id, %{message: "reopen_child"}))

    assert_receive {:reopened, reopened_result}, 5_000
    assert {:ok, [%{type: "reopen"} | _]} = reopened_result

    assert {:ok, %{state: "open", stage: "build"}} =
             Query.one(project.conn, "SELECT * FROM works WHERE id = ?", [grandchild_id])

    assert {:ok, %{state: "waiting", waiting: "child"}} =
             Query.one(project.conn, "SELECT * FROM works WHERE id = ?", [child_id])

    assert {:ok, %{count: 3}} = Query.one(project.conn, "SELECT COUNT(*) AS count FROM works")
    Project.close(project)
  end
end
