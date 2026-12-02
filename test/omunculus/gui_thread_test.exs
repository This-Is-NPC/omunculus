defmodule Omunculus.GuiThreadTest do
  use ExUnit.Case, async: true

  test "day markers stand before the first top-level row of each day" do
    script = """
    const check = (got, want) => { if (JSON.stringify(got) !== JSON.stringify(want)) throw Error(JSON.stringify(got) + " != " + JSON.stringify(want)); };
    const noon = (day) => new Date(2026, 10, day, 12, 0, 0).getTime() / 1000;
    const now = new Date(2026, 10, 24, 15, 0, 0).getTime();
    const entry = (key, at, depth) => ({kind: "entry", key, at, depth});
    const rows = [entry("a", noon(22), 0), entry("b", noon(22) + 60, 0), {kind: "work", key: "w", node: {created: noon(23)}, depth: 0},
      entry("deep", noon(24), 1), entry("c", Infinity, 0), {kind: "stages", key: "s", depth: 1}];
    const out = ThreadRows.days(rows, now);
    check(out.map(row => row.key), ["day:2026-11-22", "a", "b", "day:2026-11-23", "w", "deep", "day:2026-11-24", "c", "s"]);
    check(out.filter(row => row.kind === "day").map(row => row.label), ["22 Nov", "Yesterday", "Today"]);
    """

    assert {"", 0} = Omunculus.GuiModules.run(["Time", "ThreadRows"], script)
  end

  test "a work opens its thread in place, after what hangs under it and before its works" do
    script = """
    const check = (got, want) => { if (JSON.stringify(got) !== JSON.stringify(want)) throw Error(JSON.stringify(got) + " != " + JSON.stringify(want)); };
    const work = (id, depth, kids, open) => ({kind: "work", key: "work:" + id, node: {work: id}, depth, rails: [], last: true, kids, open});
    const rows = [work("w1", 0, 1, true), {kind: "stages", key: "stages:w1", depth: 1}, {kind: "ask", key: "ask:r1", depth: 1}, work("w2", 1, 0, false)];
    const said = id => id === "w1" ? [{index: 0, at: 5, who: "dev", role: "turn"}, {index: 1, at: 6, who: "dev", role: "note"}] : [];
    check(ThreadRows.expand(rows, {w1: true}, said).map(row => row.key),
      ["work:w1", "stages:w1", "ask:r1", "entry:w1:0", "entry:w1:1", "work:w2"]);
    const last = ThreadRows.expand(rows.slice(0, 2), {w1: true}, said);
    check(last.map(row => row.key), ["work:w1", "stages:w1", "entry:w1:0", "entry:w1:1"]);
    check(last[2].depth, 1);
    check(last[2].through, true);
    check(ThreadRows.expand(rows, {}, said).map(row => row.key), rows.map(row => row.key));
    """

    assert {"", 0} = Omunculus.GuiModules.run(["Time", "ThreadRows"], script)
  end

  test "a light round is below the topic and goes through no workflow" do
    script = """
    const check = (got, want) => { if (JSON.stringify(got) !== JSON.stringify(want)) throw Error(JSON.stringify(got) + " != " + JSON.stringify(want)); };
    const works = [{id: "t", parent_id: null, workflow: ""}, {id: "r", parent_id: "t", workflow: ""}, {id: "i", parent_id: "t", workflow: "design"}];
    const kinds = ThreadRows.kinds(works, []);
    check(kinds, {t: "topic", r: "round", i: "item"});
    const node = work => ({work});
    check(ThreadRows.rounds({kind: "work", node: node("r")}, kinds), true);
    check(ThreadRows.rounds({kind: "work", node: node("i")}, kinds), false);
    check(ThreadRows.rounds({kind: "fold", nodes: [node("r"), node("r")]}, kinds), true);
    check(ThreadRows.rounds({kind: "fork", nodes: [node("r"), node("i")]}, kinds), false);
    check(ThreadRows.rounds({kind: "stages"}, kinds), false);
    """

    assert {"", 0} = Omunculus.GuiModules.run(["Time", "Chat", "ThreadRows"], script)
  end

  test "the said entries of a thread, and the edits that bring a list to new keys" do
    script = """
    const check = (got, want) => { if (JSON.stringify(got) !== JSON.stringify(want)) throw Error(JSON.stringify(got) + " != " + JSON.stringify(want)); };
    const model = list => ({count: list.length, get: row => list[row]});
    const said = Tree.spoken(model([
      {kind: "work", who: "a", at: 1}, {kind: "turn", who: "dev", at: 2}, {kind: "note", who: "dev", at: 3},
      {kind: "say", who: "me", at: 4, pending: true}, {kind: "mark", who: "", at: 5}, {kind: "request", who: "", at: 6}]));
    check(said, [{index: 1, at: 2, who: "dev", role: "turn"}, {index: 2, at: 3, who: "dev", role: "note"}, {index: 3, at: Infinity, who: "me", role: "speech"}]);
    // Applies the edits to a list of keys as a ListModel would.
    const apply = (have, want) => {
      const keys = have.slice();
      for (const edit of Tree.edits(model(have.map(key => ({key}))), want)) {
        if (edit.kind === "move") keys.splice(edit.to, 0, keys.splice(edit.from, 1)[0]);
        else if (edit.kind === "insert") keys.splice(edit.at, 0, want[edit.at]);
        else keys.splice(edit.at, edit.count);
      }
      return keys;
    };
    for (const [have, want] of [[[], ["a", "b"]], [["a", "b", "c"], ["a", "b", "c"]], [["a", "b", "c"], ["c", "a"]], [["a", "b"], ["x", "b", "y", "a"]], [["a", "b", "c"], []]])
      check(apply(have, want), want);
    check(Tree.edits(model([{key: "a"}, {key: "b"}]), ["a", "b"]), []);
    check(Tree.edits(model([{key: "a"}, {key: "b"}, {key: "c"}]), ["c", "a"]), [{kind: "move", from: 2, to: 0}, {kind: "remove", at: 2, count: 1}]);
    """

    assert {"", 0} =
             Omunculus.GuiModules.run(["Progress", "Pending", "Requests", "Chat", "Tree"], script)
  end

  test "the live line is hidden while the working agent's own turn streams" do
    script = """
    const check = (got, want) => { if (got !== want) throw Error(JSON.stringify(got) + " != " + JSON.stringify(want)); };
    const model = list => ({count: list.length, get: row => list[row]});
    const turn = fields => Object.assign({kind: "turn", streaming: true, who: "dev", text: "", partial: "", files: "[]", steps: "[]"}, fields);
    const live = {agent: "dev"};
    check(Progress.speaking(live, model([])), false);
    check(Progress.speaking(live, model([turn({})])), false);
    check(Progress.speaking(live, model([turn({partial: "Hel"})])), true);
    check(Progress.speaking(live, model([turn({text: "Hi", streaming: false})])), false);
    check(Progress.speaking(live, model([turn({text: "Hi", who: "other"})])), false);
    check(Progress.speaking(live, model([turn({steps: JSON.stringify([{hook: true, ok: true}])})])), false);
    check(Progress.speaking(live, model([turn({steps: JSON.stringify([{hook: false, ok: true}])})])), true);
    """

    assert {"", 0} = Omunculus.GuiModules.run(["Progress"], script)
  end

  test "who works shows as the live line unless that agent's own turn streams" do
    script = """
    const check = (got, want) => { if (JSON.stringify(got) !== JSON.stringify(want)) throw Error(JSON.stringify(got) + " != " + JSON.stringify(want)); };
    const model = list => ({count: list.length, get: row => list[row]});
    const progress = {now: {state: "working", agent: "dev", doing: "Reading", since: 5, round: 0, loose: false}, path: [], flat: []};
    const turn = fields => Object.assign({kind: "turn", streaming: true, who: "dev", text: "", partial: "", files: "[]", steps: "[]"}, fields);
    check(Progress.working(progress, "", "front", model([])).agent, "dev");
    check(Progress.working(progress, "", "front", model([])).chain, ["front"]);
    check(Progress.working(progress, "", "front", model([turn({partial: "Hel"})])), null);
    check(Progress.working(null, "", "front", model([])), null);
    check(Progress.working({now: {state: "idle"}}, "", "front", model([])), null);
    """

    assert {"", 0} = Omunculus.GuiModules.run(["Progress"], script)
  end

  test "a fold set by hand is a new object, the others kept" do
    script = """
    const check = (got, want) => { if (JSON.stringify(got) !== JSON.stringify(want)) throw Error(JSON.stringify(got) + " != " + JSON.stringify(want)); };
    const before = {a: true};
    const after = Tree.toggled(before, "b", false);
    check(after, {a: true, b: false});
    check(before, {a: true});
    check(Tree.toggled(after, "a", false), {a: false, b: false});
    """

    assert {"", 0} =
             Omunculus.GuiModules.run(["Progress", "Pending", "Requests", "Chat", "Tree"], script)
  end

  test "the title of a work is found among the tree's groups at any depth" do
    script = """
    const check = (got, want) => { if (got !== want) throw Error(JSON.stringify(got) + " != " + JSON.stringify(want)); };
    const groups = {working: [{work: "a", title: "Top", kids: [{work: "b", title: "Deep", kids: [{work: "c", title: "Deeper", kids: []}]}]}], done: [], "needs-you": []};
    check(ThreadRows.titleIn(groups, "c"), "Deeper");
    check(ThreadRows.titleIn(groups, "a"), "Top");
    check(ThreadRows.titleIn(groups, "zz"), "");
    """

    assert {"", 0} = Omunculus.GuiModules.run(["Time", "ThreadRows"], script)
  end

  test "expanding a three-depth chain in place repeats no work row at any depth" do
    script = """
    const check = (got, want) => { if (JSON.stringify(got) !== JSON.stringify(want)) throw Error(JSON.stringify(got) + " != " + JSON.stringify(want)); };
    const iso = t => new Date(t * 1000).toISOString();
    const human = {kind: "human", issuer: "local", subject: "1000"};
    const delivery = {name: "delivery", at: 1, steps: [{name: "build", agent: "builder"}, {name: "check", agent: "checker"}]};
    const works = [
      {id: "w0", title: "Create hello.txt", parent_id: null, assignee: "concierge", state: "done", created_at: iso(100), updated_at: iso(140)},
      {id: "w1", title: "Create hello.txt", parent_id: "w0", assignee: "coordinator", state: "done", created_at: iso(110), updated_at: iso(135)},
      {id: "w2", title: "Create hello.txt", parent_id: "w1", assignee: "checker", state: "done", created_at: iso(115), updated_at: iso(130)}
    ];
    const progress = Progress.build({me: human, works, lanes: {w2: delivery}, runs: [], requests: [], rootAgent: "concierge", now: 200});
    const said = id => [{index: 0, at: 120, who: id, role: "turn"}];
    const render = (opened, inside) => ThreadRows.expand(Tree.stream({progress, opened, details: said}), inside, said);

    // Depth 0: expanding concierge's own thread in place shows its entry before coordinator, without repeating concierge.
    const at0 = render({}, {w0: true});
    check(at0.map(row => row.key), ["work:w0", "entry:w0:0", "work:w1"]);
    check(at0.filter(row => row.kind === "work" && row.node.work === "w0").length, 1);

    // Depth 1: opening coordinator and expanding its thread in place shows coordinator once, its entry, then delivery.
    const at1 = render({w1: true}, {w1: true});
    check(at1.map(row => row.key), ["work:w0", "work:w1", "entry:w1:0", "work:w2", "stages:w2"]);
    check(at1.filter(row => row.kind === "work" && row.node.work === "w1").length, 1);

    // Depth 2: expanding delivery in place shows delivery once, its stages, then its own entry.
    const at2 = render({w1: true}, {w2: true});
    check(at2.map(row => row.key), ["work:w0", "work:w1", "work:w2", "stages:w2", "entry:w2:0"]);
    check(at2.filter(row => row.kind === "work" && row.node.work === "w2").length, 1);
    """

    assert {"", 0} =
             Omunculus.GuiModules.run(
               [
                 "Requests",
                 "Questions",
                 "Phrases",
                 "Usage",
                 "Time",
                 "Progress",
                 "Jobs",
                 "Pending",
                 "Chat",
                 "Tree",
                 "ThreadRows"
               ],
               script
             )
  end

  test "team exchange rows are hidden unless exchanges are shown" do
    script = """
    const check = (got, want) => { if (JSON.stringify(got) !== JSON.stringify(want)) throw Error(JSON.stringify(got) + " != " + JSON.stringify(want)); };
    const rows = [{kind: "work", key: "w"}, {kind: "team", key: "t"}, {kind: "ask", key: "a"}, {kind: "entry", key: "e"}];
    check(ThreadRows.exchanges(rows, false).map(row => row.key), ["w", "a", "e"]);
    check(ThreadRows.exchanges(rows, undefined).map(row => row.key), ["w", "a", "e"]);
    check(ThreadRows.exchanges(rows, true).map(row => row.key), ["w", "t", "a", "e"]);
    """

    assert {"", 0} = Omunculus.GuiModules.run(["Time", "Chat", "ThreadRows"], script)
  end
end
