import QtQuick
import Quickshell.Io
import "Chat.js" as Chat
import "Events.js" as Events
import "Mailbox.js" as Mailbox
import "Model.js" as Model
import "Phrases.js" as Phrases
import "Progress.js" as Progress
import "Projects.js" as Projects
import "Requests.js" as Requests
import "Time.js" as Time
import "Usage.js" as Usage

// Conversation is one conversation of one project as a window shows it: its
// snapshot and event stream, folded into the threads a person can follow, the
// works, runs, requests and cost they make, and the calls on it (send,
// reply, note, escalate, fold, copy, open an attachment). The main thread is
// yours with the root agent; each work handed down has a thread of its own,
// where its agent says and does what it does. A run at depth 0 belongs to the
// main thread, a deeper one to its work's, and leaves a line in the main
// thread when it ends, so that thread tells the team's work in order.
//
// It is the `app` the kit's views take. It knows no app: what it is on comes
// in as properties, and what an app does with it goes out as signals. `open`
// and `close` start and stop it; every read and command goes to the project's
// local socket through curl, the event stream is the conversation's WebSocket.
QtObject {
  id: root

  // The Http its requests go through; a refusal is the Http's to say.
  required property Http http
  // The project's local socket and id, and who the window acts as (the
  // identity the server read for its token, null until it answers).
  property string socket: ""
  property string project: ""
  property var me: null
  // Where what the model tells goes, as toasts.
  required property Notices notices
  // The colours of the app: `agentTone(agents, name)` and `primary`.
  required property var theme
  // The project's setup, as the config route gives it, and every project's by
  // id, for the works of the others.
  property var setup: null
  property var boardSetups: ({})
  // Whether the person may write in the project; a message is refused when not.
  property bool canWrite: true
  // Whether a first message may make the conversation: false while the
  // project's conversations are not read yet, as one may already exist.
  property bool canCreate: true
  // Whether a project with no default agent starts with its first talkable
  // agent, rather than asking the person to choose.
  property bool firstAgent: false
  // The project's conversations, for opt-in multi-chat selection. The primary
  // chat is the oldest one the viewer may write in; others are explicit choices.
  property var conversations: []
  readonly property var chats: Chat.chats(conversations)
  readonly property var primaryChat: Chat.primary(conversations)

  readonly property string base: "/v1/projects/" + project

  // Raised, for the app to follow: the conversation's events as they are
  // handled, in order, before they change the state (`recorded`); the state
  // left with nothing of the conversation (`cleared`); its history read in
  // (`replayed`); a conversation made by the first message (`created`); and
  // the summary of the snapshot just taken (`summarized`); a history that
  // could not be read (`openFailed`).
  signal recorded(var event)
  signal cleared()
  signal replayed()
  signal created(string id)
  // The history of the conversation opened could not be read.
  signal openFailed(string id)
  signal summarized(string id, var summary)
  // The person sent a message or answered a request: views follow the end.
  signal acted()
  // Streamed device authorization and budget warning notices.
  signal deviceAuthReceived(var payload)
  signal budgetWarningReceived(var payload)

  // One HTTP request on the project's socket, as `Http.call` makes it.
  function call(method, path, body, idempotent, done, failed) {
    http.call(socket, method, path, body, idempotent, done, failed)
  }

  // Says something on the status line.
  function tell(text, isError) { notices.tell(text, isError) }

  // The registry whose project stream carries job ticks.
  property var registry: null

  // The project's scheduled jobs, which a job's preview in a request reads.
  readonly property JobsClient jobs: JobsClient { client: root; registry: root.registry }

  property string conversationId: ""
  // The agent the conversation on screen is with: the one its first message
  // named, or the one picked for a new or an empty one; every message names it again.
  property string agent: ""
  // The agent the last message of this window went to; "" before any.
  property string lastAgent: ""
  // Whom a new conversation may be with: the agents of depth 0 not only in workflows.
  readonly property var talkable: setup ? setup.agents.filter(each => each.depth === 0 && !each.workflow_only) : []
  // Whom a new conversation starts with: the project's default agent, else
  // its only talkable agent (with `firstAgent`, its first); "" when the
  // person must choose.
  readonly property string startAgent: {
    const named = Mailbox.defaultAgent(setup)
    return named !== "" ? named : talkable.length === 1 || (firstAgent && talkable.length > 0) ? talkable[0].name : ""
  }
  property var works: []
  property var runs: []
  property var requests: []
  property var inbox: []
  // The snapshot's prompts: what was said to the conversation's agents.
  property var prompts: []
  // What was typed in the main composer and not sent, by conversation id; a
  // conversation opened again gets its words back.
  property var composerDrafts: ({})
  // What was typed in the forms of requests and not sent, by request id:
  // {answers, at}, `at` the box the keyboard was in or -1; a form rebuilt
  // takes its words and the keyboard back from it.
  property var drafts: ({})
  function draftOf(key) { return drafts[key] || (drafts[key] = { answers: [], at: -1 }) }
  // The latest event cursor of the open conversation; the stream resumes after it.
  property string cursor: ""
  // While the history of the conversation opened is read in, and once it was.
  property bool replaying: false
  property bool loaded: false
  // Thread key ("" or a work id) -> its ListModel. Each entry: kind (speech,
  // turn, request or work), key, who, text, mine, stamp, at (seconds), work,
  // streaming, partial (the text its model is writing), steps (JSON), and
  // fresh: it arrived while the conversation was open, rather than with its
  // history. A turn is one run of an agent: what it said and what it did. A
  // work handed down shows, keyed by its id, in the thread of the run that
  // handed it down. A request between agents shows in the thread it was asked
  // in, keyed by its id; a request for you, and every note to you, in the
  // main thread.
  property var threads: ({})
  // Count the entries added to or removed from a thread, and the changes to
  // one already there, so a view of the threads knows when to read them again.
  property int appended: 0
  property int edited: 0
  // Whether the person may still choose whom the first message goes to: a
  // conversation not made yet, or an empty one that several agents could take.
  readonly property bool addressable: conversationId === "" || (loaded && talkable.length > 1 && thread("").count === 0)
  // Whether the next message has no agent to go to: none is picked, the
  // server has no default to send it to, and several could take it. With a
  // default, or with one agent, the server names it.
  readonly property bool unaddressed: agent === "" && startAgent === "" && (conversationId === "" || (loaded && talkable.length > 1 && thread("").count === 0))
  // What the empty recipient says: who the message goes to when none is picked.
  readonly property string startHint: startAgent !== "" ? Mailbox.hint(Mailbox.person(startAgent, project)) : ""
  // Run id -> {thread, row}.
  property var rows: ({})
  // Work id -> the work it was handed down from, and run id -> its thread.
  property var parentOf: ({})
  property var runThread: ({})
  // Work id ("" for runs without one) -> the tool its agent called last.
  property var calling: ({})
  // Work id -> the args of that call.
  property var callArgs: ({})
  // Work id -> the calls its model asked for that have not answered yet.
  property var pendingCalls: ({})
  // Inbox id -> the text its notify event carried, and request id -> how it
  // was answered ({option, who, body}); the snapshot has neither.
  property var notes: ({})
  property var replies: ({})
  // Request id -> true for each request the harness opened, passing on a
  // question someone left unanswered; the snapshot does not say.
  property var noted: ({})
  // Request id -> the request that gathers it (from the escalate events), and
  // inbox id -> the request a harness note is about, for each note whose
  // question the person already sees as a card.
  property var gatheredBy: ({})
  property var cardNotes: ({})
  // Work id -> its tool calls: {count, failed, firstFailed, last: {text, at}},
  // `firstFailed` the tool of the first failed call, `last` the newest call or
  // outcome.
  property var callsOf: ({})
  // Request id -> whether the person folded (true) or unfolded (false) its card
  // in the chat; none until they do.
  property var folded: ({})
  function fold(id, value) {
    const next = Object.assign({}, folded)
    next[id] = value
    folded = next
  }
  // Work id -> the stages it went through, as Progress.journal keeps them.
  property var journeys: ({})
  // Work id -> its title, as the events that made it gave it, before the
  // snapshot has the work.
  property var titles: ({})
  // Run id -> when its run started (seconds), and run id -> why it ended, when
  // it ended in an error.
  property var runStarts: ({})
  property var runErrors: ({})
  // Why the last run to end in the open conversation failed, "" when it did not.
  property string lastEnded: ""
  // Request id -> "sending" while its answer goes, "failed" when it did not
  // reach the server; cleared once the answer is read back.
  property var sending: ({})
  // The time of the newest event of the open conversation, in seconds.
  property real lastEventAt: 0
  // Where the conversation's works are, as `derive` gives it; null until it
  // was first derived.
  property var progress: null
  // Now, in seconds, a second at a time while a run is open: the clocks of
  // the views count from it.
  property real tick: Date.now() / 1000

  // Run id -> true for internal maintenance runs (such as `nap` / `memory`)
  // whose events stay out of user-facing chat threads.
  property var internalRuns: ({})
  // Run id -> true for runs currently open or streaming deltas.
  property var liveRunIds: ({})
  // The newest active/streaming run id in this conversation, "" when idle.
  property string activeRunId: ""
  // Latest transient device_auth and budget_warning payloads received.
  property var lastDeviceAuth: null
  property var lastBudgetWarning: null

  readonly property var running: runs.filter(run => run.status === "open" && !Events.internalRun(run))
  readonly property bool streaming: activeRunId !== "" || running.length > 0
  readonly property var waiting: requests.filter(request => Requests.pending(request) && Requests.forYou(request, me))
  readonly property var unread: inbox.filter(item => !item.read_at && !cardNotes[item.id])
  // What waits on you: requests to decide and notes to read.
  readonly property int pending: waiting.length + unread.length
  // Requests still waiting, on you or on an agent.
  readonly property var asking: requests.filter(request => Requests.pending(request))

  // What the conversation used and cost, priced by the server per call:
  // {agents: name -> entry, works: id -> entry, total}, read once the
  // conversation is open.
  property var spend: Usage.spend(null)

  // copy puts text on the Wayland clipboard, as it is, and says so.
  function copy(text) {
    clipboard.command = ["wl-copy", "--", text]
    clipboard.startDetached()
    tell("copied", false)
  }
  readonly property Process clipboard: Process {}

  // Leaves the conversation on screen for `id`, or for none, with nothing of it.
  function clear(id) {
    conversationId = id
    agent = ""
    loaded = false
    cursor = ""
    shown = {}
    rows = {}
    internalRuns = {}
    liveRunIds = {}
    activeRunId = ""
    lastDeviceAuth = null
    lastBudgetWarning = null
    parentOf = {}
    runThread = {}
    calling = {}
    callArgs = {}
    pendingCalls = {}
    threads = {}
    appended++
    notes = {}
    replies = {}
    noted = {}
    gatheredBy = {}
    cardNotes = {}
    drafts = {}
    spend = Usage.spend(null)
    callsOf = {}
    journeys = {}
    titles = {}
    runStarts = {}
    runErrors = {}
    lastEnded = ""
    sending = {}
    lastEventAt = 0
    works = []
    runs = []
    requests = []
    inbox = []
    prompts = []
    cleared()
    stream.stop()
  }

  // Counts the conversations opened: only the last one's history is read.
  property int opened: 0
  // Cursor -> true for each event shown, so none shows twice.
  property var shown: ({})

  function open(id) {
    clear(id)
    const mine = ++opened
    // The history comes in one read, before the stream resumes after it.
    call("GET", base + "/conversations/" + id + "/events", null, false, data => {
      if (id !== conversationId || mine !== opened)
        return
      replaying = true
      data.events.forEach(handle)
      replaying = false
      loaded = true
      replayed()
      const newest = data.events[data.events.length - 1]
      if (newest)
        lastEventAt = Date.parse(newest.at) / 1000
      refresh()
      loadSpend()
      stream.start()
    }, reason => {
      tell(reason, true)
      if (id === conversationId && mine === opened)
        openFailed(id)
    })
  }

  // Closes the conversation on screen; its agents go on without the window.
  function close() {
    clear("")
  }

  // Selects an existing chat of the project, the opt-in path to another chat.
  function selectChat(id) {
    if (id !== "" && id !== conversationId)
      open(id)
  }

  // Starts a fresh chat; the first message creates it. The primary chat stays
  // the default when a project is opened.
  function newChat() {
    clear("")
    agent = startAgent
  }

  function refresh() {
    if (conversationId === "")
      return
    const id = conversationId
    call("GET", base + "/conversations/" + id + "/snapshot", null, false, data => {
      if (id === conversationId)
        take(data)
    })
  }

  // Takes a snapshot of the open conversation, as the snapshot route gives it.
  function take(data) {
    works = data.works
    runs = data.runs
    const internal = Object.assign({}, internalRuns)
    let marked = false
    for (const run of data.runs || []) {
      if (Events.internalRun(run) && !internal[run.id]) {
        internal[run.id] = true
        marked = true
      }
    }
    if (marked)
      internalRuns = internal
    const openLive = Object.assign({}, liveRunIds)
    let liveChanged = false
    for (const run of data.runs || []) {
      if (Events.internalRun(run))
        continue
      if (run.status === "open") {
        if (!openLive[run.id]) {
          openLive[run.id] = true
          liveChanged = true
        }
      } else if (openLive[run.id]) {
        delete openLive[run.id]
        liveChanged = true
      }
    }
    if (liveChanged)
      liveRunIds = openLive
    syncActiveRun()
    requests = data.requests
    inbox = data.inbox
    prompts = data.prompts
    const unsettled = Object.keys(sending).filter(key => requests.some(request => request.id === key && Requests.pending(request)))
    if (unsettled.length !== Object.keys(sending).length)
      sending = Object.fromEntries(unsettled.map(key => [key, sending[key]]))
    summarized(conversationId, Projects.summary(data, lastEnded, me))
  }

  // A message to the root agent, or, with a work, to that work's agent, with
  // the files at the paths `files` lists. A conversation not yet made, with
  // an agent picked, is made by its first message. `done` follows once the
  // server took it, `failed` if it did not.
  function send(text, work, files, done, failed) {
    const value = text.trim()
    const refuse = reason => {
      if (!work)
        dropPending(value)
      tell("could not send: " + reason, true)
      if (failed)
        failed()
    }
    if (value === "") {
      if (failed)
        failed()
      return
    }
    if (!canWrite)
      return refuse("you may not write in this project")
    if (work && !knows(work))
      return refuse("that work is not in this conversation")
    if (!work)
      showPending(value)
    if (conversationId !== "")
      return deliver(value, work, files, done, refuse)
    if (!canCreate)
      return refuse("the project's conversations are not read yet")
    if (!setup)
      return refuse("the project is still loading")
    if (agent === "" && startAgent === "")
      return refuse("no conversation is open")
    const name = agent
    const on = project
    call("POST", base + "/conversations", {}, true, data => {
      // The project changed meanwhile: the answer is not this window's, and the
      // words go back to whoever typed them.
      if (on !== project) {
        if (failed)
          failed()
        return
      }
      created(data.id)
      open(data.id)
      agent = name
      if (!work)
        showPending(value)
      deliver(value, work, files, done, refuse)
    }, refuse)
  }

  function deliver(value, work, files, done, refuse) {
    acted()
    const body = { message: value }
    if (work)
      body.work_id = work
    else if (agent !== "") {
      body.agent = agent
      lastAgent = agent
    }
    http.post(socket, base + "/conversations/" + conversationId + "/messages", body, files || [], () => {
      if (done)
        done()
    }, refuse)
  }

  // Stops an active run on the server (defaulting to `activeRunId`).
  function stopRun(runId, cb) {
    const target = (runId !== undefined && runId !== null && String(runId) !== "") ? String(runId) : activeRunId
    if (target === "" || project === "") {
      if (cb)
        cb(false, "no active run")
      return
    }
    call("POST", base + "/runs/" + encodeURIComponent(target) + "/stop", {}, false, data => {
      if (cb)
        cb(true, data)
    }, reason => {
      tell("could not stop run: " + reason, true)
      if (cb)
        cb(false, reason)
    })
  }

  function syncActiveRun() {
    const liveKeys = Object.keys(liveRunIds)
    if (liveKeys.length > 0) {
      activeRunId = liveKeys[liveKeys.length - 1]
      return
    }
    const open = running
    activeRunId = open.length > 0 ? open[open.length - 1].id : ""
  }

  function markRunLive(runId) {
    if (!runId)
      return
    if (!liveRunIds[runId])
      keep("liveRunIds", runId, true)
    activeRunId = runId
  }

  function clearRunLive(runId) {
    if (runId && liveRunIds[runId]) {
      const next = Object.assign({}, liveRunIds)
      delete next[runId]
      liveRunIds = next
    }
    syncActiveRun()
  }

  // Saves a file attached in the conversation to the downloads directory and
  // opens it.
  function openAttachment(file) {
    http.openAttachment(socket, base + "/conversations/" + conversationId + "/attachments/" + file.sha256, file)
    tell("opening " + file.name, false)
  }

  // Saves a version of an artifact of the conversation, `version` as the
  // artifacts route lists it, to the downloads directory and opens it.
  function openArtifact(name, version) {
    openArtifactIn(conversationId, name, version)
  }

  // Opens a version of an artifact in a given conversation. Used by the
  // project-wide artifacts view, where each version names its conversation.
  function openArtifactIn(id, name, version) {
    const conversation = id || (version ? version.conversation_id : "") || ""
    if (conversation === "")
      return
    const path = base + "/conversations/" + conversation + "/artifacts/" + encodeURIComponent(name) + "/versions/" + version.version
    http.openAttachment(socket, path, { name: name, sha256: version.sha256 })
    tell("opening " + name, false)
  }

  // A note on a work: context its agents read, not a new run.
  function note(text, work) {
    const value = text.trim()
    if (value === "" || !work)
      return
    if (!knows(work))
      return tell("that work is not in this conversation", true)
    call("POST", base + "/conversations/" + conversationId + "/comments", { body: value, work_id: work }, true, () => tell("noted", false))
  }

  // Answers a request with words and an option, of the request itself or, by
  // the parts of path, of the decision it gathers that the option is of.
  // The card shows the result, so success says nothing more.
  function reply(requestId, option, body, path) {
    keep("sending", requestId, "sending")
    acted()
    call("POST", base + "/conversations/" + conversationId + "/requests/" + requestId + "/reply",
      Requests.answer(option, body, path), true, null, reason => failedSend(requestId, reason))
  }

  // Marks the answer to a request as not sent, and says why.
  function failedSend(requestId, reason) {
    keep("sending", requestId, "failed")
    tell(reason, true)
  }

  // Raises a request waiting on you to whoever decides above you, as one
  // part named after its asker.
  function escalate(requestId, reason) {
    const request = requests.find(item => item.id === requestId)
    if (!request)
      return
    const origins = {}
    origins[Requests.label(request.requester)] = requestId
    keep("sending", requestId, "sending")
    acted()
    call("POST", base + "/conversations/" + conversationId + "/requests/escalate",
      { reason: reason, origins: origins }, true, () => tell("escalated", false),
      why => failedSend(requestId, why))
  }

  function markRead(inboxId) {
    call("POST", base + "/conversations/" + conversationId + "/inbox/" + inboxId + "/read", {}, true, () => refresh())
  }

  function work(id) {
    return works.find(item => item.id === id) || null
  }

  // Whether a work is of this conversation, as the snapshot or its events say.
  function knows(id) { return work(id) !== null || titles[id] !== undefined }

  // A workspace by name, or the default one for "", as {name, root}; the
  // project root when there is none.
  function workspaceOf(name) {
    if (!setup)
      return { name: "", root: "" }
    const wanted = name || setup.workspace
    return setup.workspaces.find(item => item.name === wanted) || { name: "", root: setup.root }
  }

  // The workflow a work goes through, as its project's setup has it, as its
  // lane: {name, steps, at}, the stage it is at among the steps, whose agent
  // runs it; null for a work in none, or at a stage its workflow no longer
  // has.
  function laneOf(work) {
    const known = work.project && work.project !== project ? boardSetups[work.project] : setup
    const flow = known && work.workflow ? known.workflows.find(each => each.name === work.workflow) : null
    const at = flow ? flow.steps.findIndex(step => step.name === work.stage) : -1
    return at < 0 ? null : { name: flow.name, steps: flow.steps, at: at }
  }

  // The agent a work is with: its stage's in a workflow, else its assignee.
  function agentOf(work) {
    const lane = laneOf(work)
    return lane ? lane.steps[lane.at].agent : work.assignee || ""
  }

  // Whether an agent is running on the work now ("" for runs without one),
  // the requests it made that still wait, and the notes from it you have not read.
  function busy(id) { return running.some(run => (run.work_id || "") === id) }
  function asked(id) { return asking.filter(request => (request.work_id || "") === id) }
  function unreadFrom(id) { return unread.filter(item => (item.work_id || "") === id) }

  // The thread a work's runs show in: its own for a work drawn as a block in
  // the thread (handed down, or opened by a run), else the main one.
  function threadOf(work) {
    return work && (titles[work] !== undefined || parentOf[work] !== undefined || works.some(item => item.id === work && item.parent_id)) ? work : ""
  }

  // The model of a thread; an empty one until the thread has entries.
  function thread(key) {
    return threads[key] || empty
  }
  readonly property ListModel empty: ListModel {}
  readonly property Component threadModel: Component { ListModel {} }

  // An agent's colour, the one everywhere: its place in its project's
  // setup, as the other apps take it. `project` is the agent's; left out, the
  // project on screen, then the others of the board.
  function toneOf(name, project) {
    const setups = project && project !== root.project ? [boardSetups[project]] : [setup].concat(Object.values(boardSetups))
    const known = setups.find(each => each && each.agents.some(agent => agent.name === name))
    return name === "you" ? theme.primary : theme.agentTone(known ? known.agents : [], name)
  }

  // Streamed Markdown with its open marks closed, and text as Markdown
  // should show it, without inline code marks.
  function closed(text) { return Events.closed(text) }
  function inline(text) { return Events.inline(text) }

  // A count of tokens: 950, 12k, 5.7M.
  function tokens(count) { return Usage.tokens(count) }

  function append(key, entry) {
    // Words with no text and no files draw nothing.
    if (!entry.kind && !entry.text && (entry.files || "[]") === "[]")
      return null
    if (!threads[key]) {
      const next = Object.assign({}, threads)
      next[key] = threadModel.createObject(root)
      threads = next
    }
    const model = threads[key]
    model.append(Object.assign({
      kind: "speech", key: "", who: "", text: "", mine: false, note: false, stamp: "", at: 0, work: "",
      streaming: false, partial: "", steps: "[]", files: "[]", subject: "",
      fresh: !replaying, pending: false
    }, entry))
    appended++
    return { thread: key, row: model.count - 1 }
  }

  // A line of the chat that says where the work went: a stage started, the
  // work finished or sent back. A work nested below another names its title.
  function mark(work, who, text, stamp, at) {
    if (work === "")
      return
    const nested = threadOf(work) !== ""
    append("", { kind: "mark", key: work, who: who, text: text + (nested ? " · " + titleOf(work) : ""), stamp: stamp, at: at, work: work })
  }

  // The oldest row of these words of the person's not yet echoed by the
  // server, or -1: each message sent waits for its own copy.
  function pendingRow(text) {
    const model = threads[""]
    for (let at = 0; model && at < model.count; at++) {
      const entry = model.get(at)
      if (entry.pending && entry.text === text)
        return at
    }
    return -1
  }

  // Shows the words just sent in the main thread, dim, until the server's copy
  // takes their place.
  function showPending(text) {
    if (pendingRow(text) < 0)
      append("", { who: "you", mine: true, text: text, pending: true })
  }

  function dropPending(text) {
    const at = pendingRow(text)
    if (at >= 0) {
      threads[""].remove(at)
      appended++
    }
  }

  function entryAt(place) { return threads[place.thread].get(place.row) }
  function update(place, role, value) {
    threads[place.thread].setProperty(place.row, role, value)
    edited++
  }

  // Whether a request is, or climbs into, one the harness opened: its
  // question reaches the person as a card.
  function isCard(id) {
    for (let at = id; at; at = gatheredBy[at])
      if (noted[at])
        return true
    return false
  }

  // Whether `id` is `top` or climbs into it.
  function climbsTo(id, top) {
    for (let at = id; at; at = gatheredBy[at])
      if (at === top)
        return true
    return false
  }

  function keep(map, key, value) {
    const next = Object.assign({}, root[map])
    next[key] = value
    root[map] = next
  }

  function loadSpend() {
    if (conversationId === "")
      return
    const id = conversationId
    call("GET", base + "/usage?conversation=" + id, null, false, data => {
      if (id === conversationId)
        spend = Usage.spend(data)
    })
  }
  readonly property Timer spendTimer: Timer {
    interval: 1500
    onTriggered: root.loadSpend()
  }

  // Adds a line to the turn of the run it happened in, and makes it the
  // newest thing done on its work; a call is counted too.
  function step(runId, work, line) {
    const was = callsOf[work] || { count: 0, failed: 0, firstFailed: "", firstArgs: {}, firstError: "", open: {}, retried: 0, last: null }
    const call = !line.outcome && !line.hook
    const fails = call && !line.ok
    // A later success of the same tool settles its earlier failures as retried.
    const open = Object.assign({}, was.open)
    let retried = was.retried
    if (call && line.ok && open[line.name]) {
      retried += open[line.name]
      delete open[line.name]
    }
    if (fails)
      open[line.name] = (open[line.name] || 0) + 1
    keep("callsOf", work, {
      firstFailed: was.firstFailed || (fails ? line.name : ""),
      firstArgs: was.firstFailed ? was.firstArgs : fails ? line.args : {},
      firstError: was.firstFailed ? was.firstError : fails ? Events.reason(line.name, line.output) : "",
      count: was.count + (call ? 1 : 0),
      failed: was.failed + (fails ? 1 : 0),
      open: open,
      retried: retried,
      last: line.hook ? was.last : { text: line.outcome ? line.text : Phrases.said(line.name, line.args), at: line.at }
    })
    const place = rows[runId]
    if (place === undefined)
      return
    const steps = JSON.parse(entryAt(place).steps)
    steps.push(line)
    update(place, "steps", JSON.stringify(steps))
  }

  // What a work made by an event is called, by its id.
  function titleOf(id) {
    const known = work(id)
    return known && known.title ? known.title : titles[id] || "the work"
  }

  // Adds what was said, and the files attached with it, to the turn of its
  // run, or as a line of its own in `key`.
  function say(key, runId, who, said, stamp, at, files) {
    const place = rows[runId]
    if (place === undefined) {
      append(key, { who: who, mine: who === "you", text: said, stamp: stamp, at: at, files: JSON.stringify(files || []) })
      return
    }
    const entry = entryAt(place)
    if (said !== "")
      update(place, "text", entry.text === "" ? said : entry.text + "\n\n" + said)
    if (files && files.length > 0)
      update(place, "files", JSON.stringify(JSON.parse(entry.files).concat(files)))
  }

  function handle(event) {
    if (event.type === "run.delta") {
      if (internalRuns[event.run_id])
        return
      if (event.run_id)
        markRunLive(event.run_id)
      const delta = String(event.text || "")
      let place = rows[event.run_id]
      if (place === undefined && event.run_id) {
        const work = event.work_id || ""
        const key = runThread[event.run_id] !== undefined ? runThread[event.run_id] : threadOf(work)
        const knownRun = runs.find(item => item.id === event.run_id)
        const who = event.agent || (knownRun && knownRun.agent) || agent || lastAgent || ""
        const nowMs = Date.now()
        keep("runThread", event.run_id, key)
        if (runStarts[event.run_id] === undefined)
          keep("runStarts", event.run_id, nowMs / 1000)
        place = append(key, {
          kind: "turn", key: event.run_id, who: who, work: work, streaming: true,
          partial: delta, stamp: Time.clock(new Date(nowMs).toISOString(), nowMs), at: nowMs / 1000
        })
        if (place)
          keep("rows", event.run_id, place)
        return
      }
      if (place !== undefined) {
        const entry = entryAt(place)
        if (!entry.streaming)
          update(place, "streaming", true)
        if (delta !== "")
          update(place, "partial", entry.partial + delta)
      }
      return
    }
    if (!Events.once(shown, event))
      return
    if (event.cursor)
      cursor = event.cursor
    recorded(event)
    const body = event.body || {}
    if (Events.internalEvent(event, internalRuns)) {
      if (event.run_id && !internalRuns[event.run_id])
        keep("internalRuns", event.run_id, true)
      if (event.type === "model" && body.usage)
        spendTimer.restart()
      return
    }
    const next = Progress.journal(journeys, event)
    if (next !== journeys)
      journeys = next
    const who = Progress.actorOf(event, me)
    const stamp = Time.clock(event.at, Date.now())
    const at = Date.parse(event.at) / 1000
    const work = event.work_id || ""
    if (event.type === "delegate" && work)
      keep("parentOf", work, body.parent_id || "")
    // A work made by a run: handed down, or a root one the run opened.
    const made = work !== "" && (event.type === "delegate" || (event.type === "work" && !!event.run_id && typeof body.title === "string"))
    if (made)
      keep("titles", work, body.title || "")
    if (event.type === "start-run") {
      keep("runThread", event.run_id, threadOf(work))
      keep("runStarts", event.run_id, at)
      // A new run has made no call yet, on a work or the front agent's own.
      keep("calling", work, "")
      keep("callArgs", work, {})
      keep("pendingCalls", work, [])
    }
    // Where the event shows: its run's thread, else its work's.
    const key = runThread[event.run_id] !== undefined ? runThread[event.run_id] : threadOf(work)
    switch (event.type) {
    case "prompt":
      if (agent === "" && body.agent)
        agent = body.agent
      const waiting = key === "" ? pendingRow(body.message || "") : -1
      if (waiting >= 0) {
        // The server's copy takes the place of the words shown while sending.
        threads[""].set(waiting, { subject: body.subject || "", stamp: stamp, at: at, files: JSON.stringify(body.attachments || []), pending: false })
        edited++
      } else {
        append(key, { who: who, mine: who === "you", subject: body.subject || "", text: body.message || "", stamp: stamp, at: at, files: JSON.stringify(body.attachments || []) })
      }
      break
    case "attach":
      say(key, event.run_id, who, String(body.note || ""), stamp, at, body.attachments || [])
      break
    case "comment":
      if (body.body) {
        say(key, event.run_id, who, body.body, stamp, at)
        // News on a root work shows in the main thread too, where the person looks.
        if (key !== "" && key === work && !parentOf[work] && !works.some(item => item.id === work && item.parent_id))
          append("", { kind: "note", who: who, text: body.body, stamp: stamp, at: at, work: work })
      }
      break
    case "model": {
      if (body.usage)
        spendTimer.restart()
      keep("pendingCalls", work, Model.calls(body))
      const said = Model.text(body)
      const place = rows[event.run_id]
      if (place !== undefined)
        update(place, "partial", "")
      if (said !== "")
        say(key, event.run_id, who, said, stamp, at)
      break
    }
    case "start-run": {
      markRunLive(event.run_id)
      const existing = rows[event.run_id]
      if (existing !== undefined) {
        if (body.agent)
          update(existing, "who", body.agent)
        if (work)
          update(existing, "work", work)
        update(existing, "stamp", stamp)
        update(existing, "at", at)
        update(existing, "streaming", true)
      } else {
        keep("rows", event.run_id, append(key, { kind: "turn", key: event.run_id, who: body.agent, work: work, streaming: true, stamp: stamp, at: at }))
      }
      break
    }
    case "end-run": {
      clearRunLive(event.run_id)
      const cancelled = !!body.cancelled
      lastEnded = cancelled ? "" : (body.error ? String(body.error) : "")
      if (!cancelled && body.error)
        keep("runErrors", event.run_id, String(body.error))
      const place = rows[event.run_id]
      if (place !== undefined) {
        const entry = entryAt(place)
        if (cancelled && entry.partial !== "")
          update(place, "text", entry.text === "" ? entry.partial : entry.text + "\n\n" + entry.partial)
        update(place, "streaming", false)
        update(place, "partial", "")
      }
      break
    }
    case "device_auth":
      lastDeviceAuth = body
      deviceAuthReceived(body)
      if (!replaying) {
        const label = body.provider || "provider"
        if (body.status === "authorized")
          tell(label + " authorized", false)
        else if (body.status === "failed")
          tell(label + " authorization failed" + (body.error ? ": " + body.error : ""), true)
      }
      break
    case "budget_warning":
      lastBudgetWarning = body
      budgetWarningReceived(body)
      if (!replaying) {
        const spent = typeof body.spent_usd === "number" ? "$" + body.spent_usd.toFixed(2) : ""
        const limit = typeof body.limit_usd === "number" ? "$" + body.limit_usd.toFixed(2) : ""
        const detail = spent !== "" && limit !== "" ? ": " + spent + " of " + limit : ""
        tell("budget warning" + detail, false)
      }
      break
    case "tool": {
      // The prompt and the end have entries of their own; the turn folds the
      // hooks that passed.
      const hook = Events.hook(body)
      // The person's own calls (a reply, a read) are no agent's work.
      if (who !== "you" && !["assemble", "send", "end"].includes(body.name)) {
        step(event.run_id, work, { name: body.name, ok: body.ok !== false || Phrases.missed(body.name, body.output), text: "", args: body.args || {}, output: body.ok === false ? String(body.output || "") : "", outcome: false, hook: hook, at: at })
        if (!hook) {
          keep("calling", work, body.name)
          keep("callArgs", work, body.args || {})
          // It answered: the rest of those asked for are still going on.
          const left = (pendingCalls[work] || []).slice()
          const at = left.findIndex(call => call.name === body.name)
          if (at >= 0)
            left.splice(at, 1)
          keep("pendingCalls", work, left)
        }
      }
      break
    }
    case "continue":
      step(event.run_id, work, { name: "continue", ok: true, text: body.to ? "moved on to " + body.to : "finished the work", output: "", outcome: true, at: at })
      mark(work, who, body.to ? body.to + " started" : "done", stamp, at)
      break
    case "grant":
      step(event.run_id, work, { name: "grant", ok: true, text: "granted " + body.name + (body.scope ? " for the " + body.scope : " for this work"), output: "", outcome: true, at: at })
      break
    case "reopen":
      step(event.run_id, work, { name: "reopen", ok: true, text: "sent \"" + titleOf(work) + "\" back to " + (body.stage || "its stage"), output: "", outcome: true, at: at })
      mark(work, who, "sent back to " + (body.stage || "its stage"), stamp, at)
      break
    case "break":
      step(event.run_id, work, { name: "break", ok: true, text: "stopped: " + String(body.body || "").split("\n")[0].trim(), output: "", outcome: true, at: at })
      break
    case "delegate":
    case "work":
      if (made)
        append(key, { kind: "work", key: work, who: who, stamp: stamp, at: at, work: work })
      break
    case "request":
      if (Requests.byHarness(event))
        keep("noted", event.request_id, true)
      // Every request is in the chat, at its time; one between other accounts
      // is also in its work's thread.
      if (key !== "" && body.arbiter && !Requests.isMe(body.arbiter, me))
        append(key, { kind: "request", key: event.request_id, who: who, stamp: stamp, at: at, work: work })
      append("", { kind: "request", key: event.request_id, who: who, stamp: stamp, at: at, work: work })
      break
    case "escalate":
      Object.values(body.origins || {}).forEach(origin => keep("gatheredBy", origin, event.request_id))
      break
    case "reply":
      keep("replies", event.request_id, { option: Requests.chosen(body), who: who, body: body.body || "", stamp: stamp })
      if (!replaying)
        Object.keys(cardNotes).filter(id => climbsTo(cardNotes[id], event.request_id)).filter(id => inbox.some(item => item.id === id && !item.read_at)).forEach(id => markRead(id))
      if (sending[event.request_id] !== undefined) {
        const rest = Object.assign({}, sending)
        delete rest[event.request_id]
        sending = rest
      }
      break
    case "notify":
      // A note about a question already on a card says nothing new.
      if (event.inbox_id && who === "harness" && isCard(event.request_id)) {
        keep("cardNotes", event.inbox_id, event.request_id)
        break
      }
      if (event.inbox_id)
        keep("notes", event.inbox_id, body.body || "")
      // A note the harness left is no one's words.
      append("", { key: event.inbox_id || "", who: who, note: who === "harness", text: body.body || "", stamp: stamp, at: at, work: work })
      break
    }
    if (!replaying) {
      lastEventAt = at
      refreshTimer.restart()
    }
  }

  // The open conversation's events, after the last one read.
  readonly property EventStream stream: EventStream {
    socket: root.socket
    path: root.base + "/conversations/" + root.conversationId + "/stream" + (root.cursor !== "" ? "?after=" + root.cursor : "")
    onReceived: event => root.handle(event)
  }

  // Where the works `allWorks` are, with the `allRuns` and `allRequests` of
  // them, as Progress.build derives it from the conversation's state: the
  // conversation's own, or, for the chat's panel, a project's merged.
  function derive(allWorks, allRuns, allRequests) {
    const lanes = {}
    for (const item of allWorks)
      lanes[item.id] = laneOf(item)
    return Progress.build({
      runs: allRuns.map(run => runErrors[run.id] ? Object.assign({}, run, { error: runErrors[run.id] }) : run),
      works: allWorks, requests: allRequests, noted: noted, replies: replies, lanes: lanes, calling: calling, callArgs: callArgs, asked: pendingCalls, runStarts: runStarts,
      journeys: journeys, rootAgent: agent || lastAgent, me: me, now: tick, calls: callsOf
    })
  }

  // Derives where the works are from the state, soon after it changes; the
  // clocks move with `tick` in between.
  function recompute() {
    progressTimer.stop()
    tick = Date.now() / 1000
    progress = derive(works, runs, requests)
  }
  onWorksChanged: progressTimer.restart()
  onRunsChanged: progressTimer.restart()
  onRequestsChanged: progressTimer.restart()
  onNotedChanged: progressTimer.restart()
  onCallingChanged: progressTimer.restart()
  onPendingCallsChanged: progressTimer.restart()
  onRunStartsChanged: progressTimer.restart()
  onRunErrorsChanged: progressTimer.restart()
  onSetupChanged: progressTimer.restart()
  onJourneysChanged: progressTimer.restart()
  onCallsOfChanged: progressTimer.restart()
  onAgentChanged: progressTimer.restart()
  readonly property Timer progressTimer: Timer {
    interval: 50
    onTriggered: root.recompute()
  }
  readonly property Timer clock: Timer {
    interval: 1000
    repeat: true
    running: root.running.length > 0 || (!!root.progress && !!root.progress.focus && !Progress.closed(root.progress.focus.state))
    onTriggered: root.tick = Date.now() / 1000
  }

  readonly property Timer refreshTimer: Timer {
    interval: 250
    onTriggered: root.refresh()
  }
}
