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
    "Projects",
    "Codec",
    "Analytics"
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

  test "the Codec's direct channel shows the last words, a turn being written first" do
    run!("""
    const said = (who, text, extra) => Object.assign({kind: "speech", who, text, stamp: "09:00", at: 1, streaming: false, partial: "", note: false}, extra || {});
    const input = entries => ({works: [], runs: [], requests: [], me: human, rootAgent: "concierge", entriesOf: key => key === "" ? entries : [], now: Date.parse("2026-11-02T12:00:00Z")});
    const quiet = Codec.channels(input([said("you", "fix it"), said("concierge", "on it"), said("harness", "a note", {note: true})]));
    check(quiet.length === 1 && quiet[0].id === "" && quiet[0].frequency === "140.85", "the direct channel alone", quiet);
    check(quiet[0].text === "on it" && quiet[0].prevText === "You: fix it" && quiet[0].right === "concierge", "last words and the line before", quiet[0]);
    check(quiet[0].messages.length === 2 && quiet[0].messages[0].text === "fix it" && quiet[0].messages[1].text === "on it", "ordered visible transmissions for stepping", quiet[0].messages);
    check(Codec.transmissions([]).length === 0, "empty transmissions", "");
    check(!quiet[0].live && quiet[0].state === "idle" && quiet[0].activeSide === "right", "idle, the agent spoke last", quiet[0]);
    const writing = Codec.channels(input([said("you", "fix it"), said("concierge", "", {kind: "turn", streaming: true, partial: "looking at"})]));
    check(writing[0].live && writing[0].text === "looking at" && writing[0].state === "running", "a turn being written", writing[0]);
    check(Codec.latestSpeech([]).text === "" && Codec.displayName("front-desk") === "Front Desk" && Codec.displayName("you") === "You", "names and nothing said", "");
    check(Codec.initials("you", {subject: "ana-maria"}) === "AM" && Codec.initials("surgeon") === "SU" && Codec.initials("you") === "ME" && Codec.initials("you", {subject: "1000"}) === "ME", "monograms", "");
    """)
  end

  test "a work handed down has a channel, and one that asks you needs you" do
    run!("""
    const works = [
      {id: "root", state: "open", assignee: "concierge", title: "Fix the check"},
      {id: "w1", parent_id: "root", state: "open", assignee: "implementer", title: "Audit the signature check"},
      {id: "w2", parent_id: "root", state: "open", assignee: "editor", title: "Docs"}
    ];
    const lanes = {w1: {steps: [{agent: "implementer"}, {agent: "reviewer"}], at: 1}};
    const asks = {id: "q", status: "pending", arbiter: human, requester: agent("editor"), work_id: "w2", reason: "May I write there?", origins: {}, created_at: "2026-11-02T11:00:00Z"};
    const list = Codec.channels({works, runs: [], requests: [asks], me: human, rootAgent: "concierge", lanes, entriesOf: key => key === "w1" ? [{kind: "turn", who: "reviewer", text: "Looks solid", stamp: "09:05", at: 5, streaming: false, partial: "", note: false}] : [], now: Date.parse("2026-11-02T12:00:00Z")});
    check(list.map(channel => channel.id).join() === ",w1,w2", "a root work has no channel of its own", list.map(channel => channel.id));
    const [direct, first, second] = list;
    check(first.left === "implementer" && first.right === "reviewer" && first.text === "Looks solid" && first.speaker === "Reviewer \u2192 Implementer", "two agents of a lane", first);
    check(first.frequency !== "140.85" && first.frequency !== second.frequency && first.slug === "Audit the signatu\u2026", "its own frequency and short name", [first.frequency, second.frequency, first.slug]);
    check(second.needsYou && second.left === "you" && second.right === "editor" && second.activeSide === "left" && second.state === "needs-you", "a work that asks you", second);
    check(second.text === "May I write there?" && second.pairLabel.endsWith("Needs approval") && !direct.needsYou, "its question, and the direct one is quiet", second);
    for (const id of ["a", "w1", "0123456789abcdef", "\u00e9"]) {
      const value = Number(Codec.frequency(id));
      check(value >= 140.9 && value <= 141.98 && Codec.frequency(id) === Codec.frequency(id), "a frequency in range", [id, value]);
    }
    """)
  end

  test "the Codec tunes one channel and ranks the rest by need, then run, then age" do
    run!("""
    const channel = (id, fields) => Object.assign({id, kind: "work", needsYou: false, live: false, state: "open", updatedAt: 0}, fields);
    const list = [
      channel("", {kind: "direct", state: "idle", updatedAt: 9}),
      channel("done-old", {state: "done", updatedAt: 1}),
      channel("running", {live: true, state: "running", updatedAt: 2}),
      channel("asks", {needsYou: true, state: "needs-you", updatedAt: 1}),
      channel("done-new", {state: "done", updatedAt: 8}),
      channel("open", {updatedAt: 3})
    ];
    const first = Codec.select(list, "");
    check(first.current.id === "", "the direct channel by default", first.current);
    check(first.parallel.map(each => each.id).join() === "asks,running,open,done-new,done-old", "need, run, open, then the newest", first.parallel.map(each => each.id));
    const tuned = Codec.select(list, "running");
    check(tuned.current.id === "running" && tuned.parallel[0].id === "asks" && tuned.parallel.some(each => each.id === ""), "tuned onto a work; the direct one beside it", tuned.parallel.map(each => each.id));
    check(Codec.select(list, "gone").current.id === "", "an unknown channel falls back", "");
    check(Codec.select([], "").current === null && Codec.select([], "").parallel.length === 0, "none at all", "");
    const many = [channel("", {kind: "direct"})].concat([1, 2, 3, 4, 5, 6, 7, 8].map(n => channel("d" + n, {state: "done", updatedAt: n})));
    check(Codec.select(many, "").parallel.length === 6 && Codec.select(many, "").parallel[0].id === "d8", "six of the settled", Codec.select(many, "").parallel.length);
    """)
  end

  test "Analytics.merge aggregates totals, models, daily trends, projects, and resources across nodes" do
    run!("""
    const repA = {
      totals: { spend_usd: 1.5, input_tokens: 1000, output_tokens: 500, cache_read_tokens: 200, runs: 3, works: 2, done_works: 1, artifacts: 4, saved_artifacts: 2, temp_artifacts: 2, commits: 1, lines_added: 10, lines_removed: 3 },
      top_agents: [{ agent: "concierge", project_id: "alpha", model: "sonnet", runs: 3, works: 2, spend_usd: 1.5, tokens: 1500 }],
      top_projects: [{ project_id: "alpha", runs: 3, works: 2, spend_usd: 1.5, artifacts: 4, rss_bytes: 100, peak_rss_bytes: 200, cpu_ms: 50 }],
      top_models: [{ model: "sonnet", provider: "anthropic", calls: 2, tokens: 1000, cache_hit_pct: 50.0, spend_usd: 1.0 }],
      daily: [{ date: "2026-12-08", runs: 2, works: 1, spend_usd: 1.0 }, { date: "2026-12-07", runs: 1, works: 1, spend_usd: 0.5 }],
      resources: [{ project_id: "alpha", active_processes: 1, rss_bytes: 100, peak_rss_bytes: 200, cpu_ms: 50 }]
    };
    const repB = {
      totals: { spend_usd: 2.5, input_tokens: 3000, output_tokens: 1000, cache_read_tokens: 600, runs: 5, works: 3, done_works: 3, artifacts: 2, saved_artifacts: 2, temp_artifacts: 0, commits: 4, lines_added: 40, lines_removed: 5 },
      top_agents: [{ agent: "worker", project_id: "beta", model: "sonnet", runs: 5, works: 3, spend_usd: 2.5, tokens: 4000 }],
      top_projects: [{ project_id: "alpha", runs: 5, works: 3, spend_usd: 2.5, artifacts: 2, rss_bytes: 300, peak_rss_bytes: 400, cpu_ms: 80 }],
      top_models: [{ model: "sonnet", provider: "anthropic", calls: 4, tokens: 3000, cache_hit_pct: 10.0, spend_usd: 2.5 }],
      daily: [{ date: "2026-12-08", runs: 5, works: 3, spend_usd: 2.5 }],
      resources: [{ project_id: "alpha", active_processes: 2, rss_bytes: 300, peak_rss_bytes: 400, cpu_ms: 80 }]
    };
    const merged = Analytics.merge([{ nodeId: "", report: repA }, { nodeId: "gpu-remote", report: repB }]);
    check(merged.totals.spend_usd === 4.0 && merged.totals.runs === 8 && merged.totals.commits === 5, "summed totals", merged.totals);
    check(merged.daily.map(d => d.date).join() === "2026-12-07,2026-12-08", "sorted daily dates", merged.daily);
    check(merged.daily[1].runs === 7 && merged.daily[1].spend_usd === 3.5, "merged daily sums", merged.daily[1]);
    check(merged.top_models.length === 1 && merged.top_models[0].calls === 6 && merged.top_models[0].cache_hit_pct === 20.0, "weighted cache hit pct", merged.top_models[0]);
    check(merged.top_projects.length === 2 && merged.top_projects[0].node_id === "gpu-remote" && merged.top_projects[1].node_id === "", "distinct project node tags", merged.top_projects);
    check(merged.resources.length === 2 && merged.resources[0].node_id === "gpu-remote", "resources ranked by peak rss with node tag", merged.resources);
    """)
  end
end
