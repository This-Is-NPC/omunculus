.pragma library
.import "Projects.js" as Projects
.import "Chat.js" as Chat
.import "Time.js" as Time

// The chat app's sidebar from what the registry read: one entry per project,
// the entries in their groups, and the folded strip's marks. A project's group
// is `Projects.group`'s; this module adds what the row says (its second line
// and its mark) and the order. `seen` (project id -> the stamp the person last
// looked at it) is the app's own: a project with no stamp yet is not unread.

const labels = { "needs-you": "NEEDS YOU", working: "WORKING", quiet: "QUIET", reading: "READING" };

// How long ago `stamp` was, as "now", "2 min", "1 h" or "3 d".
function ago(stamp, now) {
  const minutes = Math.max(0, Math.floor((now - new Date(stamp).getTime()) / 60000));
  return minutes < 1 ? "now" : minutes < 60 ? minutes + " min" : minutes < 1440 ? Math.floor(minutes / 60) + " h" : Math.floor(minutes / 1440) + " d";
}

// Whether the project's group is known: it is not while a summary is unread,
// unless what was read already says it needs you.
function settled(each) {
  return !each.reading || each.group === "needs-you";
}

function newest(list, key) {
  return list.reduce((best, item) => !best || item[key] > best[key] ? item : best, null);
}

// What waits on the person in a project, from the summaries of its
// conversations: {count, since (the oldest wait), asks, agent, question}.
function waiting(summaries) {
  const asking = summaries.filter(each => each.waiting > 0);
  const asks = { questions: 0, decisions: 0, permissions: 0, reviews: 0 };
  for (const each of asking)
    for (const kind of Object.keys(asks)) asks[kind] += each.asks[kind];
  const first = asking.slice().sort((a, b) => a.since < b.since ? -1 : 1)[0];
  const last = newest(asking, "since");
  return {
    count: asking.reduce((sum, each) => sum + each.waiting, 0),
    since: first ? first.since : "",
    asks: asks,
    agent: last ? last.agent : "",
    question: last ? last.question : ""
  };
}

// The second line of a project that needs you, and its mark.
function needs(wait, stuck, now) {
  if (wait.count > 1) return { line: wait.count + " wait for you · oldest " + ago(wait.since, now), mark: "you" };
  if (wait.count === 1) {
    const kind = wait.asks.reviews ? "review" : wait.asks.permissions ? "permission" : wait.asks.decisions ? "decision" : "";
    return { line: kind ? kind + ": " + wait.question : (wait.agent || "an agent") + " asks you · " + ago(wait.since, now), mark: "you" };
  }
  const work = newest(stuck, "updated_at");
  return { line: work ? ["stuck at " + (work.stage || work.title || "a work"), work.assignee].filter(part => part).join(" · ") : "a run ended in an error", mark: "stuck" };
}

// The second line of a project that is working: its works and who is on them.
function working(works, summaries) {
  const open = works.filter(work => work.state === "open");
  if (open.length === 0) {
    const agent = (summaries.find(each => each.running > 0) || {}).agent;
    return (agent || "an agent") + " is working";
  }
  const names = open.map(work => work.assignee).filter((name, at, all) => name && all.indexOf(name) === at);
  return open.length + (open.length === 1 ? " work" : " works") + (names.length > 0 ? " · " + names.slice(0, 2).join(", ") + (names.length > 2 ? " +" + (names.length - 2) : "") : "");
}

// One project of the registry, `place` ({id, socket}), as the sidebar shows it:
//   {id, socket, group, reading, unread, mark, line, at, wait}
// `reading` is set while a summary is unread; the project then waits in READING
// unless what was read already says it needs you.
// `mark` is "you" (a request waits), "stuck" (a work broke), "work", "unread"
// (delivered, not opened), "off" (its server does not answer) or "". `at` is
// its newest activity and `wait` what orders NEEDS YOU: the oldest wait.
// `data`: {conversations, works, summaries, unreachable, seen, readMarks}, each
// by project id but `summaries`, by conversation id; `now` in milliseconds.
// `readMarks`, when given, are the server-side per-principal marks
// (conversation id -> {read_sequence}); they take the place of `seen`.
function entry(place, data, now) {
  const conversations = data.conversations[place.id];
  const works = data.works[place.id] || [];
  const readMarks = data.readMarks ? data.readMarks[place.id] : undefined;
  const result = Projects.group({
    reachable: !data.unreachable[place.id], conversations: conversations, works: works,
    summaries: data.summaries, seen: (data.seen || {})[place.id] || "", readMarks: readMarks
  });
  const summaries = (conversations || []).map(each => data.summaries[each.id]).filter(each => each);
  const wait = waiting(summaries);
  const unread = readMarks !== undefined ? result.unread : result.unread && place.id in (data.seen || {});
  const base = { id: place.id, socket: place.socket, group: result.group, reading: result.reading, unread: unread, at: result.last.at, wait: result.last.at };
  if (result.reason === "unreachable") return Object.assign(base, { mark: "off", line: "server not reachable" });
  if (!settled(base)) return Object.assign(base, { mark: "", line: "reading…" });
  if (result.group === "needs-you") {
    const said = needs(wait, works.filter(Chat.broken), now);
    return Object.assign(base, said, { wait: wait.since || result.last.at });
  }
  if (result.group === "working") return Object.assign(base, { mark: "work", line: working(works, summaries) });
  if (result.last.at === "") return Object.assign(base, { mark: "", line: "nothing said yet" });
  return Object.assign(base, unread
    ? { mark: "unread", line: "new: " + result.last.text + " · " + ago(result.last.at, now) }
    : { mark: "", line: "last: " + result.last.text + " · " + Time.day(result.last.at, now) });
}

// Every project of `input.projects` as an entry, in the order of the sidebar:
// the groups NEEDS YOU, WORKING, QUIET (those still being read last), the
// oldest wait first in the first, the latest activity first in the others.
function entries(input, now) {
  const rank = each => !settled(each) ? 3 : { "needs-you": 0, working: 1, quiet: 2 }[each.group];
  return input.projects.map(place => entry(place, input, now)).sort((a, b) => rank(a) - rank(b)
    || (rank(a) === 0 ? (a.wait < b.wait ? -1 : a.wait > b.wait ? 1 : 0) : (a.at < b.at ? 1 : a.at > b.at ? -1 : 0))
    || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
}

// The entries whose id holds every word of `query`, in their groups: [{name,
// label, entries}], a group with none left out.
function groups(list, query) {
  const words = String(query).toLowerCase().split(/\s+/).filter(word => word);
  const found = list.filter(each => words.every(word => each.id.toLowerCase().includes(word)));
  return ["needs-you", "working", "quiet", "reading"].map(name => ({
    name: name, label: labels[name],
    entries: found.filter(each => (settled(each) ? each.group : "reading") === name)
  })).filter(each => each.entries.length > 0);
}

// What the folded strip draws, one mark per entry: its first two letters and its mark.
function marks(list) {
  return list.map(each => ({ id: each.id, short: each.id.slice(0, 2), mark: each.mark }));
}

// `seen` with the projects it has no stamp for, once they are read, put at
// their newest activity: what was there when the app first met them is not
// news. Null when there is none to add.
function baseline(list, seen) {
  const fresh = list.filter(each => !each.reading && !(each.id in seen) && each.mark !== "off");
  const next = Object.assign({}, seen);
  for (const each of fresh) next[each.id] = each.at;
  return fresh.length === 0 ? null : next;
}
