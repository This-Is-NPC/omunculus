.pragma library
.import "Time.js" as Time
.import "Chat.js" as Chat

// What the chat app's thread adds to the rows of Tree.stream: a work opened in
// place, the day markers between rows, which works are light rounds, and the
// title of a work among the tree's groups. Pure; the thread draws the rows.

// The seconds a top-level row stands at, or null for a row with no time.
function when(row) {
  if (row.depth !== 0) return null;
  const at = row.kind === "entry" ? row.at
    : row.kind === "work" ? row.node.created
    : row.kind === "fold" || row.kind === "fork" ? row.nodes[0].created : null;
  return at === null || at === undefined || at <= 0 ? null : at;
}

// The rows with a "day" row ({kind, key, label}) before the first row of each
// day. A line still on its way (`at` not finite) is of `now` (milliseconds).
function days(rows, now) {
  const out = [];
  let last = "";
  for (const row of rows) {
    const at = when(row);
    if (at !== null) {
      const date = new Date(isFinite(at) ? at * 1000 : now);
      const key = date.getFullYear() + "-" + Time.two(date.getMonth() + 1) + "-" + Time.two(date.getDate());
      if (key !== last) {
        out.push({ kind: "day", key: "day:" + key, label: Time.day(date.toISOString(), now), depth: 0, rails: [], through: false });
        last = key;
      }
    }
    out.push(row);
  }
  return out;
}

// The rows with the thread of each work in `open` (work -> true) drawn in place
// under it: after the stages and requests that hang under the work, before the
// works it handed down. `said(work)` is [{index, at, who, role}], what Tree.stream
// takes as `details`; each becomes an "entry" row one level in.
function expand(rows, open, said) {
  const out = [];
  let owed = [];
  const settle = () => { out.push(...owed); owed = []; };
  for (const row of rows) {
    if (!["stages", "ask", "team"].includes(row.kind)) settle();
    out.push(row);
    if (row.kind !== "work" || !open[row.node.work]) continue;
    const rails = row.depth > 0 ? row.rails.concat([!row.last]) : [];
    const through = row.kids > 0 && row.open;
    owed = said(row.node.work).map(item => ({
      kind: "entry", key: "entry:" + row.node.work + ":" + item.index, thread: row.node.work, index: item.index,
      role: item.role, who: item.who, at: item.at, depth: row.depth + 1, rails: rails, through: through, continued: false
    }));
  }
  settle();
  return out;
}

// Every work's kind of `works` and `runs` (the conversation's), by id: "topic",
// "item" or "round", by the one rule of Chat.kindAt over the derived depths.
function kinds(works, runs) {
  const depth = Chat.depths({ works: works, runs: runs });
  const found = {};
  for (const work of works) found[work.id] = Chat.kindAt(work, depth[work.id]);
  return found;
}

// Whether a row of Tree.stream draws light rounds only, by `kinds`.
function rounds(row, kinds) {
  const round = node => kinds[node.work] === "round";
  return row.kind === "work" ? round(row.node) : (row.kind === "fold" || row.kind === "fork") && row.nodes.every(round);
}

// The title of work `id` among the groups of Tree.byState; "" when none holds it.
function titleIn(groups, id) {
  const find = entry => entry.work === id ? entry : entry.kids.map(find).find(found => found) || null;
  for (const list of Object.values(groups)) {
    const found = list.map(find).find(item => item);
    if (found) return found.title;
  }
  return "";
}

// The rows with team exchange rows kept only when `showExchanges` is on.
function exchanges(rows, showExchanges) {
  return showExchanges ? rows : rows.filter(row => row.kind !== "team");
}
