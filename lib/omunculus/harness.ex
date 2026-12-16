defmodule Omunculus.Harness do
  @moduledoc """
  Discovers and dispatches tool names through the shared contract. The
  catalog a call sees has the `overrides` of its run applied, or those of
  the policy and workspace layers outside a run. Hydrates declared views,
  runs the steps a call chains (`out.chain`, then the manifest's `then`)
  under the same contract, commits the call, its steps and all their
  emits atomically, then reacts to their events. A step
  outside the chaining tool's `chains`, without the `chain` trigger, not
  have in the run's ceiling, already on the chain path, after `end`, or
  failing fails the call and writes none of the chain's emits; a call
  outside a run checks no ceiling. Run lifecycle events use the same
  `react/2` path. The `request` view is the request named by the call's
  `request_id` argument, or else the run's; `grant_scopes` is the list of
  scopes the store accepts on a permanent grant; `report_required`, the
  report fields `[policy] report_required` lists.

  Hooks use the same emit path as tools. Hooks of every event run during
  the model unroll except those of `end`, the only event that ends a run:
  they wait until `follow_up/3` runs after the run has closed and the
  runs its events ask for are due. `open_due/2` writes the permanent
  grants among the events to the TOML and makes the runs their actions
  ask for due in the `Omunculus.Cycle`, which opens them concurrently;
  `follow_up/3` does the same, then runs those deferred hooks, then makes
  the reaction runs of calling hooks due, preserving the originating tool
  or hook in `via`. A `reply` opens a run of the requester's work when
  that work is open after the reply and its option's calls, and, for a
  request from a run without a work, a run of that run's agent in its
  conversation. An upstream text answer resumes an intermediary with unresolved
  origins even while its work waits on children; human requesters need no run.
  A message to a work waiting on its children opens a run of the work's
  agent, named, and leaves the work waiting.
  The `runs.request` view is the run that opened the run's
  request.
  """

  alias Omunculus.{
    Artifacts,
    Ceiling,
    Changes,
    Config,
    ConversationRoot,
    Cycle,
    EphemeralSecrets,
    Interceptors,
    Media,
    Participant,
    Project,
    Secrets,
    Skills,
    Store,
    Worktree
  }

  alias Omunculus.Execution.Policy
  alias Omunculus.Store.Actions.Requests
  alias Omunculus.Tool.{Catalog, Invoke, Manifest, Overrides, Views}
  alias Omunculus.Tools.Out

  @doc "The manifest a human command of `name` dispatches, read from the config alone."
  @spec manifest(Config.t(), String.t()) :: {:ok, Manifest.t()} | {:error, term}
  def manifest(%Config{} = config, name) do
    with {:ok, config} <- Config.for_workspace(config, Config.effective_workspace(config, nil)),
         {:ok, catalog} <- catalog(nil, nil, config, workspace_context(config, nil, nil), nil) do
      fetch_dispatch_manifest(catalog, name, "cli")
    end
  end

  @doc """
  The workspace a call of `work` in `conversation_id` works in: its name,
  root and ceiling layer. With `[project] conversations`, a conversation's
  root is its own folder in the workspace (`ConversationRoot`); a work of
  an isolating workflow has its worktree (`Worktree`) as the root.
  """
  @spec workspace_context(Config.t(), map | nil, String.t() | nil) :: %{
          name: String.t() | nil,
          root: String.t() | nil,
          layer: Omunculus.Config.Layer.t() | nil
        }
  def workspace_context(config, work, conversation_id) do
    name = Config.effective_workspace(config, work)
    root = root(config, Config.workspace_root(config, name), conversation_id)

    %{
      name: name,
      root: isolated_root(config, work, root),
      layer: Config.workspace_ceiling(config, name)
    }
  end

  defp isolated_root(config, work, root) do
    if Worktree.isolated?(config, work),
      do: Worktree.path(root || config.root, work.id),
      else: root
  end

  defp root(%Config{conversations: nil}, root, _conversation_id), do: root
  defp root(_config, root, nil), do: root
  defp root(config, root, id), do: ConversationRoot.root(config, root || config.root, id)

  # The conversation a call belongs to: its run's, its work's, or the one
  # its context names.
  defp conversation_id(run, work, ctx) do
    (run && run.conversation_id) || (work && work.conversation_id) ||
      Map.get(ctx, :conversation_id)
  end

  defp resolved_config(project, work) do
    with {:ok, config} <- Config.load(project.config_path) do
      Config.for_workspace(config, Config.effective_workspace(config, work))
    end
  end

  @spec dispatch(Project.t(), String.t(), map, map) :: {:ok, map, [map]} | {:error, term}
  def dispatch(project, name, args, ctx) do
    folder_catalog = Catalog.unconfigured()

    case Map.get(folder_catalog, name) do
      %Manifest{config: false} = manifest when ctx.trigger == "cli" ->
        dispatch_without_config(project, manifest, args, ctx)

      _other ->
        dispatch_with_config(project, name, args, ctx)
    end
  end

  defp dispatch_without_config(project, manifest, args, ctx) do
    with :ok <- check_trigger(manifest, manifest.name, ctx.trigger) do
      input = %{
        name: manifest.name,
        args: args,
        view: %{},
        run_id: nil,
        work_id: nil,
        workspace: nil,
        roots: [project.dir],
        config_path: project.config_path
      }

      case Invoke.call(manifest, input) do
        {:ok, out} -> {:ok, out, []}
        {:error, _reason} = error -> error
      end
    end
  end

  defp dispatch_with_config(project, name, args, ctx) do
    with {:ok, run} <- resolve_run(project, ctx.run_id),
         work_id = run_work_id(run),
         {:ok, work} <- fetch_work(project, work_id || named_work_id(ctx, args)),
         {:ok, config, catalog} <- prepared(project, run, work, ctx),
         conv_id = conversation_id(run, work, ctx),
         workspace = workspace_context(config, work, conv_id),
         ctx =
           ctx
           |> Map.put_new(:via, run && run.via)
           |> maybe_put_conversation_id(conv_id),
         {:ok, manifest} <- fetch_dispatch_manifest(catalog, name, ctx.trigger),
         :ok <- check_trigger(manifest, name, ctx.trigger),
         args = Manifest.coerce_args(manifest, args),
         views =
           views(project, run, work, config, catalog, workspace, %{
             request_id: run && run.request_id,
             inbox_id: run_inbox_id(project, run)
           }),
         {:ok, out, events} <-
           call(project, manifest, args, work_id, ctx, config, catalog, views, workspace),
         {:ok, hook_events} <-
           maybe_react(project, events, [], Map.get(ctx, :execution), Map.get(ctx, :prepared)) do
      {:ok, out, events ++ hook_events}
    end
  end

  @doc """
  Runs, first in `run`, the tool the review the run answers released, as the
  run's own call: its execution, its prepared config, `released_by` on its
  events. Returns what the model reads about it, or nil when the run answers
  no released tool.
  """
  @spec run_released(Project.t(), map, Policy.t(), map) ::
          {:ok, String.t() | nil} | {:error, term}
  def run_released(_project, %{request_id: nil}, _execution, _prepared), do: {:ok, nil}

  def run_released(project, run, execution, prepared) do
    with {:ok, released} <- Store.released_call(project.conn, run.request_id) do
      case released do
        nil -> {:ok, nil}
        body -> call_released(project, run, body, execution, prepared)
      end
    end
  end

  defp call_released(project, run, body, execution, prepared) do
    ctx = %{
      trigger: "model",
      run_id: run.id,
      author: "agent",
      agent: run.agent,
      execution: execution,
      prepared: prepared,
      released_by: run.request_id,
      passed: body["passed"],
      via: run.via
    }

    case dispatch(project, body["tool"], body["args"], ctx) do
      {:ok, out, _events} -> {:ok, Out.released(body["tool"], out.ok, out.output)}
      {:error, reason} -> {:ok, Out.released(body["tool"], false, inspect(reason))}
    end
  end

  @doc """
  What a run prepared when it opened — its config, for its workspace, and
  its catalog — for the calls and reactions of that run, which then do not
  load the config or discover the catalog again.
  """
  @spec prepared(String.t(), Config.t(), map) :: map
  def prepared(run_id, config, catalog), do: %{run_id: run_id, config: config, catalog: catalog}

  # The run's own calls use what it prepared; any other loads them.
  defp prepared(_project, %{id: run_id}, _work, %{prepared: %{run_id: run_id} = prepared}),
    do: {:ok, prepared.config, prepared.catalog}

  defp prepared(project, run, work, ctx) do
    with {:ok, config} <- resolved_config(project, work),
         {:ok, catalog} <-
           catalog(
             project,
             run,
             config,
             workspace_context(config, work, conversation_id(run, work, ctx)),
             Map.get(ctx, :execution)
           ),
         do: {:ok, config, catalog}
  end

  @doc """
  Dispatches reactions to committed events, including the run lifecycle;
  events of the run `prepared` is for react with what it prepared.
  """
  def react(project, events, active \\ [], execution \\ nil, prepared \\ nil) do
    Enum.reduce_while(events, {:ok, []}, fn event, {:ok, acc} ->
      with {:ok, run} <- resolve_run(project, event.run_id),
           {:ok, work} <- fetch_work(project, event.work_id),
           {:ok, config, catalog} <-
             prepared(project, run, work, %{
               execution: execution,
               prepared: prepared,
               conversation_id: Map.get(event, :conversation_id)
             }),
           workspace = workspace_context(config, work, conversation_id(run, work, event)) do
        ctx = %{
          run_id: event.run_id,
          author: if(run, do: "agent", else: "human"),
          agent: run && run.agent,
          issuer: Map.get(event, :actor_issuer),
          subject: Map.get(event, :actor_subject),
          origin_issuer: Map.get(event, :origin_issuer),
          origin_subject: Map.get(event, :origin_subject),
          conversation_id: Map.get(event, :conversation_id),
          request_id: event.request_id,
          inbox_id: event.inbox_id,
          via: run && run.via,
          execution: execution,
          prepared: prepared
        }

        views =
          views(project, run, work, config, catalog, workspace, %{
            request_id: event.request_id,
            inbox_id: event.inbox_id
          })

        case run_hooks_for(
               project,
               catalog,
               event,
               event.work_id,
               ctx,
               config,
               views,
               workspace,
               active
             ) do
          {:ok, result} -> {:cont, {:ok, acc ++ result}}
          error -> {:halt, error}
        end
      else
        error -> {:halt, error}
      end
    end)
  end

  # What a call's views read that the harness computes rather than the
  # store — the catalog, workspaces, agents, paths, grant scopes and skills
  # of the run, each computed only when a view asks for it — plus the request and
  # inbox ids `ids` names, which anchor its views.
  defp views(project, run, work, config, catalog, workspace, ids) do
    Map.put(ids, :computed, %{
      "catalog" => fn _spec -> catalog_view(run, catalog, start_event(project, run)) end,
      "workspaces" => fn _spec -> workspaces_view(config, workspace.name) end,
      "agents" => fn spec -> agents_view(project, config, work, catalog, workspace, spec) end,
      "paths" => fn _spec -> path_permissions(project, run, workspace) end,
      "grant_scopes" => fn _spec -> Requests.scopes() end,
      "report_required" => fn _spec -> config.report_required end,
      "skills" => fn _spec -> skills_view(project, run, catalog) end,
      "artifacts" => fn spec -> artifacts_view(project, run, config, spec) end,
      "settings" => fn spec -> get_in(config.data, ["settings", spec.key]) || %{} end
    })
  end

  # The artifact versions of the run's conversation (a run without one has
  # the shared set, as its writes do), with the data of the
  # JSON ones when the view asks for it.
  defp artifacts_view(_project, nil, _config, _spec), do: []

  defp artifacts_view(project, run, config, spec) do
    {:ok, versions} = Store.artifacts(project.conn, run.conversation_id)

    versions =
      if spec.prefix,
        do: Enum.filter(versions, &String.starts_with?(&1["name"], spec.prefix)),
        else: versions

    if "data" in spec.include do
      latest = versions |> Enum.map(&{&1["name"], &1["version"]}) |> Map.new()
      Enum.map(versions, &with_data(&1, latest, config.store))
    else
      versions
    end
  end

  # Only the latest version of a name is read: it is the one a tool builds on.
  defp with_data(%{"media_type" => "application/json"} = version, latest, store) do
    with true <- latest[version["name"]] == version["version"],
         {:ok, content} <- Artifacts.read(store, version),
         {:ok, data} <- Jason.decode(content) do
      Map.put(version, "data", data)
    else
      _unreadable -> version
    end
  end

  defp with_data(version, _latest, _store), do: version

  # The skills the run has, among the names its mounted ceiling has.
  defp skills_view(project, run, catalog) do
    names = (run_ceiling(project, run) || %{}) |> Map.get("have", []) |> Enum.sort()

    for name <- names, %Manifest{kind: "skill"} = skill <- [Map.get(catalog, name)] do
      %{name: Skills.short_name(name), description: skill.description, dir: skill.dir}
    end
  end

  defp start_event(_project, nil), do: nil

  defp start_event(project, run) do
    {:ok, event} = Store.view(project.conn, "event", run.event_id)
    event
  end

  defp run_inbox_id(project, run) do
    event = start_event(project, run)
    event && event.inbox_id
  end

  defp run_ceiling(project, run) do
    case start_event(project, run) do
      nil -> nil
      event -> Jason.decode!(event.body)["ceiling"]
    end
  end

  # The catalog a call sees: a run's overrides come from its mounted
  # snapshot; outside a run only the policy and workspace layers apply.
  defp catalog(project, run, config, workspace, execution) do
    agent = run && run.agent

    config.tools
    |> Catalog.discover(
      config.mcp,
      execution,
      &Secrets.resolve(config, Config.mcp_secrets_for(config, &1, agent))
    )
    |> Overrides.apply(run_overrides(project, run, config, workspace))
  end

  defp run_overrides(_project, nil, config, workspace),
    do:
      Ceiling.overrides(config, %{agent: nil, depth: nil, stage: nil, workspace: workspace.layer})

  defp run_overrides(project, run, _config, _workspace) do
    case run_ceiling(project, run) do
      nil -> %{}
      ceiling -> ceiling["overrides"]
    end
  end

  defp path_permissions(project, run, workspace) do
    case run_ceiling(project, run) do
      nil -> %{}
      ceiling -> Ceiling.paths(ceiling, workspace.root || project.dir)
    end
  end

  @doc """
  Opens the runs `events` ask for, then runs the hooks of the ending
  events among them, then opens the reaction runs of the calling hooks
  among `opened ++ events`. `opened` are earlier events of the same run
  whose runs `open_due/2` already opened.
  """
  @spec follow_up(Project.t(), [map], [map], String.t() | nil) :: :ok | {:error, term}
  def follow_up(project, events, opened \\ [], via \\ nil) do
    Cycle.run(project, nil, fn project ->
      with :ok <- open(project, events, via),
           {:ok, catalog} <- follow_catalog(project),
           {:ok, _hooks} <- react(project, Enum.filter(events, &ending_event?/1), []),
           {:ok, reactions} <- openings(project, catalog, opened ++ events, :hooks) do
        due(project, reactions)
      end
    end)
  end

  @doc "Writes the permanent grants among `events` and opens the runs their actions ask for."
  @spec open_due(Project.t(), [map]) :: :ok | {:error, term}
  def open_due(project, events) do
    Cycle.run(project, nil, &open(&1, events, nil))
  end

  defp follow_catalog(project) do
    with {:ok, config} <- resolved_config(project, nil) do
      {:ok, Catalog.discover(config.tools, config.mcp, nil)}
    end
  end

  @doc """
  The runs the actions of past events asked for that never began, as
  `Cycle.open/2` takes them: of each event `Store.uncaused/1` lists, the
  openings its action asks for now that the store would begin
  (`Store.runnable/2`) and that did not begin (`Store.begun?/3`). The
  runs of calling hooks are not among them.
  """
  @spec lost(Project.t()) :: {:ok, [map]} | {:error, term}
  def lost(project) do
    with {:ok, events} <- Store.uncaused(project.conn) do
      Enum.reduce_while(events, {:ok, []}, fn event, {:ok, lost} ->
        case advance(project, nil, event, event.via, :actions) do
          {:ok, _via, openings} ->
            lost_ones =
              openings
              |> Enum.map(&Map.delete(&1, :linked_by))
              |> Enum.filter(&lost?(project.conn, &1, event))

            {:cont, {:ok, lost ++ lost_ones}}

          {:error, _reason} = error ->
            {:halt, error}
        end
      end)
    end
  end

  defp lost?(conn, opening, event) do
    agent = Map.get(opening, :agent)

    params = %{
      work_id: opening.work_id,
      own: is_nil(agent),
      agent: agent,
      cause_id: opening.cause_id,
      request_id: Map.get(opening, :request_id)
    }

    Store.runnable(conn, params) == :ok and not Store.begun?(conn, params, event)
  end

  # Only the calling hooks walk needs the catalog.
  defp open(project, events, via) do
    with :ok <- write_grants(project, events),
         {:ok, openings} <- openings(project, nil, events, :actions),
         do: due(project, Enum.map(openings, &carry(&1, via)))
  end

  # The runs a caller names `via` for carry it, whatever call made them.
  defp carry(opening, nil), do: opening
  defp carry(opening, via), do: Map.put(opening, :via, via)

  defp openings(project, catalog, events, phase) do
    events
    |> Enum.reduce_while({:ok, nil, []}, fn event, {:ok, via, openings} ->
      case advance(project, catalog, event, via, phase) do
        {:ok, via, more} -> {:cont, {:ok, via, openings ++ more}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, _via, openings} -> {:ok, openings}
      {:error, _reason} = error -> error
    end
  end

  # Called from the process of the run that created a root, `Cycle.link/2`
  # gives it the root's turn before the root's own run is due.
  defp due(project, openings) do
    Enum.each(openings, fn opening ->
      {linked_by, opening} = Map.pop(opening, :linked_by)
      if linked_by, do: Cycle.link(project, opening.work_id)
      Cycle.open(project, opening)
    end)
  end

  defp fetch_manifest(catalog, name) do
    case Map.fetch(catalog, name) do
      {:ok, manifest} -> {:ok, manifest}
      :error -> {:error, {:unknown_tool, name}}
    end
  end

  defp fetch_dispatch_manifest(catalog, name, trigger) when trigger in ["cli", "harness"] do
    case fetch_manifest(catalog, name) do
      {:ok, _manifest} = ok ->
        ok

      {:error, {:unknown_tool, ^name}} ->
        case Map.fetch(Catalog.unconfigured(), name) do
          {:ok, %Manifest{config: true} = manifest} ->
            if Manifest.triggered_by?(manifest, trigger),
              do: {:ok, manifest},
              else: {:error, {:unknown_tool, name}}

          _missing ->
            {:error, {:unknown_tool, name}}
        end
    end
  end

  defp fetch_dispatch_manifest(catalog, name, _trigger), do: fetch_manifest(catalog, name)

  defp check_trigger(manifest, name, trigger) do
    if Manifest.triggered_by?(manifest, trigger),
      do: :ok,
      else: {:error, {:not_triggered, name, trigger}}
  end

  defp resolve_run(_project, nil), do: {:ok, nil}

  defp resolve_run(project, run_id) do
    case Store.view(project.conn, "run", run_id) do
      {:ok, nil} -> {:error, {:no_run, run_id}}
      {:ok, run} -> {:ok, run}
      {:error, _reason} = error -> error
    end
  end

  defp run_work_id(nil), do: nil
  defp run_work_id(run), do: run.work_id

  # A command of a person outside a run works in the workspace of the work
  # it names.
  defp named_work_id(%{trigger: "cli", run_id: nil}, %{"work_id" => id}) when is_binary(id),
    do: id

  defp named_work_id(_ctx, _args), do: nil

  defp fetch_work(_project, nil), do: {:ok, nil}

  defp fetch_work(project, work_id) do
    Store.view(project.conn, "work", work_id)
  end

  defp workspaces_view(config, current) do
    config.workspaces
    |> Enum.sort_by(fn {name, _workspace} -> name end)
    |> Enum.map(fn {name, workspace} ->
      %{name: name, root: workspace.root, current: name == current}
    end)
  end

  # The agents and workflows a new work may name: those of the depth below
  # the call's run, to which a run without a work hands its works down too;
  # where that depth requires workflows, only those, each `required`. With
  # `tools`, each agent comes with the model tools its own ceiling has at
  # that depth.
  defp agents_view(project, config, work, catalog, workspace, spec) do
    depth =
      if work do
        Config.placed_depth(config, Store.work_depth(project.conn, work), work.assignee) + 1
      else
        1
      end

    required = Config.workflows_for(config, depth) != []

    workflows =
      Enum.map(Config.workflows_at(config, depth), fn name ->
        %{
          workflow: name,
          stages: Enum.map(config.workflows[name], &%{name: &1.name, agent: &1.agent}),
          required: required
        }
      end)

    if required,
      do: workflows,
      else: agents_named(config, depth, catalog, workspace, spec) ++ workflows
  end

  defp agents_named(config, depth, catalog, workspace, spec) do
    names = config |> Config.agents_at_depth(depth) |> Enum.map(fn {name, _agent} -> name end)

    if "tools" in spec.include,
      do:
        Enum.map(names, &%{name: &1, tools: agent_tools(config, &1, depth, catalog, workspace)}),
      else: names
  end

  defp agent_tools(config, agent, depth, catalog, workspace) do
    model_catalog = Catalog.with_trigger(catalog, "model")

    snapshot =
      Ceiling.mount(
        config,
        %{
          agent: agent,
          depth: depth,
          grants: [],
          stage: nil,
          groups: Catalog.groups(catalog),
          workspace: workspace.layer
        },
        Map.keys(model_catalog)
      )

    snapshot.have |> Enum.filter(&Map.has_key?(model_catalog, &1)) |> Enum.sort()
  end

  defp catalog_view(nil, _catalog, _event), do: []

  defp catalog_view(%{tools: tools}, catalog, event) do
    model_catalog = Catalog.with_trigger(catalog, "model")
    names = if tools, do: Jason.decode!(tools), else: []
    names = names |> Enum.filter(&Map.has_key?(model_catalog, &1)) |> Enum.sort()
    declared = Ceiling.declared(event_pinned(event), names)

    Enum.map(names, &catalog_card(Map.fetch!(model_catalog, &1), declared))
  end

  defp event_pinned(nil), do: nil

  defp event_pinned(%{body: body}) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, %{"ceiling" => %{"pinned" => pinned}}} -> pinned
      _other -> nil
    end
  end

  defp event_pinned(_event), do: nil

  defp catalog_card(
         %Manifest{
           name: name,
           description: description,
           tags: tags,
           groups: groups,
           parameters: parameters
         },
         declared
       ) do
    %{
      name: name,
      description: description,
      tags: tags,
      groups: groups,
      parameters: parameters,
      pinned: name in declared
    }
  end

  defp store_ctx(ctx, work_id, config, catalog),
    do: %{
      run_id: ctx.run_id,
      work_id: work_id,
      author: ctx.author,
      agent: ctx.agent,
      issuer: Map.get(ctx, :issuer),
      subject: Map.get(ctx, :subject),
      origin_issuer: Map.get(ctx, :origin_issuer),
      origin_subject: Map.get(ctx, :origin_subject),
      principal: Map.get(ctx, :principal),
      capability: Map.get(ctx, :capability),
      conversation_id: Map.get(ctx, :conversation_id),
      command_id: Map.get(ctx, :command_id),
      via: Map.get(ctx, :via),
      job: Map.get(ctx, :job),
      command_hash: Map.get(ctx, :command_hash),
      context_full: Map.get(ctx, :context_full, false),
      config: config,
      groups: Catalog.groups(catalog),
      request_id: Map.get(ctx, :request_id),
      inbox_id: Map.get(ctx, :inbox_id),
      released_by: Map.get(ctx, :released_by),
      passed: Map.get(ctx, :passed, [])
    }

  # Where a call's views start, and the values the harness computes for it.
  defp view_scope(env, args) do
    %{
      run_id: env.ctx.run_id,
      work_id: env.work_id,
      request_id: env.views.request_id,
      inbox_id: env.views.inbox_id,
      prompt_id: Map.get(env.ctx, :prompt_id),
      args: args,
      config: env.config,
      computed: env.views.computed
    }
  end

  defp run_hooks_for(project, catalog, event, work_id, ctx, config, views, workspace, active) do
    catalog
    |> Catalog.hooks_for(event.type)
    |> Enum.reject(&(&1.name == Map.get(ctx, :via) or &1.name in active))
    |> Enum.reduce_while({:ok, []}, fn hook, {:ok, acc} ->
      case invoke_hook(project, hook, event, work_id, ctx, config, catalog, views, workspace) do
        {:ok, hook_events} ->
          case maybe_react(
                 project,
                 hook_events,
                 [hook.name | active],
                 ctx.execution,
                 Map.get(ctx, :prepared)
               ) do
            {:ok, reactions} -> {:cont, {:ok, acc ++ hook_events ++ reactions}}
            error -> {:halt, error}
          end

        {:error, _reason} = error ->
          {:halt, error}
      end
    end)
  end

  defp invoke_hook(project, hook, event, work_id, ctx, config, catalog, views, workspace) do
    with {:ok, _out, events} <-
           call(
             project,
             hook,
             %{"event" => stringify(event)},
             work_id,
             ctx,
             config,
             catalog,
             views,
             workspace
           ) do
      {:ok, events}
    end
  end

  defp call(project, manifest, args, work_id, ctx, config, catalog, views, workspace) do
    env = %{
      project: project,
      work_id: work_id,
      ctx: ctx,
      config: config,
      catalog: catalog,
      views: views,
      workspace: workspace
    }

    with {:ok, before} <- snapshot(env),
         {:ok, out} <- invoke_or_hold(env, manifest, args) do
      {out, calls} =
        case out do
          {:held, held} ->
            {held, [call_entry(manifest, args, held, nil)]}

          out ->
            case chain(env, manifest, out, [manifest.name], [call_entry(manifest, args, out, nil)]) do
              {:ok, calls} ->
                {out, calls}

              {:error, {:chain, name, reason}} ->
                failed = %{out | ok: false, output: Out.chain_failed(name, reason)}
                {failed, [call_entry(manifest, args, failed, nil)]}
            end
        end

      store_ctx = store_ctx(ctx, work_id, config, catalog)

      with {:ok, changes} <- changed(env, before) do
        case Store.record_tools(project.conn, ctx.run_id, with_changes(calls, changes), store_ctx) do
          {:ok, events} ->
            {:ok, noted(out, events, ctx.run_id), events}

          # A model's call the store refuses is recorded as failed, with why,
          # and writes none of its emits: the model reads why and goes on.
          {:error, reason} when ctx.trigger == "model" ->
            refused = %{out | ok: false, output: Out.refused(reason)}
            entry = call_entry(manifest, args, refused, nil)

            with {:ok, events} <-
                   Store.record_tools(
                     project.conn,
                     ctx.run_id,
                     with_changes([entry], changes),
                     store_ctx
                   ) do
              {:ok, refused, events}
            end

          {:error, _reason} = error ->
            error
        end
      end
    end
  end

  # A model's call in a run that may write its workspace is told apart by
  # the workspace's tree before and after it, when `[store] changes` keeps
  # them; the files it changed go with the call's event.
  defp snapshot(%{config: %{store: %{changes: dir}} = config, ctx: ctx} = env)
       when is_binary(dir) and ctx.trigger == "model" do
    root = env.workspace.root || env.project.dir

    case ctx do
      %{execution: %Policy{} = policy} ->
        if Policy.writable?(policy, root),
          do:
            with(
              {:ok, tree} <- Changes.snapshot(dir, root, excluded(config, root)),
              do: {:ok, {root, tree}}
            ),
          else: {:ok, nil}

      _no_run ->
        {:ok, nil}
    end
  end

  defp snapshot(_env), do: {:ok, nil}

  # Not part of the workspace's files: the store and its changes, and the
  # worktrees of the works below.
  defp excluded(config, root),
    do: [config.store.path, config.store.changes, Worktree.dir(root)]

  defp changed(_env, nil), do: {:ok, nil}

  defp changed(env, {root, before}) do
    dir = env.config.store.changes

    with {:ok, after_} <- Changes.snapshot(dir, root, excluded(env.config, root)),
         {:ok, files} <- Changes.files(dir, before, after_) do
      if files == [],
        do: {:ok, nil},
        else: {:ok, %{before: before, after: after_, files: files}}
    end
  end

  defp with_changes(calls, nil), do: calls

  defp with_changes([{call, emits} | steps], changes),
    do: [{Map.put(call, :changes, changes), emits} | steps]

  # A call a rule holds is not run: its emit opens the review.
  defp invoke_or_hold(env, manifest, args) do
    case held(env, manifest) do
      nil ->
        invoke(env, manifest, args)

      _rule ->
        {:ok,
         {:held,
          %{
            ok: true,
            output: "",
            emit: [%{"type" => "hold", "body" => %{"tool" => manifest.name, "args" => args}}],
            media: [],
            chain: [],
            instructions: "",
            session: nil
          }}}
    end
  end

  defp held(
         %{ctx: %{author: "agent", trigger: trigger} = ctx} = env,
         %Manifest{kind: "tool"} = manifest
       )
       when trigger in ["model", "chain"] do
    if Interceptors.any?(env.config, "tool") do
      {:ok, work} = fetch_work(env.project, env.work_id)

      Interceptors.find(
        env.config,
        "tool",
        ctx.agent,
        %{tool: manifest.name, workflow: work && work.workflow, stage: work && work.stage},
        Map.get(ctx, :passed, [])
      )
    end
  end

  defp held(_env, _manifest), do: nil

  # What the model reads of a call that waited for a review.
  defp noted(out, events, run_id) do
    Enum.find_value(events, out, fn
      %{type: "request", run_id: ^run_id, body: body} ->
        case Jason.decode!(body) do
          %{"interception" => %{"summary" => summary} = held, "arbiter" => arbiter} ->
            lines =
              for %{"name" => name, "value" => value} <- held["args"] || [],
                  do: "#{name}: #{value}"

            %{
              out
              | output:
                  String.trim(
                    out.output <> "\n" <> Out.held(summary, lines, Participant.label(arbiter))
                  )
            }

          _plain ->
            nil
        end

      _other ->
        nil
    end)
  end

  defp invoke(env, manifest, args) do
    with {:ok, execution} <-
           execution_context(
             manifest,
             env.ctx,
             env.config,
             env.workspace,
             env.project.dir,
             env.catalog
           ),
         {:ok, view} <- Views.hydrate(env.project.conn, manifest.views, view_scope(env, args)) do
      input = %{
        name: manifest.name,
        args: args,
        view: view,
        run_id: env.ctx.run_id,
        work_id: env.work_id,
        workspace: env.workspace.name,
        roots: if(env.workspace.root, do: [env.workspace.root], else: [env.project.dir]),
        config_path: env.project.config_path
      }

      # A secret goes to the tool's process alone, and out of what it returns.
      with {:ok, secrets} <- Secrets.for_tool(env.config, manifest, Map.get(env.ctx, :agent)) do
        {ephemeral, ephemeral_scopes} = ephemeral_for_env(env)
        all_secrets = Map.merge(secrets, ephemeral)

        invoke_input =
          if manifest.module == "Omunculus.Tools.Bash" and map_size(ephemeral) > 0,
            do: Map.put(input, :ephemeral_secrets, ephemeral),
            else: input

        try do
          manifest
          |> Invoke.call(invoke_input, execution, all_secrets)
          |> Secrets.mask(all_secrets)
          |> kept(env, input, execution)
        after
          if map_size(ephemeral) > 0 and consumes_ephemeral?(manifest) do
            Enum.each(ephemeral_scopes, &EphemeralSecrets.consume/1)
          end
        end
      end
    end
  end

  defp maybe_put_conversation_id(ctx, conv_id) when is_binary(conv_id) and conv_id != "",
    do: Map.put_new(ctx, :conversation_id, conv_id)

  defp maybe_put_conversation_id(ctx, _conv_id), do: ctx

  defp ephemeral_for_env(env) do
    config_path = Path.expand(env.project.config_path)

    scopes =
      [env.work_id, Map.get(env.ctx, :conversation_id)]
      |> Enum.filter(&(is_binary(&1) and &1 != ""))
      |> Enum.uniq()
      |> Enum.map(&{config_path, &1})

    Enum.reduce(scopes, {%{}, []}, fn scope_key, {acc, used} ->
      found = EphemeralSecrets.for_scope(scope_key)

      if map_size(found) > 0 do
        {Map.merge(found, acc), [scope_key | used]}
      else
        {acc, used}
      end
    end)
  end

  defp consumes_ephemeral?(%Manifest{kind: "tool", name: name} = manifest)
       when name != "request_secret" do
    manifest.module == "Omunculus.Tools.Bash" or is_list(manifest.command) or
      not is_nil(manifest.mcp)
  end

  defp consumes_ephemeral?(_manifest), do: false

  # The media a call shows is kept once and recorded as a reference.
  defp kept({:ok, out}, env, input, execution) do
    {:ok,
     Media.keep(out, %{
       store: env.config.store,
       limit: env.config.media_bytes,
       roots: input.roots,
       permissions: Omunculus.Tools.Path.permissions(input),
       policy: execution
     })}
  end

  defp kept(error, _env, _input, _execution), do: error

  defp call_entry(manifest, args, out, via) do
    record = %{name: manifest.name, args: args, ok: out.ok, output: out.output}
    record = if out.media == [], do: record, else: Map.put(record, :media, out.media)
    record = if via, do: Map.put(record, :via, via), else: record
    {record, if(out.ok, do: out.emit, else: [])}
  end

  # Steps run depth first: a step's own chain runs before the next step.
  # `active` is the path from the called tool to the current one; `calls`
  # is everything executed so far, the called tool first.
  defp chain(_env, _manifest, %{ok: false}, _active, calls), do: {:ok, calls}

  defp chain(env, manifest, out, active, calls) do
    steps = out.chain ++ Enum.map(manifest.then, &%{name: &1, args: %{}})

    Enum.reduce_while(steps, {:ok, calls}, fn step, {:ok, calls} ->
      case chain_step(env, manifest, step, active, calls) do
        {:ok, _calls} = ok -> {:cont, ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp chain_step(env, parent, %{name: name, args: args}, active, calls) do
    step_env = %{env | ctx: Map.put(env.ctx, :trigger, "chain")}

    with :ok <- chain_check(name, name in parent.chains, :not_chainable),
         :ok <- chain_check(name, name not in active, :loop),
         :ok <- chain_check(name, not Enum.any?(calls, &ended?/1), :after_end),
         {:ok, manifest} <- chain_manifest(env.catalog, name),
         :ok <- chain_check(name, Manifest.triggered_by?(manifest, "chain"), :not_triggered),
         :ok <- chain_check(name, run_has?(env, name), :not_have),
         {:ok, result} <- chain_invoke(step_env, manifest, args) do
      case result do
        {:held, held} ->
          {:ok, calls ++ [call_entry(manifest, args, held, parent.name)]}

        out ->
          with :ok <- chain_check(name, out.ok, {:failed, out.output}) do
            chain(
              step_env,
              manifest,
              out,
              [name | active],
              calls ++ [call_entry(manifest, args, out, parent.name)]
            )
          end
      end
    end
  end

  defp chain_check(_name, true, _reason), do: :ok
  defp chain_check(name, false, reason), do: {:error, {:chain, name, reason}}

  defp ended?({%{name: name}, _emits}), do: name == "end"

  defp chain_manifest(catalog, name) do
    case fetch_manifest(catalog, name) do
      {:ok, _manifest} = ok -> ok
      {:error, _reason} -> {:error, {:chain, name, :unknown_tool}}
    end
  end

  defp chain_invoke(env, manifest, args) do
    case invoke_or_hold(env, manifest, args) do
      {:ok, _out} = ok -> ok
      {:error, reason} -> {:error, {:chain, manifest.name, reason}}
    end
  end

  defp run_has?(%{ctx: %{run_id: nil}}, _name), do: true

  defp run_has?(env, name) do
    {:ok, run} = resolve_run(env.project, env.ctx.run_id)
    Ceiling.classify(run_ceiling(env.project, run), name, "tool") == "have"
  end

  defp maybe_react(project, events, active, execution, prepared) do
    react(project, Enum.reject(events, &ending_event?/1), active, execution, prepared)
  end

  @spec ending_event?(map) :: boolean
  def ending_event?(event), do: event.type == "end"

  defp execution_context(
         _manifest,
         %{execution: %Policy{} = execution},
         _config,
         _workspace,
         _project_dir,
         _catalog
       ),
       do: {:ok, execution}

  defp execution_context(
         %Manifest{command: command},
         _ctx,
         config,
         workspace,
         project_dir,
         catalog
       )
       when is_list(command),
       do:
         Policy.restricted(config, workspace, project_dir, Catalog.implementation_roots(catalog))

  defp execution_context(%Manifest{module: module}, _ctx, config, workspace, project_dir, catalog)
       when is_binary(module) do
    with {:ok, mod} <- module(module) do
      if function_exported?(mod, :run, 2) do
        workspace_policy(config, workspace, project_dir, catalog)
      else
        {:ok, nil}
      end
    end
  end

  defp execution_context(_manifest, _ctx, _config, _workspace, _project_dir, _catalog),
    do: {:ok, nil}

  # What a person's command outside a run may write: the workspace's write
  # rules as the config declares them, the person granting `sandbox.write`
  # unless a layer denies it.
  defp workspace_policy(config, workspace, project_dir, catalog) do
    context = %{
      agent: nil,
      depth: nil,
      grants: ["sandbox.write"],
      stage: nil,
      groups: Catalog.groups(catalog),
      workspace: workspace.layer
    }

    Policy.build(
      config,
      Ceiling.mount(config, context, ["sandbox.write"]),
      workspace,
      project_dir,
      [],
      Catalog.implementation_roots(catalog)
    )
  end

  defp module(name) do
    atom = String.to_existing_atom("Elixir." <> name)

    if Code.ensure_loaded?(atom), do: {:ok, atom}, else: {:error, {:no_module, name}}
  rescue
    ArgumentError -> {:error, {:no_module, name}}
  end

  defp stringify(event), do: Map.new(event, fn {key, value} -> {to_string(key), value} end)

  defp advance(_project, catalog, %{type: "tool", body: body} = event, _via, :hooks) do
    name = Jason.decode!(body)["name"]

    case Map.get(catalog, name) do
      %Manifest{kind: "hook", agent: agent} when not is_nil(agent) ->
        {:ok, name, [reaction_opening(event, name, agent)]}

      _not_a_calling_hook ->
        {:ok, name, []}
    end
  end

  defp advance(_project, _catalog, %{type: "tool", body: body}, _via, :actions),
    do: {:ok, Jason.decode!(body)["name"], []}

  defp advance(project, _catalog, %{type: "prompt"} = event, via, :actions) do
    with {:ok, agent} <- prompt_agent(project, event) do
      {:ok, via,
       [
         opening(event, %{
           prompt_id: event.prompt_id,
           work_id: event.work_id,
           via: via,
           agent: agent
         })
       ]}
    end
  end

  defp advance(project, _catalog, %{type: "reply"} = event, via, :actions) do
    with {:ok, openings} <- reply_openings(project, event, via), do: {:ok, via, openings}
  end

  defp advance(_project, _catalog, %{type: type} = event, via, :actions)
       when type in ["continue", "break", "cancel"],
       do: {:ok, via, sequence_openings(event, via)}

  defp advance(_project, _catalog, %{type: type} = event, via, :actions)
       when type in ["delegate", "reopen"],
       do: {:ok, via, [opening(event, %{work_id: event.work_id, via: via})]}

  defp advance(_project, _catalog, %{type: "request"} = event, via, :actions),
    do: {:ok, via, request_openings(event, via)}

  defp advance(_project, _catalog, %{type: "work"} = event, via, :actions),
    do: {:ok, via, root_openings(event, via)}

  defp advance(_project, _catalog, _event, via, _phase), do: {:ok, via, []}

  # A message to a work waiting on its children runs the work's agent by
  # name, since the work's own run opens only once the work is open again.
  defp prompt_agent(project, %{work_id: work_id} = event) do
    with {:ok, work} <- fetch_work(project, work_id) do
      case work do
        %{state: "waiting", waiting: "child", assignee: assignee} -> {:ok, assignee}
        _other -> {:ok, Jason.decode!(event.body)["agent"]}
      end
    end
  end

  defp reaction_opening(event, hook_name, agent) do
    opening(event, %{
      work_id: event.work_id,
      request_id: event.request_id,
      inbox_id: event.inbox_id,
      via: hook_name,
      agent: agent
    })
  end

  # Permanent grants reach the TOML before any run the same events open.
  defp write_grants(project, events) do
    events
    |> Enum.filter(&(&1.type == "grant"))
    |> Enum.reduce_while(:ok, fn event, :ok ->
      case write_grant(project, Jason.decode!(event.body)) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp write_grant(project, body) do
    case body["scope"] do
      "agent" ->
        Config.grant(project.config_path, {:agent, body["agent"]}, body["name"])

      "depth" ->
        Config.grant(project.config_path, {:depth, body["depth"]}, body["name"])

      "stage" ->
        Config.grant(project.config_path, {:stage, body["workflow"], body["stage"]}, body["name"])

      "workspace" ->
        Config.grant(project.config_path, {:workspace, body["workspace"]}, body["name"])

      _ ->
        :ok
    end
  end

  # The requester's work runs again when it is open once the reply and
  # the calls of its option are applied; without a work, its agent runs
  # again in the requesting run's conversation.
  defp reply_openings(project, %{request_id: id} = event, via) do
    with {:ok, request} <- Store.view(project.conn, "request", id),
         {:ok, work} <- fetch_work(project, request.work_id) do
      requester = Jason.decode!(request.requester)
      unresolved = Enum.any?(request.origins, fn {_part, origin} -> origin.status != "closed" end)

      cond do
        requester["kind"] == "human" ->
          {:ok, []}

        # An approval handed on to the next reviewer: the requester still waits.
        request.interception && request.interception.next_id ->
          {:ok, []}

        work && work.state in ~w(done cancelled) ->
          {:ok, []}

        map_size(request.origins) > 0 and not unresolved ->
          {:ok, []}

        map_size(request.origins) > 0 ->
          {:ok,
           [
             opening(event, %{
               work_id: request.work_id,
               request_id: id,
               via: via,
               agent: requester["agent"],
               conversation_id: request.conversation_id
             })
           ]}

        is_nil(work) ->
          {:ok,
           [
             opening(event, %{
               request_id: id,
               via: via,
               agent: requester["agent"],
               conversation_id: request.conversation_id
             })
           ]}

        work.state == "open" ->
          {:ok, [opening(event, %{work_id: work.id, request_id: id, via: via})]}

        # A request raised while the work waits on children: its agent runs
        # on the answer, by name, and the child wait stays.
        work.state == "waiting" and work.waiting == "child" ->
          {:ok,
           [
             opening(event, %{
               work_id: work.id,
               request_id: id,
               via: via,
               agent: requester["agent"]
             })
           ]}

        true ->
          {:ok, []}
      end
    end
  end

  defp sequence_openings(event, via) do
    case {event.type, Jason.decode!(event.body)} do
      {"continue", %{"to" => to}} when not is_nil(to) ->
        [opening(event, %{work_id: event.work_id, via: via})]

      {_type, %{"parent_id" => parent_id}} when not is_nil(parent_id) ->
        [opening(event, %{work_id: parent_id, via: via})]

      _no_next_run ->
        []
    end
  end

  defp request_openings(event, via) do
    body = Jason.decode!(event.body)

    case body["arbiter"] do
      %{"kind" => "agent", "agent" => agent} ->
        [
          opening(event, %{
            work_id: body["arbiter_work_id"],
            request_id: event.request_id,
            via: via,
            agent: agent,
            conversation_id: event.conversation_id
          })
        ]

      %{"kind" => "human"} ->
        []
    end
  end

  # The run that created the root holds the root's turn until it
  # finishes; the root's own run opens after it.
  defp root_openings(event, via) do
    case Jason.decode!(event.body) do
      %{"start" => true} ->
        [opening(event, %{work_id: event.work_id, via: via, linked_by: event.run_id})]

      _not_a_new_root ->
        []
    end
  end

  defp opening(event, fields) do
    Map.merge(fields, %{
      origin_issuer: Map.get(event, :origin_issuer),
      origin_subject: Map.get(event, :origin_subject),
      cause_id: event.id
    })
  end
end
