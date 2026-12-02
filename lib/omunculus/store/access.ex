defmodule Omunculus.Store.Access do
  @moduledoc """
  Authorizes human operations against project and conversation memberships.
  Roles and their capabilities are resolved from the project's TOML.
  """

  alias Omunculus.{Config, Id, Project}
  alias Omunculus.Store
  alias Omunculus.Store.{Events, Query}

  @type principal :: %{issuer: String.t(), subject: String.t()}

  @spec check(Project.t(), principal, String.t(), String.t() | nil) ::
          :ok | {:error, term}
  def check(project, principal, capability, conversation_id \\ nil) do
    with {:ok, config} <- Config.load(project.config_path) do
      check(project.conn, config.access, principal, capability, conversation_id)
    end
  end

  @spec check(Omunculus.Store.Connection.t(), map | nil, principal, String.t(), String.t() | nil) ::
          :ok | {:error, term}
  def check(_conn, nil, %{issuer: "local"}, _capability, _conversation_id), do: :ok
  def check(_conn, nil, _principal, _capability, _conversation_id), do: {:error, :forbidden}

  def check(conn, access, principal, capability, conversation_id) do
    with {:ok, project_role} <- project_role(conn, principal),
         {:ok, conversation_role} <- conversation_role(conn, conversation_id, principal) do
      roles = [project_role, conversation_role]

      if Enum.any?(roles, &grants?(access, &1, capability)) do
        :ok
      else
        {:error, :forbidden}
      end
    end
  end

  @doc "The capabilities `principal`'s project role grants, in the order the role lists them."
  @spec capabilities(Project.t(), principal) :: {:ok, [String.t()]} | {:error, term}
  def capabilities(project, principal) do
    with {:ok, config} <- Config.load(project.config_path),
         {:ok, role} <- project_role(project.conn, principal) do
      case config.access && Map.get(config.access.roles, role) do
        %{capabilities: capabilities} -> {:ok, capabilities}
        _ -> {:ok, []}
      end
    end
  end

  @spec conversation_for(Project.t(), :work | :run | :request | :inbox | :prompt, String.t()) ::
          {:ok, String.t()} | {:error, term}
  def conversation_for(project, type, id) do
    sql =
      case type do
        :work ->
          "SELECT conversation_id FROM works WHERE id = ?"

        :run ->
          "SELECT conversation_id FROM runs WHERE id = ?"

        :prompt ->
          "SELECT conversation_id FROM prompts WHERE id = ?"

        :request ->
          "SELECT COALESCE(opening.conversation_id, works.conversation_id, runs.conversation_id) AS conversation_id FROM requests LEFT JOIN events opening ON opening.id = requests.event_id LEFT JOIN works ON works.id = requests.work_id LEFT JOIN runs ON runs.id = requests.run_id WHERE requests.id = ?"

        :inbox ->
          "SELECT COALESCE(works.conversation_id, runs.conversation_id) AS conversation_id FROM inbox LEFT JOIN works ON works.id = inbox.work_id LEFT JOIN runs ON runs.id = inbox.run_id WHERE inbox.id = ?"
      end

    case Query.one(project.conn, sql, [id]) do
      {:ok, %{conversation_id: conversation_id}} ->
        {:ok, conversation_id}

      {:ok, _} ->
        {:error, :not_found}

      error ->
        error
    end
  end

  @spec conversation(Project.t(), principal, String.t()) :: {:ok, map} | {:error, term}
  def conversation(project, principal, id) do
    with :ok <- check(project, principal, "conversation.read", id),
         {:ok, row} <- Query.one(project.conn, "SELECT * FROM conversations WHERE id = ?", [id]),
         true <- not is_nil(row),
         {:ok, [row]} <- named_by_job(project.conn, [row]) do
      {:ok, row}
    else
      false -> {:error, :not_found}
      {:error, :forbidden} -> {:error, :not_found}
      error -> error
    end
  end

  @doc """
  Whether `principal` sees the project: it may read its conversations, or
  is a member of one it may read.
  """
  @spec visible?(Project.t(), principal) :: {:ok, boolean} | {:error, term}
  def visible?(project, principal) do
    with {:ok, config} <- Config.load(project.config_path) do
      case check(project.conn, config.access, principal, "conversation.read", nil) do
        :ok ->
          {:ok, true}

        {:error, :forbidden} ->
          with {:ok, rows} <- conversations(project, principal), do: {:ok, rows != []}

        error ->
          error
      end
    end
  end

  @spec conversations(Project.t(), principal) :: {:ok, [map]} | {:error, term}
  def conversations(project, principal) do
    with {:ok, rows} <- readable_conversations(project, principal),
         do: named_by_job(project.conn, rows)
  end

  # Marks each conversation a job's fire opened with the job's name.
  defp named_by_job(conn, rows) do
    with {:ok, names} <- Omunculus.Jobs.fire_conversations(conn),
         do: {:ok, Enum.map(rows, &Map.put(&1, :job, names[&1.id]))}
  end

  defp readable_conversations(project, principal) do
    with {:ok, config} <- Config.load(project.config_path) do
      case check(project.conn, config.access, principal, "conversation.read", nil) do
        :ok ->
          Query.all(project.conn, "SELECT * FROM conversations ORDER BY created_at, id")

        {:error, :forbidden} ->
          with {:ok, rows} <-
                 Query.all(
                   project.conn,
                   "SELECT conversations.* FROM conversations JOIN conversation_members ON conversation_members.conversation_id = conversations.id WHERE conversation_members.issuer = ? AND conversation_members.subject = ? ORDER BY conversations.created_at, conversations.id",
                   [principal.issuer, principal.subject]
                 ) do
            {:ok,
             Enum.filter(rows, fn row ->
               check(project.conn, config.access, principal, "conversation.read", row.id) == :ok
             end)}
          end

        error ->
          error
      end
    end
  end

  @spec events(Project.t(), principal, String.t(), non_neg_integer) ::
          {:ok, [map]} | {:error, term}
  def events(project, principal, id, after_cursor) do
    with {:ok, _conversation} <- conversation(project, principal, id) do
      Query.all(
        project.conn,
        "SELECT * FROM events WHERE conversation_id = ? AND sequence > ? ORDER BY sequence LIMIT 500",
        [id, after_cursor]
      )
    end
  end

  @doc """
  The events after `after_cursor` of every conversation `principal` may
  read, up to 500 in sequence order, with the ids of those conversations.
  """
  @spec project_events(Project.t(), principal, non_neg_integer) ::
          {:ok, [String.t()], [map]} | {:error, term}
  def project_events(project, principal, after_cursor) do
    with {:ok, ids} <- readable(project, principal),
         {:ok, config} <- Config.load(project.config_path),
         {:ok, job_conversations} <- job_conversations(project.conn),
         do:
           collect_project_events(
             project,
             config,
             principal,
             ids,
             job_conversations,
             after_cursor,
             []
           )
  end

  defp collect_project_events(project, config, principal, ids, job_conversations, cursor, acc) do
    limit = 500 - length(acc)

    with {:ok, rows} <-
           Query.all(
             project.conn,
             """
             SELECT * FROM events
             WHERE sequence > ?1
               AND (conversation_id IN (SELECT value FROM json_each(?2)) OR type IN ('job', 'job_fire'))
             ORDER BY sequence LIMIT ?3
             """,
             [cursor, Jason.encode!(ids), limit]
           ) do
      authorized =
        Enum.filter(rows, &project_event?(project, config, principal, ids, job_conversations, &1))

      acc = acc ++ authorized

      cond do
        acc != [] and length(acc) >= 500 ->
          {:ok, ids, Enum.take(acc, 500)}

        rows == [] ->
          {:ok, ids, acc}

        true ->
          collect_project_events(
            project,
            config,
            principal,
            ids,
            job_conversations,
            List.last(rows).sequence,
            acc
          )
      end
    end
  end

  defp project_event?(
         _project,
         _config,
         _principal,
         ids,
         _job_conversations,
         %{type: type} = event
       )
       when type not in ["job", "job_fire"] do
    event.conversation_id in ids
  end

  defp project_event?(project, config, principal, ids, job_conversations, %{type: type} = event)
       when type in ["job", "job_fire"] do
    case Jason.decode(event.body) do
      {:ok, body} ->
        with {:ok, conversation_id} <- Map.fetch(job_conversations, body["id"]),
             true <-
               check(project.conn, config.access, principal, "job.read", conversation_id) == :ok,
             true <- readable_event_refs?(body, type, ids) do
          true
        else
          _ -> false
        end

      _ ->
        false
    end
  end

  # Job events carry conversation ids in their body; a principal must be able to
  # read every referenced conversation to receive the frame.
  defp readable_event_refs?(body, "job", ids) do
    refs =
      [body["conversation_id"]]
      |> maybe_add_ref(body["fields"])
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    Enum.all?(refs, &(&1 in ids))
  end

  defp readable_event_refs?(body, "job_fire", ids) do
    case body["conversation_id"] do
      nil -> true
      conversation_id -> conversation_id in ids
    end
  end

  defp maybe_add_ref(refs, %{"conversation_id" => conversation_id}), do: refs ++ [conversation_id]
  defp maybe_add_ref(refs, _), do: refs

  # Job conversation ids are stable; `conversation_id = nil` means the job is
  # project-wide and job.read is checked at project scope.
  defp job_conversations(conn) do
    with {:ok, rows} <-
           Query.all(
             conn,
             "SELECT id, body FROM events WHERE type = 'job' ORDER BY sequence"
           ) do
      {:ok,
       rows
       |> Enum.reduce(%{}, fn %{id: _event_id, body: body}, jobs ->
         case Jason.decode(body) do
           {:ok, %{"op" => "create", "id" => id} = decoded} ->
             Map.put(jobs, id, decoded["conversation_id"])

           {:ok, %{"op" => "change", "id" => id, "fields" => fields}} when is_map(fields) ->
             if Map.has_key?(fields, "conversation_id") do
               Map.put(jobs, id, fields["conversation_id"])
             else
               jobs
             end

           _ ->
             jobs
         end
       end)}
    end
  end

  @doc "The read mark `principal` holds on `conversation_id`."
  @spec read_mark(Project.t(), principal, String.t()) :: {:ok, map | nil} | {:error, term}
  def read_mark(project, principal, conversation_id) do
    with {:ok, _conversation} <- conversation(project, principal, conversation_id) do
      Store.read_mark(project.conn, conversation_id, principal)
    end
  end

  @doc "The read marks `principal` holds on conversations they may read."
  @spec read_marks(Project.t(), principal) :: {:ok, [map]} | {:error, term}
  def read_marks(project, principal) do
    with {:ok, ids} <- readable(project, principal) do
      Store.read_marks(project.conn, ids, principal)
    end
  end

  @doc """
  Sets `principal`'s read mark on `conversation_id`. The write is plain SQL and
  does not append events or publish `:events`.
  """
  @spec put_read_mark(Project.t(), principal, String.t(), non_neg_integer, String.t() | nil) ::
          {:ok, map} | {:error, term}
  def put_read_mark(project, principal, conversation_id, read_sequence, read_event_id \\ nil) do
    with {:ok, _conversation} <- conversation(project, principal, conversation_id),
         true <- is_integer(read_sequence) and read_sequence >= 0,
         true <- is_nil(read_event_id) or is_binary(read_event_id) do
      Store.put_read_mark(project.conn, conversation_id, principal, read_sequence, read_event_id)
    else
      false -> {:error, :invalid}
      error -> error
    end
  end

  @doc """
  The works of every conversation `principal` may read, oldest first; with
  `state`, those in it alone.
  """
  @spec works(Project.t(), principal, String.t() | nil) :: {:ok, [map]} | {:error, term}
  def works(project, principal, state) do
    with {:ok, ids} <- readable(project, principal) do
      Query.all(
        project.conn,
        "SELECT * FROM works WHERE conversation_id IN (SELECT value FROM json_each(?)) AND (?2 IS NULL OR state = ?2) ORDER BY created_at, id",
        [Jason.encode!(ids), state]
      )
    end
  end

  @doc "The runs of every conversation `principal` may read, oldest first."
  @spec runs(Project.t(), principal) :: {:ok, [map]} | {:error, term}
  def runs(project, principal) do
    with {:ok, ids} <- readable(project, principal) do
      Query.all(
        project.conn,
        "SELECT * FROM runs WHERE conversation_id IN (SELECT value FROM json_each(?)) ORDER BY started_at, id",
        [Jason.encode!(ids)]
      )
    end
  end

  @doc "The requests of every conversation `principal` may read, oldest first."
  @spec requests(Project.t(), principal) :: {:ok, [map]} | {:error, term}
  def requests(project, principal) do
    with {:ok, ids} <- readable(project, principal),
         {:ok, rows} <-
           Query.all(
             project.conn,
             """
             SELECT requests.* FROM requests
             LEFT JOIN events opening ON opening.id = requests.event_id
             LEFT JOIN works ON works.id = requests.work_id
             LEFT JOIN runs ON runs.id = requests.run_id
             WHERE COALESCE(opening.conversation_id, works.conversation_id, runs.conversation_id) IN (SELECT value FROM json_each(?1))
             ORDER BY requests.created_at, requests.id
             """,
             [Jason.encode!(ids)]
           ) do
      Omunculus.Store.View.request_views(project.conn, rows)
    end
  end

  @doc "The artifacts of every conversation `principal` may read, oldest first."
  @spec project_artifacts(Project.t(), principal) :: {:ok, [map]} | {:error, term}
  def project_artifacts(project, principal) do
    with {:ok, ids} <- readable(project, principal) do
      Enum.reduce_while(ids, {:ok, []}, fn id, {:ok, acc} ->
        case Store.artifacts(project.conn, id) do
          {:ok, versions} ->
            {:cont, {:ok, acc ++ Enum.map(versions, &Map.put(&1, "conversation_id", id))}}

          error ->
            {:halt, error}
        end
      end)
    end
  end

  @doc "The ids of conversations `principal` may read."
  @spec readable(Project.t(), principal) :: {:ok, [String.t()]} | {:error, term}
  def readable(project, principal) do
    with {:ok, rows} <- conversations(project, principal), do: {:ok, Enum.map(rows, & &1.id)}
  end

  @list_sql %{
    works: "SELECT * FROM works WHERE conversation_id = ? ORDER BY created_at, id",
    runs: "SELECT * FROM runs WHERE conversation_id = ? ORDER BY started_at, id",
    prompts:
      Omunculus.Store.View.prompts_sql() <>
        " WHERE prompts.conversation_id = ? ORDER BY prompts.created_at, prompts.id",
    requests:
      "SELECT requests.* FROM requests LEFT JOIN events opening ON opening.id = requests.event_id LEFT JOIN works ON works.id = requests.work_id LEFT JOIN runs ON runs.id = requests.run_id WHERE COALESCE(opening.conversation_id, works.conversation_id, runs.conversation_id) = ? ORDER BY requests.created_at, requests.id",
    inbox:
      "SELECT inbox.* FROM inbox LEFT JOIN works ON works.id = inbox.work_id LEFT JOIN runs ON runs.id = inbox.run_id WHERE COALESCE(works.conversation_id, runs.conversation_id) = ? ORDER BY inbox.created_at, inbox.id"
  }

  @spec list(Project.t(), principal, String.t(), atom) :: {:ok, [map]} | {:error, term}
  def list(project, principal, conversation_id, kind) when is_map_key(@list_sql, kind) do
    with {:ok, _conversation} <- conversation(project, principal, conversation_id) do
      read_items(project.conn, kind, Map.fetch!(@list_sql, kind), conversation_id)
    end
  end

  @spec snapshot(Project.t(), principal, String.t()) :: {:ok, map} | {:error, term}
  def snapshot(project, principal, conversation_id) do
    Query.transaction(project.conn, fn ->
      with {:ok, conversation} <- conversation(project, principal, conversation_id),
           {:ok, items} <- snapshot_items(project, conversation_id),
           {:ok, %{cursor: cursor}} <-
             Query.one(
               project.conn,
               "SELECT COALESCE(MAX(sequence), 0) AS cursor FROM events WHERE conversation_id = ?",
               [conversation_id]
             ) do
        {:ok, %{conversation: conversation, items: items, cursor: cursor}}
      end
    end)
  end

  defp snapshot_items(project, conversation_id) do
    Enum.reduce_while(@list_sql, {:ok, %{}}, fn {kind, sql}, {:ok, acc} ->
      case read_items(project.conn, kind, sql, conversation_id) do
        {:ok, rows} -> {:cont, {:ok, Map.put(acc, kind, rows)}}
        error -> {:halt, error}
      end
    end)
  end

  defp read_items(conn, kind, sql, conversation_id) do
    with {:ok, rows} <- Query.all(conn, sql, [conversation_id]) do
      if kind == :requests do
        Omunculus.Store.View.request_views(conn, rows)
      else
        {:ok, rows}
      end
    end
  end

  @spec receipt(Project.t(), principal, String.t()) :: {:ok, map | nil} | {:error, term}
  def receipt(project, principal, command_id) do
    Query.one(
      project.conn,
      "SELECT operation, result FROM command_receipts WHERE issuer = ? AND subject = ? AND command_id = ?",
      [principal.issuer, principal.subject, command_id]
    )
  end

  @doc """
  The tool calls a reply would run: those of the option it picks and, by
  part, of the options picked on the requests linked to it.
  """
  @spec reply_calls(Project.t(), String.t(), map) :: {:ok, [map]} | {:error, term}
  def reply_calls(project, request_id, answer) do
    with {:ok, request} <- Omunculus.Store.View.view(project.conn, "request", request_id) do
      {:ok, if(request, do: chosen_calls(request, answer), else: [])}
    end
  end

  @spec reply_needs_project_config?(Project.t(), String.t(), map) ::
          {:ok, boolean} | {:error, term}
  def reply_needs_project_config?(project, request_id, answer) do
    with {:ok, calls} <- reply_calls(project, request_id, answer) do
      {:ok,
       Enum.any?(calls, &(&1["name"] == "grant" and not is_nil(get_in(&1, ["args", "scope"]))))}
    end
  end

  defp chosen_calls(request, answer) do
    parts = if is_map(answer["parts"]), do: answer["parts"], else: %{}
    own = Jason.decode!(request.options)[answer["option"]] || []

    own ++
      Enum.flat_map(parts, fn {part, value} ->
        if is_map(value) and Map.has_key?(request.origins, part),
          do: chosen_calls(request.origins[part], value),
          else: []
      end)
  end

  @doc """
  The jobs `principal` may read, oldest first: those with `job.read` where
  the job's conversation is, or the project for a job with none, so whoever
  reads a conversation can read its jobs.
  """
  @spec jobs(Project.t(), principal) :: {:ok, [map]} | {:error, term}
  def jobs(project, principal) do
    with {:ok, config} <- Config.load(project.config_path),
         {:ok, jobs} <- Omunculus.Jobs.list(project.conn) do
      {:ok, Enum.filter(jobs, &readable?(project, config, principal, &1))}
    end
  end

  @doc "The job `ref`, when `principal` may read it."
  @spec job(Project.t(), principal, String.t()) :: {:ok, map} | {:error, term}
  def job(project, principal, ref) do
    with {:ok, config} <- Config.load(project.config_path),
         {:ok, job} <- Omunculus.Jobs.get(project.conn, ref),
         true <- readable?(project, config, principal, job) do
      {:ok, job}
    else
      false -> {:error, :not_found}
      {:error, {:jobs, {:unknown, _ref}}} -> {:error, :not_found}
      error -> error
    end
  end

  @doc "The newest `limit` events of the job `ref` (all without it), when `principal` may read it."
  @spec job_history(Project.t(), principal, String.t(), pos_integer | nil) ::
          {:ok, [map]} | {:error, term}
  def job_history(project, principal, ref, limit) do
    with {:ok, job} <- job(project, principal, ref),
         do: Omunculus.Jobs.history(project.conn, job["id"], limit)
  end

  @doc "The thread of the job `ref` (`Omunculus.Jobs.messages/2`), when `principal` may read the job."
  @spec job_messages(Project.t(), principal, String.t()) :: {:ok, [map]} | {:error, term}
  def job_messages(project, principal, ref) do
    with {:ok, job} <- job(project, principal, ref),
         do: Omunculus.Jobs.messages(project.conn, job["id"])
  end

  @doc """
  The messages of every job that delivers to `principal` as its owner, newest
  first: the Inbox of a mailbox, one thread per job, each message with its
  job's name as `sender`.
  """
  @spec owner_messages(Project.t(), principal) :: {:ok, [map]} | {:error, term}
  def owner_messages(project, principal) do
    owner = Omunculus.Participant.human(principal.issuer, principal.subject)

    with {:ok, jobs} <- jobs(project, principal) do
      jobs
      |> Enum.filter(&(&1["delivery"] == "owner_inbox" and &1["owner"] == owner))
      |> Enum.reduce_while({:ok, []}, fn job, {:ok, acc} ->
        case Omunculus.Jobs.messages(project.conn, job["id"]) do
          {:ok, messages} -> {:cont, {:ok, acc ++ messages}}
          error -> {:halt, error}
        end
      end)
      |> case do
        {:ok, messages} -> {:ok, Enum.sort_by(messages, & &1["at"], :desc)}
        error -> error
      end
    end
  end

  defp readable?(project, config, principal, job),
    do: check(project.conn, config.access, principal, "job.read", job["conversation_id"]) == :ok

  @spec create_conversation(Project.t(), principal, String.t() | nil) ::
          {:ok, map} | {:error, term}
  def create_conversation(project, principal, command_id \\ nil) do
    with {:ok, config} <- Config.load(project.config_path),
         access when is_map(access) <- config.access do
      Query.transaction(project.conn, fn ->
        with :ok <- check(project.conn, access, principal, "conversation.create", nil),
             {:ok, prior} <- create_receipt(project, principal, command_id) do
          case prior do
            nil ->
              insert_conversation(project, access, principal, command_id)

            %{operation: "conversation.create", result: result} ->
              data = Jason.decode!(result)
              {:ok, %{id: data["id"], cursor: data["cursor"]}}

            _ ->
              {:error, :command_id_conflict}
          end
        end
      end)
    else
      _ -> {:error, :access_disabled}
    end
  end

  defp create_receipt(_project, _principal, nil), do: {:ok, nil}
  defp create_receipt(project, principal, id), do: receipt(project, principal, id)

  defp insert_conversation(project, access, principal, command_id) do
    id = Id.new()
    at = Events.now()

    with :ok <-
           Query.insert(project.conn, :conversations, %{
             id: id,
             created_issuer: principal.issuer,
             created_subject: principal.subject,
             created_at: at
           }),
         :ok <-
           insert_member(project.conn, :conversation_members, principal,
             conversation_id: id,
             role: access.creator_role,
             at: at
           ),
         {:ok, event} <-
           Events.append(project.conn, %{
             type: "conversation",
             actor_kind: "human",
             conversation_id: id,
             actor_issuer: principal.issuer,
             actor_subject: principal.subject,
             body: "{}"
           }),
         result = %{id: id, cursor: event.sequence},
         :ok <- record_create_receipt(project, principal, command_id, result) do
      {:ok, result}
    end
  end

  defp record_create_receipt(_project, _principal, nil, _result), do: :ok

  defp record_create_receipt(project, principal, id, result) do
    Query.insert(project.conn, :command_receipts, %{
      issuer: principal.issuer,
      subject: principal.subject,
      command_id: id,
      operation: "conversation.create",
      result: Jason.encode!(result),
      created_at: Events.now()
    })
  end

  @spec bootstrap(Project.t(), principal) :: :ok | {:error, term}
  def bootstrap(project, principal) do
    with {:ok, config} <- Config.load(project.config_path),
         access when is_map(access) <- config.access do
      Query.transaction(project.conn, fn ->
        with {:ok, %{n: 0}} <-
               Query.one(project.conn, "SELECT COUNT(*) AS n FROM project_members"),
             :ok <-
               insert_member(project.conn, :project_members, principal,
                 role: access.bootstrap_role,
                 at: Events.now()
               ),
             {:ok, _event} <-
               Events.append(project.conn, %{
                 type: "access.bootstrap",
                 actor_kind: "human",
                 actor_issuer: principal.issuer,
                 actor_subject: principal.subject,
                 body: Jason.encode!(%{role: access.bootstrap_role})
               }) do
          {:ok, :bootstrapped}
        else
          {:ok, _present} -> {:error, :already_bootstrapped}
          error -> error
        end
      end)
      |> case do
        {:ok, :bootstrapped} -> :ok
        error -> error
      end
    else
      _ -> {:error, :access_disabled}
    end
  end

  @doc "The project's members with their roles, for a principal who manages its access."
  @spec members(Project.t(), principal) :: {:ok, [map]} | {:error, term}
  def members(project, actor) do
    with :ok <- check(project, actor, "project.manage_access") do
      Query.all(
        project.conn,
        "SELECT issuer, subject, role, updated_at FROM project_members ORDER BY issuer, subject"
      )
    end
  end

  @doc """
  Every model reply recorded in the project, or in one conversation, in the
  order recorded: `%{agent, work, model, totals}`, `work` being "" outside any
  work and `model` nil when the reply names none; and the parent of each
  work. The project's are for a principal who manages its config, a
  conversation's for one who may read it.
  """
  @spec usage(Project.t(), principal, String.t() | nil) ::
          {:ok, %{calls: [map], parents: %{String.t() => String.t() | nil}}} | {:error, term}
  def usage(project, actor, conversation_id \\ nil)

  def usage(project, actor, nil) do
    with {:ok, config} <- Config.load(project.config_path),
         {:ok, ids} <- readable(project, actor),
         all? <- check(project.conn, config.access, actor, "project.manage_config", nil) == :ok,
         {:ok, rows} <- usage_rows(project.conn, ids, all?),
         {:ok, works} <- usage_works(project.conn, ids, all?) do
      {:ok, %{calls: usage_calls(rows), parents: Map.new(works, &{&1.id, &1.parent_id})}}
    end
  end

  def usage(project, actor, conversation_id) do
    with {:ok, _conversation} <- conversation(project, actor, conversation_id),
         {:ok, rows} <-
           Query.all(
             project.conn,
             """
             SELECT runs.agent AS agent, events.work_id AS work, events.body AS body
             FROM events JOIN runs ON runs.id = events.run_id
             WHERE events.type = 'model' AND events.conversation_id = ?1
             ORDER BY events.sequence
             """,
             [conversation_id]
           ),
         {:ok, works} <-
           Query.all(
             project.conn,
             "SELECT id, parent_id FROM works WHERE conversation_id = ?1",
             [conversation_id]
           ) do
      {:ok, %{calls: usage_calls(rows), parents: Map.new(works, &{&1.id, &1.parent_id})}}
    end
  end

  # Unlinked spend (model events with no conversation_id) is visible only to
  # principals whose project role grants `project.manage_config`; other
  # principals see only usage from conversations they may read.
  defp usage_rows(conn, ids, true) do
    Query.all(
      conn,
      """
      SELECT runs.agent AS agent, events.work_id AS work, events.body AS body
      FROM events JOIN runs ON runs.id = events.run_id
      WHERE events.type = 'model'
        AND (events.conversation_id IS NULL OR events.conversation_id IN (SELECT value FROM json_each(?1)))
      ORDER BY events.sequence
      """,
      [Jason.encode!(ids)]
    )
  end

  defp usage_rows(conn, ids, false) do
    Query.all(
      conn,
      """
      SELECT runs.agent AS agent, events.work_id AS work, events.body AS body
      FROM events JOIN runs ON runs.id = events.run_id
      WHERE events.type = 'model'
        AND events.conversation_id IN (SELECT value FROM json_each(?1))
      ORDER BY events.sequence
      """,
      [Jason.encode!(ids)]
    )
  end

  defp usage_works(conn, ids, true) do
    Query.all(
      conn,
      "SELECT id, parent_id FROM works WHERE conversation_id IS NULL OR conversation_id IN (SELECT value FROM json_each(?1))",
      [Jason.encode!(ids)]
    )
  end

  defp usage_works(conn, ids, false) do
    Query.all(
      conn,
      "SELECT id, parent_id FROM works WHERE conversation_id IN (SELECT value FROM json_each(?1))",
      [Jason.encode!(ids)]
    )
  end

  defp usage_calls(rows) do
    for row <- rows do
      reply = Omunculus.Usage.reply(row.body)

      %{
        agent: row.agent,
        work: row.work || "",
        reply: Map.take(reply, ~w(model model_key)),
        totals: Omunculus.Usage.sum([reply])
      }
    end
  end

  @spec put_member(Project.t(), principal, principal, String.t(), String.t() | nil) ::
          :ok | {:error, term}
  def put_member(project, actor, target, role, conversation_id \\ nil) do
    with {:ok, config} <- Config.load(project.config_path),
         access when is_map(access) <- config.access,
         {:ok, role_spec} <- fetch_role(access, role, conversation_id),
         :ok <- conversation_exists(project.conn, conversation_id) do
      Query.transaction(project.conn, fn ->
        with :ok <- manage(project, access, actor, conversation_id),
             :ok <- can_assign(project, access, actor, role_spec.capabilities, conversation_id),
             :ok <- upsert_member(project.conn, target, role, conversation_id),
             {:ok, _event} <-
               access_event(project.conn, "access.member", actor, target, role, conversation_id) do
          {:ok, :updated}
        end
      end)
      |> ok_atom()
    else
      nil -> {:error, :access_disabled}
      error -> error
    end
  end

  @spec remove_member(Project.t(), principal, principal, String.t() | nil) ::
          :ok | {:error, term}
  def remove_member(project, actor, target, conversation_id \\ nil) do
    with {:ok, config} <- Config.load(project.config_path),
         access when is_map(access) <- config.access,
         :ok <- conversation_exists(project.conn, conversation_id) do
      Query.transaction(project.conn, fn ->
        with :ok <- manage(project, access, actor, conversation_id),
             {:ok, current_role} <- member_role(project.conn, target, conversation_id),
             :ok <- can_remove(project, access, actor, current_role, conversation_id),
             :ok <- delete_member(project.conn, target, conversation_id),
             {:ok, _event} <-
               access_event(project.conn, "access.revoke", actor, target, nil, conversation_id) do
          {:ok, :removed}
        end
      end)
      |> ok_atom()
    else
      nil -> {:error, :access_disabled}
      error -> error
    end
  end

  defp conversation_exists(_conn, nil), do: :ok

  defp conversation_exists(conn, id) do
    case Query.one(conn, "SELECT id FROM conversations WHERE id = ?", [id]) do
      {:ok, nil} -> {:error, :not_found}
      {:ok, _row} -> :ok
      error -> error
    end
  end

  defp ok_atom({:ok, _}), do: :ok
  defp ok_atom(error), do: error

  defp fetch_role(access, role, conversation_id) do
    scope = if is_nil(conversation_id), do: "project", else: "conversation"

    case Map.get(access.roles, role) do
      %{scope: ^scope} = spec -> {:ok, spec}
      _ -> {:error, :invalid_role}
    end
  end

  defp manage(project, access, actor, nil),
    do: check(project.conn, access, actor, "project.manage_access", nil)

  defp manage(project, access, actor, conversation_id),
    do: check(project.conn, access, actor, "conversation.manage_access", conversation_id)

  defp can_assign(project, access, actor, caps, conversation_id) do
    if Enum.all?(caps, fn cap ->
         check(project.conn, access, actor, cap, conversation_id) == :ok
       end) do
      :ok
    else
      {:error, :forbidden}
    end
  end

  defp can_remove(_project, _access, _actor, nil, _conversation_id), do: {:error, :not_found}

  defp can_remove(project, access, actor, role, conversation_id) do
    with %{capabilities: caps} <- Map.get(access.roles, role),
         :ok <- can_assign(project, access, actor, caps, conversation_id) do
      if is_nil(conversation_id) and role == access.bootstrap_role do
        with {:ok, %{n: n}} <-
               Query.one(
                 project.conn,
                 "SELECT COUNT(*) AS n FROM project_members WHERE role = ?",
                 [
                   role
                 ]
               ) do
          if n > 1, do: :ok, else: {:error, :last_administrator}
        end
      else
        :ok
      end
    else
      nil -> {:error, :forbidden}
      error -> error
    end
  end

  defp member_role(conn, principal, nil), do: project_role(conn, principal)

  defp member_role(conn, principal, conversation_id),
    do: conversation_role(conn, conversation_id, principal)

  defp upsert_member(conn, principal, role, nil) do
    Query.exec(
      conn,
      "INSERT INTO project_members (issuer, subject, role, updated_at) VALUES (?, ?, ?, ?) ON CONFLICT (issuer, subject) DO UPDATE SET role = excluded.role, updated_at = excluded.updated_at",
      [principal.issuer, principal.subject, role, Events.now()]
    )
  end

  defp upsert_member(conn, principal, role, conversation_id) do
    Query.exec(
      conn,
      "INSERT INTO conversation_members (conversation_id, issuer, subject, role, updated_at) VALUES (?, ?, ?, ?, ?) ON CONFLICT (conversation_id, issuer, subject) DO UPDATE SET role = excluded.role, updated_at = excluded.updated_at",
      [conversation_id, principal.issuer, principal.subject, role, Events.now()]
    )
  end

  defp delete_member(conn, principal, nil) do
    Query.exec(conn, "DELETE FROM project_members WHERE issuer = ? AND subject = ?", [
      principal.issuer,
      principal.subject
    ])
  end

  defp delete_member(conn, principal, conversation_id) do
    Query.exec(
      conn,
      "DELETE FROM conversation_members WHERE conversation_id = ? AND issuer = ? AND subject = ?",
      [conversation_id, principal.issuer, principal.subject]
    )
  end

  defp access_event(conn, type, actor, target, role, conversation_id) do
    Events.append(conn, %{
      type: type,
      actor_kind: "human",
      conversation_id: conversation_id,
      actor_issuer: actor.issuer,
      actor_subject: actor.subject,
      body: Jason.encode!(%{issuer: target.issuer, subject: target.subject, role: role})
    })
  end

  defp project_role(conn, principal) do
    with {:ok, row} <-
           Query.one(conn, "SELECT role FROM project_members WHERE issuer = ? AND subject = ?", [
             principal.issuer,
             principal.subject
           ]) do
      {:ok, row && row.role}
    end
  end

  defp conversation_role(_conn, nil, _principal), do: {:ok, nil}

  defp conversation_role(conn, id, principal) do
    with {:ok, row} <-
           Query.one(
             conn,
             "SELECT role FROM conversation_members WHERE conversation_id = ? AND issuer = ? AND subject = ?",
             [id, principal.issuer, principal.subject]
           ) do
      {:ok, row && row.role}
    end
  end

  defp grants?(_access, nil, _capability), do: false

  defp grants?(access, role, capability) do
    case Map.get(access.roles, role) do
      %{capabilities: caps} -> capability in caps
      _ -> false
    end
  end

  defp insert_member(conn, table, principal, opts) do
    Query.insert(
      conn,
      table,
      Map.merge(
        %{issuer: principal.issuer, subject: principal.subject},
        %{role: opts[:role], updated_at: opts[:at]}
      )
      |> maybe_conversation(opts)
    )
  end

  defp maybe_conversation(row, opts) do
    case opts[:conversation_id] do
      nil -> row
      id -> Map.put(row, :conversation_id, id)
    end
  end
end
