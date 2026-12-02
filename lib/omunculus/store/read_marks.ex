defmodule Omunculus.Store.ReadMarks do
  @moduledoc """
  Per-principal conversation read marks. Upserts are plain SQL and do not
  append events or publish `:events`, so marking a read never triggers
  store subscribers.
  """

  alias Omunculus.Store.{Events, Query}

  @spec get(Omunculus.Store.Connection.t(), String.t(), map) ::
          {:ok, map | nil} | {:error, term}
  def get(conn, conversation_id, principal) do
    Query.one(
      conn,
      """
      SELECT conversation_id, issuer, subject, read_sequence, read_event_id, updated_at
      FROM read_marks
      WHERE conversation_id = ? AND issuer = ? AND subject = ?
      """,
      [conversation_id, principal.issuer, principal.subject]
    )
  end

  @spec list(Omunculus.Store.Connection.t(), [String.t()], map) :: {:ok, [map]} | {:error, term}
  def list(_conn, [], _principal), do: {:ok, []}

  def list(conn, conversation_ids, principal) do
    Query.all(
      conn,
      """
      SELECT conversation_id, issuer, subject, read_sequence, read_event_id, updated_at
      FROM read_marks
      WHERE issuer = ?1 AND subject = ?2
        AND conversation_id IN (SELECT value FROM json_each(?3))
      ORDER BY conversation_id
      """,
      [principal.issuer, principal.subject, Jason.encode!(conversation_ids)]
    )
  end

  @spec put(Omunculus.Store.Connection.t(), String.t(), map, non_neg_integer, String.t() | nil) ::
          {:ok, map} | {:error, term}
  def put(conn, conversation_id, principal, read_sequence, read_event_id)
      when is_integer(read_sequence) and read_sequence >= 0 do
    updated_at = Events.now()

    with :ok <-
           Query.exec(
             conn,
             """
             INSERT INTO read_marks (conversation_id, issuer, subject, read_sequence, read_event_id, updated_at)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6)
             ON CONFLICT (conversation_id, issuer, subject)
             DO UPDATE SET read_sequence = excluded.read_sequence,
                           read_event_id = excluded.read_event_id,
                           updated_at = excluded.updated_at
             """,
             [
               conversation_id,
               principal.issuer,
               principal.subject,
               read_sequence,
               read_event_id,
               updated_at
             ]
           ) do
      get(conn, conversation_id, principal)
    end
  end

  def put(_conn, _conversation_id, _principal, _read_sequence, _read_event_id),
    do: {:error, :invalid}
end
