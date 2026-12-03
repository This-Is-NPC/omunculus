defmodule Omunculus.Store.View do
  @moduledoc """
  Read side of the store. `view/3` reads one row the harness and the store
  need by id: an `event`, `work`, `run`, `request` or `prompt`. The named
  functions read the cuts a tool's views are composed from
  (`Omunculus.Tool.Views`): a work's children, parent and comments, the
  comments of a request or an inbox entry, a work's last closed run and
  the run that opened a request — each with the message that opened it and
  every event it recorded — the events of a run, the most recent run, the
  unread inbox of the project or of a work, and the pending requests
  received by a depth-0 run in its conversation. Also how
  many of a work's latest closed runs in a row lack `end`, the depth of a
  work by walking `parent_id`, whether a work descends from another, and
  replay of `events` for a project, run, work, request, inbox or
  conversation scope, the files attached in a conversation and its artifact versions. Never executes anything against the store.
  """

  alias Omunculus.Store.Query

  @comment_columns %{work: :work_id, request: :request_id, inbox: :inbox_id}

  @inbox_columns """
  id, agent, work_id, created_at,
  (SELECT body FROM comments
    WHERE comments.inbox_id = inbox.id
    ORDER BY created_at, id LIMIT 1) AS body
  """

  @closed_runs """
  FROM runs JOIN events AS start ON start.id = runs.event_id
  WHERE runs.work_id = ? AND runs.status = 'done'
  """

  # A prompt with its `subject` and, for a job's fire, its `via` and `job`, which only its event keeps.
  @prompts """
  SELECT prompts.*,
    (SELECT json_extract(events.body, '$.subject') FROM events
      WHERE events.prompt_id = prompts.id AND events.type = 'prompt') AS subject,
    (SELECT json_extract(events.body, '$.via') FROM events
      WHERE events.prompt_id = prompts.id AND events.type = 'prompt') AS via,
    (SELECT json_extract(events.body, '$.job') FROM events
      WHERE events.prompt_id = prompts.id AND events.type = 'prompt') AS job
  FROM prompts
  """

  @doc "The SQL selecting prompts with their `subject`, to which a WHERE follows."
  @spec prompts_sql() :: String.t()
  def prompts_sql, do: @prompts

  @replay_columns %{run: :run_id, work: :work_id, request: :request_id, inbox: :inbox_id}

  @spec view(Omunculus.Store.Connection.t(), String.t(), String.t()) ::
          {:ok, map | nil} | {:error, {:unknown_view, String.t()}}
  def view(conn, name, id)

  def view(conn, "event", id), do: Query.one(conn, "SELECT * FROM events WHERE id = ?", [id])
  def view(conn, "work", id), do: Query.one(conn, "SELECT * FROM works WHERE id = ?", [id])
  def view(conn, "run", id), do: Query.one(conn, "SELECT * FROM runs WHERE id = ?", [id])

  def view(conn, "request", id) do
    with {:ok, request} <-
           Query.one(
             conn,
             """
             SELECT requests.*, json_extract(requester_start.body, '$.ceiling') AS requester_ceiling, json_extract(opening.body, '$.reason') AS reason, json_extract(opening.body, '$.workflow') AS workflow, json_extract(opening.body, '$.stage') AS stage, COALESCE(opening.conversation_id, works.conversation_id, runs.conversation_id) AS conversation_id,
               (SELECT json_extract(body, '$.option') FROM events WHERE request_id = requests.id AND type = 'reply' ORDER BY sequence DESC LIMIT 1) AS answer,
               (SELECT json_extract(body, '$.body') FROM events WHERE request_id = requests.id AND type = 'reply' ORDER BY sequence DESC LIMIT 1) AS reply
             FROM requests LEFT JOIN events opening ON opening.id = requests.event_id
             LEFT JOIN works ON works.id = requests.work_id LEFT JOIN runs ON runs.id = requests.run_id
             LEFT JOIN events requester_start ON requester_start.id = runs.event_id
             WHERE requests.id = ?
             """,
             [id]
           ) do
      with {:ok, request} <- request_origins(conn, request), do: with_interception(conn, request)
    end
  end

  def view(conn, "prompt", id),
    do: Query.one(conn, @prompts <> " WHERE prompts.id = ?", [id])

  def view(_conn, name, _id), do: {:error, {:unknown_view, name}}

  @doc """
  The works of `workflows` that have ended — done, cancelled, or parked by
  a break — and have no run open.
  """
  @spec settled(Omunculus.Store.Connection.t(), [String.t()]) :: {:ok, [map]} | {:error, term}
  def settled(conn, workflows) do
    Query.all(
      conn,
      """
      SELECT * FROM works
      WHERE workflow IN (#{Enum.map_join(workflows, ", ", fn _ -> "?" end)})
        AND (state IN ('done', 'cancelled') OR (state = 'waiting' AND waiting IS NULL))
        AND NOT EXISTS (SELECT 1 FROM runs WHERE runs.work_id = works.id AND runs.status = 'open')
      """,
      workflows
    )
  end

  @doc """
  The children of a work, oldest first: only those in `states` when given,
  and, with `since_last_run`, only those changed after the work's last
  closed run finished.
  """
  @spec children(Omunculus.Store.Connection.t(), String.t(), [String.t()] | nil, boolean) ::
          {:ok, [map]}
  def children(conn, work_id, states, since_last_run) do
    {state_filter, state_params} =
      case states do
        nil -> {"", []}
        states -> {" AND state IN (#{Query.placeholders(states)})", states}
      end

    with {:ok, since} <- since(conn, work_id, since_last_run) do
      {since_filter, since_params} =
        if since, do: {" AND updated_at > ?", [since]}, else: {"", []}

      Query.all(
        conn,
        "SELECT * FROM works WHERE parent_id = ?#{state_filter}#{since_filter} ORDER BY created_at, id",
        [work_id | state_params] ++ since_params
      )
    end
  end

  defp since(_conn, _work_id, false), do: {:ok, nil}

  defp since(conn, work_id, true) do
    with {:ok, run} <-
           Query.one(
             conn,
             "SELECT runs.finished_at #{@closed_runs} ORDER BY start.sequence DESC LIMIT 1",
             [work_id]
           ) do
      {:ok, run && run.finished_at}
    end
  end

  @doc "The comments of a work, request or inbox entry, oldest first."
  @spec comments(Omunculus.Store.Connection.t(), :work | :request | :inbox, String.t()) ::
          {:ok, [map]}
  def comments(conn, target, id) do
    column = Map.fetch!(@comment_columns, target)
    Query.all(conn, "SELECT * FROM comments WHERE #{column} = ? ORDER BY created_at, id", [id])
  end

  @doc """
  What the runs caused by `event_ids`, directly or through other runs,
  gave the person, oldest first, as `%{kind, sequence, request_id, text}`:
  the model replies of runs without a work (`"reply"`, as recorded), the
  comments of those runs on a root work (`"report"`) and the requests they
  opened at an account (`"question"`, its reason).
  """
  @spec said(Omunculus.Store.Connection.t(), [String.t()]) :: {:ok, [map]}
  def said(_conn, []), do: {:ok, []}

  def said(conn, event_ids) do
    Query.all(
      conn,
      """
      WITH RECURSIVE caused(id) AS (
        SELECT id FROM runs WHERE cause_id IN (#{Query.placeholders(event_ids)})
        UNION
        SELECT runs.id FROM runs
        JOIN events ON events.id = runs.cause_id
        JOIN caused ON events.run_id = caused.id)
      SELECT 'reply' AS kind, events.sequence, NULL AS request_id, events.body AS text
      FROM events JOIN runs ON runs.id = events.run_id
      WHERE runs.id IN caused AND runs.work_id IS NULL AND events.type = 'model'
      UNION ALL
      SELECT 'report', events.sequence, NULL, comments.body
      FROM comments JOIN events ON events.id = comments.event_id
      JOIN works ON works.id = comments.work_id
      WHERE comments.run_id IN caused AND works.parent_id IS NULL
      UNION ALL
      SELECT 'question', opening.sequence, requests.id, json_extract(opening.body, '$.reason')
      FROM requests JOIN events AS opening ON opening.id = requests.event_id
      WHERE requests.run_id IN caused AND json_extract(requests.arbiter, '$.kind') = 'human'
      ORDER BY sequence
      """,
      event_ids
    )
  end

  @doc "The last closed run of a work, with its record."
  @spec last_closed_run(Omunculus.Store.Connection.t(), String.t()) :: {:ok, map | nil}
  def last_closed_run(conn, work_id) do
    with {:ok, run} <-
           Query.one(
             conn,
             "SELECT runs.* #{@closed_runs} ORDER BY start.sequence DESC LIMIT 1",
             [work_id]
           ) do
      with_record(conn, run)
    end
  end

  @doc "The closed runs of a work, oldest first, each with its record."
  @spec closed_runs(Omunculus.Store.Connection.t(), String.t()) :: {:ok, [map]}
  def closed_runs(conn, work_id) do
    with {:ok, runs} <-
           Query.all(conn, "SELECT runs.* #{@closed_runs} ORDER BY start.sequence", [work_id]),
         do: with_records(conn, runs)
  end

  @doc """
  The closed runs of a conversation that began without a work, oldest first, each
  with its record; a nil conversation is that of the calls outside one.
  """
  @spec conversation_runs(Omunculus.Store.Connection.t(), String.t() | nil) :: {:ok, [map]}
  def conversation_runs(conn, conversation_id) do
    with {:ok, runs} <-
           Query.all(
             conn,
             """
             SELECT runs.* FROM runs JOIN events AS start ON start.id = runs.event_id
             WHERE start.work_id IS NULL AND runs.conversation_id IS ? AND runs.status = 'done'
             ORDER BY start.sequence
             """,
             [conversation_id]
           ),
         do: with_records(conn, runs)
  end

  @doc "The root works of a conversation, oldest first; a nil conversation is that of the calls outside one."
  @spec conversation_roots(Omunculus.Store.Connection.t(), String.t() | nil) :: {:ok, [map]}
  def conversation_roots(conn, conversation_id) do
    Query.all(
      conn,
      "SELECT * FROM works WHERE parent_id IS NULL AND conversation_id IS ? ORDER BY created_at, id",
      [conversation_id]
    )
  end

  @doc "Conversation events and committed summaries for history search."
  @spec conversation_history(Omunculus.Store.Connection.t(), String.t() | nil) :: {:ok, [map]}
  def conversation_history(conn, conversation_id) when is_binary(conversation_id) do
    with {:ok, events} <-
           Query.all(
             conn,
             """
             SELECT e.id, e.sequence, e.type, e.conversation_id, e.work_id, e.run_id, e.body, e.at
             FROM events e
             LEFT JOIN runs r ON r.id = e.run_id
             WHERE e.conversation_id = ?
               AND COALESCE(r.via, '') != 'nap'
               AND NOT (COALESCE(e.actor_kind, '') = 'agent' AND COALESCE(e.actor_id, '') = 'memory')
             ORDER BY e.sequence
             """,
             [conversation_id]
           ),
         {:ok, summaries} <-
           Query.all(
             conn,
             """
             SELECT n.id, n.lo, n.hi, n.summary, n.created_at, n.scope_id
             FROM summary_nodes n
             JOIN summary_cursors c
               ON c.scope_type = n.scope_type AND c.scope_id = n.scope_id
             WHERE n.scope_type = 'conversation' AND n.scope_id = ? AND n.hi <= c.committed_hi
             ORDER BY n.lo, n.hi DESC, n.created_at DESC
             """,
             [conversation_id]
           ) do
      entries =
        Enum.map(events, fn e ->
          %{
            "id" => e.id,
            "kind" => e.type,
            "sequence" => e.sequence,
            "at" => e.at,
            "conversation_id" => e.conversation_id,
            "work_id" => e.work_id,
            "run_id" => e.run_id,
            "text" => e.body || ""
          }
        end) ++
          Enum.map(summaries, fn s ->
            %{
              "id" => s.id,
              "kind" => "summary",
              "sequence" => s.lo,
              "at" => s.created_at,
              "conversation_id" => s.scope_id,
              "source_range" => [s.lo, s.hi],
              "text" => s.summary || ""
            }
          end)

      {:ok, Enum.sort_by(entries, fn e -> {e["sequence"] || 0, e["at"] || ""} end)}
    end
  end

  def conversation_history(_conn, _conversation_id), do: {:ok, []}

  @doc "Committed summary nodes covering a conversation."
  @spec conversation_summaries(Omunculus.Store.Connection.t(), String.t() | nil) :: {:ok, [map]}
  def conversation_summaries(conn, conversation_id) when is_binary(conversation_id) do
    with {:ok, cursor} <- Omunculus.Store.Summaries.cursor(conn, "conversation", conversation_id) do
      case cursor do
        nil ->
          {:ok, []}

        %{committed_hi: hi} ->
          with {:ok, nodes} <-
                 Omunculus.Store.Summaries.covering(conn, "conversation", conversation_id, 1, hi) do
            {:ok, Enum.map(nodes, &summary_entry/1)}
          end
      end
    end
  end

  def conversation_summaries(_conn, _conversation_id), do: {:ok, []}

  @doc "All committed summary nodes for a conversation."
  @spec conversation_summary_nodes(Omunculus.Store.Connection.t(), String.t() | nil) ::
          {:ok, [map]}
  def conversation_summary_nodes(conn, conversation_id) when is_binary(conversation_id) do
    with {:ok, cursor} <- Omunculus.Store.Summaries.cursor(conn, "conversation", conversation_id) do
      case cursor do
        nil ->
          {:ok, []}

        %{committed_hi: hi} ->
          with {:ok, nodes} <-
                 Omunculus.Store.Summaries.committed_nodes(
                   conn,
                   "conversation",
                   conversation_id,
                   1,
                   hi
                 ) do
            {:ok, Enum.map(nodes, &summary_entry/1)}
          end
      end
    end
  end

  def conversation_summary_nodes(_conn, _conversation_id), do: {:ok, []}

  defp summary_entry(node) do
    %{
      "id" => node.id,
      "lo" => node.lo,
      "hi" => node.hi,
      "summary" => node.summary,
      "child_lo_id" => node.child_lo_id,
      "child_hi_id" => node.child_hi_id,
      "summarizer_version" => node.summarizer_version
    }
  end

  defp with_records(conn, runs) do
    Enum.reduce_while(runs, {:ok, []}, fn run, {:ok, acc} ->
      case with_record(conn, run) do
        {:ok, recorded} -> {:cont, {:ok, acc ++ [recorded]}}
        error -> {:halt, error}
      end
    end)
  end

  @doc """
  The project's last `limit` closed runs, newest first, each with its
  work's title, state, workflow and stage (nil without a work) and its
  events.
  """
  @spec recent_runs(Omunculus.Store.Connection.t(), pos_integer) :: {:ok, [map]}
  def recent_runs(conn, limit) do
    with {:ok, runs} <-
           Query.all(
             conn,
             """
             SELECT runs.*, works.title AS work_title, works.state AS work_state,
                    works.workflow AS work_workflow, works.stage AS work_stage
             FROM runs LEFT JOIN works ON works.id = runs.work_id
             WHERE runs.status = 'done'
             ORDER BY runs.started_at DESC, runs.id DESC LIMIT ?
             """,
             [limit]
           ) do
      Enum.reduce_while(runs, {:ok, []}, fn run, {:ok, acc} ->
        case replay(conn, {:run, run.id}) do
          {:ok, events} -> {:cont, {:ok, acc ++ [Map.put(run, :events, events)]}}
          error -> {:halt, error}
        end
      end)
    end
  end

  @doc "The run that opened a request, with its record."
  @spec opener_run(Omunculus.Store.Connection.t(), String.t()) :: {:ok, map | nil}
  def opener_run(conn, request_id) do
    with {:ok, run} <-
           Query.one(
             conn,
             "SELECT runs.* FROM runs JOIN requests ON requests.run_id = runs.id WHERE requests.id = ?",
             [request_id]
           ) do
      with_record(conn, run)
    end
  end

  @doc """
  The closed requests the run's agent raised in the run's conversation,
  oldest first, each with its question, the option picked and the reply,
  but for the one that opened the run, which its prompt shows under
  `## Request`.
  """
  @spec answered_requests(Omunculus.Store.Connection.t(), String.t()) :: {:ok, [map]}
  def answered_requests(conn, run_id) do
    with {:ok, run} <- view(conn, "run", run_id),
         {:ok, rows} <- answered_rows(conn, run) do
      request_views(conn, rows)
    end
  end

  defp answered_rows(_conn, nil), do: {:ok, []}

  defp answered_rows(conn, run) do
    Query.all(
      conn,
      """
      SELECT requests.id FROM requests
      JOIN events opening ON opening.id = requests.event_id
      WHERE requests.status = 'closed'
        AND opening.conversation_id IS ?
        AND json_extract(requests.requester, '$.kind') = 'agent'
        AND json_extract(requests.requester, '$.agent') = ?
        AND requests.id IS NOT ?
      ORDER BY requests.created_at, requests.id
      """,
      [run.conversation_id, run.agent, run.request_id]
    )
  end

  @doc "The most recently started run."
  @spec latest_run(Omunculus.Store.Connection.t()) :: {:ok, map | nil}
  def latest_run(conn),
    do: Query.one(conn, "SELECT * FROM runs ORDER BY started_at DESC, id DESC LIMIT 1")

  @doc "The unread inbox, of the project or of one work, each entry with its first comment."
  @spec unread_inbox(Omunculus.Store.Connection.t(), String.t() | nil) :: {:ok, [map]}
  def unread_inbox(conn, nil) do
    Query.all(conn, """
    SELECT #{@inbox_columns}
    FROM inbox
    WHERE read_at IS NULL
    ORDER BY created_at, id
    """)
  end

  def unread_inbox(conn, work_id) do
    Query.all(
      conn,
      """
      SELECT #{@inbox_columns}
      FROM inbox
      WHERE read_at IS NULL AND work_id = ?
      ORDER BY created_at, id
      """,
      [work_id]
    )
  end

  @doc """
  Pending requests addressed to the run's agent, grouped by conversation: those
  of the run's conversation at depth 0, and, at any depth, those whose arbiter
  run opens on the run's work or one below it, but for the one that opened the
  run, which its prompt shows under `## Request`.
  """
  @spec received_inbox(Omunculus.Store.Connection.t(), String.t()) :: {:ok, [map]}
  def received_inbox(conn, run_id) do
    Query.transaction(conn, fn ->
      with {:ok, run} <- view(conn, "run", run_id),
           {:ok, rows} <- received_rows(conn, run),
           {:ok, requests} <- request_views(conn, rows) do
        {:ok,
         requests
         |> Enum.group_by(& &1.conversation_id)
         |> Enum.map(fn {conversation_id, requests} ->
           %{conversation_id: conversation_id, requests: requests}
         end)
         |> Enum.sort_by(&hd(&1.requests).created_at)}
      end
    end)
  end

  defp received_rows(_conn, nil), do: {:ok, []}

  defp received_rows(conn, run) do
    Query.all(
      conn,
      """
      WITH RECURSIVE reach(id) AS (
        SELECT ? WHERE ? IS NOT NULL
        UNION
        SELECT works.id FROM works JOIN reach ON works.parent_id = reach.id)
      SELECT requests.id FROM requests
      JOIN events opening ON opening.id = requests.event_id
      WHERE requests.status = 'pending'
        AND json_extract(requests.arbiter, '$.kind') = 'agent'
        AND json_extract(requests.arbiter, '$.agent') = ?
        AND ((? = '0' AND opening.conversation_id = ?)
          OR (json_extract(opening.body, '$.arbiter_work_id') IN (SELECT id FROM reach)
              AND requests.id IS NOT ?))
      ORDER BY requests.created_at, requests.id
      """,
      [run.work_id, run.work_id, run.agent, run.depth, run.conversation_id, run.request_id]
    )
  end

  @doc "Hydrates request rows with their canonical question, historical context and linked origins."
  @spec request_views(Omunculus.Store.Connection.t(), [map]) :: {:ok, [map]} | {:error, term}
  def request_views(conn, rows) do
    Enum.reduce_while(rows, {:ok, []}, fn row, {:ok, requests} ->
      case view(conn, "request", row.id) do
        {:ok, request} -> {:cont, {:ok, [request | requests]}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, requests} -> {:ok, Enum.reverse(requests)}
      error -> error
    end
  end

  @spec work_depth(Omunculus.Store.Connection.t(), map) :: non_neg_integer
  def work_depth(_conn, %{parent_id: nil}), do: 0

  def work_depth(conn, %{parent_id: parent_id}) do
    {:ok, parent} = Query.one(conn, "SELECT * FROM works WHERE id = ?", [parent_id])
    1 + work_depth(conn, parent)
  end

  @doc "Whether `work_id` is below `ancestor_id`, at any depth."
  @spec descends?(Omunculus.Store.Connection.t(), String.t(), String.t()) :: boolean
  def descends?(conn, work_id, ancestor_id) do
    case Query.one(conn, "SELECT parent_id FROM works WHERE id = ?", [work_id]) do
      {:ok, %{parent_id: ^ancestor_id}} -> true
      {:ok, %{parent_id: nil}} -> false
      {:ok, %{parent_id: parent_id}} -> descends?(conn, parent_id, ancestor_id)
      {:ok, nil} -> false
    end
  end

  @doc "The number of the most recent closed runs of a work, in a row, without `end`."
  @spec unended_runs(Omunculus.Store.Connection.t(), String.t()) :: non_neg_integer
  def unended_runs(conn, work_id) do
    {:ok, runs} =
      Query.all(
        conn,
        """
        SELECT EXISTS (SELECT 1 FROM events
          WHERE events.run_id = runs.id AND events.type = 'end') AS ended
        #{@closed_runs}
        ORDER BY start.sequence DESC
        """,
        [work_id]
      )

    Enum.count(Enum.take_while(runs, &(&1.ended == 0)))
  end

  @doc """
  The files attached in a conversation, oldest first: each as the `prompt` or
  `attach` event that carries it describes it, with that event's `event_id`,
  its `at` and `by`, the agent that attached it or `person`.
  """
  @spec attachments(Omunculus.Store.Connection.t(), String.t()) :: {:ok, [map]}
  def attachments(conn, conversation_id) do
    carried(conn, conversation_id, "'prompt', 'reply', 'attach'", fn body, _event ->
      Map.fetch!(body, "attachments")
    end)
  end

  @doc """
  The artifact versions of a conversation, oldest first: each as its
  `artifact` event describes it, with that event's `event_id`, its `at`,
  `by` and the `work_id` of the work that made it. Runs without a
  conversation, as the CLI starts them, share the set under `nil`.
  """
  @spec artifacts(Omunculus.Store.Connection.t(), String.t() | nil) :: {:ok, [map]}
  def artifacts(conn, conversation_id),
    do:
      carried(conn, conversation_id, "'artifact'", fn body, event ->
        [Map.put(body, "work_id", event.work_id)]
      end)

  defp carried(conn, conversation_id, types, files) do
    with {:ok, events} <-
           Query.all(
             conn,
             """
             SELECT id, at, work_id, actor_kind, actor_id, body FROM events
             WHERE conversation_id IS ? AND type IN (#{types})
               AND (type = 'artifact' OR json_extract(body, '$.attachments') IS NOT NULL)
             ORDER BY sequence
             """,
             [conversation_id]
           ) do
      {:ok,
       Enum.flat_map(events, fn event ->
         by = if event.actor_kind == "agent", do: event.actor_id, else: "person"

         event.body
         |> Jason.decode!()
         |> files.(event)
         |> Enum.map(&Map.merge(&1, %{"event_id" => event.id, "at" => event.at, "by" => by}))
       end)}
    end
  end

  @spec replay(
          Omunculus.Store.Connection.t(),
          :project | {:run | :work | :request | :inbox | :conversation, String.t()}
        ) ::
          {:ok, [map]}
  def replay(conn, scope) do
    {where, params} = replay_filter(scope)
    Query.all(conn, "SELECT * FROM events#{where} ORDER BY sequence", params)
  end

  defp replay_filter(:project), do: {"", []}

  defp replay_filter({:conversation, id}), do: {" WHERE conversation_id = ?", [id]}

  defp replay_filter({:work, id}) do
    {" WHERE work_id = ? OR (work_id IS NULL AND run_id IN (SELECT id FROM runs WHERE work_id = ?))",
     [id, id]}
  end

  defp replay_filter({scope, id}) do
    column = Map.fetch!(@replay_columns, scope)
    {" WHERE #{column} = ?", [id]}
  end

  defp with_record(_conn, nil), do: {:ok, nil}

  defp with_record(conn, run) do
    with {:ok, message} <-
           Query.one(conn, @prompts <> " WHERE prompts.run_id = ? AND prompts.kind = 'message'", [
             run.id
           ]),
         {:ok, assembled} <-
           Query.one(conn, "SELECT * FROM prompts WHERE id = ?", [run.prompt_id]),
         {:ok, events} <- replay(conn, {:run, run.id}) do
      {:ok,
       Map.merge(run, %{
         message: message,
         assembled: assembled && assembled.body,
         events: events
       })}
    end
  end

  defp with_interception(_conn, nil), do: {:ok, nil}

  defp with_interception(conn, request) do
    with {:ok, review} <-
           Query.one(conn, "SELECT * FROM interceptions WHERE request_id = ?", [request.id]) do
      with {:ok, review} <- place(conn, review && decode_interception(review)),
           do: {:ok, Map.put(request, :interception, review)}
    end
  end

  # Where the actor stands: its work's depth, and the work above it.
  defp place(_conn, nil), do: {:ok, nil}

  defp place(conn, %{actor: %{work_id: work_id}} = review) when is_binary(work_id) do
    with {:ok, work} <- Query.one(conn, "SELECT * FROM works WHERE id = ?", [work_id]),
         {:ok, parent} <-
           Query.one(conn, "SELECT assignee, title FROM works WHERE id = ?", [
             work && work.parent_id
           ]) do
      {:ok,
       Map.merge(review, %{
         level: if(work, do: work_depth(conn, work), else: 0),
         under: parent && %{agent: parent.assignee, title: parent.title}
       })}
    end
  end

  defp place(_conn, review), do: {:ok, Map.merge(review, %{level: 0, under: nil})}

  defp decode_interception(review) do
    %{
      rule: review.rule,
      action: review.action,
      summary: review.summary,
      target: review.target && Jason.decode!(review.target),
      reviewers: Jason.decode!(review.reviewers),
      step: review.step,
      passed: Jason.decode!(review.passed),
      actor:
        review.actor
        |> Jason.decode!()
        |> Map.new(fn {k, v} -> {String.to_existing_atom(k), v} end),
      emit: Jason.decode!(review.emit),
      next_id: review.next_id
    }
  end

  defp request_origins(_conn, nil), do: {:ok, nil}

  defp request_origins(conn, request) do
    with {:ok, links} <-
           Query.all(
             conn,
             "SELECT origin_id, part FROM request_escalations WHERE escalated_id = ? ORDER BY part",
             [request.id]
           ) do
      Enum.reduce_while(links, {:ok, Map.put(request, :origins, %{})}, fn link, {:ok, upstream} ->
        case view(conn, "request", link.origin_id) do
          {:ok, origin} ->
            {:cont, {:ok, Map.update!(upstream, :origins, &Map.put(&1, link.part, origin))}}

          error ->
            {:halt, error}
        end
      end)
    end
  end
end
