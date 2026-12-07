defmodule Omunculus.RunStopFallbackBudgetTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Omunculus.{Config, Cycle, Errors, Fixtures, Id, Operations, Project, Run, Store}
  alias Omunculus.Model.Retry
  alias Omunculus.Store.{Access, Query}
  alias Omunculus.Test.ScriptedModel

  @access_toml """
  [access]
  creator_role = "participant"
  bootstrap_role = "admin"

  [access.roles.admin]
  scope = "project"
  capabilities = ["project.manage_access", "project.manage_config", "conversation.create", "conversation.read", "conversation.send", "conversation.comment", "conversation.reply", "conversation.manage_access", "conversation.manage", "job.create", "job.manage", "job.read"]

  [access.roles.participant]
  scope = "conversation"
  capabilities = ["conversation.read", "conversation.send", "conversation.comment", "conversation.reply", "conversation.manage_access"]

  [access.roles.reader]
  scope = "conversation"
  capabilities = ["conversation.read"]
  """

  setup do
    %{dir: Fixtures.tmp_dir()}
  end

  defp register_script(fun) do
    id = Id.new()
    ScriptedModel.put(id, fun)
    id
  end

  defp scripted_model_toml(name, script_id, extra \\ "") do
    """
    [models.#{name}]
    api = "module"
    module = "Omunculus.Test.ScriptedModel"
    #{extra}

    [models.#{name}.params]
    script = #{Jason.encode!(script_id)}
    """
  end

  defp open_managed_project(dir) do
    project = Fixtures.open_project(dir)
    on_exit(fn -> Project.close(project) end)
    project
  end

  defp start_managed_cycle(project) do
    {:ok, cycle} = Cycle.start_link(project)

    on_exit(fn ->
      if Process.alive?(cycle) do
        try do
          GenServer.stop(cycle)
        catch
          :exit, _ -> :ok
        end
      end
    end)

    %{project | cycle: cycle}
  end

  defp wait_for_open_run(project, timeout_ms \\ 5_000) do
    deadline = System.monotonic_time(:millisecond) + timeout_ms
    do_wait_for_open_run(project, deadline)
  end

  defp do_wait_for_open_run(project, deadline) do
    case Store.open_runs(project.conn) do
      {:ok, [run | _]} ->
        run

      {:ok, []} ->
        if System.monotonic_time(:millisecond) >= deadline do
          flunk("timed out waiting for an open run")
        else
          Process.sleep(10)
          do_wait_for_open_run(project, deadline)
        end
    end
  end

  defp insert_model_usage(project, agent, body, at) do
    run_id =
      Fixtures.insert(project.conn, :runs, %{
        agent: agent,
        status: "done",
        started_at: at,
        finished_at: at
      })

    {:ok, %{max: max}} =
      Query.one(project.conn, "SELECT COALESCE(MAX(sequence), 0) AS max FROM events")

    Fixtures.insert(project.conn, :events, %{
      sequence: max + 1,
      type: "model",
      actor_kind: "agent",
      actor_id: agent,
      run_id: run_id,
      body: Jason.encode!(body),
      at: at
    })

    run_id
  end

  defp current_month_iso do
    now = DateTime.utc_now()

    %DateTime{now | day: 1, hour: 12, minute: 0, second: 0, microsecond: {0, 0}}
    |> DateTime.to_iso8601()
  end

  defp previous_month_iso do
    now = DateTime.utc_now()

    {year, month} =
      if now.month == 1, do: {now.year - 1, 12}, else: {now.year, now.month - 1}

    %DateTime{
      year: year,
      month: month,
      day: 15,
      hour: 12,
      minute: 0,
      second: 0,
      microsecond: {0, 0},
      time_zone: "Etc/UTC",
      zone_abbr: "UTC",
      utc_offset: 0,
      std_offset: 0
    }
    |> DateTime.to_iso8601()
  end

  describe "Model.Retry.fallback_eligible?/1" do
    test "returns true for rate-limit, auth, server, and transport/timeout errors" do
      eligible = [
        {:http, 429, "rate limit"},
        {:http, 401, "unauthorized"},
        {:http, 403, "forbidden"},
        {:http, 408, "timeout"},
        {:http, 500, "internal"},
        {:http, 502, "bad gateway"},
        {:http, 503, "unavailable"},
        {:http, 504, "gateway timeout"},
        {:openai, {:http, 429, %{}}},
        {:anthropic, {:http, 401, %{}}},
        {:anthropic, {:http, 503, %{}}},
        {:openai, %Req.TransportError{reason: :timeout}},
        {:anthropic, %Req.TransportError{reason: :econnrefused}},
        %Req.TransportError{reason: :closed},
        {:command, :timeout},
        {:command, :closed},
        :timeout,
        :econnrefused,
        :econnreset,
        {:auth, :not_logged_in, "openai"}
      ]

      for reason <- eligible do
        assert Retry.fallback_eligible?(reason), "expected #{inspect(reason)} to be eligible"
      end
    end

    test "returns false for invalid request, validation, and non-transient errors" do
      ineligible = [
        {:http, 400, "bad request"},
        {:http, 404, "not found"},
        {:http, 422, "unprocessable"},
        {:openai, {:http, 400, %{"error" => "invalid"}}},
        {:anthropic, {:http, 422, %{}}},
        {:openai, {:invalid_response, %{}}},
        {:anthropic, {:invalid_response, :incomplete}},
        {:command, :invalid_command},
        {:command, :invalid_output},
        {:command, {:invalid_json, :bad}},
        {:invalid_request, "missing field"},
        :invalid_request,
        {:budget_exceeded, %{spent_usd: 10.0, limit_usd: 10.0}},
        {:model_crashed, %RuntimeError{message: "boom"}}
      ]

      for reason <- ineligible do
        refute Retry.fallback_eligible?(reason), "expected #{inspect(reason)} to be ineligible"
      end
    end
  end

  describe "Run Stop / Cancel" do
    test "Cycle.stop_run/2 terminates an active run, records cancelled end-run once, and unblocks await",
         %{dir: dir} do
      test_pid = self()

      script =
        register_script(fn _assembled, _tools, _call ->
          send(test_pid, {:model_entered, self()})
          receive do: (:never -> {:ok, "done"})
        end)

      Fixtures.write_config(dir, """
      #{scripted_model_toml("primary", script)}

      [agents.concierge]
      depth = 0
      model = "primary"
      text = "concierge"
      tools = ["end"]
      """)

      project = dir |> open_managed_project() |> start_managed_cycle()

      cmd =
        Task.async(fn ->
          Cycle.command(project, nil, &Operations.call(&1, "send", %{"message" => "block"}, %{}))
        end)

      assert_receive {:model_entered, run_pid}, 5_000
      assert Process.alive?(run_pid)

      run = wait_for_open_run(project)

      assert :ok = Cycle.stop_run(project.cycle, run.id)
      refute Process.alive?(run_pid)

      # Second stop returns :not_running and never duplicates end-run.
      assert {:error, :not_running} = Cycle.stop_run(project.cycle, run.id)

      # Command and cycle settle cleanly without hanging.
      assert {:ok, _out, _events} = Task.await(cmd, 5_000)
      assert :ok = GenServer.call(project.cycle, :await, 5_000)

      {:ok, closed} = Store.view(project.conn, "run", run.id)
      assert closed.status == "done"
      assert is_binary(closed.finished_at)

      {:ok, end_events} =
        Query.all(
          project.conn,
          "SELECT * FROM events WHERE run_id = ? AND type = 'end-run'",
          [run.id]
        )

      assert [end_event] = end_events

      assert Jason.decode!(end_event.body) == %{
               "cancelled" => true,
               "reason" => "stopped_by_user"
             }
    end

    test "Cycle.register_run/3 cleans up automatically when the process exits normally", %{
      dir: dir
    } do
      Fixtures.write_config(dir, """
      [models.fake]
      api = "module"
      module = "Omunculus.Model.Fake"

      [agents.concierge]
      depth = 0
      model = "fake"
      text = "concierge"
      tools = ["end"]
      """)

      project = dir |> open_managed_project() |> start_managed_cycle()
      parent = self()

      worker =
        spawn(fn ->
          receive do
            :done -> send(parent, :worker_exiting)
          end
        end)

      assert :ok = Cycle.register_run(project.cycle, "ephemeral-run", worker)
      assert {:error, :not_running} = Cycle.stop_run(project.cycle, "unknown-run")
      assert {:error, :not_running} = Cycle.stop_run(nil, "ephemeral-run")

      ref = Process.monitor(worker)
      send(worker, :done)
      assert_receive :worker_exiting, 1_000
      assert_receive {:DOWN, ^ref, :process, ^worker, :normal}, 1_000
      assert :ok = GenServer.call(project.cycle, :await, 5_000)
      assert {:error, :not_running} = Cycle.stop_run(project.cycle, "ephemeral-run")
    end

    test "Operations.stop_run/3 enforces conversation and project access and delegates to Cycle.stop_run/2",
         %{dir: dir} do
      test_pid = self()

      script =
        register_script(fn _assembled, _tools, _call ->
          send(test_pid, {:model_entered, self()})
          receive do: (:never -> {:ok, "done"})
        end)

      Fixtures.write_config(dir, """
      #{scripted_model_toml("primary", script)}

      [agents.concierge]
      depth = 0
      model = "primary"
      text = "concierge"
      tools = ["end"]

      #{@access_toml}
      """)

      project = dir |> open_managed_project() |> start_managed_cycle()

      admin = %{issuer: "oidc", subject: "admin"}
      member = %{issuer: "oidc", subject: "member"}
      reader = %{issuer: "oidc", subject: "reader"}
      outsider = %{issuer: "oidc", subject: "outsider"}

      assert :ok = Operations.bootstrap_access(project, admin)
      {:ok, conversation} = Access.create_conversation(project, admin)
      assert :ok = Access.put_member(project, admin, member, "participant", conversation.id)
      assert :ok = Access.put_member(project, admin, reader, "reader", conversation.id)

      assert {:ok, _out, _events} =
               Operations.call(
                 project,
                 "send",
                 %{"message" => "work in progress"},
                 %{principal: member, conversation_id: conversation.id}
               )

      assert_receive {:model_entered, run_pid}, 5_000
      run = wait_for_open_run(project)

      # Outsider and read-only member are denied; run remains alive.
      assert {:error, :forbidden} = Operations.stop_run(project, run.id, outsider)
      assert {:error, :forbidden} = Operations.stop_run(project, run.id, reader)
      assert Process.alive?(run_pid)

      # Conversation participant with conversation.send can stop the run.
      assert :ok = Operations.stop_run(project, run.id, member)
      refute Process.alive?(run_pid)
      assert :ok = GenServer.call(project.cycle, :await, 5_000)

      {:ok, [end_event]} =
        Query.all(
          project.conn,
          "SELECT * FROM events WHERE run_id = ? AND type = 'end-run'",
          [run.id]
        )

      assert Jason.decode!(end_event.body) == %{
               "cancelled" => true,
               "reason" => "stopped_by_user"
             }
    end

    test "Operations.stop_run/3 allows default :local principal when access is disabled and blocks remote principals",
         %{dir: dir} do
      Fixtures.write_config(dir, """
      [models.fake]
      api = "module"
      module = "Omunculus.Model.Fake"

      [agents.concierge]
      depth = 0
      model = "fake"
      text = "concierge"
      tools = ["end"]
      """)

      project = dir |> open_managed_project() |> start_managed_cycle()

      assert {:error, :not_running} = Operations.stop_run(project, "missing-run")

      assert {:error, :forbidden} =
               Operations.stop_run(project, "missing-run", %{issuer: "oidc", subject: "someone"})
    end
  end

  describe "Model Fallback Chain" do
    test "iterates through Config.fallbacks in order on eligible failures and records fallback model_key",
         %{dir: dir} do
      {:ok, calls} = Agent.start_link(fn -> [] end)

      primary_script =
        register_script(fn _assembled, _tools, _call, _record ->
          Agent.update(calls, &(&1 ++ ["primary"]))
          {:error, {:openai, {:http, 429, %{"error" => "rate limit"}}}}
        end)

      backup_script =
        register_script(fn _assembled, _tools, _call, _record ->
          Agent.update(calls, &(&1 ++ ["backup"]))
          {:error, {:anthropic, %Req.TransportError{reason: :timeout}}}
        end)

      local_script =
        register_script(fn _assembled, _tools, _call, record ->
          Agent.update(calls, &(&1 ++ ["local"]))
          :ok = record.(%{"content" => "served by local"})
          {:ok, "served by local"}
        end)

      Fixtures.write_config(dir, """
      #{scripted_model_toml("primary", primary_script, ~s(fallback = ["backup", "local"]))}
      #{scripted_model_toml("backup", backup_script)}
      #{scripted_model_toml("local", local_script)}

      [agents.concierge]
      depth = 0
      model = "primary"
      text = "concierge"
      tools = ["end"]
      """)

      project = open_managed_project(dir)
      prompt_id = Fixtures.insert(project.conn, :prompts, %{body: "hello"})

      assert {:ok, run} = Run.open(project, Fixtures.opening(prompt_id))
      assert Agent.get(calls, & &1) == ["primary", "backup", "local"]

      {:ok, [model_event]} =
        Query.all(
          project.conn,
          "SELECT * FROM events WHERE run_id = ? AND type = 'model'",
          [run.id]
        )

      decoded = Jason.decode!(model_event.body)
      assert decoded["model_key"] == "local"
      assert decoded["content"] == "served by local"
    end

    test "does not fall back on non-eligible validation/bad-request errors", %{dir: dir} do
      {:ok, calls} = Agent.start_link(fn -> [] end)

      primary_script =
        register_script(fn _assembled, _tools, _call, _record ->
          Agent.update(calls, &(&1 ++ ["primary"]))
          {:error, {:openai, {:http, 400, %{"error" => "bad request"}}}}
        end)

      backup_script =
        register_script(fn _assembled, _tools, _call, record ->
          Agent.update(calls, &(&1 ++ ["backup"]))
          :ok = record.(%{"content" => "should not run"})
          {:ok, "should not run"}
        end)

      Fixtures.write_config(dir, """
      #{scripted_model_toml("primary", primary_script, ~s(fallback = ["backup"]))}
      #{scripted_model_toml("backup", backup_script)}

      [agents.concierge]
      depth = 0
      model = "primary"
      text = "concierge"
      tools = ["end"]
      """)

      project = open_managed_project(dir)
      prompt_id = Fixtures.insert(project.conn, :prompts, %{body: "hello"})

      assert {:error, {:openai, {:http, 400, %{"error" => "bad request"}}}} =
               Run.open(project, Fixtures.opening(prompt_id))

      assert Agent.get(calls, & &1) == ["primary"]
    end

    test "returns the last failure when every model in the fallback chain fails", %{dir: dir} do
      {:ok, calls} = Agent.start_link(fn -> [] end)

      primary_script =
        register_script(fn _assembled, _tools, _call, _record ->
          Agent.update(calls, &(&1 ++ ["primary"]))
          {:error, {:openai, {:http, 401, "invalid api key"}}}
        end)

      backup_script =
        register_script(fn _assembled, _tools, _call, _record ->
          Agent.update(calls, &(&1 ++ ["backup"]))
          {:error, {:anthropic, {:http, 503, "overloaded"}}}
        end)

      Fixtures.write_config(dir, """
      #{scripted_model_toml("primary", primary_script, ~s(fallback = ["backup"]))}
      #{scripted_model_toml("backup", backup_script)}

      [agents.concierge]
      depth = 0
      model = "primary"
      text = "concierge"
      tools = ["end"]
      """)

      project = open_managed_project(dir)
      prompt_id = Fixtures.insert(project.conn, :prompts, %{body: "hello"})

      assert {:error, {:anthropic, {:http, 503, "overloaded"}}} =
               Run.open(project, Fixtures.opening(prompt_id))

      assert Agent.get(calls, & &1) == ["primary", "backup"]
    end
  end

  describe "Monthly Budget Guard" do
    test "monthly_spend/2 counts current UTC month spend and ignores prior months", %{dir: dir} do
      Fixtures.write_config(dir, """
      [models.primary]
      api = "module"
      module = "Omunculus.Model.Fake"
      price = { input = 10.0, output = 20.0, cache_write = 0.0, cache_read = 0.0 }

      [agents.concierge]
      depth = 0
      model = "primary"
      text = "concierge"
      tools = ["end"]
      """)

      project = open_managed_project(dir)
      {:ok, config} = Config.load(project.config_path)

      # 500k input @ $10/M = $5.00, 100k output @ $20/M = $2.00 => $7.00 in current month
      insert_model_usage(
        project,
        "concierge",
        %{
          "model_key" => "primary",
          "usage" => %{"input_tokens" => 500_000, "output_tokens" => 100_000}
        },
        current_month_iso()
      )

      # Prior month spend ($50.00) must not be counted.
      insert_model_usage(
        project,
        "concierge",
        %{
          "model_key" => "primary",
          "usage" => %{"input_tokens" => 5_000_000, "output_tokens" => 0}
        },
        previous_month_iso()
      )

      assert {:ok, spent} = Run.monthly_spend(project.conn, config)
      assert_in_delta spent, 7.0, 1.0e-6
    end

    test "emits warning log and budget_warning event when spend reaches warn_pct without blocking",
         %{dir: dir} do
      {:ok, calls} = Agent.start_link(fn -> 0 end)

      primary_script =
        register_script(fn _assembled, _tools, _call, record ->
          Agent.update(calls, &(&1 + 1))
          :ok = record.(%{"content" => "allowed under limit"})
          {:ok, "allowed under limit"}
        end)

      Fixtures.write_config(dir, """
      #{scripted_model_toml("primary", primary_script, "price = { input = 10.0, output = 20.0, cache_write = 0.0, cache_read = 0.0 }")}

      [agents.concierge]
      depth = 0
      model = "primary"
      text = "concierge"
      tools = ["end"]

      [policy.budget]
      limit_usd = 10.0
      warn_pct = 80
      on_exceed = "block"
      """)

      project = open_managed_project(dir)

      # Spend $8.50 (85% of $10.00): >= warn_pct (80%), < limit_usd (10.0).
      insert_model_usage(
        project,
        "concierge",
        %{
          "model_key" => "primary",
          "usage" => %{"input_tokens" => 850_000, "output_tokens" => 0}
        },
        current_month_iso()
      )

      prompt_id = Fixtures.insert(project.conn, :prompts, %{body: "hello"})

      log =
        capture_log(fn ->
          assert {:ok, run} = Run.open(project, Fixtures.opening(prompt_id))
          send(self(), {:run_id, run.id})
        end)

      assert_receive {:run_id, run_id}
      assert Agent.get(calls, & &1) == 1
      assert log =~ "monthly budget warning"

      {:ok, [warning]} =
        Query.all(
          project.conn,
          "SELECT * FROM events WHERE run_id = ? AND type = 'budget_warning'",
          [run_id]
        )

      decoded = Jason.decode!(warning.body)
      assert_in_delta decoded["spent_usd"], 8.5, 1.0e-6
      assert decoded["limit_usd"] == 10.0
      assert decoded["warn_pct"] == 80
    end

    test "blocks model call when spend >= limit_usd with on_exceed = block without retry loop", %{
      dir: dir
    } do
      {:ok, calls} = Agent.start_link(fn -> 0 end)

      primary_script =
        register_script(fn _assembled, _tools, _call, record ->
          Agent.update(calls, &(&1 + 1))
          :ok = record.(%{"content" => "must not be called"})
          {:ok, "must not be called"}
        end)

      Fixtures.write_config(dir, """
      #{scripted_model_toml("primary", primary_script, "price = { input = 10.0, output = 20.0, cache_write = 0.0, cache_read = 0.0 }")}

      [policy]
      max_retries = 3

      [policy.budget]
      limit_usd = 10.0
      warn_pct = 80
      on_exceed = "block"

      [agents.concierge]
      depth = 0
      model = "primary"
      text = "concierge"
      tools = ["done", "end"]
      """)

      project = open_managed_project(dir)

      # Spend $12.00 >= $10.00 limit.
      insert_model_usage(
        project,
        "concierge",
        %{
          "model_key" => "primary",
          "usage" => %{"input_tokens" => 1_200_000, "output_tokens" => 0}
        },
        current_month_iso()
      )

      work_id = Fixtures.insert(project.conn, :works, %{assignee: "concierge", state: "open"})

      assert {:error, {:budget_exceeded, %{spent_usd: spent, limit_usd: 10.0}} = reason} =
               Run.open(project, Fixtures.opening(nil, work_id))

      assert_in_delta spent, 12.0, 1.0e-6
      assert Errors.format(reason) == "budget limit exceeded: spent $12.00 of $10.00 limit"
      assert Agent.get(calls, & &1) == 0

      # Only one run was created for the work (no retry loop), and it closed cleanly.
      {:ok, work_runs} =
        Query.all(project.conn, "SELECT * FROM runs WHERE work_id = ?", [work_id])

      assert [blocked_run] = work_runs
      assert blocked_run.status == "done"

      {:ok, [end_event]} =
        Query.all(
          project.conn,
          "SELECT * FROM events WHERE run_id = ? AND type = 'end-run'",
          [blocked_run.id]
        )

      assert Jason.decode!(end_event.body)["error"] =~ "budget limit exceeded"
    end

    test "switches automatically to fallback_model when spend >= limit_usd with on_exceed = fallback_local",
         %{dir: dir} do
      {:ok, calls} = Agent.start_link(fn -> [] end)

      primary_script =
        register_script(fn _assembled, _tools, _call, record ->
          Agent.update(calls, &(&1 ++ ["primary"]))
          :ok = record.(%{"content" => "cloud response"})
          {:ok, "cloud response"}
        end)

      local_script =
        register_script(fn _assembled, _tools, _call, record ->
          Agent.update(calls, &(&1 ++ ["local"]))
          :ok = record.(%{"content" => "local response"})
          {:ok, "local response"}
        end)

      Fixtures.write_config(dir, """
      #{scripted_model_toml("primary", primary_script, "price = { input = 10.0, output = 20.0, cache_write = 0.0, cache_read = 0.0 }")}
      #{scripted_model_toml("local", local_script)}

      [policy.budget]
      limit_usd = 5.0
      warn_pct = 80
      on_exceed = "fallback_local"
      fallback_model = "local"

      [agents.concierge]
      depth = 0
      model = "primary"
      text = "concierge"
      tools = ["end"]
      """)

      project = open_managed_project(dir)

      # Spend $6.00 >= $5.00 limit.
      insert_model_usage(
        project,
        "concierge",
        %{
          "model_key" => "primary",
          "usage" => %{"input_tokens" => 600_000, "output_tokens" => 0}
        },
        current_month_iso()
      )

      prompt_id = Fixtures.insert(project.conn, :prompts, %{body: "hello"})

      assert {:ok, run} = Run.open(project, Fixtures.opening(prompt_id))
      assert Agent.get(calls, & &1) == ["local"]

      {:ok, [model_event]} =
        Query.all(
          project.conn,
          "SELECT * FROM events WHERE run_id = ? AND type = 'model'",
          [run.id]
        )

      decoded = Jason.decode!(model_event.body)
      assert decoded["model_key"] == "local"
      assert decoded["content"] == "local response"
    end
  end
end
