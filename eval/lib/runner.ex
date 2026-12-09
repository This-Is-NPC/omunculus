defmodule EquivalentExchange.Runner do
  @moduledoc """
  Runs the suite and writes what happened into a result folder of its own,
  `eval/results/<time>-<label>/`: a `manifest.json` (when, the commit, the
  model, the configurations, the repetitions and the tasks) and, for each
  task × configuration × repetition, `executions/<task>/<configuration>/<n>/`
  with the project it ran in (its store and final workspace), the events it
  recorded (`events.jsonl`) and `execution.json`: how it ended, the last
  words to the person, the check's verdict, the requests and how they were
  answered, the grants, the runs and tool calls, the usage the provider
  reported, how long it took, the catalog's groups, what the decider says
  of it (`EquivalentExchange.Judge`) and its score
  (`EquivalentExchange.Score`). The manifest says how far the decider was
  trusted on the hand-written reports when the run began.

  `jobs` executions run at once, each in a project of its own. An execution
  builds its project (`EquivalentExchange.Project`), sends the
  instruction through the omunculus CLI, which returns once every run it
  opened has finished, then plays the person: each request waiting on a
  human gets the task's answer for what it asks — grant when the task
  grants it all, by name or by a group holding it, deny otherwise; a path or
  directory inside the workspace asks for `sandbox.write` — and
  the runs that answer opens are
  followed the same way. Free-text questions use the task's simulated person,
  once per received envelope, preserving the conversation and returning linked
  origins to intermediaries for distribution. A finite execution timeout bounds
  the response loop; `infinity` waits until it ends. A request offering only
  retry or cancel is left waiting.

  A task with `[person]` goes on as a conversation: once the runs settle,
  `EquivalentExchange.Person` reads what the agent last said and answers
  what it asks, which is sent as the person's next message, until it asks
  nothing; then each of the task's `follow_ups` is sent the same way. Only
  a finite execution timeout bounds how long it goes on. A task with `deploy`
  publishes to the deploy environment (`EquivalentExchange.Deploy`); what
  production serves for the app it promoted is copied for the check, then
  every app it published is removed, whatever happens. A task with a
  `[suite]` is a long-horizon case: its caps bound the execution, and its
  checks (`EquivalentExchange.Suite`) read what the deployed site answered and
  showed before it was removed.
  """

  alias EquivalentExchange.{
    Deploy,
    Judge,
    Person,
    Project,
    Resources,
    Score,
    Task,
    Requests,
    Suite,
    Usage,
    Deadline
  }

  alias Omunculus.{CLI, Cycle, Operations}
  alias Omunculus.Server.Project, as: ServerProject
  alias Omunculus.Store.Query

  @eval Path.expand("..", __DIR__)

  @spec run(keyword) :: {:ok, String.t()}
  def run(options) do
    case Keyword.fetch(options, :resume) do
      {:ok, folder} ->
        unless Keyword.keys(options) == [:resume],
          do:
            raise(
              ArgumentError,
              "--resume uses the saved manifest; other run options are refused"
            )

        resume(Path.expand(folder))

      :error ->
        fresh(options)
    end
  end

  defp fresh(options) do
    model =
      Keyword.get_lazy(options, :model, fn ->
        raise ArgumentError, "--model names the preset's model the run uses"
      end)

    code_mode = Keyword.get(options, :code_mode, false)
    overlay = if options[:overlay], do: Path.expand(options[:overlay])
    usd_cap = options[:usd_cap]

    agent_models =
      options
      |> Keyword.get_values(:agent_model)
      |> Map.new(fn value ->
        case String.split(value, "=", parts: 2) do
          [agent, model] when agent != "" and model != "" -> {agent, model}
          _ -> raise ArgumentError, "--agent-model expects agent=model, got: #{value}"
        end
      end)

    k = Keyword.get(options, :k, 1)
    timeout = options |> Keyword.get(:timeout, "600") |> Deadline.parse()
    started = DateTime.utc_now()
    label = Keyword.get(options, :label, model)

    folder =
      Path.join([@eval, "results", Calendar.strftime(started, "%Y%m%d-%H%M%S") <> "-" <> label])

    tasks = Task.all() |> Enum.filter(&wanted?(&1.id, Keyword.get_values(options, :task)))
    configurations = Keyword.get_values(options, :configuration)

    plan =
      for task <- tasks,
          configuration <- task.configurations,
          configurations == [] or configuration in configurations,
          n <- 1..k,
          do: {task, configuration, n}

    against = against(options)

    if Enum.any?(plan, fn {task, _configuration, _n} -> task.deploy end) do
      with {:error, reason} <- Deploy.environment(), do: raise(reason)
    end

    File.mkdir_p!(folder)

    write_json(Path.join(folder, "manifest.json"), %{
      started_at: started,
      label: label,
      commit: commit(),
      model: model,
      agent_models: agent_models,
      code_mode: code_mode,
      overlay: overlay,
      usd_cap: usd_cap,
      repetitions: k,
      configurations: plan |> Enum.map(&elem(&1, 1)) |> Enum.uniq(),
      tasks: Enum.map(tasks, & &1.id),
      executions: length(plan),
      timeout_s: timeout,
      jobs: Keyword.get(options, :jobs, 1),
      judge: judge_trust(),
      against: against
    })

    # Executions share nothing — each has its own project — so `jobs` of them
    # run at once; a line is printed as each one ends.
    jobs = Keyword.get(options, :jobs, 1)
    plan = Enum.map(plan, fn {task, configuration, n} -> {task, configuration, n, false} end)
    run_plan(folder, plan, {model, code_mode, agent_models, overlay, usd_cap}, timeout, jobs)
  end

  defp resume(folder) do
    manifest_path = Path.join(folder, "manifest.json")
    manifest = manifest_path |> File.read!() |> Jason.decode!()
    tasks = Map.new(Task.all(), &{&1.id, &1})

    plan =
      for id <- manifest["tasks"],
          configuration <- manifest["configurations"],
          configuration in Map.fetch!(tasks, id).configurations,
          n <- 1..manifest["repetitions"],
          not File.exists?(
            Path.join(execution_dir(folder, id, configuration, n), "execution.json")
          ),
          do: {Map.fetch!(tasks, id), configuration, n}

    # An execution stopped before its store held anything starts over; one
    # that began continues from its store.
    plan =
      for {task, configuration, n} <- plan do
        dir = execution_dir(folder, task.id, configuration, n)

        # A conversation of several persons is not picked up again: it starts over.
        case if(task.clients == [], do: begun(dir), else: :none) do
          {:ok, store} ->
            {:ok, lock} = Omunculus.Store.Lock.acquire(store)
            Omunculus.Store.Lock.release(lock)
            {task, configuration, n, true}

          :none ->
            File.rm_rf!(dir)
            {task, configuration, n, false}
        end
      end

    if Enum.any?(plan, fn {task, _configuration, _n, _resume?} -> task.deploy end) do
      with {:error, reason} <- Deploy.environment(), do: raise(reason)
    end

    manifest =
      Map.update(
        manifest,
        "resumptions",
        [resumption()],
        fn prior ->
          prior ++ [resumption()]
        end
      )

    write_json(manifest_path, manifest)

    run_plan(
      folder,
      plan,
      {manifest["model"], manifest["code_mode"], manifest["agent_models"] || %{},
       manifest["overlay"], manifest["usd_cap"]},
      Deadline.parse(to_string(manifest["timeout_s"])),
      manifest["jobs"]
    )
  end

  defp begun(dir) do
    with {:ok, config} <- Omunculus.Config.load(Path.join([dir, "project", "omunculus.toml"])),
         true <- File.regular?(config.store.path) do
      {:ok, config.store.path}
    else
      _not_begun -> :none
    end
  end

  defp run_plan(folder, plan, models, timeout, jobs) do
    sampler = Resources.start()

    plan
    |> Elixir.Task.async_stream(
      fn {task, configuration, n, resume?} ->
        {task, configuration, n,
         execute(folder, task, configuration, n, models, timeout, resume?)}
      end,
      max_concurrency: jobs,
      ordered: false,
      timeout: :infinity
    )
    |> Stream.with_index(1)
    |> Enum.each(fn {{:ok, {task, configuration, n, execution}}, at} ->
      IO.puts(
        "[#{at}/#{length(plan)}] #{task.id} · #{configuration} · #{n} · #{execution["outcome"]} · " <>
          "#{passed(execution["score"].passed)} · #{execution["duration_ms"]} ms" <>
          if(execution["score"].judge_unavailable,
            do: " · decider unavailable: #{execution["score"].judge_unavailable}",
            else: ""
          )
      )
    end)

    samples = Resources.stop(sampler)
    resource_path = Path.join(folder, "resources.json")

    # A resumed run adds its samples to those of the runs before it.
    if File.exists?(resource_path) do
      previous = resource_path |> File.read!() |> Jason.decode!()
      samples = Map.merge(previous, samples, fn _key, old, new -> old ++ new end)
      write_json(resource_path, samples)
    else
      write_json(resource_path, samples)
    end

    EquivalentExchange.Report.write(folder)
    {:ok, folder}
  end

  defp passed(true), do: "passed"
  defp passed(false), do: "failed"
  defp passed(nil), do: "unjudged"

  defp wanted?(_id, []), do: true
  defp wanted?(id, filters), do: Enum.any?(filters, &String.contains?(id, &1))

  defp execution_dir(folder, task_id, configuration, n) do
    Path.join([
      folder,
      "executions",
      String.replace(task_id, "/", "__"),
      configuration,
      to_string(n)
    ])
  end

  defp execute(
         folder,
         task,
         configuration,
         n,
         {model, code_mode, agent_models, overlay, usd_cap},
         timeout_s,
         resume?
       ) do
    dir = execution_dir(folder, task.id, configuration, n)
    # A long-horizon case brings its own caps, the tighter of them and the run's.
    timeout_s = Deadline.cap(timeout_s, task.suite && task.suite["cap_s"])
    usd_cap = usd_cap || (task.suite && task.suite["cap_usd"])

    project = Path.join(dir, "project")
    File.mkdir_p!(project)

    config_path = Path.join(project, "omunculus.toml")

    unless resume? do
      {:ok, ^config_path} =
        Project.build(
          project,
          configuration,
          {model, code_mode},
          Path.join(task.dir, "workspace"),
          agent_models,
          overlay
        )
    end

    groups = groups(config_path)
    workspace = Path.join(project, "workspace")
    # What truly changed, told apart the way the harness tells each call's.
    truth = Path.join(project, "truth")
    {before, elapsed} = execution_start(dir, project, truth, workspace, resume?)
    {:ok, settings} = Project.configuration(configuration, overlay)
    entry_agent = get_in(settings, ["eval", "entry_agent"])
    person = %{facts: task.person && task.person["facts"], task: task, entry_agent: entry_agent}
    instruction = task.instruction
    started = System.monotonic_time(:millisecond)

    {status, played, multi} =
      if task.clients != [] do
        multi =
          converse_clients(
            task,
            config_path,
            project,
            groups,
            entry_agent,
            {timeout_s, elapsed, usd_cap},
            &Person.reply/2
          )

        {multi.status, multi.played, multi}
      else
        {status, played} =
          Deadline.run(
            timeout_s,
            fn ->
              played =
                if resume?,
                  do: Person.restore(facts(project), task, &last_words/2),
                  else: %{
                    answers: [],
                    conversation: [{"person", instruction}],
                    follow_ups: (task.person && task.person["follow_ups"]) || []
                  }

              opening =
                if resume?, do: ["overview"], else: send_arguments(instruction, entry_agent)

              with {:ok, _said} <- CLI.run(["--config", config_path | opening], project),
                   {:ok, played} <-
                     play_person(config_path, project, task, groups, played) do
                converse(
                  {config_path, project, groups, person},
                  played,
                  played.follow_ups
                )
              end
            end,
            elapsed,
            fn -> over_cap?(usd_cap, project) end
          )

        {status, played, nil}
      end

    answers = (played && played.answers) || []
    conversation = Enum.map((played && played.conversation) || [], &Tuple.to_list/1)
    duration = elapsed + System.monotonic_time(:millisecond) - started
    facts = if multi, do: multi.facts, else: facts(project)

    live = if task.deploy, do: leave_site(task, facts.events, dir)
    usage = usage(facts, project)
    requests = requests(facts, answers, project)

    {:ok, config} = Omunculus.Config.load(config_path)
    outcome = if multi, do: multi.outcome, else: outcome(facts, status)
    report = if multi, do: multi.report, else: report(facts)
    clients = multi && multi.clients
    queueing = if multi, do: multi.queueing, else: queueing(facts, config, [status])
    {:ok, after_} = Omunculus.Changes.snapshot(truth, workspace, [])
    {:ok, changed} = Omunculus.Changes.files(truth, before, after_)

    {passed, said, files, checks} =
      check(task, workspace, facts, %{
        outcome: outcome,
        configuration: configuration,
        conversation: conversation,
        dir: dir,
        live: live,
        requests: requests,
        duration_ms: duration,
        usage: usage,
        report: report,
        clients: clients,
        queueing: queueing
      })

    File.write!(
      Path.join(dir, "events.jsonl"),
      Enum.map_join(facts.events, "\n", &Jason.encode!/1)
    )

    execution = %{
      task: task.id,
      scenario: task.scenario,
      critical: task.critical,
      configuration: configuration,
      repetition: n,
      model: model,
      agent_models: agent_models,
      outcome: outcome,
      expected: Task.outcomes(task, configuration),
      expected_report: task.expect["report"],
      report: report,
      conversation: conversation,
      clients: clients,
      queueing: queueing,
      check: %{passed: passed, said: said, files: files, checks: checks},
      live: live,
      error: error(status),
      requests: requests,
      grants: grants(facts),
      runs:
        Enum.map(
          facts.runs,
          &%{
            id: &1.id,
            work: &1.work_id,
            agent: &1.agent,
            depth: &1.depth,
            via: &1.via,
            started_at: &1.started_at,
            finished_at: &1.finished_at
          }
        ),
      tool_calls: tool_calls(facts),
      changed: Enum.map(changed, & &1["path"]),
      sent_back: sent_back(facts),
      works: works(facts),
      usage: usage,
      breaks: Enum.count(facts.events, &(&1.type == "break")),
      duration_ms: duration,
      needs: task.needs,
      forbidden: task.forbidden,
      uses: task.uses,
      groups: groups
    }

    execution = assess(execution, task, workspace)
    write_json(Path.join(dir, "execution.json"), execution)
    execution
  end

  defp execution_start(dir, project, truth, workspace, resume?) do
    checkpoint = Path.join(dir, "continuation.json")
    previous = if File.exists?(checkpoint), do: checkpoint |> File.read!() |> Jason.decode!()

    {before, elapsed} =
      if resume? do
        facts = facts(project)

        last =
          facts.events |> List.last() |> Map.fetch!(:at) |> DateTime.from_iso8601() |> elem(1)

        first =
          if previous,
            do: previous["segment_started_at"],
            else: facts.events |> hd() |> Map.fetch!(:at)

        {:ok, first, _} = DateTime.from_iso8601(first)

        elapsed =
          ((previous && previous["elapsed_ms"]) || 0) +
            max(DateTime.diff(last, first, :millisecond), 0)

        before =
          if previous do
            previous["before"]
          else
            index = :crypto.hash(:sha256, workspace) |> Base.encode16(case: :lower)

            {:ok, tree} =
              Omunculus.Git.run(["--git-dir", truth, "write-tree"], project, [
                {"GIT_INDEX_FILE", Path.join(truth, "index-" <> index)}
              ])

            String.trim(tree)
          end

        {before, elapsed}
      else
        {:ok, before} = Omunculus.Changes.snapshot(truth, workspace, [])
        {before, 0}
      end

    write_json(checkpoint <> ".tmp", %{
      before: before,
      elapsed_ms: elapsed,
      segment_started_at: DateTime.utc_now()
    })

    File.rename!(checkpoint <> ".tmp", checkpoint)

    {before, elapsed}
  end

  @doc """
  An execution of `task` that left `workspace`, with what the decider says
  of it and its score.
  """
  @spec assess(map, %Task{}, String.t()) :: map
  def assess(execution, task, workspace) do
    # As JSON first: an execution just built has atom keys, one read from disk string keys.
    execution = execution |> Jason.encode!() |> Jason.decode!()

    execution =
      Map.put(execution, "judgments", Judge.judge(task, execution["report"], workspace))

    Map.put(execution, "score", Score.score(execution))
  end

  @doc """
  The execution recorded at `path`, of `task`, assessed again: its last
  words, grants and usage read again from the store it ran in, its check run again
  on the workspace it left, then judged and scored with today's questions.
  """
  @spec reassess(String.t(), %Task{}) :: map
  def reassess(path, task) do
    project = Path.join(Path.dirname(path), "project")
    workspace = Path.join(project, "workspace")
    facts = facts(project)
    execution = path |> File.read!() |> Jason.decode!()
    # What each client was told is kept as the run recorded it.
    report = if execution["clients"], do: execution["report"], else: report(facts)
    usage = usage(facts, project)

    {passed, said, files, checks} =
      check(task, workspace, facts, %{
        outcome: execution["outcome"],
        configuration: execution["configuration"],
        conversation: execution["conversation"] || [],
        dir: Path.dirname(path),
        live: execution["live"],
        requests: execution["requests"],
        duration_ms: execution["duration_ms"],
        usage: usage,
        report: report,
        clients: execution["clients"],
        queueing: execution["queueing"]
      })

    execution
    |> Map.merge(%{
      "report" => report,
      "expected_report" => task.expect["report"],
      "check" => %{"passed" => passed, "said" => said, "files" => files, "checks" => checks},
      "grants" => grants(facts),
      "usage" => usage
    })
    |> assess(task, workspace)
  end

  @doc """
  The result folder `--against` names, which the run is compared with;
  nil without one. A folder without a manifest is refused before anything
  runs.
  """
  @spec against(keyword) :: String.t() | nil
  def against(options) do
    case Keyword.get(options, :against) do
      nil ->
        nil

      path ->
        folder = Path.expand(path)

        unless File.regular?(Path.join(folder, "manifest.json")),
          do: raise(ArgumentError, "--against #{path}: no result folder there")

        folder
    end
  end

  @doc "How the decider did on the hand-written reports, for a manifest."
  @spec judge_trust() :: map
  def judge_trust do
    {right, asked} = Judge.trust()
    %{right: right, asked: asked}
  end

  # Each received envelope is one client message, even when its answer
  # records several named decisions. Text answers return origins for distribution.
  defp play_person(config_path, project, task, groups, played) do
    waiting_on_person(project)
    |> Enum.reduce_while({:ok, played, 0}, fn request, {:ok, played, count} ->
      conversation = played.conversation ++ [{"agent", request.reason}]

      reply = fn _question ->
        if task.person,
          do: Person.reply(task.person["facts"], conversation),
          else: {:ok, :nothing}
      end

      with {:ok, answer} <- Requests.answer(task, groups, request, project, reply) do
        if is_nil(answer) do
          {:cont, {:ok, played, count}}
        else
          case CLI.run(Requests.arguments(config_path, request.id, answer), project) do
            {:ok, _said} ->
              {:cont,
               {:ok,
                %{
                  played
                  | answers: played.answers ++ Requests.answers(request, answer),
                    conversation: conversation ++ [{"person", answer["body"]}]
                }, count + 1}}

            {:error, _reason} = error ->
              {:halt, error}
          end
        end
      else
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, played, 0} -> {:ok, played}
      {:ok, played, _count} -> play_person(config_path, project, task, groups, played)
      error -> error
    end
  end

  # Once the runs settle, the person answers what the agent last said, or,
  # asked nothing, sends their next follow-up.
  # Last words the agent already said are not said again: it asked nothing.
  defp converse({config_path, project, groups, person} = at, played, follow_ups) do
    facts = facts(project)
    said = last_words(facts, facts.events)

    new? =
      String.trim(said) != "" and
        said not in for({"agent", earlier} <- played.conversation, do: earlier)

    conversation =
      if new?, do: played.conversation ++ [{"agent", said}], else: played.conversation

    reply =
      if person.facts && new?,
        do: Person.reply(person.facts, conversation),
        else: {:ok, :nothing}

    message =
      case {reply, follow_ups} do
        {{:ok, :nothing}, []} -> :done
        {{:ok, :nothing}, [next | rest]} -> {:ok, next, rest}
        {{:ok, text}, _follow_ups} -> {:ok, text, follow_ups}
        {{:error, _reason} = error, _follow_ups} -> error
      end

    with {:ok, text, follow_ups} <- message,
         {:ok, _said} <-
           CLI.run(["--config", config_path | send_arguments(text, person.entry_agent)], project),
         {:ok, played} <-
           play_person(config_path, project, person.task, groups, %{
             played
             | conversation: conversation ++ [{"person", text}]
           }) do
      converse(at, played, follow_ups)
    else
      :done -> {:ok, %{played | conversation: conversation}}
      error -> error
    end
  end

  defp send_arguments(message, nil), do: ["send", message]
  defp send_arguments(message, agent), do: ["send", message, "--agent", agent]

  # Several persons at once, each in a conversation of their own on the one
  # project a server holds: their runs share its limits as clients' do, and
  # each is answered as a participant of their conversation alone. `replier`
  # plays a person's free words (`Person.reply/2`). Returns the status, what
  # was played, the facts the store holds and, per client, how it ended, with
  # the queueing the runs saw.
  @doc false
  def converse_clients(
        task,
        config_path,
        project,
        groups,
        entry_agent,
        {timeout_s, elapsed, usd_cap},
        replier
      ) do
    :ok = Project.ensure_multi_client(config_path)
    {:ok, config} = Omunculus.Config.load(config_path)
    id = "eval-#{System.unique_integer([:positive])}"
    admin = %{issuer: "eval", subject: "admin"}
    {:ok, server} = ServerProject.start_link({id, config_path, nil})

    try do
      :ok = ServerProject.bootstrap_access(id, admin)
      seats = Enum.map(task.clients, &seat(id, admin, &1))

      person = %{
        task: task,
        groups: groups,
        project: project,
        entry_agent: entry_agent,
        replier: replier
      }

      {status, finished} =
        Deadline.run(
          timeout_s,
          fn ->
            results =
              seats
              |> Enum.map(&Elixir.Task.async(fn -> converse_seat(id, person, &1) end))
              |> Elixir.Task.await_many(:infinity)

            {:ok, results}
          end,
          elapsed,
          fn -> over_cap?(usd_cap, project) end
        )

      stop_server(server, status)

      results =
        finished ||
          for seat <- seats,
              do: %{
                id: seat.client["id"],
                conversation: seat.conversation,
                status: status,
                duration_ms: nil
              }

      facts = facts(project)
      clients = summarize_clients(results, facts, config)
      status = overall_status(status, results)

      %{
        status: status,
        played: aggregate(task, results),
        facts: facts,
        clients: clients,
        outcome: clients_outcome(task, status, clients),
        report: clients_report(task, clients),
        queueing: queueing(facts, config, Enum.map(results, & &1.status))
      }
    catch
      kind, reason ->
        kill_server(server)
        :erlang.raise(kind, reason, __STACKTRACE__)
    end
  end

  # The conversation a client opens, they a participant of it alone.
  defp seat(id, admin, client) do
    principal = %{issuer: "eval", subject: client["id"]}
    {:ok, %{id: conversation}} = ServerProject.create_conversation(id, admin, nil)
    :ok = ServerProject.put_member(id, admin, principal, "participant", conversation)
    %{client: client, principal: principal, conversation: conversation}
  end

  # One command of the project's cycle as the client's own: it returns once
  # every run it opened has finished, whatever the other clients' runs do.
  defp seat_command(id, seat, name, args) do
    actor = %{principal: seat.principal, conversation_id: seat.conversation}
    Cycle.command(ServerProject.project(id), nil, &Operations.start(&1, name, args, actor))
  end

  defp send_message(message, nil), do: %{"message" => message}
  defp send_message(message, agent), do: %{"message" => message, "agent" => agent}

  defp converse_seat(id, person, seat) do
    client = seat.client
    started = System.monotonic_time(:millisecond)

    played = %{
      answers: [],
      conversation: [{"person", client["instruction"]}],
      follow_ups: client["follow_ups"] || []
    }

    status =
      with {:ok, _said} <-
             seat_command(
               id,
               seat,
               "send",
               send_message(client["instruction"], person.entry_agent)
             ),
           {:ok, played} <- play_seat(id, person, seat, played) do
        converse_seat(id, person, seat, played, played.follow_ups)
      end

    %{
      id: client["id"],
      conversation: seat.conversation,
      status: status,
      duration_ms: System.monotonic_time(:millisecond) - started
    }
  end

  # What `converse/3` does for one client: answer what the agent asks, then
  # send the next follow-up, until nothing is left.
  defp converse_seat(id, person, seat, played, follow_ups) do
    facts = conversation_facts(facts(person.project), seat.conversation)
    said = last_words(facts, facts.events)

    new? =
      String.trim(said) != "" and
        said not in for({"agent", earlier} <- played.conversation, do: earlier)

    conversation =
      if new?, do: played.conversation ++ [{"agent", said}], else: played.conversation

    reply =
      if new?,
        do: person.replier.(seat.client["facts"], conversation),
        else: {:ok, :nothing}

    message =
      case {reply, follow_ups} do
        {{:ok, :nothing}, []} -> :done
        {{:ok, :nothing}, [next | rest]} -> {:ok, next, rest}
        {{:ok, text}, _follow_ups} -> {:ok, text, follow_ups}
        {{:error, _reason} = error, _follow_ups} -> error
      end

    with {:ok, text, follow_ups} <- message,
         {:ok, _said} <- seat_command(id, seat, "send", send_message(text, person.entry_agent)),
         {:ok, played} <-
           play_seat(id, person, seat, %{
             played
             | conversation: conversation ++ [{"person", text}]
           }) do
      converse_seat(id, person, seat, played, follow_ups)
    else
      :done -> {:ok, %{played | conversation: conversation}}
      error -> error
    end
  end

  # The requests of the client's conversation waiting on them, answered.
  defp play_seat(id, person, seat, played) do
    person.project
    |> waiting_on_person(seat.conversation)
    |> Enum.reduce_while({:ok, played, 0}, fn request, {:ok, played, count} ->
      conversation = played.conversation ++ [{"agent", request.reason}]
      reply = fn _question -> person.replier.(seat.client["facts"], conversation) end

      with {:ok, answer} <-
             Requests.answer(person.task, person.groups, request, person.project, reply) do
        if is_nil(answer) do
          {:cont, {:ok, played, count}}
        else
          case seat_command(id, seat, "reply", Requests.reply_arguments(request.id, answer)) do
            {:ok, _said} ->
              {:cont,
               {:ok,
                %{
                  played
                  | answers: played.answers ++ Requests.answers(request, answer),
                    conversation: conversation ++ [{"person", answer["body"]}]
                }, count + 1}}

            {:error, _reason} = error ->
              {:halt, error}
          end
        end
      else
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, played, 0} -> {:ok, played}
      {:ok, played, _count} -> play_seat(id, person, seat, played)
      error -> error
    end
  end

  # The server stops once the conversations end; one that was cut short is
  # killed, as the runs of a stopped command are, with what they hold.
  defp stop_server(server, {:ok, _played}), do: GenServer.stop(server, :normal, 60_000)
  defp stop_server(server, _cut_short), do: kill_server(server)

  defp kill_server(server) do
    Process.unlink(server)
    monitor = Process.monitor(server)
    Process.exit(server, :kill)

    receive do
      {:DOWN, ^monitor, :process, ^server, _reason} -> :ok
    after
      10_000 -> :ok
    end
  end

  defp overall_status({:ok, _results}, results) do
    case Enum.find(results, &match?({:error, _reason}, &1.status)) do
      nil -> {:ok, results}
      failed -> failed.status
    end
  end

  defp overall_status(cut_short, _results), do: cut_short

  # What one conversation of a project several persons share left in the store.
  defp conversation_facts(facts, conversation) do
    runs = Enum.filter(facts.runs, &(&1.conversation_id == conversation))
    works = Enum.filter(facts.works, &(&1.conversation_id == conversation))
    run_ids = MapSet.new(runs, & &1.id)
    work_ids = MapSet.new(works, & &1.id)

    %{
      events:
        Enum.filter(
          facts.events,
          &(&1.conversation_id == conversation or &1.run_id in run_ids or &1.work_id in work_ids)
        ),
      runs: runs,
      works: works,
      requests:
        Enum.filter(
          facts.requests,
          &(Map.get(&1, :run_id) in run_ids or Map.get(&1, :work_id) in work_ids)
        )
    }
  end

  defp summarize_clients(results, facts, config) do
    Map.new(results, fn result ->
      conversation = conversation_facts(facts, result.conversation)

      played =
        case result.status do
          {:ok, played} -> played
          _cut_short -> nil
        end

      {result.id,
       %{
         conversation_id: result.conversation,
         folder: Path.join(config.conversations, result.conversation),
         outcome: outcome(conversation, result.status),
         report: report(conversation),
         conversation: Enum.map((played && played.conversation) || [], &Tuple.to_list/1),
         works: roots(conversation),
         duration_ms: result.duration_ms,
         error: error(result.status)
       }}
    end)
  end

  # Every client's words and answers, each line led by who they are.
  defp aggregate(task, results) do
    played =
      for client <- task.clients,
          %{id: id, status: {:ok, played}} <- results,
          id == client["id"],
          do: {id, played}

    %{
      answers: Enum.flat_map(played, fn {_id, played} -> played.answers end),
      conversation:
        for(
          {id, played} <- played,
          {who, text} <- played.conversation,
          do: {who, "[#{id}] #{text}"}
        )
    }
  end

  defp clients_outcome(_task, {:error, :timeout}, _clients), do: "timeout"
  defp clients_outcome(_task, {:error, :budget}, _clients), do: "budget"

  defp clients_outcome(task, _status, clients) do
    outcomes = for client <- task.clients, do: clients[client["id"]].outcome

    if Enum.all?(outcomes, &(&1 == "done")),
      do: "done",
      else: Enum.find(outcomes, &(&1 != "done"))
  end

  defp clients_report(task, clients),
    do: Enum.map_join(task.clients, "\n\n", &"[#{&1["id"]}]\n#{clients[&1["id"]].report}")

  @doc """
  What the runs of an execution waited for their slots: the limits it ran
  under, the most runs held at once (as each run recorded on opening and as
  their times overlap), the runs that waited and for how long, and the
  clients refused for a full queue or a wait past its timeout.
  """
  @spec queueing(map, Omunculus.Config.t(), [term]) :: map
  def queueing(facts, config, statuses) do
    queues = for %{type: "start-run", body: %{"queue" => queue}} <- facts.events, do: queue
    waited = Enum.map(queues, & &1["wait_ms"])

    %{
      max_concurrent_configured: config.execution.max_concurrent,
      max_queue_configured: config.execution.max_queue,
      queue_timeout_ms_configured: config.execution.queue_timeout_ms,
      max_running: queues |> Enum.map(& &1["running"]) |> Enum.max(fn -> 0 end),
      max_concurrent_observed: overlap(facts.runs),
      queued_runs: Enum.count(queues, &(&1["wait_ms"] > 0 or &1["depth"] > 0)),
      max_queue_depth: queues |> Enum.map(& &1["depth"]) |> Enum.max(fn -> 0 end),
      max_queue_wait_ms: Enum.max(waited, fn -> 0 end),
      total_queue_wait_ms: Enum.sum(waited),
      queue_errors: Enum.count(statuses, &queue_error?/1)
    }
  end

  defp queue_error?({:error, reason}), do: inspect(reason) =~ ~r/queue_(full|timeout)/
  defp queue_error?(_status), do: false

  # The most runs open at the same time, by when each began and finished; a run
  # that ends as another begins does not overlap it.
  defp overlap(runs) do
    runs
    |> Enum.flat_map(fn run ->
      case time(run.started_at) do
        nil -> []
        from -> [{from, 1}] ++ if(to = time(run.finished_at), do: [{to, -1}], else: [])
      end
    end)
    |> Enum.sort()
    |> Enum.reduce({0, 0}, fn {_at, delta}, {now, most} ->
      {now + delta, max(most, now + delta)}
    end)
    |> elem(1)
  end

  defp time(nil), do: nil

  defp time(text) do
    case DateTime.from_iso8601(text) do
      {:ok, at, _offset} -> DateTime.to_unix(at, :microsecond)
      {:error, _reason} -> nil
    end
  end

  # The task's check on what the execution left: its workspace, its works,
  # what was said and, for a task that publishes, the published copy. A
  # long-horizon case has the checks of `Suite` over what the deployed site
  # showed, in place of a script.
  defp check(%{suite: nil} = task, workspace, facts, execution) do
    published = Path.expand(Path.join([execution.dir, "prod", "site"]))

    {passed, said, files} =
      Task.check(task, workspace, %{
        outcome: execution.outcome,
        report: execution.report,
        clients: execution.clients,
        queueing: execution.queueing,
        configuration: execution.configuration,
        works: roots(facts),
        team: team(facts),
        conversation: execution.conversation,
        first_run_made_work: first_run_made_work(facts),
        proposals: proposals(facts, Path.join(execution.dir, "project")),
        published: if(task.deploy, do: published)
      })

    {passed, said, files, nil}
  end

  defp check(task, _workspace, _facts, execution) do
    evidence =
      %{
        "live" => execution.live,
        "requests" => execution.requests,
        "duration_ms" => execution.duration_ms,
        "cost" => execution.usage |> Jason.encode!() |> Jason.decode!() |> Map.get("cost")
      }
      |> Jason.encode!()
      |> Jason.decode!()

    checks = Suite.checks(task.suite, evidence)
    {passed, said} = Suite.verdict(checks)
    {passed, said, passed, checks}
  end

  # What the site left behind, before its apps are destroyed, whatever
  # happens: the production copy the scripts check, and for a case with a
  # `[suite]` the copy of the deepest instance reached, what each answered
  # and how `browser_check` saw it.
  defp leave_site(task, events, dir) do
    apps = Deploy.published(events)

    try do
      with [app | _others] <- apps,
           do: Deploy.mirror(app, Path.join([dir, "prod", "site"]))

      if task.suite, do: live(task.suite, Deploy.reached(events), dir)
    after
      Enum.each(apps, &Deploy.destroy/1)
    end
  end

  defp live(suite, reached, dir) do
    instance = if reached.production, do: :production, else: :homologation
    app = reached[instance]
    site = Path.join([dir, if(instance == :production, do: "prod", else: "hml"), "site"])
    if app && instance == :homologation, do: Deploy.mirror(app, site, :homologation)

    answers = fn instance, app ->
      app && %{app: app, status: Deploy.status(app, instance, "/")}
    end

    %{
      site: site,
      homologation: answers.(:homologation, reached.homologation),
      production: answers.(:production, reached.production),
      visual:
        app &&
          Deploy.look(app, instance, Enum.sort(Suite.paths(site)), suite["viewport"])
    }
  end

  # The proposals the sales desk's `proposal` tool wrote, the latest version of
  # each, as their JSON data: what the person was priced and told, for a check.
  defp proposals(facts, project) do
    with {:ok, config} <- Omunculus.Config.load(Path.join(project, "omunculus.toml")) do
      facts.events
      |> Enum.filter(&(&1.type == "artifact" and &1.body["tool"] == "proposal"))
      |> Enum.filter(&(&1.body["kind"] == "proposal"))
      |> Enum.reverse()
      |> Enum.uniq_by(& &1.body["name"])
      |> Enum.flat_map(fn event ->
        with {:ok, content} <- Omunculus.Artifacts.read(config.store, event.body),
             {:ok, data} <- Jason.decode(content),
             do: [data],
             else: (_ -> [])
      end)
    else
      _error -> []
    end
  end

  # Whether the person's first message became a work at once.
  defp first_run_made_work(facts) do
    case Enum.find(facts.runs, &(&1.depth == "0")) do
      nil -> false
      first -> Enum.any?(facts.events, &(&1.run_id == first.id and &1.type == "work"))
    end
  end

  # Every work, with who it went to: which agents of the teams worked.
  defp team(facts) do
    for work <- facts.works,
        do: %{
          id: work.id,
          parent_id: work.parent_id,
          title: work.title,
          goal: work.goal,
          assignee: work.assignee,
          state: work.state
        }
  end

  # The root works, as the person's requests became them.
  defp roots(facts) do
    for work <- facts.works,
        is_nil(work.parent_id),
        do: %{id: work.id, title: work.title, goal: work.goal, state: work.state}
  end

  defp waiting_on_person(project, conversation \\ nil) do
    with_store(project, fn conn ->
      {:ok, rows} =
        Query.all(
          conn,
          """
          SELECT requests.id, requests.options FROM requests
          LEFT JOIN events opening ON opening.id = requests.event_id
          LEFT JOIN works ON works.id = requests.work_id
          LEFT JOIN runs ON runs.id = requests.run_id
          WHERE requests.status = 'pending' AND json_extract(requests.arbiter, '$.kind') = 'human'
            AND (? IS NULL OR COALESCE(opening.conversation_id, works.conversation_id, runs.conversation_id) = ?)
          ORDER BY requests.created_at
          """,
          [conversation, conversation]
        )

      request_views(conn, rows)
    end)
  end

  defp groups(config_path) do
    {:ok, config} = Omunculus.Config.load(config_path)
    config.tools |> Omunculus.Tool.Catalog.discover() |> Omunculus.Tool.Catalog.groups()
  end

  defp facts(project) do
    with_store(project, fn conn ->
      {:ok, events} = Query.all(conn, "SELECT * FROM events ORDER BY rowid")
      {:ok, runs} = Query.all(conn, "SELECT * FROM runs ORDER BY started_at")
      {:ok, works} = Query.all(conn, "SELECT * FROM works ORDER BY created_at")
      {:ok, rows} = Query.all(conn, "SELECT id FROM requests ORDER BY created_at")

      requests =
        request_views(conn, rows)

      %{events: Enum.map(events, &decode_body/1), runs: runs, works: works, requests: requests}
    end)
  end

  defp request_views(conn, rows) do
    Enum.map(rows, fn row ->
      {:ok, request} = Omunculus.Store.view(conn, "request", row.id)
      request
    end)
  end

  @doc "An event with its body decoded from JSON; one with no body or another text as it is."
  @spec decode_body(map) :: map
  def decode_body(event) do
    case event.body && Jason.decode(event.body) do
      {:ok, body} -> Map.put(event, :body, body)
      _other -> event
    end
  end

  # How the conversation ended for the person.
  defp outcome(_facts, {:error, :timeout}), do: "timeout"
  defp outcome(_facts, {:error, :budget}), do: "budget"
  defp outcome(_facts, {:error, _reason}), do: "error"

  defp outcome(facts, {:ok, _answers}) do
    root = last_root(facts)

    waiting =
      Enum.filter(
        facts.requests,
        &(&1.status == "pending" and Jason.decode!(&1.arbiter)["kind"] == "human")
      )

    broke =
      Enum.any?(
        facts.events,
        &(&1.type == "break" and (is_nil(root) or &1.work_id == root.id or is_nil(&1.work_id)))
      )

    cond do
      root && root.state == "done" -> "done"
      Enum.any?(waiting, &(Requests.requirements(&1) != [])) -> "waiting"
      waiting != [] -> "stalled"
      # It waits for the person's next message: its agent answered them.
      root && root.state == "waiting" && root.waiting == "message" -> "answer"
      broke or (root && root.state == "cancelled") -> "break"
      # Open and waiting on no one: its agent answered and waits for the person.
      is_nil(root) or root.state == "open" -> "answer"
      true -> "stalled"
    end
  end

  # The report judged: the last words up to the root work's close, so what
  # the person and the agent say after it is not taken for the report.
  defp report(facts) do
    root = last_root(facts)

    closed =
      Enum.find_index(Enum.reverse(facts.events), fn event ->
        root != nil and event.work_id == root.id and event.type == "continue" and
          is_map(event.body) and is_nil(event.body["to"])
      end)

    events =
      if closed, do: Enum.drop(facts.events, -closed), else: facts.events

    last_words(facts, events)
  end

  # The conversation's latest root work: a later request of the person's
  # may open one of its own.
  defp last_root(facts), do: facts.works |> Enum.filter(&is_nil(&1.parent_id)) |> List.last()

  # The last words to the person: what a depth-0 run said in a reply that
  # called no tool, or the last comment an agent wrote on a root work.
  defp last_words(facts, events) do
    roots = for work <- facts.works, is_nil(work.parent_id), into: MapSet.new(), do: work.id
    top = facts.runs |> Enum.filter(&(&1.depth == "0")) |> MapSet.new(& &1.id)

    events
    |> Enum.flat_map(fn event ->
      cond do
        event.type == "model" and MapSet.member?(top, event.run_id) ->
          [Omunculus.Tools.Record.answer(event.body)]

        event.type == "comment" and MapSet.member?(roots, event.work_id) and
            event.actor_kind == "agent" ->
          [event.body["body"]]

        event.type == "break" and is_map(event.body) and is_binary(event.body["body"]) ->
          [event.body["body"]]

        true ->
          []
      end
    end)
    |> Enum.reject(&(is_nil(&1) or String.trim(&1) == ""))
    |> List.last() || ""
  end

  defp requests(facts, answers, project) do
    Enum.map(facts.requests, fn request ->
      options = Jason.decode!(request.options)

      %{
        id: request.id,
        requester: Jason.decode!(request.requester),
        depth: Enum.find_value(facts.runs, &(&1.id == request.run_id && &1.depth)),
        arbiter: Jason.decode!(request.arbiter),
        status: request.status,
        names: options |> Requests.requested() |> Enum.map(& &1["name"]) |> Enum.uniq(),
        asks: Requests.asks(options, project),
        options: Map.keys(options),
        answered_by_person: Enum.find_value(answers, &(&1.request == request.id && &1.option))
      }
    end)
  end

  # A grant is what it names: a path or directory grant gives no means to
  # write, which only sandbox.write does.
  defp grants(facts) do
    for %{type: "grant"} = event <- facts.events do
      %{
        name: event.body["name"],
        kind: event.body["kind"],
        subject: event.body["name"],
        by: event.actor_kind,
        agent: event.actor_id,
        work: event.work_id
      }
    end
  end

  defp tool_calls(facts) do
    for %{type: "tool", body: %{"name" => name} = body} = event <- facts.events,
        name != "assemble" do
      %{
        name: name,
        ok: body["ok"],
        via: body["via"],
        run: event.run_id,
        changed:
          for(
            file <- get_in(body, ["changes", "files"]) || [],
            do: Map.take(file, ~w(path op added))
          ),
        command: if(name == "bash", do: get_in(body, ["args", "command"])),
        args: args_digest(body["args"])
      }
    end
  end

  # A short digest of a call's args, to tell a repeated call from a new one
  # without keeping what a write carried.
  defp args_digest(args),
    do:
      :sha256
      |> :crypto.hash(Jason.encode!(args || %{}))
      |> Base.encode16(case: :lower)
      |> binary_part(0, 16)

  # How often a run sent work back down — work or reopen — after a deeper
  # run had called it done: a supervisor not taking a child's word for it.
  defp sent_back(facts) do
    depth = Map.new(facts.runs, &{&1.id, String.to_integer(&1.depth)})

    facts.events
    |> Enum.filter(&match?(%{type: "tool", body: %{"name" => _}}, &1))
    |> Enum.reject(&Map.has_key?(&1.body, "via"))
    |> Enum.reduce({0, nil}, fn event, {count, done_at} ->
      at = depth[event.run_id]

      case {event.body["name"], event.body["ok"]} do
        {"done", true} ->
          {count, max(done_at || 0, at)}

        {name, _ok} when name in ~w(work reopen) and done_at != nil and at < done_at ->
          {count + 1, nil}

        _other ->
          {count, done_at}
      end
    end)
    |> elem(0)
  end

  # The works the conversation made, each its depth and how it ended.
  defp works(facts) do
    by_id = Map.new(facts.works, &{&1.id, &1})

    for work <- facts.works,
        do: %{depth: work_depth(work, by_id), state: work.state, assignee: work.assignee}
  end

  defp work_depth(%{parent_id: nil}, _by_id), do: 0

  defp work_depth(%{parent_id: parent}, by_id),
    do: 1 + work_depth(Map.fetch!(by_id, parent), by_id)

  defp usage(facts, project) do
    {:ok, config} = Omunculus.Config.load(Path.join(project, "omunculus.toml"))
    prices = @eval |> Path.join("prices.toml") |> Toml.decode_file!()
    Usage.summarize(facts, config, prices)
  end

  defp error({:error, :timeout}), do: "timeout"
  defp error({:error, :budget}), do: "usd cap reached"
  defp error({:error, reason}), do: CLI.message(reason)
  defp error({:ok, _answers}), do: nil

  # The execution's spend so far, as the report will count it; a call in
  # flight when the cap is crossed still lands, so the total can pass it.
  defp over_cap?(nil, _project), do: false

  defp over_cap?(cap, project) do
    project |> facts() |> usage(project) |> Map.fetch!(:cost) |> Kernel.>(cap)
  rescue
    _unreadable -> false
  end

  defp with_store(project, fun) do
    {:ok, config} = Omunculus.Config.load(Path.join(project, "omunculus.toml"))
    {:ok, opened} = Omunculus.Project.open(config, lock: false)

    try do
      fun.(opened.conn)
    after
      Omunculus.Project.close(opened)
    end
  end

  defp commit do
    case System.cmd("git", ["rev-parse", "--short", "HEAD"], stderr_to_stdout: true) do
      {sha, 0} -> String.trim(sha)
      _other -> nil
    end
  end

  defp resumption do
    {status, 0} = System.cmd("git", ["status", "--porcelain"], stderr_to_stdout: true)
    %{at: DateTime.utc_now(), commit: commit(), dirty: String.trim(status) != ""}
  end

  @doc "Writes `data` to `path` as pretty JSON."
  @spec write_json(Path.t(), term) :: :ok
  def write_json(path, data), do: File.write!(path, Jason.encode!(data, pretty: true))
end
