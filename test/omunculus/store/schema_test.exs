defmodule Omunculus.Store.SchemaTest do
  use Omunculus.StoreCase, async: true

  alias Omunculus.Fixtures
  alias Omunculus.Store.Query

  test "creates the store and access tables", %{conn: conn} do
    {:ok, rows} =
      Query.all(
        conn,
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name"
      )

    assert Enum.map(rows, & &1.name) ==
             ~w(command_receipts comments conversation_members conversations events inbox interceptions project_members prompts read_marks request_escalations requests runs summary_cursors summary_nodes works)
  end

  test "foreign keys are enforced", %{conn: conn} do
    assert {:ok, %{foreign_keys: 1}} = Query.one(conn, "PRAGMA foreign_keys")
  end

  test "events are append only", %{conn: conn} do
    id = Fixtures.insert(conn, :events, %{sequence: 1})

    assert {:error, message} =
             Query.exec(conn, "UPDATE events SET type = 'model' WHERE id = ?", [id])

    assert message =~ "append only"

    assert {:error, message} = Query.exec(conn, "DELETE FROM events WHERE id = ?", [id])
    assert message =~ "append only"
  end

  test "requests.options is immutable, other columns update", %{conn: conn} do
    id = Fixtures.insert(conn, :requests)

    assert {:error, message} =
             Query.exec(conn, "UPDATE requests SET options = ? WHERE id = ?", ["{}", id])

    assert message =~ "immutable"

    assert :ok = Query.exec(conn, "UPDATE requests SET status = ? WHERE id = ?", ["closed", id])
  end

  test "runs.tools, runs.prompt_id and runs.started_at refuse UPDATE", %{conn: conn} do
    id = Fixtures.insert(conn, :runs)

    assert {:error, message} =
             Query.exec(conn, "UPDATE runs SET tools = ? WHERE id = ?", ["[]", id])

    assert message =~ "runs.tools: system column"

    prompt_id = Fixtures.insert(conn, :prompts, %{kind: "assembled", body: "x"})
    assert :ok = Query.exec(conn, "UPDATE runs SET prompt_id = ? WHERE id = ?", [prompt_id, id])

    other = Fixtures.insert(conn, :prompts, %{kind: "assembled", body: "y"})

    assert {:error, message} =
             Query.exec(conn, "UPDATE runs SET prompt_id = ? WHERE id = ?", [other, id])

    assert message =~ "runs.prompt_id: system column"

    assert {:error, message} =
             Query.exec(conn, "UPDATE runs SET started_at = ? WHERE id = ?", ["2026-01-01", id])

    assert message =~ "runs.started_at: system column"

    assert :ok = Query.exec(conn, "UPDATE runs SET status = 'done' WHERE id = ?", [id])
  end

  test "created_at refuses UPDATE on prompts, comments, works, requests and inbox", %{
    conn: conn
  } do
    work_id = Fixtures.insert(conn, :works)

    for {table, attrs} <- [
          prompts: %{},
          comments: %{work_id: work_id},
          works: %{},
          requests: %{},
          inbox: %{}
        ] do
      id = Fixtures.insert(conn, table, attrs)

      assert {:error, message} =
               Query.exec(conn, "UPDATE #{table} SET created_at = ? WHERE id = ?", [
                 "2026-01-01",
                 id
               ])

      assert message =~ "#{table}.created_at: system column"
    end
  end

  test "a comment referenced by an event can be deleted", %{conn: conn} do
    work_id = Fixtures.insert(conn, :works)
    comment_id = Fixtures.insert(conn, :comments, %{work_id: work_id})
    Fixtures.insert(conn, :events, %{sequence: 1, comment_id: comment_id})

    assert :ok = Query.exec(conn, "DELETE FROM comments WHERE id = ?", [comment_id])
  end

  test "comments with no target are rejected", %{conn: conn} do
    assert {:error, _reason} =
             Query.exec(
               conn,
               "INSERT INTO comments (id, author, kind, body, created_at) VALUES (?, ?, ?, ?, ?)",
               ["c1", "agent", "note", "hi", "2026-09-15T00:00:00Z"]
             )
  end

  test "rejects a table that differs from the schema without changing it" do
    {:ok, conn} = Omunculus.Store.Connection.open(":memory:")
    on_exit(fn -> Omunculus.Store.Connection.close(conn) end)

    assert :ok =
             Query.exec(
               conn,
               "CREATE TABLE requests (id TEXT PRIMARY KEY, agent TEXT, arbiter TEXT, status TEXT)"
             )

    assert {:error, :store_requires_recreation} = Omunculus.Store.Schema.create(conn)

    assert {:ok, [%{name: "requests"}]} =
             Query.all(conn, "SELECT name FROM sqlite_master WHERE type = 'table'")
  end

  test "rejects a store missing one of the tables and keeps identities immutable", %{
    conn: conn
  } do
    id = Fixtures.insert(conn, :requests)

    for column <- ~w(requester arbiter) do
      assert {:error, reason} =
               Query.exec(conn, "UPDATE requests SET #{column} = '{}' WHERE id = ?", [id])

      assert reason =~ "system column"
    end

    assert :ok = Query.exec(conn, "DROP TABLE request_escalations")
    assert {:error, :store_requires_recreation} = Omunculus.Store.Schema.create(conn)
  end

  test "opens a pre-v2 store missing additive tables cleanly", %{conn: conn} do
    for table <- ~w(summary_cursors summary_nodes read_marks) do
      assert :ok = Query.exec(conn, "DROP TABLE #{table}")
    end

    for table <- ~w(summary_cursors summary_nodes read_marks) do
      assert {:ok, []} =
               Query.all(
                 conn,
                 "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
                 [table]
               )
    end

    assert :ok = Omunculus.Store.Schema.create(conn)

    for table <- ~w(read_marks summary_cursors summary_nodes) do
      assert {:ok, [%{name: ^table}]} =
               Query.all(
                 conn,
                 "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
                 [table]
               )
    end
  end

  test "escalation links are distinct, append only and cannot refer to themselves", %{conn: conn} do
    origin = Fixtures.insert(conn, :requests)
    upstream = Fixtures.insert(conn, :requests)
    event = Fixtures.insert(conn, :events, %{sequence: 1})
    fields = %{origin_id: origin, escalated_id: upstream, part: "design", event_id: event}
    assert :ok = Query.insert(conn, :request_escalations, fields)
    assert {:error, _} = Query.insert(conn, :request_escalations, fields)
    assert {:error, _} = Query.insert(conn, :request_escalations, %{fields | origin_id: upstream})

    for sql <- [
          "UPDATE request_escalations SET part = 'other'",
          "DELETE FROM request_escalations"
        ] do
      assert {:error, reason} = Query.exec(conn, sql)
      assert reason =~ "append only"
    end
  end
end
