defmodule Omunculus.Run do
  @moduledoc """
  Opens a run with freshly assembled context and permissions, inside the
  project's `Omunculus.Cycle` (one of its own when there is none, so
  `open/2` then returns after every run this one opened, transitively,
  has finished). The run holds a slot of the `run` class of the execution
  limiter, bounded by `[execution]` `max_concurrent`, `max_queue` and
  `queue_timeout_ms`, from before its opening until after its follow-up.
  A work
  runs with its stage's agent, or without a stage with its assignee. A
  named reaction agent still obeys the work's stage and workflow-only
  flags. The agent's `model` from config is constructed via `new/1`. The
  assembled prompt (`Omunculus.Prompt`) is the `instructions` and the
  `output` of the tool named by `agents.<x>.assemble` or
  `[policy] assemble`; `PROMPTS(assembled)` keeps its whole text. Streaming adapters
  record each message before tools. The run's `overrides` apply to its
  catalog before the model sees it, so the model gets each tool's
  resolved schema; an invalid override keeps the run from opening. With
  `[policy] tool_output_bytes`, the output of each call the model makes,
  directly or through `tools.*`, reaches it cut to that many bytes, while
  the recorded call keeps it whole. After each tool call, the run is
  handed the messages sent to its work since it began that no run has
  been told (`Store.deliver/3`): the adapters put them after that turn's
  results as user messages, so the cached prefix stays, and the next run
  of the work does not hear them again. After
  each call of the model, the runs the actions of the call ask for are
  due at once, while this run goes on; the `end` action instead stops
  the model and closes the run before its action or hook continuations,
  and the reaction runs of calling hooks are due once the run closes. A
  model that fails or crashes stops the run as one that stops by itself,
  its `end-run` carrying `error`, why in a sentence (`Out.model_failed/1`),
  and the failure is still returned. When the model of a run on a work
  stops by itself and the work is still open, the work gets another run with `via` =
  `retry`, until the latest runs of the work without `end` exceed
  `max_retries`; then the harness breaks a work that has a parent with a
  comment saying so, and for a root work opens a request to the account that opened the conversation,
  with that sentence as its reason, the options `retry` and `cancel`, and
  an inbox entry naming the request. A run opened for a named agent is
  not retried. A cancelled work does not open runs, and a work's own run
  (no named agent) does not open once its work is no longer open.

  A work's own run whose model has `handoff_tokens` watches the tokens of
  each request, as the reply's `usage` reports them. From the first reply
  past the limit that is not the run's first, every call but `comment`,
  `done`, `continue` and `break` is refused with `Out.context_full/2`,
  which asks the model to report. The run stops as one that stops by
  itself once its `comment` is written, or at its second reply after
  that one without it; the retry starts from the report, its last comment.

  `recover/1` takes up what a process that stopped left: it closes the
  runs left open, then makes due the runs events asked for that never
  began (`Harness.lost/1`, a work's own ones as one), gives each work still
  open whose last own run stopped without `end`, and no run found for it,
  what that run's close decides, passes on the requests left at an agent,
  as `unanswered` does, and opens the runs found last, with a new run for
  each message whose run, without a work, was left open before it ended (up
  to `max_retries` runs per message).
  """

  require Logger

  alias Omunculus.{
    Ceiling,
    Config,
    Cycle,
    Errors,
    Harness,
    Mcp,
    Media,
    Project,
    Prompt,
    Secrets,
    Store,
    Usage,
    Worktree
  }

  alias Omunculus.Execution.{Limiter, Policy}
  alias Omunculus.Model.Retry
  alias Omunculus.Store.{Events, Query}
  alias Omunculus.Tool.{Catalog, Overrides}
  alias Omunculus.Tools.{Out, ToolSearch}

  # What a run whose context is full may still call: the tools that report.
  @report_tools ~w(comment done continue break)
  # The phases of a context watch: full at the reply that passed the limit,
  # warned at the reply after it.
  @full 1
  @warned 2

  @spec recover(Project.t()) :: :ok | {:error, term}
  def recover(project) do
    Cycle.run(project, nil, fn project ->
      with {:ok, runs} <- Store.open_runs(project.conn),
           {:ok, config} <- Config.load(project.config_path),
           {:ok, messages} <- Store.unended_messages(project.conn),
           :ok <- each(runs, &interrupt(project, &1)),
           :ok <- settle(project, config),
           {:ok, lost} <- Harness.lost(project),
           lost = Enum.uniq_by(lost, &turn/1),
           {:ok, stopped} <- Store.stopped(project.conn),
           due = MapSet.new(lost, &turn/1),
           stopped = Enum.reject(stopped, &MapSet.member?(due, {:own, &1.work_id})),
           :ok <- each(stopped, &retry(project, config, &1)),
           {:ok, left} <- Store.left(project.conn),
           # A process that stopped between a run's close and its follow-up
           # left a request pending at an agent that no run will answer.
           :ok <- each(left, &unanswered(project, %{run: &1, config: config, execution: nil})) do
        # A message's run has no work to retry: it is opened again for its
        # message, up to max_retries runs.
        messages
        |> Enum.filter(&(&1.attempts <= config.max_retries))
        |> Enum.each(&Cycle.open(project, reopening(&1)))

        Enum.each(lost, &Cycle.open(project, &1))
      end
    end)
  end

  defp reopening(run) do
    %{
      prompt_id: run.cause_prompt_id,
      work_id: nil,
      request_id: nil,
      via: run.via,
      agent: run.agent,
      cause_id: run.cause_id,
      origin_issuer: run.origin_issuer,
      origin_subject: run.origin_subject
    }
  end

  # A work's own runs due together are one run, as in the cycle.
  defp turn(%{agent: nil, work_id: work_id}) when is_binary(work_id), do: {:own, work_id}
  defp turn(opening), do: {:cause, opening.cause_id, make_ref()}

  defp each(runs, fun) do
    Enum.reduce_while(runs, :ok, fn run, :ok ->
      case fun.(run) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp interrupt(project, run) do
    with {:ok, _model} <-
           Store.record_model(
             project.conn,
             run.id,
             "Run interrupted: the process running it stopped."
           ),
         {:ok, closed} <- Store.close_run(project.conn, run.id),
         do: Harness.follow_up(project, [closed])
  end

  defp retry(project, config, run) do
    with {:ok, work} <- Store.view(project.conn, "work", run.work_id),
         do: unreported(project, %{run: run, config: config, execution: nil}, work, true)
  end

  @spec open(
          Project.t(),
          %{
            prompt_id: String.t() | nil,
            work_id: String.t() | nil,
            request_id: String.t() | nil,
            via: String.t() | nil,
            agent: String.t() | nil
          }
        ) :: {:ok, map} | {:error, term}
  def open(project, opening) do
    Cycle.run(project, opening, &admitted(&1, opening))
  end

  defp admitted(project, opening) do
    with {:ok, config} <- Config.load(project.config_path),
         {:ok, global_lease, global_stats} <- acquire_global(project.global_limits) do
      local_limits = Map.put(config.execution, :scope, {:project, config.store.path})

      try do
        with {:ok, lease, local_stats} <- Limiter.acquire_with_stats(local_limits, self(), :run) do
          scratch = scratch(config)
          opening = Map.put(opening, :queue, queue_stats(local_stats, global_stats))

          try do
            start(project, config, opening, scratch)
          after
            File.rm_rf(scratch)
            Limiter.release(local_limits, lease, :run)
          end
        end
      after
        if global_lease, do: Limiter.release(project.global_limits, global_lease, :run)
      end
    end
  end

  # What the run waited for its slots, as its `start-run` event records it.
  defp queue_stats(local, global) do
    %{
      wait_ms: local.queue_wait_ms + ((global && global.queue_wait_ms) || 0),
      depth: max(local.queue_depth, (global && global.queue_depth) || 0),
      running: local.running
    }
  end

  @doc "Where the scratch of a run of the project at `config` goes: beside its store."
  @spec scratch_root(Config.t()) :: String.t()
  def scratch_root(config), do: config.store.path <> ".scratch"

  defp scratch(config) do
    dir = Path.join(scratch_root(config), Omunculus.Id.new())
    File.mkdir_p!(dir)
    dir
  end

  defp acquire_global(nil), do: {:ok, nil, nil}
  defp acquire_global(limits), do: Limiter.acquire_with_stats(limits, self(), :run)

  @doc "Total USD spend recorded in `conn` for the UTC month of `now`."
  @spec monthly_spend(Omunculus.Store.Connection.t(), Config.t(), DateTime.t()) ::
          {:ok, float} | {:error, term}
  def monthly_spend(conn, config, now \\ DateTime.utc_now())

  def monthly_spend(conn, %Config{} = config, %DateTime{} = now) do
    month =
      Integer.to_string(now.year) <>
        "-" <> String.pad_leading(Integer.to_string(now.month), 2, "0")

    with {:ok, rows} <-
           Query.all(
             conn,
             """
             SELECT runs.agent AS agent, events.body AS body
             FROM events
             LEFT JOIN runs ON runs.id = events.run_id
             WHERE events.type = 'model' AND substr(events.at, 1, 7) = ?
             """,
             [month]
           ) do
      {:ok, Enum.reduce(rows, 0.0, fn row, acc -> acc + reply_usd(row, config) end)}
    end
  end

  defp reply_usd(row, config) do
    reply = Usage.reply(row.body)
    sum = Usage.sum([reply])

    key =
      cond do
        is_binary(row.agent) -> Config.model_key(config, row.agent, reply)
        is_map_key(config.models, reply["model_key"]) -> reply["model_key"]
        true -> nil
      end

    price = if key && Map.has_key?(config.models, key), do: Config.price(config, key)

    if price do
      priced = Usage.spend(sum, price)
      if priced > 0.0, do: priced, else: sum.cost * 1.0
    else
      sum.cost * 1.0
    end
  end

  defp start(
         project,
         config,
         %{
           prompt_id: message_prompt_id,
           work_id: work_id,
           request_id: request_id,
           via: via,
           agent: agent
         } = opening,
         scratch
       ) do
    with {:ok, work} <- fetch_work(project.conn, work_id),
         {:ok, config} <-
           Config.for_workspace(config, Config.effective_workspace(config, work)),
         {:ok, {name, text, depth, stage}} <- resolve_agent(config, project.conn, work, agent),
         primary_model = config.agents[name].model,
         {:ok, initial_model} <- preload_model(config, primary_model),
         {:ok, message} <- fetch_prompt(project.conn, message_prompt_id),
         {:ok, grants} <- Store.grants(project.conn, work),
         conversation_id =
           (work && work.conversation_id) || (message && message.conversation_id) ||
             Map.get(opening, :conversation_id),
         workspace = Harness.workspace_context(config, work, conversation_id),
         :ok <- Worktree.prepare(project.conn, config, work, workspace.root),
         context = %{
           agent: name,
           depth: depth,
           grants: grants,
           stage: stage,
           workspace: workspace.layer
         },
         local_catalog = Catalog.discover(config.tools),
         discovery_snapshot =
           Ceiling.mount(
             config,
             Map.put(context, :groups, Catalog.groups(local_catalog)),
             Map.keys(local_catalog) ++ config.execution.resources
           ),
         mcp_roots = Mcp.implementation_roots(config.mcp),
         {:ok, discovery} <-
           Policy.discovery(config, discovery_snapshot, workspace, project.dir, mcp_roots),
         catalog =
           Catalog.discover(
             config.tools,
             config.mcp,
             discovery,
             &Secrets.resolve(config, Config.mcp_secrets_for(config, &1, name))
           ),
         snapshot =
           Ceiling.mount(
             config,
             Map.put(context, :groups, Catalog.groups(catalog)),
             Map.keys(catalog) ++ config.execution.resources
           ),
         {:ok, catalog} <- Overrides.apply(catalog, snapshot.overrides),
         model_catalog = Catalog.with_trigger(catalog, "model"),
         names = effective_names(snapshot, model_catalog),
         declared = Ceiling.declared(snapshot.pinned, names),
         tools = effective_tools(sent(config, names, declared, model_catalog), model_catalog),
         {:ok, execution} <-
           Policy.build(
             config,
             snapshot,
             workspace,
             project.dir,
             names,
             Catalog.implementation_roots(catalog) ++ mcp_roots
           ),
         execution = Policy.with_scratch(execution, scratch),
         {:ok, assemble_name} <- assemble_tool(config, name),
         {:ok, run} <-
           Store.begin_run(project.conn, %{
             prompt_id: message_prompt_id,
             agent: name,
             depth: depth,
             ceiling: snapshot,
             execution: Policy.serializable(execution),
             work_id: work_id,
             conversation_id: conversation_id,
             origin_issuer: (message && message.actor_issuer) || Map.get(opening, :origin_issuer),
             origin_subject:
               (message && message.actor_subject) || Map.get(opening, :origin_subject),
             own: is_nil(agent),
             via: via,
             request_id: request_id,
             inbox_id: Map.get(opening, :inbox_id),
             cause_id: Map.get(opening, :cause_id),
             tools: names,
             queue: Map.get(opening, :queue)
           }) do
      Cycle.register_run(project, run.id, self())

      try do
        prepared = Harness.prepared(run.id, config, catalog)

        with {:ok, run, assembled} <-
               invoke_assemble(
                 project,
                 run,
                 assemble_name,
                 assemble_args(config, name, text, Map.get(opening, :inbox_id)),
                 message_prompt_id,
                 Map.get(opening, :inbox_id),
                 execution,
                 prepared
               ) do
          cursor = :atomics.new(1, [])
          context = context_watch(Config.handoff_tokens(config, name), agent, work)

          call =
            build_call(
              project,
              run,
              names,
              declared,
              config,
              prepared,
              execution,
              cursor,
              context
            )

          run_model(
            project,
            %{
              run: run,
              config: config,
              prepared: prepared,
              execution: execution,
              cursor: cursor,
              context: context
            },
            if(agent, do: nil, else: work),
            assembled,
            tools,
            call,
            initial_model
          )
        end
      after
        Cycle.unregister_run(project, run.id)
      end
    end
  end

  defp preload_model(%Config{budget: nil} = config, primary_model) do
    resolve_model_chain(config, [primary_model | Config.fallbacks(config, primary_model)])
  end

  defp preload_model(%Config{}, primary_model), do: {:ok, {:deferred, primary_model}}

  defp resolve_model_chain(config, [name | rest]) do
    case Config.model(config, name) do
      {:ok, model_fun} ->
        {:ok, {name, model_fun, rest}}

      {:error, reason} ->
        if rest != [] and Retry.fallback_eligible?(reason) do
          Logger.warning(
            "model #{name} unavailable (#{Out.model_failed(reason)}); " <>
              "trying fallback #{hd(rest)}"
          )

          resolve_model_chain(config, rest)
        else
          {:error, reason}
        end
    end
  end

  defp resolve_agent(config, _conn, work, agent) when not is_nil(agent) do
    case Map.fetch(config.agents, agent) do
      {:ok, agent_config} ->
        with {:ok, steps} <- workflow_steps(config, work),
             :ok <- workflow_agent(agent, agent_config, steps),
             {:ok, step} <- step_for(steps, work && work.stage) do
          {:ok, {agent, agent_config.text, agent_config.depth, step && step.ceiling}}
        end

      :error ->
        {:error, {:no_agent, agent}}
    end
  end

  defp resolve_agent(config, _conn, nil, nil) do
    with {:ok, {name, agent}} <- Config.agent_at_depth(config, 0) do
      {:ok, {name, agent.text, 0, nil}}
    end
  end

  defp resolve_agent(config, conn, work, nil) do
    tree = Store.work_depth(conn, work)

    with {:ok, steps} <- workflow_steps(config, work),
         {:ok, step} <- step_for(steps, work.stage) do
      case step do
        nil ->
          assignee_agent(config, work.assignee, Config.placed_depth(config, tree, work.assignee))

        step ->
          {:ok,
           {step.agent, agent_text(config, step.agent),
            Config.placed_depth(config, tree, step.agent), step.ceiling}}
      end
    end
  end

  defp assignee_agent(config, name, depth) do
    case Map.fetch(config.agents, name) do
      {:ok, agent} -> {:ok, {name, agent.text, depth, nil}}
      :error -> {:error, {:no_agent, name}}
    end
  end

  defp workflow_agent(name, %{workflow_only: true}, nil), do: {:error, {:workflow_off, name}}
  defp workflow_agent(_name, _agent, _steps), do: :ok

  defp workflow_steps(_config, nil), do: {:ok, nil}

  defp workflow_steps(config, work) do
    case Config.workflow(config, work.workflow) do
      {:ok, steps} -> {:ok, steps}
      :off -> {:ok, nil}
      {:error, _reason} = error -> error
    end
  end

  defp step_for(nil, _stage), do: {:ok, nil}
  defp step_for(_steps, nil), do: {:ok, nil}

  defp step_for(steps, stage) do
    case Config.step_at(steps, stage) do
      {:ok, step} -> {:ok, step}
      {:error, :off_sequence} -> {:error, {:off_sequence, stage}}
    end
  end

  defp agent_text(config, name), do: config.agents |> Map.fetch!(name) |> Map.fetch!(:text)

  defp fetch_prompt(_conn, nil), do: {:ok, nil}

  defp fetch_prompt(conn, id) do
    case Store.view(conn, "prompt", id) do
      {:ok, nil} -> {:error, {:no_prompt, id}}
      {:ok, prompt} -> {:ok, prompt}
      {:error, _reason} = error -> error
    end
  end

  defp fetch_work(_conn, nil), do: {:ok, nil}

  defp fetch_work(conn, work_id) do
    case Store.view(conn, "work", work_id) do
      {:ok, nil} -> {:error, {:no_work, work_id}}
      {:ok, work} -> {:ok, work}
      {:error, _reason} = error -> error
    end
  end

  defp assemble_tool(config, agent_name) do
    agent = Map.fetch!(config.agents, agent_name)

    case Map.get(agent, :assemble) || config.assemble do
      nil -> {:error, {:assemble, :missing}}
      name -> {:ok, name}
    end
  end

  defp assemble_args(config, agent, text, inbox_id) do
    [
      {"inbox_id", inbox_id},
      {"last_run_output_bytes", config.last_run_output_bytes},
      {"tool_output_bytes", config.tool_output_bytes},
      {"conversation_bytes", config.conversation_bytes},
      {"memory_bytes", config.memory_bytes},
      {"session_ttl_ms", config.session_ttl_ms},
      {"session_max_bytes", config.session_max_bytes}
    ]
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new()
    |> Map.merge(%{"text" => text, "agent" => agent})
  end

  defp invoke_assemble(project, run, name, args, prompt_id, inbox_id, execution, prepared) do
    ctx = %{
      trigger: "harness",
      run_id: run.id,
      author: "agent",
      agent: run.agent,
      execution: execution,
      prompt_id: prompt_id,
      request_id: run.request_id,
      inbox_id: inbox_id
    }

    case Harness.dispatch(project, name, args, ctx) do
      {:ok, out, _events} ->
        prompt = %Prompt{
          instructions: out.instructions,
          context: out.output,
          history: out.session && out.session["history"]
        }

        with :ok <- assembled_output(out.ok, Prompt.text(prompt)),
             {:ok, released} <- Harness.run_released(project, run, execution, prepared),
             prompt = with_released(prompt, released),
             {:ok, run} <- Store.attach_assembled(project.conn, run.id, Prompt.text(prompt)),
             :ok <- continues(project, run, out.session) do
          {:ok, run, prompt}
        else
          error -> fail_run(project, run, error)
        end

      {:error, _reason} = error ->
        fail_run(project, run, error)
    end
  end

  defp with_released(prompt, nil), do: prompt
  defp with_released(prompt, text), do: %{prompt | context: prompt.context <> "\n\n" <> text}

  # A run that continues its agent's session says which run it continues
  # and what it was told had happened since, so the next can rebuild it.
  defp continues(_project, _run, nil), do: :ok

  defp continues(project, run, session) do
    Store.continues(project.conn, run.id, %{
      continues: session["continues"],
      since: session["since"]
    })
  end

  defp assembled_output(true, text) when text != "", do: :ok
  defp assembled_output(_ok, _text), do: {:error, {:assemble, :empty}}

  defp fail_run(project, run, reason) do
    _ = Store.close_run(project.conn, run.id)
    reason
  end

  defp effective_names(snapshot, catalog) do
    snapshot.have |> Enum.filter(&Map.has_key?(catalog, &1)) |> Enum.sort()
  end

  # With `send_catalog` every run is sent the same tools, the catalog's
  # model tools, so all agents' requests start alike; it may still call
  # only its own, `names`.
  # Under on-demand schemas it is only the declared ones.
  defp sent(%{send_catalog: true}, names, declared, catalog) when names == declared,
    do: catalog |> Map.keys() |> Enum.sort()

  defp sent(_config, _names, declared, _catalog), do: declared

  defp effective_tools(names, catalog) do
    Enum.map(names, fn name ->
      manifest = Map.fetch!(catalog, name)
      %{name: manifest.name, description: manifest.description, parameters: manifest.parameters}
    end)
  end

  defp mark_found(found, own, output) do
    for name <- ToolSearch.found(output), index = own[name], do: :atomics.put(found, index, 1)
    :ok
  end

  # A run calls the tools it was declared and those `tool_search` returned
  # the schema of, marked in `found` by the place of their name in `names`.
  defp build_call(project, run, names, declared, config, prepared, execution, cursor, context) do
    own = names |> Enum.with_index(1) |> Map.new()
    callable = MapSet.new(declared)
    found = :atomics.new(max(length(names), 1), [])

    fn name, args ->
      cond do
        not Map.has_key?(own, name) ->
          refuse(project, run, name, args, Out.not_yours(name))

        not MapSet.member?(callable, name) and :atomics.get(found, own[name]) == 0 ->
          refuse(project, run, name, args, Out.not_found(name))

        full?(context) and name not in @report_tools ->
          refuse(project, run, name, args, Out.context_full(full_at(context), context.limit))

        true ->
          ctx = %{
            trigger: "model",
            run_id: run.id,
            author: "agent",
            agent: run.agent,
            execution: execution,
            prepared: prepared,
            context_full: full?(context)
          }

          result = Harness.dispatch(project, name, args, ctx)
          # An action may have committed even when a hook after it failed.
          follow_call(project, run, cursor)

          case result do
            {:ok, out, _events} ->
              # Past the limit, the comment is the run's report: it ends the run.
              if name == "comment" and full?(context), do: throw({:context_full, run.id})
              if name == "tool_search", do: mark_found(found, own, out.output)

              with {:ok, news} <- Store.deliver(project.conn, run, &Out.news/2) do
                {:ok,
                 config.store
                 |> Media.result(Out.cut(out.output, config.tool_output_bytes), out.media)
                 |> Media.with_news(news)}
              end

            {:error, _reason} = error ->
              error
          end
      end
    end
  end

  # A call the run does not make is recorded, failed, with what the model is
  # told, so the run's record holds every call it made.
  defp refuse(project, run, name, args, refused) do
    call = %{name: name, args: args, ok: false, output: refused}
    ctx = %{run_id: run.id, work_id: run.work_id, author: "agent", agent: run.agent}

    with {:ok, _events} <- Store.record_tools(project.conn, run.id, [{call, []}], ctx),
         do: {:error, refused}
  end

  # A run of a work's own whose model has `handoff_tokens` watches its
  # context: the replies so far, the phase and the tokens it was full at.
  defp context_watch(nil, _agent, _work), do: nil
  defp context_watch(_limit, agent, _work) when not is_nil(agent), do: nil
  defp context_watch(_limit, _agent, nil), do: nil
  defp context_watch(limit, nil, _work), do: %{limit: limit, counters: :atomics.new(3, [])}

  defp full?(nil), do: false
  defp full?(context), do: :atomics.get(context.counters, 2) > 0

  defp full_at(context), do: :atomics.get(context.counters, 3)

  # A reply past the limit, and not the run's first, makes the context
  # full: from it, the model may only report. A second reply after it
  # without the report stops the run.
  defp watch_context(%{context: nil}, _reply), do: :ok

  defp watch_context(%{context: context, run: run}, reply) do
    replies = :atomics.add_get(context.counters, 1, 1)

    case :atomics.get(context.counters, 2) do
      0 ->
        tokens = prompt_tokens(reply)

        if replies > 1 and tokens >= context.limit do
          :atomics.put(context.counters, 3, tokens)
          :atomics.put(context.counters, 2, @full)
        end

        :ok

      @full ->
        :atomics.put(context.counters, 2, @warned)
        :ok

      _warned ->
        throw({:context_full, run.id})
    end
  end

  # The tokens of the request a reply answered, as each API reports them:
  # Anthropic's `input_tokens` leave out the cache, the others' include it.
  defp prompt_tokens(%{"usage" => usage}) when is_map(usage) do
    ~w(input_tokens prompt_tokens cache_creation_input_tokens cache_read_input_tokens)
    |> Enum.map(&usage[&1])
    |> Enum.filter(&is_integer/1)
    |> Enum.sum()
  end

  defp prompt_tokens(_reply), do: 0

  # The run's events since the last call: with `end` among them the run
  # stops; otherwise the runs their actions ask for open now, while this
  # run goes on. `cursor` holds the sequence of the last event opened.
  defp follow_call(project, run, cursor) do
    seen = :atomics.get(cursor, 1)
    events = unfollowed(project, run, seen)

    cond do
      Enum.any?(events, &Harness.ending_event?/1) ->
        throw({:run_ended, run.id})

      events == [] ->
        :ok

      :atomics.compare_exchange(cursor, 1, seen, List.last(events).sequence) != :ok ->
        follow_call(project, run, cursor)

      true ->
        case Harness.open_due(project, events) do
          :ok -> :ok
          {:error, reason} -> throw({:follow_up_failed, run.id, reason})
        end
    end
  end

  defp unfollowed(project, run, seen),
    do: project |> split_followed(run, seen) |> elem(1)

  defp split_followed(project, run, seen) do
    {:ok, events} = Store.replay(project.conn, {:run, run.id})
    Enum.split_with(events, &(&1.sequence <= seen))
  end

  # A reply is recorded with the config key of the model that made it, next
  # to the provider's own id in `model`: the key is what the prices hang on.
  defp record_model(project, state, model_name, text) do
    body =
      cond do
        is_binary(text) -> text
        is_map(text) -> text |> Map.put("model_key", model_name) |> Jason.encode!()
        true -> Jason.encode!(text)
      end

    with {:ok, event} <- Store.record_model(project.conn, state.run.id, body),
         {:ok, _hooks} <- Harness.react(project, [event], [], state.execution, state.prepared),
         do: watch_context(state, text)
  end

  defp publish_delta(project, run, text) do
    Store.publish(
      project.conn,
      {:delta,
       %{
         run_id: run.id,
         work_id: run.work_id,
         conversation_id: run.conversation_id,
         text: text
       }}
    )
  end

  defp close_run(project, state, error) do
    with {:ok, event} <- Store.close_run(project.conn, state.run.id, error),
         {:ok, _hooks} <- Harness.react(project, [event], [], state.execution, state.prepared) do
      maybe_enqueue_nap(project, state)
      :ok
    end
  end

  defp maybe_enqueue_nap(project, state) do
    conversation_id = state.run[:conversation_id] || state.run.conversation_id
    via = Map.get(state.run, :via)
    agent = Map.get(state.run, :agent)

    if is_binary(conversation_id) and conversation_id != "" and via != "nap" and agent != "memory" do
      Omunculus.Summaries.Nap.enqueue(project.conn, %{
        scope_type: "conversation",
        scope_id: conversation_id,
        config: state.config,
        source_agent: agent,
        execution: state.execution
      })
    end
  rescue
    _ -> :ok
  end

  # A model that fails or crashes stops the run as one that stopped by
  # itself, its `end-run` saying why; a failure of the harness after a
  # call does not, since the call's actions are already applied.
  defp run_model(project, state, work, assembled, tools, call, initial_model) do
    %{run: run, execution: execution} = state
    run_id = run.id

    result =
      try do
        {:ok, events} = Store.replay(project.conn, {:run, run.id})
        start = Enum.filter(events, &(&1.type == "start-run"))

        with {:ok, _hooks} <- Harness.react(project, start, [], execution, state.prepared),
             {:ok, model_chain} <- prepare_model_chain(project, state, initial_model) do
          invoke_model_chain(project, state, model_chain, assembled, tools, call)
        end
      rescue
        exception -> {:model_failed, {:model_crashed, exception}}
      catch
        :throw, {:run_ended, ^run_id} -> :ended
        :throw, {:context_full, ^run_id} -> {:ok, ""}
        :throw, {:follow_up_failed, ^run_id, reason} -> {:error, reason}
        kind, reason -> {:model_failed, {:model_crashed, {kind, reason}}}
      end

    with :ok <- close_run(project, state, failure(result)) do
      case result do
        {:ok, _text} ->
          follow_up(project, state, work, true)

        :ended ->
          follow_up(project, state, work, false)

        {:model_failed, reason} ->
          with {:ok, _} <- follow_up(project, state, work, true),
               do: {:error, reason}

        {:error, _reason} = error ->
          with {:ok, _} <- follow_up(project, state, work, false),
               do: error
      end
    end
  end

  defp prepare_model_chain(project, state, {:deferred, primary_model}) do
    enforce_budget(project, state, primary_model)
  end

  defp prepare_model_chain(_project, _state, model_chain), do: {:ok, model_chain}

  defp enforce_budget(project, %{config: %{budget: budget} = config} = state, primary_model) do
    with {:ok, spent} <- monthly_spend(project.conn, config) do
      limit = budget.limit_usd

      cond do
        spent >= limit ->
          case budget do
            %{on_exceed: "fallback_local", fallback_model: fallback_model}
            when is_binary(fallback_model) ->
              Logger.warning(
                "monthly budget exceeded ($#{format_usd(spent)} / $#{format_usd(limit)}); " <>
                  "switching run #{state.run.id} from #{primary_model} to #{fallback_model}"
              )

              resolve_or_model_failed(config, [
                fallback_model | Config.fallbacks(config, fallback_model)
              ])

            _block ->
              {:error, {:budget_exceeded, %{spent_usd: spent, limit_usd: limit}}}
          end

        is_number(budget.warn_pct) and spent >= limit * budget.warn_pct / 100 ->
          emit_budget_warning(project, state, spent, limit, budget.warn_pct)

          resolve_or_model_failed(config, [
            primary_model | Config.fallbacks(config, primary_model)
          ])

        true ->
          resolve_or_model_failed(config, [
            primary_model | Config.fallbacks(config, primary_model)
          ])
      end
    end
  end

  defp resolve_or_model_failed(config, candidates) do
    case resolve_model_chain(config, candidates) do
      {:ok, chain} -> {:ok, chain}
      {:error, reason} -> {:model_failed, reason}
    end
  end

  defp emit_budget_warning(project, state, spent, limit, warn_pct) do
    Logger.warning(
      "monthly budget warning on run #{state.run.id}: " <>
        "spent $#{format_usd(spent)} of $#{format_usd(limit)} limit (#{warn_pct}% threshold)"
    )

    _ =
      Events.append(project.conn, %{
        type: "budget_warning",
        actor_kind: "harness",
        run_id: state.run.id,
        body:
          Jason.encode!(%{
            "spent_usd" => spent,
            "limit_usd" => limit,
            "warn_pct" => warn_pct
          })
      })

    :ok
  end

  defp invoke_model_chain(
         project,
         state,
         {model_name, model_fun, fallbacks},
         assembled,
         tools,
         call
       ) do
    %{run: run, execution: execution} = state

    case model_fun.(
           assembled,
           tools,
           call,
           &record_model(project, state, model_name, &1),
           &publish_delta(project, run, &1),
           execution
         ) do
      {:error, reason} ->
        if fallbacks != [] and Retry.fallback_eligible?(reason) do
          Logger.warning(
            "model #{model_name} failed on run #{run.id} (#{Out.model_failed(reason)}); " <>
              "trying fallback #{hd(fallbacks)}"
          )

          try_fallbacks(project, state, fallbacks, assembled, tools, call, reason)
        else
          {:model_failed, reason}
        end

      result ->
        result
    end
  end

  defp try_fallbacks(_project, _state, [], _assembled, _tools, _call, last_error),
    do: {:model_failed, last_error}

  defp try_fallbacks(project, state, [next | rest], assembled, tools, call, _last_error) do
    case Config.model(state.config, next) do
      {:ok, model_fun} ->
        invoke_model_chain(project, state, {next, model_fun, rest}, assembled, tools, call)

      {:error, reason} ->
        if rest != [] and Retry.fallback_eligible?(reason) do
          Logger.warning(
            "fallback model #{next} unavailable on run #{state.run.id} " <>
              "(#{Out.model_failed(reason)}); trying fallback #{hd(rest)}"
          )

          try_fallbacks(project, state, rest, assembled, tools, call, reason)
        else
          {:model_failed, reason}
        end
    end
  end

  defp format_usd(amount) when amount > 0 and amount < 0.01,
    do: :erlang.float_to_binary(amount * 1.0, decimals: 4)

  defp format_usd(amount),
    do: :erlang.float_to_binary(amount * 1.0, decimals: 2)

  defp failure({:model_failed, reason}), do: Out.model_failed(reason)
  defp failure({:error, {:budget_exceeded, _} = reason}), do: Errors.format(reason)
  defp failure(_result), do: nil

  defp follow_up(project, state, work, stopped?) do
    {opened, events} = split_followed(project, state.run, :atomics.get(state.cursor, 1))

    with :ok <- Harness.follow_up(project, events, opened),
         :ok <- unreported(project, state, work, stopped?),
         :ok <- settle(project, state.config),
         :ok <- unanswered(project, state) do
      {:ok, state.run}
    end
  end

  # The worktree of a work that ended goes; its branch stays to be merged.
  defp settle(_project, %{isolated: []}), do: :ok

  defp settle(project, config) do
    with {:ok, works} <- Store.settled(project.conn, config.isolated) do
      each(works, fn work ->
        Worktree.remove(Harness.workspace_context(config, work, work.conversation_id).root)
      end)
    end
  end

  # A receiver that leaves a pending request uses the same linked escalation.
  defp unanswered(project, state) do
    with {:ok, events} <-
           Store.unanswered(project.conn, state.run, state.config, &Out.unanswered/3),
         {:ok, _hooks} <-
           Harness.react(project, events, [], state.execution, Map.get(state, :prepared)) do
      Harness.follow_up(project, events)
    end
  end

  # A run on a work whose model stopped by itself leaves the work open: the
  # store decides, in one transaction, whether the work gets another run
  # or, past max_retries, a break (a child) or a request (a root).
  defp unreported(_project, _state, nil, _stopped?), do: :ok
  defp unreported(_project, _state, _work, false), do: :ok

  defp unreported(project, state, work, true) do
    case Store.unreported(
           project.conn,
           state.run,
           state.config.max_retries,
           &Out.unreported/3,
           &Out.request_inbox/2,
           state.config
         ) do
      {:ok, :retry} ->
        via = retry_via(project.conn, state.run)

        Cycle.open(project, %{
          work_id: work.id,
          via: via,
          origin_issuer: state.run.origin_issuer,
          origin_subject: state.run.origin_subject
        })

      {:ok, {:stopped, events}} ->
        with {:ok, _hooks} <-
               Harness.react(project, events, [], state.execution, Map.get(state, :prepared)) do
          Harness.follow_up(project, events)
        end

      {:ok, :none} ->
        :ok

      {:error, _reason} = error ->
        error
    end
  end

  # A retry has no cause to link it to the run above, so a run in a fire keeps
  # `via = "job"` for the loop guard of `Jobs`.
  defp retry_via(conn, run) do
    case Omunculus.Jobs.in_fire?(conn, run.id) do
      {:ok, true} -> "job"
      _ -> "retry"
    end
  end
end
