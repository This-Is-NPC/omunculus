defmodule Omunculus.Tools.MemoryToolsTest do
  use ExUnit.Case, async: true

  alias Omunculus.Tools.{Assemble, Forget, Recall, Remember}

  defp entry(id, scope, kind, text, at) do
    %{
      "id" => id,
      "scope" => scope,
      "kind" => kind,
      "text" => text,
      "at" => at,
      "by" => "seller",
      "conversation_id" => "c1"
    }
  end

  defp entries,
    do: [
      entry("m1", "project", "preference", "The client prefers short answers", "2026-01-01"),
      entry("m2", "workspace", "procedure", "Tests run with mix test in the repo", "2026-01-02"),
      entry("m3", "agent", "pitfall", "Deploys fail unless the cache is cold", "2026-01-03")
    ]

  describe "remember" do
    test "emits a memory action with the trimmed text" do
      args = %{"scope" => "project", "kind" => "fact", "text" => " the repo is a monorepo "}

      assert %{"ok" => true, "output" => "remembered", "emit" => [emit]} =
               Remember.run(%{args: args, view: %{"memories" => entries()}})

      assert emit == %{
               "type" => "memory",
               "body" => %{
                 "op" => "remember",
                 "scope" => "project",
                 "kind" => "fact",
                 "text" => "the repo is a monorepo"
               }
             }
    end

    test "emits nothing for text already kept in that scope and kind" do
      args = %{
        "scope" => "agent",
        "kind" => "pitfall",
        "text" => "deploys fail unless the cache is cold"
      }

      assert %{"ok" => true, "output" => "already remembered as m3", "emit" => []} =
               Remember.run(%{args: args, view: %{"memories" => entries()}})
    end

    test "needs scope, kind and text" do
      assert %{"ok" => false, "output" => "kind required"} =
               Remember.run(%{args: %{"scope" => "project", "text" => "x"}, view: %{}})
    end
  end

  describe "recall" do
    defp recall(args), do: Recall.run(%{args: args, view: %{"memories" => entries()}})

    test "matches the words of the query, the better match first" do
      out = recall(%{"query" => "tests deploys cache"})["output"]
      assert [first, second] = String.split(out, "\n")
      assert first =~ "m3"
      assert second =~ "m2"
      refute out =~ "m1"
    end

    test "narrows by scope and kind, newest first without a query" do
      assert recall(%{"scope" => "workspace"})["output"] =~ "m2"
      refute recall(%{"scope" => "workspace"})["output"] =~ "m1"
      assert [first | _] = String.split(recall(%{})["output"], "\n")
      assert first =~ "m3"
      assert recall(%{"kind" => "preference"})["output"] =~ "short answers"
      assert recall(%{"query" => "kubernetes"})["output"] == "nothing remembered"
    end

    test "gives the source and keeps to the limit" do
      assert recall(%{"limit" => 1})["output"] =~
               "- m3 [agent, pitfall] Deploys fail unless the cache is cold (by seller, 2026-01-03, conversation c1)"
    end
  end

  test "forget emits a memory action for the id" do
    assert %{"ok" => true, "emit" => [%{"type" => "memory", "body" => body}]} =
             Forget.run(%{args: %{"id" => "m1"}})

    assert body == %{"op" => "forget", "id" => "m1"}
    assert %{"ok" => false} = Forget.run(%{args: %{}})
  end

  describe "assemble" do
    defp input,
      do: %{
        name: "assemble",
        args: %{"text" => "You are the concierge."},
        view: %{"catalog" => [], "memories" => entries()},
        run_id: nil,
        work_id: nil,
        workspace: nil,
        roots: []
      }

    test "shows memory in the context only with memory_bytes, newest within it" do
      assert Assemble.run(input())["output"] == ""

      all = Assemble.run(%{input() | args: Map.put(input().args, "memory_bytes", 4096)})
      assert all["output"] =~ "## Memory\n"
      assert all["output"] =~ "- [agent, pitfall] Deploys fail unless the cache is cold"
      refute all["instructions"] =~ "Memory"

      cut = Assemble.run(%{input() | args: Map.put(input().args, "memory_bytes", 60)})
      assert cut["output"] =~ "Deploys fail"
      refute cut["output"] =~ "short answers"
    end
  end
end

defmodule Omunculus.Tools.MemoryToolsStoreTest do
  use Omunculus.StoreCase, async: true

  alias Omunculus.Id
  alias Omunculus.Store.{Events, Query, Summaries}
  alias Omunculus.Summaries.Nap
  alias Omunculus.Tools.{Assemble, HistorySearch, Zoom}

  defp insert_conversation(conn) do
    id = Id.new()
    now = Events.now()

    :ok =
      Query.insert(conn, :conversations, %{
        id: id,
        created_issuer: "test",
        created_subject: "test",
        created_at: now
      })

    id
  end

  defp insert_event(conn, conversation_id, sequence, type, body) do
    id = Id.new()
    now = Events.now()

    :ok =
      Query.insert(conn, :events, %{
        id: id,
        sequence: sequence,
        type: type,
        conversation_id: conversation_id,
        actor_kind: "human",
        actor_id: "person",
        body: Jason.encode!(body),
        at: now
      })

    id
  end

  defp seed_events(conn, conversation_id, n) do
    Enum.each(1..n, fn i ->
      insert_event(conn, conversation_id, i, "prompt", %{"text" => "message #{i}"})
    end)
  end

  defp summary_node(id, cid, version, summary, created_at, lo \\ 1, hi \\ 2) do
    %{
      id: id,
      scope_type: "conversation",
      scope_id: cid,
      lo: lo,
      hi: hi,
      summarizer_version: version,
      summary: summary,
      summary_format: "text",
      parent_id: nil,
      child_lo_id: nil,
      child_hi_id: nil,
      source_hash: String.duplicate("e", 64),
      created_at: created_at,
      created_run_id: "run-hydrate"
    }
  end

  defp commit_summary_nodes(conn, specs) do
    cid = insert_conversation(conn)
    now = Events.now()

    :ok =
      Query.insert(conn, :runs, %{
        id: "run-hydrate",
        conversation_id: cid,
        agent: "memory",
        depth: "0",
        status: "done",
        tools: "[]",
        started_at: now,
        finished_at: now
      })

    Enum.reduce(specs, nil, fn spec, expected_hi ->
      node =
        summary_node(
          spec[:id] || Id.new(),
          cid,
          spec[:version] || "nap-v1",
          spec[:summary] || "summary #{spec.lo}-#{spec.hi}",
          spec[:created_at] || now,
          spec.lo,
          spec.hi
        )

      assert {:ok, {:committed, _}} = Summaries.commit(conn, node, expected_hi)
      {:ok, cursor} = Summaries.cursor(conn, "conversation", cid)
      cursor.committed_hi
    end)

    cid
  end

  test "nap records model usage and commits cursor with CAS", %{conn: conn} do
    cid = insert_conversation(conn)
    seed_events(conn, cid, 12)

    model = fn %{range: range} ->
      {:ok,
       %{
         summary: "summary #{range.lo}-#{range.hi}",
         usage: %{"input_tokens" => 10, "output_tokens" => 5},
         model_key: "test-model"
       }}
    end

    assert {:ok, :committed, _} =
             Nap.perform(conn, %{
               scope_type: "conversation",
               scope_id: cid,
               model: model,
               leaf_events: 2,
               tail_events: 2,
               max_pairs: 2
             })

    assert {:ok, cursor} = Summaries.cursor(conn, "conversation", cid)
    assert cursor.committed_hi >= 4

    {:ok, events} =
      Query.all(conn, "SELECT body FROM events WHERE type = 'model' ORDER BY sequence")

    assert events != []
    bodies = Enum.map(events, &Jason.decode!(&1.body))
    assert Enum.any?(bodies, fn b -> get_in(b, ["usage", "input_tokens"]) == 10 end)
    assert Enum.any?(bodies, fn b -> b["model_key"] == "test-model" end)

    # second nap with stale expected should noop on same range due to cursor advance/dedupe
    assert {:ok, status, _} =
             Nap.perform(conn, %{
               scope_type: "conversation",
               scope_id: cid,
               model: model,
               leaf_events: 2,
               tail_events: 2,
               max_pairs: 2
             })

    assert status in [:noop, :committed]
  end

  test "nap commit is idempotent under CAS contention", %{conn: conn} do
    cid = insert_conversation(conn)
    seed_events(conn, cid, 4)
    now = Events.now()

    :ok =
      Query.insert(conn, :runs, %{
        id: "run1",
        conversation_id: cid,
        agent: "memory",
        depth: "0",
        status: "done",
        tools: "[]",
        started_at: now,
        finished_at: now
      })

    node = %{
      id: Id.new(),
      scope_type: "conversation",
      scope_id: cid,
      lo: 1,
      hi: 2,
      summarizer_version: "nap-v1",
      summary: "s",
      summary_format: "text",
      parent_id: nil,
      child_lo_id: nil,
      child_hi_id: nil,
      source_hash: String.duplicate("a", 64),
      created_at: now,
      created_run_id: "run1"
    }

    parent = self()

    tasks =
      for _ <- 1..2 do
        Task.async(fn ->
          send(parent, {:ready, self()})

          receive do
            :go -> :ok
          end

          Summaries.commit(conn, node, nil)
        end)
      end

    for _ <- 1..2 do
      receive do
        {:ready, _pid} -> :ok
      after
        1000 -> flunk("barrier not reached")
      end
    end

    Enum.each(tasks, fn task -> send(task.pid, :go) end)
    results = Task.await_many(tasks, 5000)
    assert Enum.any?(results, fn r -> match?({:ok, {:committed, _}}, r) end)
    assert Enum.all?(results, fn r -> match?({:ok, {_, _}}, r) end)
    assert {:ok, cursor} = Summaries.cursor(conn, "conversation", cid)
    assert cursor.committed_hi == 2
  end

  test "committed summaries hydrate through the store view", %{conn: conn} do
    cid = insert_conversation(conn)
    now = Events.now()

    :ok =
      Query.insert(conn, :runs, %{
        id: "run-hydrate",
        conversation_id: cid,
        agent: "memory",
        depth: "0",
        status: "done",
        tools: "[]",
        started_at: now,
        finished_at: now
      })

    assert {:ok, {:committed, _}} =
             Summaries.commit(
               conn,
               summary_node("a-old", cid, "nap-v1", "older summary", "2026-01-01T00:00:00Z"),
               nil
             )

    assert {:ok, {:committed, _}} =
             Summaries.commit(
               conn,
               summary_node("z-new", cid, "nap-v2", "newer summary", "2026-01-02T00:00:00Z"),
               2
             )

    assert {:ok, {:committed, _}} =
             Summaries.commit(
               conn,
               summary_node(
                 "m-other",
                 cid,
                 "nap-v1",
                 "other summary",
                 "2026-01-03T00:00:00Z",
                 3,
                 4
               ),
               2
             )

    assert {:ok, [first, second]} = Omunculus.Store.conversation_summaries(conn, cid)
    assert first["id"] == "z-new"
    assert first["lo"] == 1
    assert first["hi"] == 2
    assert first["summary"] == "newer summary"
    assert second["id"] == "m-other"
    assert second["lo"] == 3
    assert second["hi"] == 4
    assert second["summary"] == "other summary"
  end

  test "summary cover keeps endpoint-sharing ranges without dropping earlier events", %{
    conn: conn
  } do
    cid = commit_summary_nodes(conn, [%{id: "n1", lo: 1, hi: 4}, %{id: "n2", lo: 4, hi: 10}])

    assert {:ok, [first, second] = summaries} = Omunculus.Store.conversation_summaries(conn, cid)
    assert {first["id"], first["lo"], first["hi"]} == {"n1", 1, 4}
    assert {second["id"], second["lo"], second["hi"]} == {"n2", 4, 10}

    assembled =
      Assemble.run(%{
        name: "assemble",
        args: %{"text" => "sys"},
        view: %{"catalog" => [], "chat" => [], "summaries" => summaries}
      })

    assert assembled["output"] =~
             "## Conversation summaries\n- [1..4] summary 1-4\n- [4..10] summary 4-10"
  end

  test "summary cover keeps partially overlapping ranges to cover all committed events", %{
    conn: conn
  } do
    cid = commit_summary_nodes(conn, [%{id: "n1", lo: 1, hi: 5}, %{id: "n2", lo: 3, hi: 10}])

    assert {:ok, [first, second]} = Omunculus.Store.conversation_summaries(conn, cid)
    assert {first["id"], first["lo"], first["hi"]} == {"n1", 1, 5}
    assert {second["id"], second["lo"], second["hi"]} == {"n2", 3, 10}
  end

  test "summary cover skips subsumed child ranges when a wider node covers them", %{conn: conn} do
    cid =
      commit_summary_nodes(conn, [
        %{id: "wide", lo: 1, hi: 10},
        %{id: "left", lo: 1, hi: 4},
        %{id: "right", lo: 4, hi: 10}
      ])

    assert {:ok, [only]} = Omunculus.Store.conversation_summaries(conn, cid)
    assert {only["id"], only["lo"], only["hi"]} == {"wide", 1, 10}
  end

  test "summary cover skips a redundant bridge range across adjacent covered intervals", %{
    conn: conn
  } do
    cid =
      commit_summary_nodes(conn, [
        %{id: "left", lo: 1, hi: 5},
        %{id: "right", lo: 6, hi: 10},
        %{id: "bridge", lo: 4, hi: 7}
      ])

    assert {:ok, [first, second]} = Omunculus.Store.conversation_summaries(conn, cid)
    assert {first["id"], first["lo"], first["hi"]} == {"left", 1, 5}
    assert {second["id"], second["lo"], second["hi"]} == {"right", 6, 10}
  end

  test "summary cover picks newest created_at for duplicate ranges", %{conn: conn} do
    cid =
      commit_summary_nodes(conn, [
        %{
          id: "a-old",
          lo: 1,
          hi: 4,
          version: "nap-v1",
          summary: "old",
          created_at: "2026-01-01T00:00:00Z"
        },
        %{
          id: "z-new",
          lo: 1,
          hi: 4,
          version: "nap-v2",
          summary: "new",
          created_at: "2026-01-02T00:00:00Z"
        }
      ])

    assert {:ok, [only]} = Omunculus.Store.conversation_summaries(conn, cid)
    assert only["id"] == "z-new"
    assert only["summary"] == "new"
  end

  test "summary cover handles huge sequence ranges in interval time", %{conn: conn} do
    cid =
      commit_summary_nodes(conn, [
        %{id: "huge-1", lo: 1, hi: 1_000_000_000},
        %{id: "huge-2", lo: 1_000_000_000, hi: 2_000_000_000}
      ])

    {elapsed_us, {:ok, [first, second]}} =
      :timer.tc(fn -> Omunculus.Store.conversation_summaries(conn, cid) end)

    assert {first["id"], first["lo"], first["hi"]} == {"huge-1", 1, 1_000_000_000}
    assert {second["id"], second["lo"], second["hi"]} == {"huge-2", 1_000_000_000, 2_000_000_000}
    assert elapsed_us < 1_000_000
  end

  test "zoom expands a summary range into child nodes or raw entries", %{conn: conn} do
    cid = insert_conversation(conn)
    seed_events(conn, cid, 4)
    now = Events.now()

    :ok =
      Query.insert(conn, :runs, %{
        id: "r1",
        conversation_id: cid,
        agent: "memory",
        depth: "0",
        status: "done",
        tools: "[]",
        started_at: now,
        finished_at: now
      })

    {:ok, {:committed, _}} =
      Summaries.commit(
        conn,
        %{
          id: "n1",
          scope_type: "conversation",
          scope_id: cid,
          lo: 1,
          hi: 2,
          summarizer_version: "nap-v1",
          summary: "left",
          summary_format: "text",
          parent_id: nil,
          child_lo_id: nil,
          child_hi_id: nil,
          source_hash: String.duplicate("b", 64),
          created_at: now,
          created_run_id: "r1"
        },
        nil
      )

    {:ok, {:committed, _}} =
      Summaries.commit(
        conn,
        %{
          id: "n2",
          scope_type: "conversation",
          scope_id: cid,
          lo: 3,
          hi: 4,
          summarizer_version: "nap-v1",
          summary: "right",
          summary_format: "text",
          parent_id: nil,
          child_lo_id: nil,
          child_hi_id: nil,
          source_hash: String.duplicate("c", 64),
          created_at: now,
          created_run_id: "r1"
        },
        2
      )

    {:ok, {:committed, _}} =
      Summaries.commit(
        conn,
        %{
          id: "n3",
          scope_type: "conversation",
          scope_id: cid,
          lo: 1,
          hi: 4,
          summarizer_version: "nap-v1",
          summary: "root",
          summary_format: "text",
          parent_id: nil,
          child_lo_id: "n1",
          child_hi_id: "n2",
          source_hash: String.duplicate("d", 64),
          created_at: now,
          created_run_id: "r1"
        },
        4
      )

    {:ok, history} = Omunculus.Store.conversation_history(conn, cid)
    {:ok, nodes} = Omunculus.Store.conversation_summary_nodes(conn, cid)

    out =
      Zoom.run(%{
        args: %{"lo" => 1, "hi" => 4},
        view: %{"summary_nodes" => nodes, "history" => history}
      })

    assert out["ok"]
    assert out["output"] =~ "[1..2] left"
    assert out["output"] =~ "[3..4] right"

    out2 =
      Zoom.run(%{
        args: %{"lo" => 1, "hi" => 2},
        view: %{"summary_nodes" => nodes, "history" => history}
      })

    assert out2["ok"]
    assert out2["output"] =~ "message 1" or out2["output"] =~ "[1]"
  end

  test "history_search finds conversation entries with filters", %{conn: conn} do
    cid = insert_conversation(conn)
    insert_event(conn, cid, 1, "prompt", %{"text" => "deploy the bakery site"})
    insert_event(conn, cid, 2, "model", %{"content" => "deploying now"})
    insert_event(conn, cid, 3, "prompt", %{"text" => "change colors"})

    {:ok, history} = Omunculus.Store.conversation_history(conn, cid)
    out = HistorySearch.run(%{args: %{"query" => "deploy"}, view: %{"history" => history}})
    assert out["ok"]
    rows = Jason.decode!(out["output"])
    assert Enum.any?(rows, &(&1["kind"] == "prompt"))
    assert Enum.all?(rows, &String.contains?(String.downcase(to_string(&1["snippet"])), "deploy"))

    out2 =
      HistorySearch.run(%{
        args: %{"query" => "deploy", "kinds" => ["model"]},
        view: %{"history" => history}
      })

    rows2 = Jason.decode!(out2["output"])
    assert Enum.all?(rows2, &(&1["kind"] == "model"))
  end

  test "summary node unique conflict with different id is idempotent noop", %{conn: conn} do
    cid = insert_conversation(conn)
    seed_events(conn, cid, 4)
    now = Events.now()

    :ok =
      Query.insert(conn, :runs, %{
        id: "run-a",
        conversation_id: cid,
        agent: "memory",
        depth: "0",
        status: "done",
        tools: "[]",
        started_at: now,
        finished_at: now
      })

    :ok =
      Query.insert(conn, :runs, %{
        id: "run-b",
        conversation_id: cid,
        agent: "memory",
        depth: "0",
        status: "done",
        tools: "[]",
        started_at: now,
        finished_at: now
      })

    node_a = %{
      id: "node-a",
      scope_type: "conversation",
      scope_id: cid,
      lo: 1,
      hi: 2,
      summarizer_version: "nap-v1",
      summary: "a",
      summary_format: "text",
      parent_id: nil,
      child_lo_id: nil,
      child_hi_id: nil,
      source_hash: String.duplicate("a", 64),
      created_at: now,
      created_run_id: "run-a"
    }

    node_b = %{node_a | id: "node-b", summary: "b", created_run_id: "run-b"}

    assert {:ok, {:committed, _}} = Summaries.commit(conn, node_a, nil)
    assert {:ok, cursor} = Summaries.cursor(conn, "conversation", cid)
    assert cursor.committed_hi == 2

    assert {:ok, {:noop, _}} = Summaries.commit(conn, node_b, 2)
    assert {:ok, cursor2} = Summaries.cursor(conn, "conversation", cid)
    assert cursor2.committed_hi == 2
    assert cursor2.committed_node_id == "node-a"
  end

  test "summary nodes are append-only", %{conn: conn} do
    cid = insert_conversation(conn)
    now = Events.now()

    :ok =
      Query.insert(conn, :runs, %{
        id: "run1",
        conversation_id: cid,
        agent: "memory",
        depth: "0",
        status: "done",
        tools: "[]",
        started_at: now,
        finished_at: now
      })

    {:ok, {:committed, _}} =
      Summaries.commit(
        conn,
        %{
          id: "n1",
          scope_type: "conversation",
          scope_id: cid,
          lo: 1,
          hi: 2,
          summarizer_version: "nap-v1",
          summary: "s",
          summary_format: "text",
          parent_id: nil,
          child_lo_id: nil,
          child_hi_id: nil,
          source_hash: String.duplicate("b", 64),
          created_at: now,
          created_run_id: "run1"
        },
        nil
      )

    assert {:error, msg} =
             Query.exec(conn, "UPDATE summary_nodes SET summary = 'x' WHERE id = 'n1'")

    assert msg =~ "append only"
    assert {:error, msg} = Query.exec(conn, "DELETE FROM summary_nodes WHERE id = 'n1'")
    assert msg =~ "append only"
  end

  test "history_search is scoped to the run conversation", %{conn: conn} do
    cid1 = insert_conversation(conn)
    cid2 = insert_conversation(conn)
    insert_event(conn, cid1, 1, "prompt", %{"text" => "secret alpha"})
    insert_event(conn, cid2, 2, "prompt", %{"text" => "secret alpha"})

    {:ok, history1} = Omunculus.Store.conversation_history(conn, cid1)
    out = HistorySearch.run(%{args: %{"query" => "secret"}, view: %{"history" => history1}})
    rows = Jason.decode!(out["output"])
    assert Enum.all?(rows, &(&1["conversation_id"] == cid1))
    refute Enum.any?(rows, &(&1["conversation_id"] == cid2))
  end

  test "nap builds bounded hierarchical summary count", %{conn: conn} do
    cid = insert_conversation(conn)
    seed_events(conn, cid, 32)

    model = fn %{range: range} ->
      {:ok,
       %{
         summary: "s#{range.lo}-#{range.hi}",
         usage: %{"input_tokens" => 1, "output_tokens" => 1},
         model_key: "m"
       }}
    end

    assert {:ok, :committed, _} =
             Nap.perform(conn, %{
               scope_type: "conversation",
               scope_id: cid,
               model: model,
               leaf_events: 2,
               tail_events: 0,
               max_pairs: 16
             })

    {:ok, nodes} = Omunculus.Store.conversation_summary_nodes(conn, cid)
    assert length(nodes) > 0
    assert length(nodes) < 32
  end

  test "nap does not trigger on short conversations with default thresholds", %{conn: conn} do
    cid = insert_conversation(conn)
    seed_events(conn, cid, 30)

    called = :counters.new(1, [])

    model = fn %{range: range} ->
      :counters.add(called, 1, 1)
      {:ok, %{summary: "summary #{range.lo}-#{range.hi}", usage: %{}, model_key: "team"}}
    end

    assert {:ok, :noop, _} =
             Nap.perform(conn, %{scope_type: "conversation", scope_id: cid, model: model})

    assert :counters.get(called, 1) == 0
    assert {:ok, nil} = Summaries.cursor(conn, "conversation", cid)
    assert {:ok, []} = Query.all(conn, "SELECT id FROM runs WHERE via = 'nap'")
  end

  test "nap defaults fold full leaf chunks and leave a substantial recent tail", %{conn: conn} do
    cid = insert_conversation(conn)
    seed_events(conn, cid, 60)

    ranges = Agent.start_link(fn -> [] end) |> elem(1)

    model = fn %{range: range} ->
      Agent.update(ranges, &[range | &1])
      {:ok, %{summary: "summary #{range.lo}-#{range.hi}", usage: %{}, model_key: "team"}}
    end

    assert {:ok, :committed, _} =
             Nap.perform(conn, %{scope_type: "conversation", scope_id: cid, model: model})

    seen = Agent.get(ranges, &Enum.reverse/1)
    assert seen == [%{lo: 1, hi: Nap.leaf_events()}]
    assert {:ok, cursor} = Summaries.cursor(conn, "conversation", cid)
    assert cursor.committed_hi == Nap.leaf_events()
  end

  test "nap never recursively summarizes its own memory/nap events and bridges nap gaps", %{
    conn: conn
  } do
    cid = insert_conversation(conn)
    seed_events(conn, cid, 8)

    sources = Agent.start_link(fn -> [] end) |> elem(1)

    model = fn %{source: source, range: range} ->
      Agent.update(sources, &[{range, source} | &1])

      {:ok,
       %{
         summary: "digest #{range.lo}-#{range.hi}",
         usage: %{"input_tokens" => 12, "output_tokens" => 6},
         model_key: "deepseek"
       }}
    end

    opts = %{
      scope_type: "conversation",
      scope_id: cid,
      model: model,
      leaf_events: 4,
      tail_events: 0,
      max_chunks: 4
    }

    assert {:ok, :committed, _} = Nap.perform(conn, opts)
    {:ok, nap_runs_after_first} = Query.all(conn, "SELECT id FROM runs WHERE via = 'nap'")
    # 2 leaves ([1..4], [5..8]) + 1 parent ([1..8]) = 3 nap runs
    assert length(nap_runs_after_first) == 3

    # Running nap repeatedly must be a strict noop even with tail_events: 0;
    # the 6 events appended by those 3 nap runs (model + end-run) must never be summarized.
    for _ <- 1..5 do
      assert {:ok, :noop, _} = Nap.perform(conn, opts)
    end

    {:ok, nap_runs_after_repeats} = Query.all(conn, "SELECT id FROM runs WHERE via = 'nap'")
    assert length(nap_runs_after_repeats) == 3

    # Append 4 new real events AFTER the nap events (leaving a sequence gap where nap events sit).
    {:ok, %{max_seq: max_seq}} = Query.one(conn, "SELECT MAX(sequence) AS max_seq FROM events")

    Enum.each(1..4, fn offset ->
      insert_event(conn, cid, max_seq + offset, "prompt", %{"text" => "later #{offset}"})
    end)

    assert {:ok, :committed, _} = Nap.perform(conn, opts)
    {:ok, cursor} = Summaries.cursor(conn, "conversation", cid)
    assert cursor.committed_hi == max_seq + 4

    # No summarizer input ever contained agent:memory or nap end-run events.
    recorded = Agent.get(sources, &Enum.reverse/1)

    Enum.each(recorded, fn {_range, source} ->
      refute source =~ "agent:memory"
      refute source =~ "end-run"
    end)

    # Conversation history excludes internal nap run raw events while keeping committed summaries.
    {:ok, history} = Omunculus.Store.conversation_history(conn, cid)
    refute Enum.any?(history, &(&1["kind"] == "model" and &1["text"] =~ "digest "))
    assert Enum.any?(history, &(&1["kind"] == "summary"))
  end

  test "nap resolves configured team model instead of models.fake and invokes it", %{conn: conn} do
    cid = insert_conversation(conn)
    seed_events(conn, cid, 4)

    script_id = "nap-team-model-#{System.unique_integer([:positive])}"
    parent = self()

    Omunculus.Test.ScriptedModel.put(script_id, fn prompt, tools, _call, record ->
      send(parent, {:nap_prompt, prompt, tools})

      reply = %{
        "content" => "Real model summary for range",
        "model" => "deepseek-v4.1-flash",
        "usage" => %{"prompt_tokens" => 40, "completion_tokens" => 15}
      }

      :ok = record.(reply)
      {:ok, reply["content"]}
    end)

    config =
      struct(Omunculus.Config,
        default_agent: "concierge",
        models: %{
          "fake" => %{api: "module", module: Omunculus.Model.Fake, input: %{}},
          "deepseek" => %{
            api: "module",
            module: Omunculus.Test.ScriptedModel,
            input: %{"params" => %{"script" => script_id}}
          }
        },
        agents: %{
          "concierge" => %{depth: 0, model: "deepseek", workflow_only: false},
          "investigator" => %{depth: 1, model: "deepseek", workflow_only: false}
        }
      )

    assert Nap.model_key(config, %{source_agent: "concierge"}) == "deepseek"
    assert Nap.model_key(config) == "deepseek"

    # Dedicated memory model takes precedence when present.
    with_memory =
      put_in(config.models["memory"], %{
        api: "module",
        module: Omunculus.Test.ScriptedModel,
        input: %{"params" => %{"script" => script_id}}
      })

    assert Nap.model_key(with_memory, %{source_agent: "concierge"}) == "memory"

    assert {:ok, :committed, _} =
             Nap.perform(conn, %{
               scope_type: "conversation",
               scope_id: cid,
               config: config,
               source_agent: "concierge",
               leaf_events: 4,
               tail_events: 0
             })

    assert_receive {:nap_prompt, prompt_text, []}
    assert prompt_text =~ "message 1"

    {:ok, [summary]} = Omunculus.Store.conversation_summaries(conn, cid)
    assert summary["summary"] == "Real model summary for range"

    {:ok, [event]} =
      Query.all(conn, "SELECT body FROM events WHERE type = 'model' ORDER BY sequence")

    decoded = Jason.decode!(event.body)
    assert decoded["model_key"] == "deepseek"
    assert decoded["model"] == "deepseek-v4.1-flash"
    assert decoded["usage"] == %{"prompt_tokens" => 40, "completion_tokens" => 15}
  end

  test "nap skips instead of running on models.fake or stub text when no real model is configured",
       %{conn: conn} do
    cid = insert_conversation(conn)
    seed_events(conn, cid, 4)

    fake_only =
      struct(Omunculus.Config,
        default_agent: "concierge",
        models: %{
          "fake" => %{api: "module", module: Omunculus.Model.Fake, input: %{}}
        },
        agents: %{
          "concierge" => %{depth: 0, model: "fake", workflow_only: false}
        }
      )

    assert Nap.model_key(fake_only, %{source_agent: "concierge"}) == nil

    assert {:ok, :noop, %{reason: :no_model}} =
             Nap.perform(conn, %{
               scope_type: "conversation",
               scope_id: cid,
               config: fake_only,
               source_agent: "concierge",
               leaf_events: 4,
               tail_events: 0
             })

    assert {:ok, :noop} =
             Nap.enqueue(conn, %{
               scope_type: "conversation",
               scope_id: cid,
               config: fake_only,
               source_agent: "concierge"
             })

    # Without any model or config, perform also noops instead of writing a stub string.
    assert {:ok, :noop, %{reason: :no_model}} =
             Nap.perform(conn, %{
               scope_type: "conversation",
               scope_id: cid,
               leaf_events: 4,
               tail_events: 0
             })

    assert {:ok, []} = Query.all(conn, "SELECT id FROM runs WHERE via = 'nap'")
    assert {:ok, nil} = Summaries.cursor(conn, "conversation", cid)
  end

  test "standard pack with models = { team = ... } resolves nap to the configured team model" do
    dir = Omunculus.Fixtures.tmp_dir()
    pack_dir = Path.expand("../../../priv/packs/standard", __DIR__)
    tools_dir = Path.expand("../../../priv/tools", __DIR__)
    sandbox_js = Path.expand("../../../priv/sandbox.js", __DIR__)

    toml = """
    [execution]
    backend = "bubblewrap"
    runtimes = ["/usr"]
    environment = ["PATH"]
    timeout_ms = 30000
    max_output_bytes = 1048576
    max_concurrent = 4
    max_queue = 64
    queue_timeout_ms = 30000
    resources = ["sandbox.write", "sandbox.network"]

    [execution.sandbox]
    script = #{inspect(sandbox_js)}
    command = ["deno", "run"]
    runner = 'exec "$@"'
    exec = 'exec "$@"'

    [store]
    path = ".omunculus/store.sqlite3"

    [tools]
    paths = [#{inspect(tools_dir)}]

    [models.fake]
    api = "module"
    module = "Omunculus.Model.Fake"

    [models.deepseek]
    api = "openai-completions"
    url = "http://127.0.0.1:1/v1"
    model = "deepseek-v4.1-flash"
    timeout_ms = 5000

    [policy]
    default_agent = "concierge"
    assemble = "assemble"
    max_retries = 3
    max_reopens = 3

    [[packs]]
    path = #{inspect(pack_dir)}
    models = { team = "deepseek" }
    """

    path = Path.join(dir, "omunculus.toml")
    File.write!(path, toml)

    assert {:ok, config} = Omunculus.Config.load(path)
    assert Nap.model_key(config, %{source_agent: "concierge"}) == "deepseek"
    assert Nap.model_key(config, %{source_agent: "investigator"}) == "deepseek"
    assert Nap.model_key(config) == "deepseek"
  end
end
