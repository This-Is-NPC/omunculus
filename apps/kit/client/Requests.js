.pragma library
.import "Phrases.js" as Phrases

function pending(request) { return request.status === "pending"; }
function human(participant) { return !!participant && participant.kind === "human"; }
function label(participant) {
  return human(participant) ? participant.issuer + ":" + participant.subject : participant.agent;
}

// Whether a participant is the viewer `me`, the principal the server read for
// the token: {issuer, subject}.
function isMe(participant, me) {
  return human(participant) && !!me && participant.issuer === me.issuer && participant.subject === me.subject;
}

// Whether the viewer is the one a request goes to.
function forYou(request, me) { return isMe(request.arbiter, me); }

// Whether a request is the review of a held action.
function review(request) { return !!request.interception; }

// Ephemeral secret input metadata on a request, or null when absent.
function secretInput(request) {
  if (!request || typeof request !== "object") return null;
  const spec = request.secret_input || (request.body && typeof request.body === "object" ? request.body.secret_input : null);
  return spec && typeof spec === "object" && spec.name ? spec : null;
}

// An answer with words and an option; given the part names of an escalated
// request's origins down to the request the option is of, the option goes
// there, each level carrying the words.
function answer(option, body, path) {
  const value = { body: body || option };
  if (option) value.option = option;
  return (path || []).reduceRight((inner, part) => {
    const parts = {};
    parts[part] = inner;
    return { body: value.body, parts: parts };
  }, value);
}

// The decisions a request offers: its own options, then, of every request it
// gathers from below still waiting, the options named there, each with the
// parts that lead to it and the request it is of, as an escalation keeps a
// decision's options on its origin.
function choices(request, path) {
  const at = path || [];
  const own = Object.keys(request.options || {});
  const mine = own.length > 0 && (at.length === 0 || ["pending", "escalated"].includes(request.status))
    ? [{ part: at.length > 0 ? at[at.length - 1] : "", path: at, options: own, request: request }] : [];
  return Object.keys(request.origins || {})
    .reduce((all, part) => all.concat(choices(request.origins[part], at.concat([part]))), mine);
}

// The option a reply chose: its own, or the first one its parts chose.
function chosen(answer) {
  if (answer.option) return answer.option;
  const parts = Object.values(answer.parts || {}).map(part => chosen(part)).filter(option => option);
  return parts.length > 0 ? parts[0] : "";
}

// An option as a button reads it: its words in capitals.
function optionText(option) { return option.replace(/[-_]/g, " ").toUpperCase(); }

// An option as its button reads it, whole even when what it names is not
// known. `of` names where a scope applies: {who, stage, folder}.
function optionLabel(option, of) {
  const at = of || {};
  return ({
    grant: "GRANT" + "\u00a0\u00b7\u00a0THIS WORK ONLY",
    grant_agent: at.who ? "FOR " + String(at.who).toUpperCase() : "FOR THIS AGENT",
    grant_depth: "AT THIS DEPTH",
    grant_stage: at.stage ? "IN THE " + String(at.stage).toUpperCase() + " STAGE" : "IN THIS STAGE",
    grant_workspace: at.folder ? "IN FOLDER " + at.folder : "IN THE PROJECT",
    deny: "DENY"
  })[option] || optionText(option);
}

// A no or a cancel: given last, apart from the choices that go ahead.
function guarded(option) { return option === "deny" || option === "cancel"; }

// Whether an option says no, or asks for something else: never the filled one
// of a decision. The API marks no option recommended, so the words decide.
function negative(option) {
  return /(^|[-_ ])(deny|refuse|reject|decline|cancel|stop|abort|no|problem|problems|change|changes|adjust|revise|hold|wait)([-_ ]|$)/i.test(option);
}

// Whether an option is a scope a grant is saved for: only a permission's
// grant_* options are; a decision may name its own options so.
function scoped(option, permission) { return !!permission && option.startsWith("grant_"); }

// The scopes a grant is saved for, always, of a permission. The depth scope
// names an agent's level, not anyone the person knows, so it is not offered.
function always(options, permission) { return options.filter(option => scoped(option, permission) && option !== "grant_depth"); }

// A decision's options given once, as its card shows them: a grant first,
// then the rest in order, apart from a no or a cancel and the saved scopes.
function once(options, permission) {
  const rest = options.filter(option => option !== "grant" && !scoped(option, permission) && !guarded(option));
  return (options.includes("grant") ? ["grant"] : []).concat(rest);
}

// What a granted name, as {kind, name}, lets the agent do; `root` is its
// workspace's folder.
function unlocks(granted, root) {
  if (!granted) return "";
  if (granted.kind === "resource")
    return { "sandbox.write": "write files in " + (root || "its workspace"), "sandbox.network": "use the network" }[granted.name] || "use " + granted.name;
  if (granted.kind === "tool")
    return Phrases.act(granted.name) || granted.name.replace(/_/g, " ");
  return "reach " + granted.name;
}

// The first name a grant among a request's decisions gives, as {kind, name};
// null when none grants.
function granted(request) {
  for (const choice of choices(request))
    for (const option of choice.options)
      for (const step of choice.request.options[option])
        if (step.name === "grant") return step.args;
  return null;
}

// Whether a decision of `choices` (its own options, or those of a request it
// gathers) grants: its scopes then go behind "Always…", whoever decides it.
function grants(choice) {
  return choice.options.some(option => (choice.request.options[option] || []).some(step => step.name === "grant"));
}

// Whether an event is the harness opening a request, as when an agent left a
// question unanswered and the harness passed it on to whoever is next: such
// a request is no one's words.
function byHarness(event) {
  return event.type === "request" && !!event.request_id && !!event.actor && event.actor.kind === "harness";
}

// What a request the harness opened passes on: the origins it gathers that
// ask something, each with its question and whoever asked it; the request's
// own reason only says how it came to you.
function passedOn(request) {
  return Object.keys(request.origins || {}).map(part => request.origins[part])
    .filter(origin => String(origin.reason || "").trim() !== "");
}

// What a request asks, in its asker's words: when `noted` says the harness
// opened it, the questions it passes on, joined with a blank line; else its
// own reason.
function question(request, noted) {
  const passed = noted ? passedOn(request) : [];
  return passed.length > 0 ? passed.map(origin => origin.reason).join("\n\n") : String(request.reason || "");
}

// The request this one repeats: the one asked just before it and already
// answered, from the same asker on the same work at the same stage, offering
// the same options and, when they grant, the same thing, given `replies` by request id; null when none, or when
// the requests carry no time to tell them by. Another decision of that asker
// (the proposal after the preview) is no repeat.
function repeated(request, requests, replies) {
  const work = request.work_id || "";
  const who = asker(request);
  const offered = each => JSON.stringify(choices(each).map(choice => choice.options.slice().sort()));
  const before = requests.filter(each => each.id !== request.id && !pending(each) && replies[each.id]
    && (each.work_id || "") === work && asker(each) === who
    && (each.stage || "") === (request.stage || "") && offered(each) === offered(request)
    && JSON.stringify(granted(each)) === JSON.stringify(granted(request))
    && !!each.created_at && !!request.created_at && each.created_at < request.created_at)
    .sort((a, b) => a.created_at < b.created_at ? -1 : a.created_at > b.created_at ? 1 : 0);
  return before.length > 0 ? before[before.length - 1] : null;
}

// The ids of every request some other request gathers from below through its
// `origins`, at any depth: they are one question climbing, shown once, on the
// request at the top.
function contained(requests) {
  const ids = new Set();
  const visit = request => Object.values(request.origins || {}).forEach(origin => {
    if (origin.id) ids.add(origin.id);
    visit(origin);
  });
  requests.forEach(visit);
  return ids;
}

// Whether a request gathers the request `id` through its origins, at any depth.
function gathers(request, id) {
  return Object.values(request.origins || {}).some(origin => origin.id === id || gathers(origin, id));
}

// Who holds an open question now: the request itself while it is pending,
// else the pending request of `requests` that gathers it, at any depth, as
// one escalated climbs; null when it is not open or nothing holds it yet.
function holder(request, requests) {
  if (pending(request)) return request;
  if (request.status !== "escalated") return null;
  return requests.find(other => pending(other) && gathers(other, request.id)) || null;
}

// The works a question climbed from: its own and those of its origins, at
// any depth, each once, its own first.
function works(request) {
  const found = [];
  const visit = each => {
    if (each.work_id && !found.includes(each.work_id)) found.push(each.work_id);
    Object.values(each.origins || {}).forEach(visit);
  };
  visit(request);
  return found;
}

// What a request is, whoever decides it: "secret" when it asks for an
// ephemeral secret, "review" when it holds an action, "permission" when a
// decision grants, "decision" when it offers options, "needs-you" for a free
// answer.
function shape(request) {
  if (secretInput(request)) return "secret";
  if (review(request)) return "review";
  if (granted(request) !== null) return "permission";
  return choices(request).length > 0 ? "decision" : "needs-you";
}

// What a request asks of you: its shape; "team" when it is not pending on you.
function kind(request, me) {
  return pending(request) && forYou(request, me) ? shape(request) : "team";
}

// The one name of each shape wherever it shows: its icon, its word and the
// noun a count uses.
const marks = {
  "needs-you": { icon: "help", text: "QUESTION", one: "question", many: "questions" },
  decision: { icon: "diamond", text: "DECISION", one: "decision", many: "decisions" },
  permission: { icon: "shield", text: "PERMISSION", one: "permission", many: "permissions" },
  review: { icon: "spark", text: "REVIEW", one: "review", many: "reviews" },
  secret: { icon: "key", text: "SECRET", one: "secret", many: "secrets" }
};

// A request's marker, by its shape.
function mark(request) { return marks[shape(request)]; }

// Who a participant is to the viewer: "you" for the viewer, else its name.
function party(participant, me) { return isMe(participant, me) ? "you" : label(participant); }

// What a request is, as a line: "from seller for you", "from seller to
// sales"; a review adds "· step 2 of 3".
function line(request, me) {
  const to = isMe(request.arbiter, me) ? "for you" : "for " + label(request.arbiter);
  const held = request.interception;
  const from = "from " + label(request.requester) + " " + (to === "for you" ? to : "to " + label(request.arbiter));
  return from + (held && held.of > 1 ? " \u00b7 step " + held.step + " of " + held.of : "");
}

// The text an edit replaces: the quoted words of a review's summary, which
// is the question, the comment or the note; "" for a tool or a grant, which
// have none and take a note instead.
function editable(request) {
  const held = request.interception;
  const found = held ? /: "([\s\S]*)"$/.exec(held.summary) : null;
  return found ? found[1] : "";
}

// The requests a request climbed from, depth first.
function origins(request) {
  return Object.keys(request.origins || {}).reduce((all, part) => all.concat([request.origins[part]], origins(request.origins[part])), []);
}

// The climb of a request, nearest origin first: each origin's requester and
// question.
function chain(request) {
  return origins(request).map(origin => ({ requester: origin.requester, reason: origin.reason }));
}

// The request that started the climb: the deepest origin, else itself. It
// carries the work that asked, which a request passed up does not.
function source(request) {
  const all = origins(request);
  return all.length > 0 ? all[all.length - 1] : request;
}

// Who asked the question in a request: the deepest origin it climbed from, else
// its own requester; a name for the card, the answered line and the strip.
function asker(request) {
  return label(source(request).requester);
}

// The asker first, then who passed the question on toward you ("design-lead",
// "seller", "sales"); the request's own requester only closes the line unless
// `noted` says the person already saw it as a note.
function route(request, noted) {
  const names = chain(request).reverse().map(level => label(level.requester));
  if (!noted) names.push(label(request.requester));
  return names.filter((name, at) => name && names.indexOf(name) === at);
}
