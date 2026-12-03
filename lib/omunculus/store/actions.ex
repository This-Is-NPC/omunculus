defmodule Omunculus.Store.Actions do
  @moduledoc """
  Write side of the store: `run/3` applies the emits from a tool's
  `out.emit` in order, inside whatever transaction the caller holds — the
  whole batch commits or nothing does. `work` creates a root
  work with the `report` as its first comment and links the run to it when
  the run has no work yet. Of its `works`, one naming an agent or a
  workflow of depth 0 — or unnamed, when depth 0 requires a workflow or
  depth 1 has no agent — is the root itself, marked to start; when each
  names an agent or a workflow of depth 1 or none, the root is held by
  the run's agent and each is delegated below it, so the root's run opens
  once they are back — only for a run whose ceiling has `delegate`:
  without it, an unnamed work is the root itself and naming an agent or a
  workflow of depth 1 is refused. When depth 0 requires no workflow and
  depth 1 requires one, a run without `delegate` opens that workflow as
  the root, unnamed or naming it, and naming an agent is refused. `work` and `delegate` may name the new
  work's `agent` or its `workflow`, as `Helpers.stage_and_assignee/4`
  allows at its depth; the work keeps its workflow, whose stages it goes
  through. `attach` records the files a run attached to its conversation,
  as `Omunculus.Attachments` kept them, in an `attach` event; outside a run
  it is refused.
  `continue`, `break`, `wait`, `reopen`, `retire`, `delegate`, `cancel` and `end` are
  dispatched to `Actions.Sequence`; `request`, `reply` and `grant` to
  `Actions.Requests`; `notify` and `inbox.read` to `Actions.Inbox`;
  `compact` and `comment.delete` to `Actions.Comments`; `memory` to `Actions.Memory`;
  `job` to `Omunculus.Jobs`.
  """

  alias Omunculus.{Artifacts, Attachments, Ceiling, Config, Id, Jobs, Participant}
  alias Omunculus.Store.Actions.{Comments, Contract, Helpers, Inbox, Memory, Requests, Sequence}
  alias Omunculus.Store.{Destination, Events, Interception, Query, View}

  @comment_targets %{"work_id" => :works, "request_id" => :requests, "inbox_id" => :inbox}

  @spec run(Omunculus.Store.Connection.t(), [map], map) :: {:ok, [map]} | {:error, term}
  def run(conn, emits, ctx) do
    Events.with_actor(conn, ctx, fn ->
      emits
      |> Enum.reduce_while({:ok, []}, fn emit, {:ok, events} ->
        case with(:ok <- Contract.validate(emit), do: dispatch(conn, emit, ctx)) do
          {:ok, result} -> {:cont, {:ok, [result | events]}}
          {:error, _reason} = error -> {:halt, error}
        end
      end)
      |> case do
        {:ok, events} ->
          {:ok, events |> Enum.reverse() |> List.flatten() |> Enum.reject(&is_nil/1)}

        error ->
          error
      end
    end)
  end

  defp dispatch(conn, %{"type" => "comment"} = emit, ctx),
    do: comment(conn, Map.get(emit, "body", %{}), ctx)

  defp dispatch(conn, %{"type" => "prompt"} = emit, ctx),
    do: prompt(conn, Map.get(emit, "body", %{}), ctx)

  defp dispatch(conn, %{"type" => "attach"} = emit, ctx),
    do: attach(conn, Map.get(emit, "body", %{}), ctx)

  defp dispatch(conn, %{"type" => "artifact"} = emit, ctx),
    do: artifact(conn, Map.get(emit, "body", %{}), ctx)

  defp dispatch(conn, %{"type" => "memory"} = emit, ctx),
    do: Memory.write(conn, Map.get(emit, "body", %{}), ctx)

  defp dispatch(conn, %{"type" => "nap"} = emit, ctx),
    do: nap(conn, Map.get(emit, "body", %{}), ctx)

  defp dispatch(conn, %{"type" => "job"} = emit, ctx),
    do: Jobs.write(conn, Map.get(emit, "body", %{}), ctx)

  defp dispatch(conn, %{"type" => "work"} = emit, ctx),
    do: work(conn, Map.get(emit, "body", %{}), ctx)

  defp dispatch(conn, %{"type" => "request"} = emit, ctx),
    do: Requests.request(conn, Map.get(emit, "body", %{}), ctx)

  defp dispatch(conn, %{"type" => "escalate"} = emit, ctx),
    do: Requests.escalate(conn, Map.get(emit, "body", %{}), ctx)

  defp dispatch(conn, %{"type" => "reply"} = emit, ctx),
    do: Requests.reply(conn, Map.get(emit, "body", %{}), ctx)

  defp dispatch(conn, %{"type" => "grant"} = emit, ctx),
    do: Requests.grant(conn, Map.get(emit, "body", %{}), ctx)

  defp dispatch(conn, %{"type" => "hold"} = emit, ctx),
    do: Interception.hold_tool(conn, Map.get(emit, "body", %{}), ctx)

  defp dispatch(conn, %{"type" => "cancel"} = emit, ctx),
    do: Sequence.cancel(conn, Map.get(emit, "body", %{}), ctx)

  defp dispatch(conn, %{"type" => "continue"}, ctx), do: Sequence.continue(conn, ctx)

  defp dispatch(conn, %{"type" => "break"} = emit, ctx),
    do: Sequence.break(conn, Map.get(emit, "body", %{}), ctx)

  defp dispatch(conn, %{"type" => "wait"} = emit, ctx),
    do: Sequence.wait(conn, Map.get(emit, "body", %{}), ctx)

  defp dispatch(conn, %{"type" => "reopen"} = emit, ctx),
    do: Sequence.reopen(conn, Map.get(emit, "body", %{}), ctx)

  defp dispatch(conn, %{"type" => "retire"} = emit, ctx),
    do: Sequence.retire(conn, Map.get(emit, "body", %{}), ctx)

  defp dispatch(conn, %{"type" => "delegate"} = emit, ctx),
    do: Sequence.delegate(conn, Map.get(emit, "body", %{}), ctx)

  defp dispatch(conn, %{"type" => "end"}, ctx), do: Sequence.end_run(conn, ctx)

  defp dispatch(conn, %{"type" => "notify"} = emit, ctx),
    do: Inbox.notify(conn, Map.get(emit, "body", %{}), ctx)

  defp dispatch(conn, %{"type" => "inbox.read"} = emit, ctx),
    do: Inbox.read(conn, Map.get(emit, "body", %{}), ctx)

  defp dispatch(conn, %{"type" => "compact"} = emit, ctx),
    do: Comments.compact(conn, Map.get(emit, "body", %{}), ctx)

  defp dispatch(conn, %{"type" => "comment.delete"} = emit, ctx),
    do: Comments.delete(conn, Map.get(emit, "body", %{}), ctx)

  defp dispatch(_conn, %{"type" => type}, _ctx), do: {:error, {:unknown_action, type}}

  defp comment(conn, body, ctx) do
    targets =
      Map.new(@comment_targets, fn {key, table} -> {table, Map.get(body, key)} end)

    with :ok <- Helpers.ensure_text(:comment, body, "body"),
         :ok <- ensure_target(targets),
         :ok <- Helpers.tag_error(:comment, Helpers.ensure_exist(conn, Map.to_list(targets))) do
      case Interception.hold(
             conn,
             ctx,
             %{"type" => "comment", "body" => body},
             fn -> comment_target(conn, ctx, targets) end
           ) do
        :pass -> write_comment(conn, body, targets, ctx)
        {:held, event} -> {:ok, event}
        {:error, _reason} = error -> error
      end
    end
  end

  # Who a comment reaches: the requester on the root work, else the work's
  # assignee; a request's arbiter; nobody for an inbox note.
  defp comment_target(conn, ctx, %{works: id}) when is_binary(id) do
    case View.view(conn, "work", id) do
      {:ok, %{parent_id: nil}} -> Destination.requester_identity(conn, ctx)
      {:ok, %{assignee: agent}} when is_binary(agent) -> Participant.agent(agent)
      _none -> nil
    end
  end

  defp comment_target(conn, _ctx, %{requests: id}) when is_binary(id) do
    case View.view(conn, "request", id) do
      {:ok, %{arbiter: arbiter}} -> Jason.decode!(arbiter)
      _none -> nil
    end
  end

  defp comment_target(_conn, _ctx, _targets), do: nil

  defp ensure_target(targets) do
    if Enum.any?(targets, fn {_table, id} -> not is_nil(id) end) do
      :ok
    else
      {:error, {:comment, :no_target}}
    end
  end

  defp write_comment(conn, body, targets, ctx) do
    comment_id = Id.new()

    with {:ok, event} <-
           Events.append(conn, %{
             type: "comment",
             comment_id: comment_id,
             run_id: ctx.run_id,
             work_id: targets.works,
             request_id: targets.requests,
             inbox_id: targets.inbox,
             body: Jason.encode!(body)
           }),
         :ok <- Helpers.insert_comment(conn, comment_id, targets, body["body"], event, ctx) do
      {:ok, event}
    end
  end

  # A message's files, each one `Omunculus.Attachments` keeps.
  defp prompt_attachments(%{"attachments" => list} = body, ctx) when list != [] do
    with {:ok, checked} <- Attachments.check(ctx.config.store, list),
         do: {:ok, Map.put(body, "attachments", checked)}
  end

  defp prompt_attachments(body, _ctx), do: {:ok, Map.delete(body, "attachments")}

  # A run's files for its conversation, as `Omunculus.Attachments` kept them.
  defp attach(conn, body, ctx) do
    case {Map.get(ctx, :run_id), body} do
      {nil, _body} ->
        {:error, {:attach, :no_run}}

      {run_id, %{"attachments" => [_ | _] = list}} ->
        with {:ok, checked} <- Attachments.check(ctx.config.store, list) do
          body = Map.put(body, "attachments", checked)

          case Interception.hold(
                 conn,
                 ctx,
                 %{"type" => "attach", "body" => body},
                 fn -> Destination.requester_identity(conn, ctx) end
               ) do
            :pass ->
              Events.append(conn, %{type: "attach", run_id: run_id, body: Jason.encode!(body)})

            {:held, event} ->
              {:ok, event}

            {:error, _reason} = error ->
              error
          end
        end

      _invalid ->
        {:error, {:attach, {:invalid, :attachments}}}
    end
  end

  # The next version of a run's artifact: its content kept by
  # `Omunculus.Artifacts`, numbered after the last of its name. Content
  # equal to the latest version makes none.
  defp artifact(conn, body, %{run_id: run_id} = ctx) when not is_nil(run_id) do
    with :ok <- Helpers.ensure_text(:artifact, body, "name"),
         :ok <- Helpers.ensure_text(:artifact, body, "kind"),
         :ok <- Helpers.ensure_text(:artifact, body, "media_type"),
         {:ok, content} <- Artifacts.content(body),
         {:ok, %{conversation_id: conversation_id}} <-
           Query.one(conn, "SELECT conversation_id FROM runs WHERE id = ?", [run_id]),
         {:ok, versions} <- View.artifacts(conn, conversation_id),
         :ok <-
           Artifacts.check(
             ctx.config.store,
             versions,
             body["name"],
             body["kind"],
             body["media_type"],
             byte_size(content),
             body["base"]
           ),
         nil <- Artifacts.unchanged(versions, body["name"], body["media_type"], content),
         {:ok, meta} <-
           Artifacts.put(
             ctx.config.store,
             body["name"],
             body["kind"],
             body["media_type"],
             content
           ) do
      record =
        meta
        |> Map.merge(%{
          "kind" => body["kind"],
          "version" => Artifacts.next(body["name"], versions),
          "tool" => Map.get(ctx, :tool)
        })
        |> put_note(body)

      Events.append(conn, %{type: "artifact", run_id: run_id, body: Jason.encode!(record)})
    else
      # Content equal to the latest version: that version stands, no event.
      %{"version" => _latest} -> {:ok, nil}
      other -> other
    end
  end

  defp artifact(_conn, _body, _ctx), do: {:error, {:artifact, :no_run}}

  defp put_note(record, %{"note" => note}) when is_binary(note), do: Map.put(record, "note", note)
  defp put_note(record, _body), do: record

  defp prompt(conn, body, ctx) do
    with :ok <- Helpers.ensure_text(:prompt, body, "message"),
         :ok <- one_line(body["subject"]),
         :ok <-
           Helpers.tag_error(:prompt, Helpers.ensure_exist(conn, [{:works, body["work_id"]}])),
         {:ok, body} <- prompt_attachments(body, ctx),
         {:ok, reopened} <- reopen_for_prompt(conn, ctx, body["work_id"]),
         {:ok, prompt_event} <- write_prompt(conn, body, ctx) do
      {:ok, List.flatten([reopened, prompt_event]) |> Enum.reject(&is_nil/1)}
    end
  end

  # A subject is one line of text.
  defp one_line(nil), do: :ok

  defp one_line(subject),
    do:
      if(String.trim(subject) != "" and not String.contains?(subject, ["\n", "\r"]),
        do: :ok,
        else: {:error, {:prompt, :subject_line}}
      )

  # A work waiting on its children keeps waiting: the message runs its
  # agent while it waits, and the last child back still wakes it. A done
  # work iterates: a root reopens at its first stage; a child reopens and
  # parks a done parent on it, never leaving a done parent with an open child.
  defp reopen_for_prompt(_conn, _ctx, nil), do: {:ok, nil}

  defp reopen_for_prompt(conn, ctx, work_id) do
    with {:ok, work} <-
           Query.one(
             conn,
             "SELECT id, parent_id, state, waiting, workflow, stage, assignee FROM works WHERE id = ?",
             [work_id]
           ) do
      case work do
        %{state: "waiting", waiting: nil, parent_id: parent_id} when not is_nil(parent_id) ->
          {:error, {:prompt, :broken_child}}

        %{state: "waiting", waiting: waiting} when waiting != "child" ->
          with :ok <- Helpers.reopen_work(conn, work_id) do
            Events.append(conn, %{
              type: "work",
              work_id: work_id,
              body: Jason.encode!(%{state: "open", reason: "reopened_by_prompt"})
            })
          end

        %{state: "done"} ->
          iterate_done_for_prompt(conn, ctx, work)

        _other ->
          {:ok, nil}
      end
    end
  end

  # A done root reopens at its first workflow stage. A done child reopens and
  # parks a done parent on it in the same transaction, so a done parent never
  # holds an open child. Reopen events count against max_reopens like any other
  # reopen of that child since the parent's last reply.
  defp iterate_done_for_prompt(conn, ctx, %{parent_id: nil} = work) do
    {stage, assignee} = first_stage(ctx.config, work)
    now = Events.now()

    with :ok <-
           Query.exec(
             conn,
             "UPDATE works SET state = 'open', waiting = NULL, waiting_for = NULL, waiting_from = NULL, stage = ?, assignee = ?, updated_at = ? WHERE id = ?",
             [stage, assignee, now, work.id]
           ) do
      Events.append(conn, %{
        type: "work",
        work_id: work.id,
        body: Jason.encode!(%{state: "open", reason: "reopened_by_prompt"})
      })
    end
  end

  defp iterate_done_for_prompt(conn, ctx, work) do
    with {:ok, parent} <- Helpers.fetch_work(conn, work.parent_id),
         :ok <- ensure_done_child_parent(:prompt, parent),
         :ok <- ensure_iterate_reopens(conn, ctx, work, parent),
         {stage, assignee} = first_stage(ctx.config, work),
         now = Events.now(),
         {:ok, event} <-
           Events.append(conn, %{
             type: "reopen",
             run_id: ctx.run_id,
             work_id: work.id,
             body: Jason.encode!(%{parent_id: work.parent_id, stage: stage, reason: "iterated"})
           }),
         :ok <-
           Query.exec(
             conn,
             "UPDATE works SET state = 'open', waiting = NULL, waiting_for = NULL, waiting_from = NULL, stage = ?, assignee = ?, updated_at = ? WHERE id = ?",
             [stage, assignee, now, work.id]
           ),
         :ok <- park_done_parent(conn, ctx, parent) do
      {:ok, event}
    end
  end

  defp first_stage(config, %{workflow: workflow} = work) when is_binary(workflow) do
    case Config.workflow(config, workflow) do
      {:ok, [step | _]} -> {step.name, step.agent}
      _other -> {work.stage, work.assignee}
    end
  end

  defp first_stage(_config, work), do: {work.stage, work.assignee}

  defp ensure_iterate_reopens(conn, ctx, work, parent) do
    max = ctx.config.max_reopens

    if is_integer(max) do
      with {:ok, %{rounds: rounds}} <-
             Query.one(
               conn,
               """
               SELECT COUNT(*) AS rounds FROM events
               WHERE type = 'reopen' AND work_id = ?
                 AND sequence > COALESCE(
                   (SELECT MAX(sequence) FROM events WHERE type = 'reply' AND work_id = ?), 0)
               """,
               [work.id, parent.id]
             ) do
        if rounds >= max, do: {:error, {:prompt, :reopen_past_limit}}, else: :ok
      end
    else
      :ok
    end
  end

  # Done-child iteration may only run when the parent can own an open child.
  # open/done parents are parked waiting-child atomically; waiting-child is
  # already parked. waiting-message/cancelled are refused.
  defp ensure_done_child_parent(_tag, %{state: state})
       when state in ["done", "open"],
       do: :ok

  defp ensure_done_child_parent(_tag, %{state: "waiting", waiting: "child"}), do: :ok

  defp ensure_done_child_parent(tag, %{state: state}),
    do: {:error, {tag, {:invalid_parent_state, state}}}

  defp park_done_parent(conn, ctx, %{state: state, id: id}) when state in ["done", "open"] do
    Query.exec(
      conn,
      "UPDATE works SET state = 'waiting', waiting = 'child', waiting_from = ?, updated_at = ? WHERE id = ?",
      [ctx.agent, Events.now(), id]
    )
  end

  defp park_done_parent(_conn, _ctx, %{state: "waiting", waiting: "child"}), do: :ok

  # A run may only message a work of its own conversation.
  defp write_prompt(conn, body, ctx) do
    with :ok <- same_conversation(conn, body["work_id"], Map.get(ctx, :run_id)),
         {:ok, body} <- addressed(conn, body, ctx),
         do: insert_prompt(conn, body, ctx)
  end

  # A message without a work goes to the agent of depth 0 it names, else to
  # the one its conversation began with, else to the project's
  # `default_agent`, else to the only one there; the event says which.
  defp addressed(_conn, %{"work_id" => work_id, "agent" => _agent}, _ctx)
       when is_binary(work_id),
       do: {:error, {:prompt, :agent_with_work}}

  defp addressed(_conn, %{"work_id" => work_id} = body, _ctx) when is_binary(work_id),
    do: {:ok, body}

  defp addressed(conn, body, ctx) do
    front = ctx.config |> Config.agents_at_depth(0) |> Enum.map(&elem(&1, 0))

    case Map.get(body, "agent") || conversation_agent(conn, Map.get(ctx, :conversation_id)) do
      nil ->
        case front do
          _any when is_binary(ctx.config.default_agent) ->
            {:ok, Map.put(body, "agent", ctx.config.default_agent)}

          [only] ->
            {:ok, Map.put(body, "agent", only)}

          [] ->
            {:error, {:prompt, {:no_agent_at_depth, 0}}}

          several ->
            {:error, {:prompt, {:agent_required, 0, several}}}
        end

      agent ->
        if agent in front,
          do: {:ok, Map.put(body, "agent", agent)},
          else: {:error, {:prompt, {:not_at_depth_0, agent}}}
    end
  end

  defp conversation_agent(conn, conversation_id) do
    case Query.one(
           conn,
           """
           SELECT agent FROM runs
           WHERE work_id IS NULL AND depth = '0' AND conversation_id IS ?
           ORDER BY started_at DESC, id DESC LIMIT 1
           """,
           [conversation_id]
         ) do
      {:ok, %{agent: agent}} -> agent
      _none -> nil
    end
  end

  defp same_conversation(_conn, nil, _run_id), do: :ok
  defp same_conversation(_conn, _work_id, nil), do: :ok

  defp same_conversation(conn, work_id, run_id) do
    case Query.one(
           conn,
           """
           SELECT 1 AS same FROM works, runs
           WHERE works.id = ? AND runs.id = ? AND works.conversation_id IS runs.conversation_id
           """,
           [work_id, run_id]
         ) do
      {:ok, %{same: 1}} -> :ok
      _other -> {:error, {:prompt, {:outside_conversation, work_id}}}
    end
  end

  defp insert_prompt(conn, body, ctx) do
    prompt_id = Id.new()

    conversation_id =
      case body["work_id"] do
        nil ->
          Map.get(ctx, :conversation_id)

        work_id ->
          case Query.one(conn, "SELECT conversation_id FROM works WHERE id = ?", [work_id]) do
            {:ok, work} -> work && work.conversation_id
            _ -> nil
          end
      end

    with :ok <-
           Query.insert(conn, :prompts, %{
             id: prompt_id,
             conversation_id: conversation_id,
             actor_issuer: Map.get(ctx, :issuer),
             actor_subject: Map.get(ctx, :subject),
             kind: "message",
             body: body["message"],
             run_id: nil,
             created_at: Events.now()
           }) do
      # A run's message is among its events, so its close opens the run it asks for.
      Events.append(conn, %{
        type: "prompt",
        run_id: Map.get(ctx, :run_id),
        prompt_id: prompt_id,
        work_id: body["work_id"],
        conversation_id: conversation_id,
        actor_issuer: Map.get(ctx, :issuer),
        actor_subject: Map.get(ctx, :subject),
        body: Jason.encode!(body)
      })
    end
  end

  defp work(conn, body, ctx) do
    with :ok <- Helpers.ensure_text(:work, body, "report"),
         {:ok, items} <- work_items(body["works"]),
         {:ok, delegates?} <- delegates?(conn, ctx.run_id) do
      cond do
        delegates? and down?(ctx.config, items) ->
          hand_down(conn, body["report"], items, ctx)

        not delegates? and Enum.any?(items, &below_without_capture?(ctx.config, &1)) ->
          {:error, {:work, :no_delegate}}

        match?([_], items) ->
          own_root(conn, body["report"], hd(items), ctx)

        true ->
          {:error, {:work, :one_root}}
      end
    end
  end

  # Handing works down is delegating: a run whose ceiling lacks delegate
  # keeps the root for itself, as a chained delegate would be refused.
  defp delegates?(_conn, nil), do: {:ok, true}

  defp delegates?(conn, run_id) do
    with {:ok, run} <- Query.one(conn, "SELECT event_id FROM runs WHERE id = ?", [run_id]),
         {:ok, start} <-
           Query.one(conn, "SELECT body FROM events WHERE id = ?", [run && run.event_id]) do
      case start && Jason.decode!(start.body)["ceiling"] do
        nil -> {:ok, true}
        ceiling -> {:ok, Ceiling.classify(ceiling, "delegate", "tool") == "have"}
      end
    end
  end

  defp children(config), do: for({name, %{depth: 1}} <- config.agents, do: name)

  defp below?(config, item),
    do:
      item["agent"] in children(config) or
        item["workflow"] in Config.workflows_at(config, 1)

  # Depth 1's required workflow is the root when the run cannot delegate:
  # naming that workflow, or none, is not a child.
  defp below_without_capture?(config, item) do
    below?(config, item) and not capture_root?(config, item)
  end

  defp capture_root?(config, item) do
    Config.workflows_for(config, 0) == [] and Config.workflows_for(config, 1) != [] and
      is_nil(item["agent"]) and
      (is_nil(item["workflow"]) or item["workflow"] in Config.workflows_for(config, 1))
  end

  # Works go to depth 1 when each names one of its agents or workflows, or
  # neither: an unnamed work goes through the workflow the depth requires or to its
  # agent. A work naming an agent or a workflow of depth 0, or any work
  # when depth 0 requires a workflow (its first stage takes the root) or
  # depth 1 has no agent, is the root itself.
  defp down?(config, items) do
    free_root? = Config.workflows_for(config, 0) == []

    unnamed_down? =
      Config.agents_at_depth(config, 1) != [] or Config.workflows_for(config, 1) != []

    free_root? and
      Enum.all?(items, fn item ->
        if item["agent"] || item["workflow"], do: below?(config, item), else: unnamed_down?
      end)
  end

  defp work_items([_ | _] = items) do
    if Enum.all?(items, &item?/1),
      do: {:ok, items},
      else: {:error, {:work, {:invalid, "works"}}}
  end

  defp work_items(_items), do: {:error, {:work, {:invalid, "works"}}}

  defp item?(item) when is_map(item) do
    Enum.all?(item, fn {key, value} ->
      key in ~w(title goal agent workflow workspace) and is_binary(value)
    end) and Enum.all?(~w(title goal), &(Map.get(item, &1, "") != ""))
  end

  defp item?(_item), do: false

  # One work for an agent of depth 0, or the depth's own, starts as the root:
  # unnamed, it is the creating run's agent's, unless a workflow's first
  # stage takes it.
  defp own_root(conn, report, item, ctx) do
    workflow = item["workflow"]
    depth = root_depth(ctx.config, item)
    free? = is_nil(workflow) and Config.workflows_for(ctx.config, depth) == []
    agent = item["agent"] || (free? && ctx.agent) || nil

    with {:ok, start} <-
           Helpers.tag_error(
             :work,
             Helpers.stage_and_assignee(ctx.config, depth, agent, workflow)
           ),
         {:ok, workspace} <-
           Helpers.tag_error(:work, Helpers.resolve_workspace(ctx.config, item["workspace"], nil)) do
      create_root(conn, Map.put(item, "report", report), ctx, start, workspace, true)
    end
  end

  # A free depth 0 whose depth below requires a workflow cannot keep the
  # root: that workflow's first stage takes it, and a named agent is
  # refused there. Naming some other workflow stays at depth 0.
  defp root_depth(config, item) do
    captured? =
      Config.workflows_for(config, 0) == [] and Config.workflows_for(config, 1) != []

    if captured? and (capture_root?(config, item) or is_binary(item["agent"])), do: 1, else: 0
  end

  # Works for agents of depth 1 go below a root the run's agent holds, which
  # does not start: its run opens once they are back.
  defp hand_down(conn, report, items, ctx) do
    held_by = if Config.workflows_for(ctx.config, 0) == [], do: Map.get(ctx, :agent)

    root = %{
      "title" => Enum.map_join(items, "; ", & &1["title"]),
      "goal" => Enum.map_join(items, "\n\n", & &1["goal"]),
      "report" => report
    }

    with {:ok, start} <-
           Helpers.tag_error(:work, Helpers.stage_and_assignee(ctx.config, 0, held_by, nil)),
         {:ok, workspace} <-
           Helpers.tag_error(:work, Helpers.resolve_workspace(ctx.config, nil, nil)),
         {:ok, event} <- create_root(conn, root, ctx, start, workspace, false) do
      items
      |> Enum.reduce_while({:ok, [event]}, fn item, {:ok, events} ->
        case Sequence.delegate(conn, item, Map.put(ctx, :work_id, event.work_id)) do
          {:ok, delegated} -> {:cont, {:ok, events ++ [delegated]}}
          {:error, _reason} = error -> {:halt, error}
        end
      end)
    end
  end

  # A root marked to start runs once the run that created it has ended.
  defp create_root(conn, body, ctx, {workflow, stage, assignee}, workspace, start) do
    work_id = Id.new()
    comment_id = Id.new()

    with {:ok, event} <-
           Events.append(conn, %{
             type: "work",
             work_id: work_id,
             run_id: ctx.run_id,
             comment_id: comment_id,
             body: Jason.encode!(Map.put(body, "start", start))
           }),
         :ok <-
           Helpers.insert_work(conn, %{
             id: work_id,
             conversation_id: event.conversation_id,
             parent_id: nil,
             workspace: workspace,
             assignee: assignee,
             workflow: workflow,
             stage: stage,
             title: body["title"],
             goal: body["goal"],
             event_id: event.id,
             at: event.at
           }),
         :ok <-
           Helpers.insert_comment(conn, comment_id, %{works: work_id}, body["report"], event, ctx),
         :ok <- link_run(conn, ctx.run_id, work_id) do
      {:ok, event}
    end
  end

  defp link_run(_conn, nil, _work_id), do: :ok

  defp link_run(conn, run_id, work_id) do
    case Query.one(conn, "SELECT work_id FROM runs WHERE id = ?", [run_id]) do
      {:ok, %{work_id: nil}} ->
        Query.exec(conn, "UPDATE runs SET work_id = ? WHERE id = ?", [work_id, run_id])

      {:ok, _row} ->
        :ok

      {:error, _reason} = error ->
        error
    end
  end

  defp nap(conn, body, ctx) do
    scope_type = body["scope_type"] || "conversation"

    with {:ok, scope_id} <- nap_scope(conn, body, ctx) do
      opts =
        %{scope_type: scope_type, scope_id: scope_id}
        |> maybe_put_nap(:config, Map.get(ctx, :config))
        |> maybe_put_nap(:source_agent, Map.get(ctx, :agent))
        |> maybe_put_nap(:execution, Map.get(ctx, :execution))

      _ = Omunculus.Summaries.Nap.enqueue(conn, opts)
      {:ok, nil}
    end
  end

  defp maybe_put_nap(opts, _key, nil), do: opts
  defp maybe_put_nap(opts, key, value), do: Map.put(opts, key, value)

  defp nap_scope(_conn, %{"scope_id" => scope_id}, _ctx)
       when is_binary(scope_id) and scope_id != "",
       do: {:ok, scope_id}

  defp nap_scope(_conn, %{"conversation_id" => conversation_id}, _ctx)
       when is_binary(conversation_id) and conversation_id != "",
       do: {:ok, conversation_id}

  defp nap_scope(conn, _body, %{run_id: run_id}) when is_binary(run_id) do
    case Query.one(conn, "SELECT conversation_id FROM runs WHERE id = ?", [run_id]) do
      {:ok, %{conversation_id: conversation_id}}
      when is_binary(conversation_id) and conversation_id != "" ->
        {:ok, conversation_id}

      _ ->
        {:error, {:nap, :no_conversation}}
    end
  end

  defp nap_scope(_conn, _body, _ctx), do: {:error, {:nap, :no_conversation}}
end
