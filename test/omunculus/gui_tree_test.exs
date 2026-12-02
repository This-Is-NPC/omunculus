defmodule Omunculus.GuiTreeTest do
  use ExUnit.Case, async: true

  alias Omunculus.GuiModules

  @modules [
    "Requests",
    "Questions",
    "Phrases",
    "Usage",
    "Time",
    "Chat",
    "Progress",
    "Jobs",
    "Pending",
    "Tree"
  ]

  # An agency run four levels deep, as the TREE page shows it: sales talks
  # with you; seller's sale (w1) handed down a design preview to design-lead
  # (w2, done, its design work w3 under it) and a question to language_lawyer
  # (w4, done) and the build to administrator (w5), who handed down the
  # toolsmith's set-up (w6, done) and six pages, surgeon then copilot: two
  # done, one working, one asking you through administrator > seller > sales,
  # two up next. `done` is the same run delivered, with the release.
  @fixtures """
  const check = (ok, what, value) => { if (!ok) throw Error(what + " " + JSON.stringify(value)); };
  const iso = t => new Date(t * 1000).toISOString();
  const human = {kind: "human", issuer: "local", subject: "1000"};
  const agent = name => ({kind: "agent", agent: name});
  const flow = (name, steps) => ({name, steps: steps.map(([step, who]) => ({name: step, agent: who}))});
  const sale = flow("sale", ["qualify", "design", "assess", "propose", "owner", "build"].map(step => [step, "seller"]));
  const design = flow("design", [["design", "designer"], ["review", "design-reviewer"], ["publish", "publisher"]]);
  const page = flow("page", [["build", "surgeon"], ["review", "copilot"]]);
  const agency = done => {
    const works = [], lanes = {};
    const work = (id, parent, assignee, created, state, lane, extra) => {
      works.push(Object.assign({id, title: id, parent_id: parent, assignee, state, created_at: iso(created), updated_at: iso(created + 100)}, extra || {}));
      lanes[id] = lane;
    };
    work("w1", null, "seller", 0, done ? "done" : "waiting", Object.assign({at: 5}, sale), {waiting: "child"});
    work("w2", "w1", "design-lead", 100, "done", null);
    work("w3", "w2", "designer", 200, "done", Object.assign({at: 2}, design));
    work("w4", "w1", "language_lawyer", 300, "done", null);
    work("w5", "w1", "administrator", 400, done ? "done" : "waiting", null, {waiting: "child"});
    work("w6", "w5", "toolsmith", 500, "done", null);
    ["home", "menu", "about", "order", "contact", "gallery"].forEach((name, i) => {
      const state = done || i < 2 ? "done" : i === 3 ? "waiting" : "open";
      work(name, "w5", "surgeon", 600 + i, state, Object.assign({at: state === "done" ? 1 : 0}, page), i === 3 ? {waiting: "request"} : {});
    });
    if (done) work("w7", "w5", "clerk", 900, "done", null);
    const low = {id: "q1", status: "escalated", arbiter: agent("administrator"), requester: agent("surgeon"), work_id: "order", reason: "Which photos?", origins: {}};
    const mid = {id: "q2", status: "escalated", arbiter: agent("seller"), requester: agent("administrator"), work_id: "w5", reason: "passed", origins: {p: low}};
    const up = {id: "q3", status: "escalated", arbiter: agent("sales"), requester: agent("seller"), work_id: "w1", reason: "passed", origins: {p: mid}};
    const top = {id: "q4", status: "pending", arbiter: human, requester: agent("sales"), work_id: null, reason: "Which photos?", origins: {p: up}};
    const runs = [{id: "r1", agent: "sales", status: "done"}].concat(done ? [] : [{id: "r2", agent: "surgeon", work_id: "about", status: "open", depth: 3}]);
    return Progress.build({me: human, works, lanes, runs, runStarts: {r2: 1900}, requests: done ? [] : [low, mid, up, top], rootAgent: "sales", now: 2000});
  };
  const live = agency(false);
  const delivered = agency(true);
  const shape = rows => rows.map(row => "  ".repeat(row.depth) + row.key).join("\\n");
  const tree = (progress, opened, keep) => Tree.rows(progress, opened || {}, keep === undefined ? null : keep);
  const nodes = progress => Object.fromEntries(progress.flat.map(node => [node.work, node]));
  """

  defp run!(assertions) do
    assert {"", 0} = GuiModules.run(@modules, @fixtures <> assertions)
  end

  test "the live tree lists the works in the order they were made, the done folded" do
    run!("""
    const rows = tree(live);
    const want = ["front", "  w1", "    w2", "    w4", "    w5", "      w6", "      home", "      menu", "      about", "      order", "      contact", "      gallery"].join("\\n");
    check(shape(rows) === want, "shape", shape(rows));
    const at = key => rows.find(row => row.key === key);
    check(at("w1").open && at("w1").stem && at("w1").parent === "front" && at("w1").last, "w1", at("w1"));
    check(at("w2").kids === 1 && !at("w2").open && !at("w2").stem && !at("w2").last, "a done work stays folded", at("w2"));
    check(at("order").node.state === "needs-you" && at("about").node.state === "working", "states", "");
    const root = live.roots[0];
    const made = (work, created) => Object.assign({}, root, {work, created, groups: [], children: []});
    const sorted = Tree.rows({front: null, roots: [root, made("late", 5000), made("early", -1)], flat: live.flat}, {w1: false}, null);
    check(sorted.map(row => row.key).join() === "early,w1,late", "roots in creation order", sorted.map(row => row.key));
    """)
  end

  test "rails carry a line down past the rows of a parent that is not last" do
    run!("""
    const rows = tree(live, {w2: true});
    const at = key => rows.find(row => row.key === key);
    check(shape(rows).startsWith(["front", "  w1", "    w2", "      w3", "    w4", "    w5"].join("\\n")), "opened in place", shape(rows));
    check(JSON.stringify(at("w1").rails) === "[]" && JSON.stringify(at("w2").rails) === "[false]", "under the last root", [at("w1").rails, at("w2").rails]);
    check(at("w3").depth === 3 && at("w3").last && JSON.stringify(at("w3").rails) === "[false,true]", "w2 is not last: its column goes on", at("w3"));
    const root = Tree.rows({front: null, roots: live.roots, flat: live.flat}, {}, null);
    check(root[0].key === "w1" && root[0].depth === 0 && root[1].depth === 1 && JSON.stringify(root[1].rails) === "[]", "no front: the roots at the top", shape(root));
    """)
  end

  test "a delivered run shows the roots' works, each folded by itself" do
    run!("""
    const rows = tree(delivered);
    check(shape(rows) === ["front", "  w1", "    w2", "    w4", "    w5"].join("\\n"), "roots open, the rest folded", shape(rows));
    const open = tree(delivered, {w5: true});
    check(shape(open).endsWith(["    w5", "      w6", "      home", "      menu", "      about", "      order", "      contact", "      gallery", "      w7"].join("\\n")), "w5 opened by hand", shape(open));
    check(tree(delivered, {w1: false}).length === 2, "a root folded by hand", "");
    """)
  end

  test "a work's state names whom it waits for, and its round" do
    run!("""
    const n = nodes(live);
    const say = node => JSON.stringify(Tree.stateOf(node));
    check(Tree.stateOf({state: "waiting", waitingOn: "surgeon, copilot"}).text === "WAITING FOR SURGEON, COPILOT", "a parent waits for its children", "");
    check(say(n.w5) === JSON.stringify({state: "needs-you", text: "WAITING FOR YOU"}), "a parent whose child asks you", say(n.w5));
    check(say(n.about) === JSON.stringify({state: "working", text: "WORKING"}), "working", say(n.about));
    check(say(n.order) === JSON.stringify({state: "needs-you", text: "WAITING FOR YOU"}), "asking you", say(n.order));
    check(say(n.w2) === JSON.stringify({state: "done", text: "DONE"}) && say(n.gallery) === JSON.stringify({state: "up-next", text: "UP NEXT"}), "done, next", "");
    check(Tree.stateOf(Object.assign({}, n.about, {round: 3})).text === "WORKING · ROUND 3", "round", "");
    check(Tree.stateOf({state: "waiting", waitingOn: "a message"}).text === "WAITING FOR A MESSAGE", "a message", "");
    check(Tree.stateOf({state: "waiting", waitingOn: "you"}).state === "needs-you", "a parent of a question for you", "");
    check(Tree.stateOf({state: "failed"}).text === "FAILED" && Tree.stateOf({state: "cancelled"}).text === "CANCELLED", "ends", "");
    check(Tree.frontState({state: "waiting", doing: "Waiting for seller"}).text === "WAITING FOR SELLER" && Tree.frontState({state: "idle", doing: ""}).text === "IDLE", "front", "");
    check(Tree.frontState({state: "working"}).text === "WORKING" && Tree.frontState({state: "needs-you"}).state === "needs-you", "front working", "");
    """)
  end

  test "the chart puts each work in the band of its level, a parent over its works" do
    run!("""
    const chart = Tree.chart(live);
    const cell = key => chart.cells.find(each => each.key === key);
    check(chart.levels === 4 && chart.cells.length === live.flat.length + 2, "four levels, every work, you and the front", chart.levels);
    check(cell("front").level === 0 && cell("you").level === 0 && cell("w1").level === 1 && cell("w3").level === 3 && cell("order").level === 3, "levels", "");
    check(chart.side.from === "you" && chart.side.to === "front" && cell("you").col < cell("front").col, "you beside the front", chart.side);
    const kids = chart.links.find(link => link.from === "w5").to;
    check(kids.length === 7 && cell("w5").col === (cell(kids[0]).col + cell(kids[kids.length - 1]).col) / 2, "a parent is centred over its works", kids);
    check(chart.cells.every(each => each.col >= 0 && chart.cells.filter(other => other.level === each.level && other.col === each.col).length === 1), "no two nodes share a place", "");
    check(Tree.chart(null).cells.length === 0, "nothing to draw", "");
    check(Tree.chart(delivered).brackets.length === 0, "no parallel works once all is done", Tree.chart(delivered).brackets);
    """)
  end

  test "the outline leads with you and the front agent, the works one level down" do
    run!("""
    const outline = Tree.stream({progress: live, lead: true});
    const head = outline.slice(0, 3);
    check(head[0].kind === "you" && head[1].kind === "front" && head[1].front.agent === "sales" && head[0].depth === 0 && head[1].depth === 0, "L0", head);
    check(head[2].kind === "work" && head[2].key === "work:w1" && head[2].depth === 1, "the works start at level 1", head[2]);
    check(Tree.lead(live).map(item => item.key).join() === "you,front" && Tree.lead({roots: live.roots, front: null}).length === 1 && Tree.lead(null).length === 0, "lead", "");
    check(Tree.stream({progress: live}).every(row => row.kind !== "you" && row.kind !== "front"), "the chat has no heads", "");
    check(Tree.levelOf(nodes(live).order, node => nodes(live)[node.parent] || null) === Tree.level(nodes(live).order), "one count of levels", "");
    """)
  end

  test "a request is labelled with the level of the work that made it, on that work's line" do
    run!("""
    const rows = Tree.stream({progress: live, me: human, opened: {w5: true}, requests: [
      {id: "q5", status: "pending", arbiter: human, requester: agent("administrator"), work_id: "w5", reason: "Which photos?", origins: {}, created_at: iso(1000)}]});
    const ask = rows.find(row => row.kind === "ask");
    check(ask && ask.id === "q5" && ask.level === "L2", "the level of the requesting work, not of whoever decides", ask);
    const work = rows.find(row => row.key === "work:w5");
    check(work.stem && ask.depth === work.depth + 1, "the work's line goes down to the request", work);
    const passed = Tree.stream({progress: live, me: human, requests: [
      {id: "q6", status: "pending", arbiter: human, requester: agent("sales"), work_id: null, reason: "Which photos?", created_at: iso(1000),
       origins: {p: {id: "q7", status: "escalated", arbiter: agent("sales"), requester: agent("seller"), work_id: "w1", reason: "Which photos?", origins: {}}}}]});
    const climbed = passed.find(row => row.kind === "ask");
    check(climbed && climbed.level === "L1" && climbed.depth === 1 && passed.find(row => row.key === "work:w1").stem, "a request passed up hangs on the work that first asked it", climbed);
    """)
  end

  test "separate finished requests keep their own work rows while closed children still fold" do
    run!("""
    const works = [
      {id: "r1", title: "First request", parent_id: null, assignee: "concierge", state: "done", created_at: iso(100), updated_at: iso(140)},
      {id: "c1", title: "Look", parent_id: "r1", assignee: "investigator", state: "done", created_at: iso(110), updated_at: iso(120)},
      {id: "c2", title: "Check", parent_id: "r1", assignee: "checker", state: "done", created_at: iso(125), updated_at: iso(135)},
      {id: "r2", title: "Second request", parent_id: null, assignee: "concierge", state: "done", created_at: iso(200), updated_at: iso(240)}
    ];
    const progress = Progress.build({me: human, works, lanes: {}, runs: [], requests: [], rootAgent: "concierge", now: 300});
    const dialogue = [
      {index: 0, at: 90, who: "me", role: "speech"},
      {index: 1, at: 150, who: "concierge", role: "turn"},
      {index: 2, at: 190, who: "me", role: "speech"},
      {index: 3, at: 250, who: "concierge", role: "turn"}
    ];
    const stream = Tree.stream({progress, dialogue});
    check(stream.map(row => row.key).join() === "entry::0,work:r1,fold:c1,entry::1,entry::2,work:r2,entry::3", "requests stay separate in time order", stream.map(row => row.key));
    const r1 = stream.find(row => row.key === "work:r1");
    const r2 = stream.find(row => row.key === "work:r2");
    const fold = stream.find(row => row.key === "fold:c1");
    check(r1 && r1.kind === "work" && r1.depth === 0 && r2 && r2.kind === "work" && r2.depth === 0, "each request is a root work row", [r1, r2]);
    check(fold && fold.kind === "fold" && fold.depth === 1 && fold.nodes.map(node => node.work).join() === "c1,c2", "closed children within one request still fold", fold);
    const bare = Tree.stream({progress});
    check(bare.map(row => row.key).join() === "work:r1,fold:c1,work:r2", "consecutive finished roots without dialogue do not fold together", bare.map(row => row.key));
    const outline = Tree.stream({progress, lead: true});
    check(outline.map(row => row.key).join() === "you,work:r1,fold:c1,work:r2", "outline keeps separate roots", outline.map(row => row.key));
    check(!outline.find(row => row.key === "work:r1").last && outline.find(row => row.key === "work:r2").last, "outline root last flags", outline.filter(row => row.kind === "work"));
    const unfolded = Tree.stream({progress, dialogue, opened: {"fold:c1": true}});
    check(unfolded.map(row => row.key).join() === "entry::0,work:r1,fold:c1,work:c1,work:c2,entry::1,entry::2,work:r2,entry::3", "unfolding child fold keeps requests separate", unfolded.map(row => row.key));
    const delegated = Progress.build({me: human, works, lanes: {}, runs: [], requests: [], rootAgent: "sales", now: 300});
    check(Tree.stream({progress: delegated, lead: true}).map(row => row.key).join() === "you,front,work:r1,fold:c1,work:r2", "delegated outline keeps separate roots", "");
    """)
  end

  test "a single closed child stays a work row in both the stream and TreeOutline roots mode" do
    run!("""
    const delivery = flow("delivery", [["build", "builder"], ["check", "checker"]]);
    const works = [
      {id: "w0", title: "Create hello.txt", parent_id: null, assignee: "concierge", state: "done", created_at: iso(100), updated_at: iso(140)},
      {id: "w1", title: "Create hello.txt", parent_id: "w0", assignee: "coordinator", state: "done", created_at: iso(110), updated_at: iso(135)},
      {id: "w2", title: "Create hello.txt", parent_id: "w1", assignee: "checker", state: "done", created_at: iso(115), updated_at: iso(130)}
    ];
    const progress = Progress.build({me: human, works, lanes: {w2: Object.assign({at: 1}, delivery)}, runs: [], requests: [], rootAgent: "concierge", now: 200});

    // Thread stream: concierge opens alone; coordinator is a folded work row, not a 1-node fold.
    const initial = Tree.stream({progress});
    check(initial.map(row => row.key).join() === "work:w0,work:w1", "single closed child stays a work row", initial.map(row => row.key));
    check(initial[1].kind === "work" && initial[1].kids === 1 && !initial[1].open, "coordinator starts closed with kids", initial[1]);

    // Opening coordinator reveals delivery once without repeating coordinator.
    const openedCoordinator = Tree.stream({progress, opened: {w1: true}});
    check(openedCoordinator.map(row => row.key).join() === "work:w0,work:w1,work:w2,stages:w2", "opening coordinator reveals delivery once", openedCoordinator.map(row => row.key));
    check(openedCoordinator.filter(row => row.key === "work:w1").length === 1, "no duplicate coordinator row", openedCoordinator);

    // TreeOutline roots mode (e.g. coordinator entry in panel TREE): unfolding shows coordinator once and delivery below it.
    const outlineFilter = rows => rows.filter(row => ["you", "front", "work", "fold", "fork"].includes(row.kind));
    const panelClosed = outlineFilter(Tree.stream({progress: Tree.within(progress, ["w1"]), opened: {}, lead: false}));
    check(panelClosed.map(row => row.key).join() === "work:w1", "panel root starts closed", panelClosed.map(row => row.key));
    check(panelClosed[0].kids === 1 && !panelClosed[0].open, "panel root knows it has one child", panelClosed[0]);

    const panelOpen = outlineFilter(Tree.stream({progress: Tree.within(progress, ["w1"]), opened: {w1: true}, lead: false}));
    check(panelOpen.map(row => row.key).join() === "work:w1,work:w2", "unfolding panel root shows delivery without repeating coordinator", panelOpen.map(row => row.key));
    check(panelOpen[0].depth === 0 && panelOpen[0].open && panelOpen[1].depth === 1 && panelOpen[1].kids === 0, "panel depths and leaf state", panelOpen);

    // TreeOutline roots mode from depth 0 across all three depths.
    const fromRoot = outlineFilter(Tree.stream({progress: Tree.within(progress, ["w0"]), opened: {w1: true}, lead: false}));
    check(fromRoot.map(row => row.key).join() === "work:w0,work:w1,work:w2", "all three depths appear once each", fromRoot.map(row => row.key));

    // Separated single closed children stay work rows while 2+ consecutive closed children still fold.
    const mixed = Progress.build({
      me: human,
      works: [
        {id: "p", title: "Root", parent_id: null, assignee: "concierge", state: "waiting", waiting: "child", created_at: iso(10), updated_at: iso(90)},
        {id: "a", title: "Solo A", parent_id: "p", assignee: "worker", state: "done", created_at: iso(20), updated_at: iso(30)},
        {id: "b", title: "Open B", parent_id: "p", assignee: "worker", state: "open", created_at: iso(40), updated_at: iso(50)},
        {id: "c", title: "Pair C", parent_id: "p", assignee: "worker", state: "done", created_at: iso(60), updated_at: iso(70)},
        {id: "d", title: "Pair D", parent_id: "p", assignee: "worker", state: "done", created_at: iso(75), updated_at: iso(85)}
      ],
      lanes: {}, runs: [], requests: [], rootAgent: "concierge", now: 100
    });
    check(Tree.stream({progress: mixed}).map(row => row.key).join() === "work:p,work:a,work:b,fold:c", "solo closed stays work, consecutive closed fold", "");
    """)
  end

  test "project-wide aggregates merge works, runs and requests from every readable conversation" do
    run!("""
    const works = [
      {id: "chat", title: "Chat", parent_id: null, assignee: "concierge", state: "done", created_at: iso(100), updated_at: iso(110), conversation_id: "c-chat"},
      {id: "other", title: "Other", parent_id: null, assignee: "builder", state: "waiting", created_at: iso(200), updated_at: iso(210), conversation_id: "c-other", waiting: "request"}
    ];
    const runs = [
      {id: "r-chat", work_id: "chat", agent: "concierge", status: "done", depth: 0},
      {id: "r-other", work_id: "other", agent: "builder", status: "done", depth: 1}
    ];
    const requests = [
      {id: "req1", status: "pending", arbiter: human, requester: agent("builder"), work_id: "other", reason: "Which footer?", origins: {}, created_at: iso(220)}
    ];
    const state = Tree.projectByState(works, runs, requests, {me: human, rootAgent: "concierge", now: 300});
    check(state.groups["needs-you"].some(entry => entry.work === "other"), "request in another conversation makes needs-you", state.groups);
    check(!state.groups.done.some(entry => entry.work === "other"), "not done", state.groups);
    check(state.depths.other === 1, "depth from project-wide run", state.depths);
    check(state.depths.chat === 0, "chat depth", state.depths);
    const other = state.groups["needs-you"].find(entry => entry.work === "other");
    check(other && other.waitsForYou, "work waits for you", other);
    """)
  end
end
