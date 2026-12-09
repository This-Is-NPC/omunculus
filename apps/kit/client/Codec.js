.pragma library
.import "Requests.js" as Requests
.import "Time.js" as Time

// What the chat's Codec shows, as pure rules over the conversation's state: a
// channel is a pair on one frequency, you and the front agent in the direct
// channel, or the two agents a work of the team runs between. The Codec tunes
// one channel and lists the others that run beside it; the view draws them.

// The direct channel's frequency; no work's ever equals it.
const direct = "140.85";

// The frequency of a channel: the direct one for no work, else one of
// 140.90 to 141.98 the work's id always gives.
function frequency(id) {
  if (!id) return direct;
  let hash = 0;
  for (const char of String(id)) hash = (hash * 31 + char.charCodeAt(0)) % 100003;
  return ((14090 + hash % 109) / 100).toFixed(2);
}

// How a name reads on the screen: "You" for the person, else the words of a
// slug with capitals.
function displayName(who) {
  if (!who || who === "you") return "You";
  return String(who).split(/[-_\s]+/).filter(part => part !== "")
    .map(part => part.charAt(0).toUpperCase() + part.slice(1)).join(" ");
}

// Up to two capital letters for a monogram: the person's from their subject.
function initials(who, me) {
  const name = who === "you" ? String((me && me.subject) || "") : String(who || "");
  if (who === "you" && /^\d+$/.test(name.trim())) return "ME";
  const words = name.split(/[^A-Za-z0-9]+/).filter(part => part !== "");
  if (words.length === 0) return who === "you" ? "ME" : "?";
  const letters = words.length > 1 ? words[0].charAt(0) + words[1].charAt(0) : words[0].slice(0, 2);
  return letters.toUpperCase();
}

// The short name of a work on its tile: its title cut at 18 letters, else its
// stage, else the start of its id.
function slug(work) {
  const title = String(work.title || "").trim();
  if (title !== "") return title.length > 18 ? title.slice(0, 17) + "\u2026" : title;
  return work.stage || String(work.id || "").slice(0, 8);
}

// Every spoken transmission in a thread's `entries` (oldest first), as
// [{speaker, text, stamp, at, streaming}]: visible speech or turn entries with
// words, using partial text while a turn streams. Harness notes are omitted.
function transmissions(entries) {
  const out = [];
  for (let at = 0; at < entries.length; at++) {
    const entry = entries[at];
    if (!["speech", "turn", "note"].includes(entry.kind || "speech") || entry.note === true) continue;
    const text = String(entry.streaming && entry.partial ? entry.partial : entry.text || entry.partial || "").trim();
    if (text !== "") {
      out.push({
        speaker: entry.who || "", text: text, stamp: entry.stamp || "", at: entry.at || 0,
        streaming: !!entry.streaming
      });
    }
  }
  return out;
}

// What was said last in a thread's `entries` (oldest first), as {speaker,
// text, stamp, at, streaming, prevSpeaker, prevText}: the newest speech or
// turn with words, a turn still being written showing what it has written so
// far, and the one before it for the line under it. The harness's notes are no
// one's words.
function latestSpeech(entries) {
  const list = transmissions(entries);
  const first = list.length > 0 ? list[list.length - 1] : null;
  const second = list.length > 1 ? list[list.length - 2] : null;
  if (!first) return { speaker: "", text: "", stamp: "", at: 0, streaming: false, prevSpeaker: "", prevText: "" };
  return {
    speaker: first.speaker, text: first.text, stamp: first.stamp, at: first.at,
    streaming: first.streaming,
    prevSpeaker: second ? second.speaker : "",
    prevText: second ? second.text.replace(/\s+/g, " ").slice(0, 140) : ""
  };
}

// The agent a work is with: its stage's in a workflow lane, else the one of its
// latest run, else its assignee.
function agentOf(work, lanes, runs) {
  const lane = lanes && lanes[work.id];
  if (lane && lane.steps && lane.steps[lane.at]) return lane.steps[lane.at].agent;
  const mine = runs.filter(run => run.work_id === work.id && run.agent);
  return mine.length > 0 ? mine[mine.length - 1].agent : work.assignee || "";
}

// The time a channel last moved, in seconds, to order the rail.
function movedAt(work, speech) {
  const stamped = Date.parse(work.updated_at || work.created_at || "");
  return Math.max(speech.at || 0, isNaN(stamped) ? 0 : stamped / 1000);
}

const said = speech => !speech.prevText ? "" : displayName(speech.prevSpeaker) + ": " + speech.prevText;

// Every channel of a conversation, the direct one first. `input`: {works, runs,
// requests, me, rootAgent, parentOf (work id -> its parent's), entriesOf(key)
// (a thread's entries, "" for the main one), lanes (work id -> {steps, at}),
// noted (request id -> true), now (milliseconds)}. A channel is {id, kind,
// frequency, left, right, activeSide, live, needsYou, state, speaker, text,
// prevText, stamp, pairLabel, slug, request, updatedAt}. Only a work handed
// down has a channel of its own; a root work is in the direct one.
function channels(input) {
  const me = input.me, runs = input.runs || [], requests = input.requests || [], noted = input.noted || {};
  const parentOf = input.parentOf || {}, lanes = input.lanes || {};
  const parentId = work => work.parent_id || parentOf[work.id] || "";
  const handed = (input.works || []).filter(work => parentId(work) !== "");
  const own = new Set(handed.map(work => work.id));
  const waiting = request => Requests.pending(request) && Requests.forYou(request, me);
  const question = request => Requests.question(request, noted[request.id]);
  const clock = request => request.created_at ? Time.clock(request.created_at, input.now) : "";
  const rootAgent = input.rootAgent || "concierge";
  const out = [];

  const directEntries = input.entriesOf("") || [];
  const speech = latestSpeech(directEntries);
  const directMessages = transmissions(directEntries);
  const asked = requests.find(request => waiting(request) && (!request.work_id || !own.has(request.work_id))) || null;
  const live = runs.some(run => run.status === "open" && !run.work_id) || speech.streaming;
  const heard = !!speech.speaker && speech.speaker !== "you";
  out.push({
    id: "", kind: "direct", frequency: direct, left: "you", right: rootAgent,
    activeSide: asked ? "left" : live || heard ? "right" : "left", live: live, needsYou: asked !== null,
    state: asked ? "needs-you" : live ? "running" : "idle",
    speaker: asked ? Requests.label(asked.requester) : speech.speaker || rootAgent,
    text: asked ? question(asked) : speech.text, prevText: asked ? "" : said(speech), messages: directMessages,
    stamp: asked ? clock(asked) : speech.stamp, pairLabel: "You \u2194 " + displayName(rootAgent), slug: "direct",
    request: asked, updatedAt: speech.at
  });

  for (const work of handed) {
    const mine = runs.filter(run => run.work_id === work.id);
    const youAsked = requests.find(request => request.work_id === work.id && waiting(request)) || null;
    const agentAsked = requests.find(request => request.work_id === work.id && Requests.pending(request) && !waiting(request)) || null;
    const parent = (input.works || []).find(item => item.id === parentId(work));
    const parentAgent = parent ? agentOf(parent, lanes, runs) || rootAgent : rootAgent;
    const lane = lanes[work.id];
    const current = agentOf(work, lanes, runs);
    const earlier = lane && lane.at > 0 && lane.steps[lane.at - 1] ? lane.steps[lane.at - 1].agent : parentAgent;
    const workEntries = input.entriesOf(work.id) || [];
    const talk = latestSpeech(workEntries);
    const workMessages = transmissions(workEntries);
    let left, right, side = "right";
    if (youAsked) {
      left = "you"; right = Requests.label(youAsked.requester) || current; side = "left";
    } else if (agentAsked) {
      left = Requests.label(agentAsked.requester) || current; right = Requests.label(agentAsked.arbiter) || parentAgent;
    } else if (earlier && current && earlier !== current) {
      left = earlier; right = current;
    } else {
      left = "you"; right = current || rootAgent;
    }
    const busy = mine.some(run => run.status === "open") || talk.streaming;
    const state = youAsked ? "needs-you" : busy ? "running" : work.state || "open";
    if (state === "cancelled" && !busy && talk.text === "") continue;
    const pair = left !== "you" && right !== "you";
    out.push({
      id: work.id, kind: "work", frequency: frequency(work.id), left: left, right: right, activeSide: side,
      live: busy, needsYou: youAsked !== null, state: state,
      speaker: youAsked ? Requests.label(youAsked.requester) : pair ? displayName(right) + " \u2192 " + displayName(left) : displayName(talk.speaker || right),
      text: youAsked ? question(youAsked) : talk.text || work.title || "", prevText: youAsked ? "" : said(talk), messages: workMessages,
      stamp: youAsked ? clock(youAsked) : talk.stamp || (work.updated_at || work.created_at ? Time.clock(work.updated_at || work.created_at, input.now) : ""),
      pairLabel: youAsked ? "\u25cf Needs approval" : displayName(left) + " \u2194 " + displayName(right), slug: slug(work),
      request: youAsked, updatedAt: movedAt(work, talk)
    });
  }
  return out;
}

// The channel tuned (`tunedId`, else the direct one) and those beside it for
// the rail: what needs you first, then what runs, then what is open or
// broken, then the newest; every active one, and the six newest of the rest.
function select(list, tunedId) {
  const current = list.find(channel => channel.id === tunedId) || list[0] || null;
  const rank = channel => channel.needsYou ? 0 : channel.live ? 1 : ["open", "broken"].includes(channel.state) ? 2 : 3;
  const others = list.filter(channel => current && channel.id !== current.id)
    .sort((a, b) => rank(a) - rank(b) || b.updatedAt - a.updatedAt);
  const settled = others.filter(channel => rank(channel) === 3).slice(0, 6);
  return { current: current, parallel: others.filter(channel => rank(channel) < 3).concat(settled) };
}
