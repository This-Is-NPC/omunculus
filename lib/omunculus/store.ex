defmodule Omunculus.Store do
  @moduledoc """
  The project's SQLite file behind one API: functions (`view/3`, `replay/2`,
  `work_depth/2`, `grants/2`) read a cut of the tables; the run cycle
  (`begin_run/2`, `attach_assembled/3`, `record_model/3`,
  `record_tools/4`, `close_run/3`, `unreported/5`) is written by the
  harness. Every emit a call and its chained steps produce is applied
  inside that call's one transaction — tools never
  touch SQL directly. One process owns the connection
  (`Store.Connection`), so the transactions of concurrent runs apply one
  after another.
  """

  alias Omunculus.Store.Actions.Helpers
  alias Omunculus.Store.{Connection, Interception, Log, Query, ReadMarks, Runs, Schema, View}

  @spec open(String.t()) :: {:ok, Connection.t()} | {:error, term}
  def open(path) do
    with {:ok, conn} <- Connection.open(path) do
      case initialize(conn) do
        :ok ->
          {:ok, conn}

        {:error, reason} ->
          Connection.close(conn)
          {:error, reason}
      end
    end
  end

  defp initialize(conn) do
    with :ok <- Query.exec(conn, "PRAGMA foreign_keys = ON") do
      Schema.create(conn)
    end
  end

  @spec close(Connection.t()) :: :ok
  defdelegate close(conn), to: Connection
  defdelegate subscribe(conn), to: Connection
  defdelegate publish(conn, message), to: Connection

  defdelegate view(conn, name, id), to: View
  defdelegate settled(conn, workflows), to: View
  defdelegate children(conn, work_id, states, since_last_run), to: View
  defdelegate comments(conn, target, id), to: View
  defdelegate said(conn, event_ids), to: View
  defdelegate last_closed_run(conn, work_id), to: View
  defdelegate closed_runs(conn, work_id), to: View
  defdelegate conversation_runs(conn, conversation_id), to: View
  defdelegate answered_requests(conn, run_id), to: View
  defdelegate recent_runs(conn, limit), to: View
  defdelegate log(conn, last), to: Log, as: :read
  defdelegate conversation_roots(conn, conversation_id), to: View
  defdelegate conversation_history(conn, conversation_id), to: View
  defdelegate conversation_summaries(conn, conversation_id), to: View
  defdelegate conversation_summary_nodes(conn, conversation_id), to: View
  defdelegate opener_run(conn, request_id), to: View
  defdelegate latest_run(conn), to: View
  defdelegate unread_inbox(conn, work_id), to: View
  defdelegate received_inbox(conn, run_id), to: View
  defdelegate descends?(conn, work_id, ancestor_id), to: View
  defdelegate replay(conn, scope), to: View
  defdelegate released_call(conn, request_id), to: Interception
  defdelegate attachments(conn, conversation_id), to: View
  defdelegate artifacts(conn, conversation_id), to: View
  defdelegate memories(conn, run_id), to: Omunculus.Store.Actions.Memory, as: :entries
  defdelegate work_depth(conn, work), to: View
  defdelegate grants(conn, work), to: Helpers
  defdelegate begin_run(conn, params), to: Runs, as: :begin
  defdelegate attach_assembled(conn, run_id, body), to: Runs
  defdelegate record_model(conn, run_id, text), to: Runs
  defdelegate record_tools(conn, run_id, calls, ctx), to: Runs
  defdelegate close_run(conn, run_id, error \\ nil), to: Runs, as: :close
  defdelegate unreported(conn, run, max_retries, reason_text, inbox_text, config), to: Runs
  defdelegate unanswered(conn, run, config, reason_text), to: Runs
  defdelegate continues(conn, run_id, body), to: Runs
  defdelegate open_runs(conn), to: Runs
  defdelegate left(conn), to: Runs
  defdelegate uncaused(conn), to: Runs
  defdelegate begun?(conn, opening, event), to: Runs
  defdelegate stopped(conn), to: Runs
  defdelegate unended_messages(conn), to: Runs
  defdelegate deliver(conn, run, text), to: Runs
  defdelegate runnable(conn, params), to: Runs
  defdelegate read_mark(conn, conversation_id, principal), to: ReadMarks, as: :get
  defdelegate read_marks(conn, conversation_ids, principal), to: ReadMarks, as: :list

  defdelegate put_read_mark(conn, conversation_id, principal, sequence, event_id),
    to: ReadMarks,
    as: :put
end
