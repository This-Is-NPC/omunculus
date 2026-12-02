.pragma library

// The rules of the chat app that are not about one screen: which conversation
// is a project's chat, how deep a work is and what kind of work it is.

// The depth of every work of a snapshot ({works, runs}), as {work id: depth}.
// A work row carries none: it is the depth of the runs that worked on it (the
// lowest, as a run's `depth` is a string), else, before any run, one more
// than its parent's, 0 for a root. The one place a depth is derived.
function depths(snapshot) {
  const byWork = {};
  for (const work of snapshot.works) byWork[work.id] = work;
  const own = {};
  for (const run of snapshot.runs) {
    const depth = parseInt(run.depth, 10);
    if (run.work_id && !isNaN(depth) && !(own[run.work_id] <= depth)) own[run.work_id] = depth;
  }
  const found = {};
  const depthOf = work => {
    if (found[work.id] !== undefined) return found[work.id];
    found[work.id] = 0; // marked first, so a cycle of parents ends
    found[work.id] = own[work.id] !== undefined ? own[work.id]
      : byWork[work.parent_id] ? depthOf(byWork[work.parent_id]) + 1 : 0;
    return found[work.id];
  };
  snapshot.works.forEach(depthOf);
  return found;
}

// Depths across every readable conversation's works and runs.
function projectDepths(works, runs) {
  return depths({ works: works || [], runs: runs || [] });
}

// Whether a work row is broken with nobody to take it: its state is "broken",
// or it "waits" for nothing it names. The one meaning of a broken work, for
// the project group and the tree: with a request waiting on the person, what
// "needs you" is.
function broken(work) {
  return work.state === "broken" || (work.state === "waiting" && !work.waiting);
}

// A work's kind from its derived `depth` (see `depths`): "topic" at depth 0,
// the depth-0 agent's own work; else "item" when it goes through a workflow,
// "round" when it does not, the coordinator's own work included.
function kindAt(work, depth) {
  return depth === 0 ? "topic" : work.workflow ? "item" : "round";
}

// The kind of `work` in `snapshot` ({works, runs}).
function kind(work, snapshot) {
  return kindAt(work, depths(snapshot)[work.id]);
}

// The conversations the viewer may write in, oldest first: the ones not
// marked `canWrite: false` (the chat app marks none; writing is allowed by
// the project's capabilities), in creation order. The project's other
// conversations are not hidden: their works still count in the group and
// the tree.
function chats(conversations) {
  return (conversations || []).filter(each => each.canWrite !== false)
    .sort((a, b) => String(a.created_at).localeCompare(String(b.created_at)) || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
}

// The primary chat: the oldest conversation the viewer may write in.
function primary(conversations) {
  const mine = chats(conversations);
  return mine.length > 0 ? mine[0] : null;
}

// The project's chat among its `conversations` ([{id, created_at, canWrite}]):
// the oldest one by default, or the conversation named by `selected` when it
// is one the viewer may write in (an explicit opt-in choice of another chat);
// with none writable, {conversation: null, create: true}: the first message
// creates one. `selected` left out keeps the primary chat, so opening a
// project lands on it with no extra ceremony.
function chat(conversations, selected) {
  const mine = chats(conversations);
  if (selected) {
    const picked = mine.find(each => each.id === selected);
    if (picked) return { conversation: picked, create: false };
  }
  return mine.length > 0 ? { conversation: mine[0], create: false } : { conversation: null, create: true };
}
