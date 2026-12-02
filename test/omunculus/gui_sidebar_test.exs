defmodule Omunculus.GuiSidebarTest do
  use ExUnit.Case, async: true

  alias Omunculus.GuiModules

  @modules ["Requests", "Questions", "Chat", "Projects", "Time", "Sidebar"]

  @fixtures """
  const now = Date.parse("2026-11-24T12:00:00Z");
  const check = (ok, what, value) => { if (!ok) throw Error(what + " " + JSON.stringify(value)); };
  const place = id => ({id, socket: "/run/" + id + ".sock"});
  const talk = (id, created_at) => ({id, created_at: created_at || "2026-11-20T10:00:00Z"});
  const noAsks = {questions: 0, decisions: 0, permissions: 0, reviews: 0};
  const summary = fields => Object.assign({started: true, running: 0, waiting: 0, finished: false, failed: false, since: "", agent: "seller", question: "", asks: noAsks}, fields);
  const work = (state, updated_at, fields) => Object.assign({state, updated_at, title: "Menu", assignee: "designer", stage: null, waiting: null}, fields);
  const data = fields => Object.assign({conversations: {}, works: {}, summaries: {}, unreachable: {}, seen: {}}, fields);
  const only = (id, fields) => Sidebar.entry(place(id), data(Object.assign({conversations: {[id]: [talk("c")]}}, fields)), now);
  """

  defp run!(assertions) do
    assert {"", 0} = GuiModules.run(@modules, @fixtures <> assertions)
  end

  test "a question waiting says who asks and how long ago" do
    run!("""
    const row = only("ana", {summaries: {c: summary({waiting: 1, since: "2026-11-24T11:58:00Z", asks: Object.assign({}, noAsks, {questions: 1})})}});
    check(row.group === "needs-you" && row.mark === "you", "group", row);
    check(row.line === "seller asks you · 2 min", "line", row.line);
    """)
  end

  test "a review waiting names it, several waiting count and give the oldest" do
    run!("""
    const review = only("ana", {summaries: {c: summary({waiting: 1, since: "2026-11-24T11:00:00Z", question: "publish the menu", asks: Object.assign({}, noAsks, {reviews: 1})})}});
    check(review.line === "review: publish the menu", "review", review.line);
    const many = only("ana", {summaries: {c: summary({waiting: 2, since: "2026-11-24T10:55:00Z", asks: Object.assign({}, noAsks, {questions: 2})})}});
    check(many.line === "2 wait for you · oldest 1 h" && many.mark === "you", "several", many);
    """)
  end

  test "a broken work needs you with where it stuck; a failed run says so" do
    run!("""
    const stuck = only("rui", {works: {rui: [work("broken", "2026-11-24T11:00:00Z", {stage: "build", assignee: "tester"})]}, summaries: {c: summary()}});
    check(stuck.group === "needs-you" && stuck.mark === "stuck" && stuck.line === "stuck at build · tester", "stuck", stuck);
    const failed = only("rui", {summaries: {c: summary({failed: true})}});
    check(failed.group === "needs-you" && failed.mark === "stuck" && failed.line === "a run ended in an error", "failed", failed);
    """)
  end

  test "working counts the open works and names who is on them" do
    run!("""
    const works = [work("open", "2026-11-24T11:00:00Z", {assignee: "designer"}), work("open", "2026-11-24T11:01:00Z", {assignee: "surgeon"}), work("open", "2026-11-24T11:02:00Z", {assignee: "clerk"}), work("done", "2026-11-24T09:00:00Z")];
    const row = only("studio", {works: {studio: works}, summaries: {c: summary({running: 1})}});
    check(row.group === "working" && row.mark === "work" && row.line === "3 works · designer, surgeon +1", "working", row);
    const talking = only("studio", {summaries: {c: summary({running: 1})}});
    check(talking.line === "seller is working", "no works", talking.line);
    """)
  end

  test "quiet is unread only once the project was seen, then says what was delivered" do
    run!("""
    const done = {works: {course: [work("done", "2026-11-24T11:00:00Z", {title: "Report"})]}, summaries: {c: summary({finished: true})}};
    const first = only("course", done);
    check(first.group === "quiet" && !first.unread && first.mark === "" && first.line === "last: Report · done · Today", "never seen", first);
    const older = only("course", Object.assign({seen: {course: "2026-11-23T00:00:00Z"}}, done));
    check(older.unread && older.mark === "unread" && older.line === "new: Report · done · 1 h", "unread", older);
    const read = only("course", Object.assign({seen: {course: "2026-11-24T11:00:00Z"}}, done));
    check(!read.unread && read.mark === "", "read", read);
    check(Sidebar.baseline([first], {}).course === "2026-11-24T11:00:00Z", "baseline", first);
    check(Sidebar.baseline([first], {course: ""}) === null, "kept", first);
    """)
  end

  test "an unreachable project is quiet and off; one still read waits in READING" do
    run!("""
    const off = only("old", {unreachable: {old: true}, seen: {old: ""}});
    check(off.group === "quiet" && off.mark === "off" && off.line === "server not reachable", "off", off);
    check(Sidebar.baseline([off], {}) === null, "no baseline for an unreachable project", off);
    const reading = only("new", {summaries: {}});
    check(reading.reading && reading.mark === "" && reading.line === "reading…", "reading", reading);
    const empty = Sidebar.entry(place("blank"), data({conversations: {blank: []}}), now);
    check(empty.group === "quiet" && empty.line === "nothing said yet", "empty", empty);
    """)
  end

  test "the groups come in order: the oldest wait first, then the latest activity" do
    run!("""
    const asks = at => ({c: summary({waiting: 1, since: at, asks: Object.assign({}, noAsks, {questions: 1})})});
    const projects = ["a", "b", "c", "d", "e", "f"].map(place);
    const list = Sidebar.entries({
      projects,
      conversations: Object.fromEntries(projects.map(each => [each.id, [talk("c-" + each.id)]])),
      works: {d: [work("done", "2026-11-22T00:00:00Z")], e: [work("done", "2026-11-23T00:00:00Z")]},
      summaries: {"c-a": summary({waiting: 1, since: "2026-11-24T11:00:00Z", asks: Object.assign({}, noAsks, {questions: 1})}),
        "c-b": summary({waiting: 1, since: "2026-11-24T10:00:00Z", asks: Object.assign({}, noAsks, {questions: 1})}),
        "c-c": summary({running: 1}), "c-d": summary(), "c-e": summary()},
      unreachable: {}, seen: {}
    }, now);
    check(list.map(each => each.id).join() === "b,a,c,e,d,f", "order", list.map(each => each.id));
    const all = Sidebar.groups(list, "");
    check(all.map(each => each.label + ":" + each.entries.length).join() === "NEEDS YOU:2,WORKING:1,QUIET:2,READING:1", "groups", all);
    const found = Sidebar.groups(list, "  B ");
    check(found.length === 1 && found[0].entries[0].id === "b", "search", found);
    check(Sidebar.marks(list)[0].short === "b" && Sidebar.marks(list)[0].mark === "you", "marks", Sidebar.marks(list)[0]);
    """)
  end

  test "what is known to wait on you shows in NEEDS YOU while other summaries are still read" do
    run!("""
    const asking = summary({waiting: 1, since: "2026-11-24T11:58:00Z", asks: Object.assign({}, noAsks, {questions: 1})});
    const part = Sidebar.entry(place("ana"), data({conversations: {ana: [talk("c1"), talk("c2")]}, summaries: {c1: asking}}), now);
    check(part.reading && part.group === "needs-you" && part.mark === "you" && part.line === "seller asks you · 2 min", "known wait", part);
    const broken = Sidebar.entry(place("rui"), data({conversations: {rui: [talk("c1"), talk("c2")]}, works: {rui: [work("broken", "2026-11-24T11:00:00Z", {stage: "build"})]}, summaries: {c1: summary()}}), now);
    check(broken.reading && broken.group === "needs-you" && broken.line === "stuck at build · designer", "known break", broken);
    const nothing = Sidebar.entry(place("new"), data({conversations: {new: [talk("c1"), talk("c2")]}, summaries: {c1: summary()}}), now);
    const both = id => [talk(id + "1"), talk(id + "2")];
    const list = Sidebar.entries({projects: [place("ana"), place("rui"), place("new")], conversations: {ana: both("a"), rui: both("r"), new: both("n")},
      works: {rui: [work("broken", "2026-11-24T11:00:00Z")]}, summaries: {a1: asking, r1: summary(), n1: summary()}, unreachable: {}, seen: {}}, now);
    const groups = Sidebar.groups(list, "");
    check(groups.map(each => each.label + ":" + each.entries.map(entry => entry.id).join("+")).join() === "NEEDS YOU:rui+ana,READING:new", "groups", groups);
    check(nothing.line === "reading…", "nothing known", nothing);
    """)
  end

  test "server read marks make a quiet project unread until the mark catches up" do
    run!("""
    const marked = (read_sequence) => ({c: {read_sequence}});
    const quiet = (sequence, at) => ({
      conversations: {course: [talk("c", "2026-11-20T10:00:00Z")]},
      works: {course: [work("done", at, {title: "Report"})]},
      summaries: {c: summary({finished: true, sequence: sequence})},
      readMarks: {course: marked(5)}
    });
    const unread = only("course", quiet(6, "2026-11-24T11:00:00Z"));
    check(unread.group === "quiet" && unread.unread && unread.mark === "unread", "unread by read mark", unread);
    const read = only("course", quiet(5, "2026-11-24T11:00:00Z"));
    check(read.group === "quiet" && !read.unread && read.mark === "", "read at mark", read);
    const never = only("course", {
      conversations: {course: [talk("c")]}, works: {course: [work("done", "2026-11-24T11:00:00Z")]},
      summaries: {c: summary({finished: true, sequence: 6})}, readMarks: {course: {}}
    });
    check(!never.unread && never.mark === "", "no read marks is not unread", never);
    """)
  end

  test "group state uses summaries across every readable conversation" do
    run!("""
    const row = Sidebar.entry(place("proj"), data({
      conversations: {proj: [talk("chat"), talk("other")]},
      summaries: {
        chat: summary({finished: true, sequence: 1}),
        other: summary({waiting: 1, since: "2026-11-24T11:58:00Z", asks: Object.assign({}, noAsks, {questions: 1}), sequence: 2})
      }
    }), now);
    check(row.group === "needs-you" && row.mark === "you", "request in another conversation makes project need you", row);
    """)
  end

  test "job ticks take the jobs path without a works or summaries stale storm" do
    run!("""
    const job = Projects.stale({type: "job", conversation_id: "c"});
    check(job.jobs && !job.works && !job.summaries && !job.runs && !job.requests, "job", job);
    const fire = Projects.stale({type: "job_fire"});
    check(fire.jobs && !fire.works && !fire.summaries, "job_fire", fire);
    const changed = Projects.stale({type: "work", conversation_id: "c"});
    check(!changed.jobs && changed.works && changed.summaries, "work still stale", changed);
    const delta = Projects.stale({type: "run.delta"});
    check(!delta.jobs && !delta.works && !delta.summaries, "delta", delta);
    """)
  end
end
