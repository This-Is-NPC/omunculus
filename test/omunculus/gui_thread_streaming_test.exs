defmodule Omunculus.GuiThreadStreamingTest do
  use ExUnit.Case, async: true

  @modules [
    "Model",
    "Phrases",
    "Requests",
    "Questions",
    "Usage",
    "Time",
    "Events",
    "Progress",
    "Jobs",
    "Pending",
    "Chat",
    "Tree",
    "ThreadRows"
  ]

  test "live run.delta streaming creates/updates the visible turn row and transitions cleanly to the final reply" do
    script = """
    const check = (got, want) => { if (JSON.stringify(got) !== JSON.stringify(want)) throw Error(JSON.stringify(got) + " != " + JSON.stringify(want)); };

    // Minimal ListModel mirror matching Conversation.qml's thread ListModel semantics.
    const makeModel = () => {
      const items = [];
      return {
        get count() { return items.length; },
        get: row => items[row],
        append: entry => { items.push(Object.assign({}, entry)); },
        setProperty: (row, role, value) => { items[row][role] = value; }
      };
    };

    const thread = makeModel();
    const rowsModel = makeModel();
    const applyEdits = built => {
      for (const edit of Tree.edits(rowsModel, built.map(r => r.key))) {
        if (edit.kind === "insert") rowsModel.append({key: built[edit.at].key, kind: built[edit.at].kind});
      }
    };

    const progressWorking = {
      now: {state: "working", agent: "concierge", doing: "Thinking", since: 100, round: 0, loose: true},
      path: [], flat: [], roots: []
    };

    // 1. Prompt arrives, then start-run inserts an empty streaming turn.
    thread.append({kind: "speech", key: "", who: "you", mine: true, text: "Hello", partial: "", streaming: false, steps: "[]", files: "[]", at: 100, pending: false});
    thread.append({kind: "turn", key: "run_1", who: "concierge", mine: false, text: "", partial: "", streaming: true, steps: "[]", files: "[]", at: 101, pending: false});

    const builtStart = Tree.stream({progress: progressWorking, scope: "", opened: {}, dialogue: Tree.spoken(thread)});
    applyEdits(builtStart);
    check(builtStart.map(r => r.key), ["entry::0", "entry::1"]);
    check(builtStart[1].role, "turn");
    check(Progress.speaking({agent: "concierge"}, thread), false);
    check(Progress.working(progressWorking, "", "concierge", thread).agent, "concierge");

    // 2. First run.delta updates partial; the turn row stays keyed in place and takes over from the live line.
    thread.setProperty(1, "partial", thread.get(1).partial + "Here is **a live");
    check(Events.closed(thread.get(1).partial), "Here is **a live**");
    check(Progress.speaking({agent: "concierge"}, thread), true);
    check(Progress.working(progressWorking, "", "concierge", thread), null);

    // 3. Second run.delta accumulates cleanly without duplicating rows.
    thread.setProperty(1, "partial", thread.get(1).partial + " reply**.");
    const builtMid = Tree.stream({progress: progressWorking, scope: "", opened: {}, dialogue: Tree.spoken(thread)});
    check(Tree.edits(rowsModel, builtMid.map(r => r.key)), []);
    check(thread.get(1).partial, "Here is **a live reply**.");

    // 4. Final model event commits text and clears partial, then end-run clears streaming.
    const committed = Model.text({content: [{type: "text", text: "Here is **a live reply**."}]});
    thread.setProperty(1, "partial", "");
    thread.setProperty(1, "text", committed);
    thread.setProperty(1, "streaming", false);

    const builtEnd = Tree.stream({progress: null, scope: "", opened: {}, dialogue: Tree.spoken(thread)});
    check(Tree.edits(rowsModel, builtEnd.map(r => r.key)), []);
    check(thread.get(1).text, "Here is **a live reply**.");
    check(thread.get(1).partial, "");
    check(thread.get(1).streaming, false);
    check(Progress.speaking({agent: "concierge"}, thread), false);
    """

    assert {"", 0} = Omunculus.GuiModules.run(@modules, script)
  end

  test "run.delta arriving before start-run synthesizes a live turn row and end-run cancellation preserves streamed text" do
    script = """
    const check = (got, want) => { if (JSON.stringify(got) !== JSON.stringify(want)) throw Error(JSON.stringify(got) + " != " + JSON.stringify(want)); };

    const items = [];
    const thread = {
      get count() { return items.length; },
      get: row => items[row],
      append: entry => { items.push(Object.assign({}, entry)); },
      setProperty: (row, role, value) => { items[row][role] = value; }
    };

    // Synthesize turn row on early run.delta before start-run arrives.
    const rows = {};
    const handleDelta = event => {
      let place = rows[event.run_id];
      if (place === undefined) {
        thread.append({kind: "turn", key: event.run_id, who: event.agent || "concierge", text: "", partial: event.text, streaming: true, steps: "[]", files: "[]", at: 200, pending: false});
        place = {row: thread.count - 1};
        rows[event.run_id] = place;
      } else {
        thread.setProperty(place.row, "partial", thread.get(place.row).partial + event.text);
      }
    };

    handleDelta({type: "run.delta", run_id: "run_early", agent: "concierge", text: "Part one. "});
    handleDelta({type: "run.delta", run_id: "run_early", agent: "concierge", text: "Part two."});
    check(thread.count, 1);
    check(Tree.spoken(thread).map(e => e.role), ["turn"]);
    check(thread.get(0).partial, "Part one. Part two.");
    check(thread.get(0).streaming, true);

    // Late start-run updates the existing row in place rather than duplicating.
    const place = rows["run_early"];
    thread.setProperty(place.row, "who", "concierge");
    thread.setProperty(place.row, "streaming", true);
    check(thread.count, 1);

    // Cancelled end-run promotes partial text into text so words are not lost on Stop.
    const entry = thread.get(place.row);
    if (entry.partial !== "") {
      thread.setProperty(place.row, "text", entry.text === "" ? entry.partial : entry.text + "\\n\\n" + entry.partial);
    }
    thread.setProperty(place.row, "streaming", false);
    thread.setProperty(place.row, "partial", "");
    check(thread.get(0).text, "Part one. Part two.");
    check(thread.get(0).partial, "");
    check(thread.get(0).streaming, false);
    """

    assert {"", 0} = Omunculus.GuiModules.run(@modules, script)
  end

  test "Conversation, ThreadView, and TimelineView wire live streaming updates and layout sync" do
    root = Path.expand("../..", __DIR__)
    conversation = File.read!(Path.join(root, "apps/kit/client/Conversation.qml"))
    thread_view = File.read!(Path.join(root, "apps/kit/views/ThreadView.qml"))
    timeline_view = File.read!(Path.join(root, "apps/console/TimelineView.qml"))

    # ListModel mutations happen before revision counters increment so bindings read fresh values.
    assert conversation =~
             ~r/threads\[place\.thread\]\.setProperty\(place\.row,\s*role,\s*value\)\s+edited\+\+/

    assert conversation =~ ~r/model\.append\([\s\S]+?\)\s+appended\+\+/

    # Conversation tracks activeRunId, streaming, stopRun, and synthesizes rows for early run.delta.
    assert conversation =~ "property string activeRunId:"
    assert conversation =~ "readonly property bool streaming:"
    assert conversation =~ "function stopRun("
    assert conversation =~ ~r/if \(event\.type === "run\.delta"\)/
    assert conversation =~ ~r/if \(place === undefined && event\.run_id\)/
    assert conversation =~ ~r/case "device_auth":/
    assert conversation =~ ~r/case "budget_warning":/
    assert conversation =~ ~r/body\.cancelled/

    # ThreadView re-lays out delegates on live edits, replay, clear, and visibility changes.
    assert thread_view =~ "function onEditedChanged()"
    assert thread_view =~ "function onCleared()"
    assert thread_view =~ "function onReplayed()"
    assert thread_view =~ "onVisibleChanged:"
    assert thread_view =~ "function recheck()"
    assert thread_view =~ "forceLayout()"

    # Console TimelineView resets when switching project or conversation.
    assert timeline_view =~ "onProjectChanged()"
    assert timeline_view =~ "onConversationIdChanged()"
  end
end
