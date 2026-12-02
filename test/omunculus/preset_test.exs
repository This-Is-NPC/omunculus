defmodule Omunculus.PresetTest do
  @human Omunculus.Fixtures.defaults(:requests).arbiter
  use ExUnit.Case, async: true

  alias Omunculus.{CLI, Fixtures, Project}
  alias Omunculus.Store.Query
  alias Omunculus.Tools.Out

  import Omunculus.Fixtures, only: [open_project: 1, write_config: 2, write_model_tool: 3]

  setup do
    dir = Fixtures.tmp_dir()
    %{dir: dir}
  end

  describe "codex-like" do
    test "a codex run with network access executes bash through its policy",
         %{dir: dir} do
      assert {:ok, applied} =
               CLI.run(
                 ["preset", "codex-like", "--from", Fixtures.preset_dir("codex-like")],
                 dir
               )

      assert applied == Out.preset_applied("codex-like")

      assert :ok = Fixtures.grant(dir, {:agent, "codex"}, "sandbox.network")

      model = fn assembled, _tools, call ->
        assert assembled =~ "You are a Codex-style coding agent"
        assert {:ok, "hi\n"} = call.("bash", %{"command" => "echo hi"})
        {:ok, "done"}
      end

      Fixtures.use_model(dir, model)

      assert {:ok, _reply} = CLI.run(["send", "run a command"], dir)

      project = open_project(dir)
      assert {:ok, [run]} = Query.all(project.conn, "SELECT * FROM runs")
      assert run.agent == "codex"

      tools = Jason.decode!(run.tools)
      assert "bash" in tools
      assert "read" in tools
      assert "write" in tools

      Project.close(project)
    end
  end

  describe "pi-like" do
    test "applying the preset switches the run to the pi agent, with no bash", %{dir: dir} do
      assert {:ok, applied} =
               CLI.run(
                 ["preset", "pi-like", "--from", Fixtures.preset_dir("pi-like")],
                 dir
               )

      assert applied == Out.preset_applied("pi-like")

      model = fn assembled, _tools, _call ->
        assert assembled =~ "You are a Pi-style agent"
        {:ok, "done"}
      end

      Fixtures.use_model(dir, model)

      assert {:ok, _reply} = CLI.run(["send", "hi"], dir)

      project = open_project(dir)
      assert {:ok, [run]} = Query.all(project.conn, "SELECT * FROM runs")
      assert run.agent == "pi"
      refute "bash" in Jason.decode!(run.tools)

      Project.close(project)
    end
  end

  describe "default package" do
    test "no run ever has bash, and calling it is refused", %{dir: dir} do
      Fixtures.install_default(dir)

      model = fn _assembled, _tools, call ->
        assert call.("bash", %{"command" => "echo hi"}) == {:error, Out.not_yours("bash")}
        {:ok, "ok"}
      end

      Fixtures.use_model(dir, model)

      assert {:ok, _reply} = CLI.run(["send", "hi"], dir)

      project = open_project(dir)
      assert {:ok, [run]} = Query.all(project.conn, "SELECT * FROM runs")
      refute "bash" in Jason.decode!(run.tools)

      Project.close(project)
    end

    test "a worker permission climbs through the concierge to the person",
         %{dir: dir} do
      Fixtures.install_default(dir)

      turns = :atomics.new(1, [])

      model = fn assembled, _tools, call ->
        assert :atomics.add_get(turns, 1, 1) <= 4, "unexpected extra model turn"

        cond do
          assembled =~ "## Inbox" or assembled =~ "## Request" ->
            call.("end", %{})

          assembled =~ "You are the worker." ->
            call.("request_access", %{
              "report" => %{"done" => "blocked on writing"},
              "access" => [%{"kind" => "resource", "name" => "sandbox.write"}],
              "reason" => "need to write the file"
            })

          assembled =~ "## Last comment\n**done:** opened" ->
            call.("work", %{
              "report" => %{"done" => "delegated"},
              "works" => [%{"title" => "Write", "goal" => "Write the file", "agent" => "worker"}]
            })

          true ->
            call.("work", %{
              "report" => %{"done" => "opened"},
              "works" => [%{"title" => "Root", "goal" => "Root"}]
            })
        end

        {:ok, "unused"}
      end

      Fixtures.use_model(dir, model)

      assert {:ok, _reply} = CLI.run(["send", "write the file"], dir)

      project = open_project(dir)

      assert {:ok, requests} =
               Query.all(project.conn, "SELECT * FROM requests ORDER BY created_at")

      assert [%{status: "escalated", arbiter: arbiter}, %{status: "pending", arbiter: @human}] =
               requests

      assert Jason.decode!(arbiter) == Omunculus.Participant.agent("concierge")

      Project.close(project)
    end
  end

  describe "standard" do
    setup %{dir: dir} do
      assert {:ok, applied} =
               CLI.run(["preset", "standard", "--from", Fixtures.preset_dir("standard")], dir)

      assert applied == Out.preset_applied("standard")
      :ok
    end

    # Puts the scripted model on the pack's role and, for the concierge and
    # the coordinator, grants the write the depth layers must still deny.
    defp script_standard(dir, model) do
      Fixtures.use_model(dir, model)
      path = Fixtures.config_path(dir)

      data =
        path
        |> Toml.decode_file!()
        |> Map.update!("packs", fn [pack] -> [put_in(pack, ["models", "team"], "scripted")] end)
        |> Map.put("agents", %{
          "concierge" => %{"granted" => ["fs.write"]},
          "coordinator" => %{"granted" => ["fs.write"]}
        })

      File.write!(path, Omunculus.Config.Toml.encode(data))
    end

    test "each agent sits at the depth of its role and the default agent starts conversations",
         %{dir: dir} do
      assert {:ok, config} = Fixtures.load_config(dir)

      assert Map.new(config.agents, fn {name, agent} -> {name, agent.depth} end) == %{
               "concierge" => 0,
               "coordinator" => 1,
               "investigator" => 1,
               "implementer" => 2,
               "reviewer" => 2
             }

      assert config.default_agent == "concierge"
      assert %{depth: 0, workflow_only: false} = config.agents[config.default_agent]
      assert [%{agent: "implementer"}, %{agent: "reviewer"}] = config.workflows["delivery"]
    end

    test "writes are refused above depth 2, and depth 2 builds only through delivery",
         %{dir: dir} do
      test_pid = self()
      turns = :counters.new(2, [])
      args = %{"path" => "note.txt", "content" => "hello"}

      model = fn assembled, _tools, call ->
        role = Fixtures.role(assembled)

        cond do
          role =~ "You are the concierge" ->
            if :counters.get(turns, 1) == 0 do
              :counters.add(turns, 1, 1)
              send(test_pid, {:concierge_write, call.("write", args)})

              call.("work", %{
                "report" => %{"done" => "handed"},
                "works" => [
                  %{"title" => "Note", "goal" => "Add note.txt", "agent" => "coordinator"}
                ]
              })
            else
              call.("notify", %{"body" => "note written"})
              call.("done", %{"report" => %{"done" => "told"}})
            end

          role =~ "You are the coordinator" ->
            if :counters.get(turns, 2) == 0 do
              :counters.add(turns, 2, 1)
              send(test_pid, {:coordinator_write, call.("write", args)})

              send(
                test_pid,
                {:named,
                 call.("work", %{
                   "report" => %{"done" => "building"},
                   "works" => [%{"title" => "Note", "goal" => "g", "agent" => "implementer"}]
                 })}
              )

              call.("work", %{
                "report" => %{"done" => "building"},
                "works" => [
                  %{
                    "title" => "Note",
                    "goal" => "Write note.txt: hello",
                    "workflow" => "delivery"
                  }
                ]
              })
            else
              call.("done", %{"report" => %{"done" => "built"}})
            end

          role =~ "You are the implementer" ->
            send(test_pid, {:implementer_write, call.("write", args)})
            call.("done", %{"report" => %{"done" => "written"}})

          true ->
            call.("done", %{"report" => %{"done" => "checked"}})
        end

        {:ok, "unused"}
      end

      script_standard(dir, model)
      assert {:ok, _reply} = CLI.run(["send", "add a note"], dir)

      refused = {:error, Out.not_yours("write")}
      assert_received {:concierge_write, ^refused}
      assert_received {:coordinator_write, ^refused}
      assert_received {:named, {:ok, named}}
      assert named =~ "go through the workflow delivery"
      assert_received {:implementer_write, {:ok, ""}}
      assert File.read!(Path.join(dir, "note.txt")) == "hello"
    end
  end

  describe "custom permission kind" do
    setup %{dir: dir} do
      write_config(dir, """
      [agents.concierge]
      depth = 0
      text = "concierge"
      tools = ["comment", "reply", "request_secret", "work", "sandbox.network"]
      """)

      write_model_tool(
        dir,
        "request_secret",
        ~s({"ok": true, "output": "", "emit": [{"type": "request", "body": {"reason": "need it", "options": {"grant": [{"name": "grant", "args": {"kind": "secret", "name": "vault"}}], "deny": []}}}]})
      )

      :ok
    end

    test "a custom-kind request opens REQUESTS waiting_human and a grant lands in works.grants",
         %{dir: dir} do
      project = open_project(dir)
      work_id = Fixtures.insert(project.conn, :works, %{title: "Keep the secret"})
      Project.close(project)

      model = fn _assembled, _tools, call ->
        assert {:ok, ""} = call.("request_secret", %{})
        {:ok, "unused"}
      end

      Fixtures.use_model(dir, model)

      assert {:ok, _reply} = CLI.run(["send", "--work_id", work_id, "need the vault"], dir)

      project = open_project(dir)
      assert {:ok, [request]} = Query.all(project.conn, "SELECT * FROM requests")
      assert request.status == "pending"

      assert %{"grant" => [%{"args" => %{"kind" => "secret", "name" => "vault"}}]} =
               Jason.decode!(request.options)

      Project.close(project)

      reply_model = fn _assembled, _tools, _call -> {:ok, "thanks"} end
      Fixtures.use_model(dir, reply_model)

      assert {:ok, _reply} =
               CLI.run(
                 ["reply", "--request_id", request.id, "--option", "grant", "allowed"],
                 dir
               )

      project = open_project(dir)
      assert {:ok, work} = Query.one(project.conn, "SELECT * FROM works WHERE id = ?", [work_id])
      assert Jason.decode!(work.grants) == ["vault"]
      Project.close(project)
    end
  end
end
