defmodule Omunculus.GuiChatTest do
  use ExUnit.Case, async: true

  alias Omunculus.GuiModules

  @modules [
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
    "Projects"
  ]

  # The snapshot the probe recorded: a concierge root work (depth 0), a
  # depth-1 investigator and coordinator work without a workflow and the
  # coordinator's depth-2 work through the delivery workflow. It goes in by the
  # environment: a single command-line argument is capped at 128 KiB on Linux
  # and the modules already fill most of the one deno's script takes.
  @snapshot File.read!(Path.expand("../support/fixtures/three_depth_snapshot.json", __DIR__))

  @fixtures """
  const snapshot = JSON.parse(Deno.env.get("SNAPSHOT"));
  const check = (ok, what, value) => { if (!ok) throw Error(what + " " + JSON.stringify(value)); };
  const human = {kind: "human", issuer: "local", subject: "person"};
  const agent = name => ({kind: "agent", agent: name});
  const idOf = who => snapshot.works.find(work => work.assignee === who).id;
  const root = idOf("concierge"), investigator = idOf("investigator"), coordinator = idOf("coordinator"), checker = idOf("checker");
  const progress = (runs, requests) => Progress.build({me: human, works: snapshot.works, runs, requests: requests || [], lanes: {}, rootAgent: "concierge", now: 2000});
  const reopened = snapshot.runs.map(run => run.work_id === checker && run.agent === "checker" ? Object.assign({}, run, {status: "open"}) : run);
  const asking = {id: "q1", status: "pending", arbiter: human, requester: agent("checker"), work_id: checker, reason: "Which footer?", origins: {}};
  const conversation = (id, created_at) => ({id, created_at});
  const project = fields => Object.assign({reachable: true, conversations: [], works: [], summaries: {}, seen: ""}, fields);
  const idle = {started: true, running: 0, waiting: 0, finished: true, failed: false};
  """

  defp run!(assertions) do
    assert {"", 0} = GuiModules.run(@modules, @fixtures <> assertions, [{"SNAPSHOT", @snapshot}])
  end

  test "the project group: a question for you beats a running work" do
    run!("""
    const both = Projects.group(project({
      conversations: [conversation("asks", "2026-11-01"), conversation("runs", "2026-11-02")],
      summaries: {asks: {started: true, running: 0, waiting: 1}, runs: {started: true, running: 1, waiting: 0}}
    }));
    check(both.group === "needs-you", "needs-you wins", both);
    check(both.group !== "working", "not working", both);
    const alone = Projects.group(project({
      conversations: [conversation("runs", "2026-11-02")], summaries: {runs: {started: true, running: 1, waiting: 0}}
    }));
    check(alone.group === "working", "working", alone);
    const broken = Projects.group(project({
      conversations: [conversation("c", "2026-11-02")],
      summaries: {c: {started: true, running: 0, waiting: 0, finished: false, failed: true}}
    }));
    check(broken.group === "needs-you", "a broken work needs you", broken);
    """)
  end

  test "a project with no works, or only settled ones, is quiet" do
    run!("""
    const empty = Projects.group(project({}));
    check(empty.group === "quiet" && !empty.unread && empty.last.at === "" && !empty.reading, "empty", empty);
    const settled = project({
      conversations: [conversation("c", "2026-11-01T10:00:00Z")], summaries: {c: idle},
      works: [{title: "Look", state: "done", updated_at: "2026-11-02T10:00:00Z"}, {title: "Old", state: "done", updated_at: "2026-11-01T10:00:00Z"}]
    });
    const never = Projects.group(settled);
    check(never.group === "quiet" && never.unread, "unread before it was seen", never);
    check(never.last.at === "2026-11-02T10:00:00Z" && never.last.text === "Look · done", "last", never);
    check(!Projects.group(Object.assign({}, settled, {seen: "2026-11-02T10:00:00Z"})).unread, "seen");
    const unread = project({conversations: [conversation("c", "2026-11-01")], summaries: {}});
    check(Projects.group(unread).reading, "a summary not read yet");
    """)
  end

  test "an unreachable project is quiet with its reason" do
    run!("""
    const down = Projects.group(project({
      reachable: false, conversations: [conversation("c", "2026-11-01")],
      summaries: {c: {started: true, running: 0, waiting: 2}}
    }));
    check(down.group === "quiet" && down.reason === "unreachable", "unreachable", down);
    check(Projects.group(project({})).reason === "", "reachable has none");
    """)
  end

  test "the chat is the oldest conversation the viewer may write in" do
    run!("""
    const some = [
      Object.assign(conversation("b", "2026-11-02"), {canWrite: true}),
      Object.assign(conversation("a", "2026-11-01"), {canWrite: false}),
      conversation("c", "2026-11-03")
    ];
    const chat = Chat.chat(some);
    check(chat.conversation.id === "b" && !chat.create, "oldest writable", chat);
    check(Chat.chat([some[1]]).create, "none writable");
    const none = Chat.chat([]);
    check(none.create && none.conversation === null, "none", none);
    """)
  end

  test "additional chats are opt-in: primary is default, selection is explicit" do
    run!("""
    const some = [
      conversation("b", "2026-11-02"),
      conversation("a", "2026-11-01"),
      conversation("c", "2026-11-03")
    ];
    const writable = Chat.chats(some);
    check(writable.map(each => each.id).join(), "a,b,c", writable);
    check(Chat.primary(some).id, "a", Chat.primary(some));
    check(Chat.chat(some).conversation.id, "a", "default is primary");
    check(Chat.chat(some, undefined).conversation.id, "a", "undefined keeps primary");
    check(Chat.chat(some, "").conversation.id, "a", "empty keeps primary");
    const picked = Chat.chat(some, "c");
    check(picked.conversation.id === "c" && !picked.create, "explicit selection", picked);
    check(Chat.chat(some, "missing").conversation.id, "a", "unknown falls back to primary");
    const limited = [
      conversation("a", "2026-11-01"),
      Object.assign(conversation("b", "2026-11-02"), {canWrite: false}),
      conversation("c", "2026-11-03")
    ];
    check(Chat.chats(limited).map(each => each.id).join(), "a,c", "non-writable excluded");
    check(Chat.chat(limited, "b").conversation.id, "a", "non-writable selection falls back to primary");
    check(Chat.chat([]).create && Chat.primary([]) === null, "none", Chat.chat([]));
    """)
  end

  test "a work's depth is derived from its runs, else from its parents" do
    run!("""
    const depths = Chat.depths(snapshot);
    check(depths[root] === 0 && depths[investigator] === 1 && depths[coordinator] === 1 && depths[checker] === 2, "from runs", depths);
    const without = Chat.depths({works: snapshot.works, runs: []});
    check(without[root] === 0 && without[investigator] === 1 && without[coordinator] === 1 && without[checker] === 2, "from parents", without);
    const mixed = Chat.depths({
      works: [{id: "r", parent_id: null}, {id: "c", parent_id: "r"}, {id: "d", parent_id: "c"}],
      runs: [{work_id: "c", depth: "3"}, {work_id: "c", depth: "4"}]
    });
    check(mixed.r === 0 && mixed.c === 3 && mixed.d === 4, "the runs win over the chain", mixed);
    """)
  end

  test "work kinds follow depth and workflow" do
    run!("""
    const kind = id => Chat.kind(snapshot.works.find(work => work.id === id), snapshot);
    check(kind(root) === "topic", "root", kind(root));
    check(kind(investigator) === "round", "investigator", kind(investigator));
    check(kind(coordinator) === "round", "coordinator", kind(coordinator));
    check(kind(checker) === "item", "delivery", kind(checker));
    const flowing = {works: snapshot.works.map(work => work.id === root ? Object.assign({}, work, {workflow: "delivery"}) : work), runs: snapshot.runs};
    check(Chat.kind(flowing.works[0], flowing) === "topic", "a workflow does not make the root an item");
    """)
  end

  test "the tree groups the works below the topic by state" do
    run!("""
    const done = Tree.byState(progress(snapshot.runs), snapshot);
    check(done["needs-you"].length === 0 && done.working.length === 0, "all done", done);
    check(done.done.map(entry => entry.work).join() === [investigator, coordinator].join(), "entries", done.done);
    const lead = done.done[1];
    check(lead.kind === "round" && lead.assignee === "coordinator" && lead.depth === 1 && !lead.waitsForYou, "coordinator", lead);
    const item = lead.kids[0];
    check(item.work === checker && item.kind === "item" && item.workflow === "delivery" && item.stage === "check"
      && item.depth === 2 && item.state === "done" && item.title !== "", "delivery item", item);

    const live = Tree.byState(progress(reopened), snapshot);
    check(live.working.map(entry => entry.work).join() === [coordinator].join() && live.working[0].kids[0].state === "working", "working", live);
    check(live.done.map(entry => entry.work).join() === [investigator].join(), "the rest stays done", live);

    const asked = Tree.byState(progress(snapshot.runs, [asking]), snapshot);
    check(asked["needs-you"].length === 1 && asked.working.length === 0, "needs you wins", asked);
    check(asked["needs-you"][0].kids[0].waitsForYou, "the work that asks waits on you", asked);
    """)
  end

  test "the focus is a work and every work below it" do
    run!("""
    const groups = Tree.byState(progress(snapshot.runs), snapshot);
    check(Tree.focus(groups, coordinator).join() === [coordinator, checker].join(), "work and below");
    check(Tree.focus(groups, checker).join() === checker, "a leaf");
    check(Tree.focus(groups, "") === null && Tree.focus(groups, "unknown") === null && Tree.focus(groups, root) === null, "none");
    const ids = Tree.focus(groups, coordinator);
    check(Tree.inFocus(ids, checker) && !Tree.inFocus(ids, investigator) && Tree.inFocus(null, investigator), "filter");
    check(Tree.select("", coordinator) === coordinator && Tree.select(coordinator, coordinator) === "" && Tree.select(coordinator, checker) === checker, "select");
    """)
  end

  test "a broken work needs you in the group and in the tree, one rule" do
    run!("""
    const broke = id => snapshot.works.map(work => work.id === id ? Object.assign({}, work, {state: "waiting", waiting: null}) : work);
    const works = broke(coordinator);
    const sick = project({conversations: [conversation("c", "2026-11-01")], summaries: {c: idle}, works});
    check(Projects.group(sick).group === "needs-you", "a broken work needs you", Projects.group(sick));
    const broken = {works, runs: snapshot.runs};
    const tree = Tree.byState(Progress.build({me: human, works, runs: snapshot.runs, requests: [], lanes: {}, rootAgent: "concierge", now: 2000}), broken);
    check(tree["needs-you"].map(entry => entry.work).join() === coordinator && tree["needs-you"][0].broken, "in the tree", tree);
    const well = project({conversations: [conversation("c", "2026-11-01")], summaries: {c: idle}, works: snapshot.works});
    check(Projects.group(well).group === "quiet", "no broken work, no request", Projects.group(well));
    const calm = Tree.byState(progress(snapshot.runs), snapshot);
    check(calm["needs-you"].length === 0, "not needs-you in the tree either", calm);
    """)
  end

  test "an unreachable project is read as not unread, and nothing dates an empty one" do
    run!("""
    const down = Projects.group(project({reachable: false, works: [{title: "A", state: "done", updated_at: "2026-11-02"}]}));
    check(!down.unread, "unreachable is not unread", down);
    const bare = Projects.group(project({conversations: [{id: "c"}], summaries: {c: idle}}));
    check(bare.last.at === "" && !bare.unread, "nothing to date it", bare);
    """)
  end

  test "a cycle of parents ends" do
    run!("""
    const cycle = Chat.depths({works: [{id: "a", parent_id: "b"}, {id: "b", parent_id: "a"}], runs: []});
    check(Number.isInteger(cycle.a) && Number.isInteger(cycle.b), "ends", cycle);
    """)
  end

  test "several conversations, and the topic as an entry" do
    run!("""
    const row = (id, parent, conversation, state, extra) => Object.assign({
      id, parent_id: parent, conversation_id: conversation, assignee: id, title: id, workflow: null, stage: null,
      state, waiting: state === "waiting" ? "message" : null, created_at: "2026-11-0" + (id.length) + "T10:00:00Z", updated_at: "2026-11-05T10:00:00Z"
    }, extra || {});
    const run = (work, depth) => ({id: "r" + work, status: "done", depth: String(depth), work_id: work, agent: work});
    const build = (works, runs, requests) => ({
      snapshot: {works, runs},
      progress: Progress.build({me: human, works, runs, requests: requests || [], lanes: {}, rootAgent: "t", now: 2000})
    });
    const two = build(
      [row("t", null, "c1", "waiting"), row("t2", null, "c2", "waiting"), row("kid", "t", "c1", "done"), row("kid2", "t2", "c2", "done")],
      [run("t", 0), run("t2", 0), run("kid", 1), run("kid2", 1)]
    );
    const groups = Tree.byState(two.progress, two.snapshot);
    check(groups.done.map(entry => entry.work).sort().join() === "kid,kid2", "both children are entries", groups);

    const alone = build([row("t", null, "c1", "waiting")], [run("t", 0)]);
    const none = Tree.byState(alone.progress, alone.snapshot);
    check(Object.values(none).every(list => list.length === 0), "a topic without works is no entry", none);

    const asked = build([row("t", null, "c1", "waiting"), row("kid", "t", "c1", "done")], [run("t", 0), run("kid", 1)],
      [{id: "q", status: "pending", arbiter: human, requester: agent("t"), work_id: "t", reason: "Which?", origins: {}}]);
    const you = Tree.byState(asked.progress, asked.snapshot);
    check(you["needs-you"].map(entry => entry.work).join() === "t" && you["needs-you"][0].kind === "topic", "a topic that asks you is an entry", you);

    const hurt = build([row("t", null, "c1", "waiting", {waiting: null})], [run("t", 0)]);
    const sick = Tree.byState(hurt.progress, hurt.snapshot);
    check(sick["needs-you"].map(entry => entry.work).join() === "t", "a broken topic is an entry", sick);
    """)
  end

  test "a tree of some works keeps them as its roots, with what they handed down" do
    run!("""
    const whole = progress(snapshot.runs);
    const part = Tree.within(whole, [coordinator, "no-such-work"]);
    check(part.roots.length === 1 && part.roots[0].work === coordinator, "one root, the unknown left out", part.roots.map(node => node.work));
    check(Tree.kids(part.roots[0]).some(node => node.work === checker), "its works below stay", "");
    check(part.flat === whole.flat && whole.roots.length === 1, "the whole is not changed", whole.roots.length);
    check(Tree.within(null, [root]) === null, "no progress, none", "");
    """)
  end
end
