pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "kit/client"
import "kit/client/Events.js" as Events
import "kit/client/Phrases.js" as Phrases
import "kit/client/Progress.js" as Progress
import "kit/client/Requests.js" as Requests
import "kit/client/Time.js" as Time
import "kit/client/Usage.js" as Usage
import "kit/ui"

// Omunculus is the server's registry and the project on screen as the window
// sees them: whether the server answers, every project's conversations,
// works and state, the project's conversations, and the one on screen, which
// the kit's Conversation (`talk`, the `app` of the kit's views) folds into
// threads a person can follow. Here stays what only the console's pages read:
// the project's setup and capabilities, its list of conversations, the log's
// rows, and the names of `talk` they read, forwarded. Every read and command
// goes to the server's local socket through curl.
Singleton {
  id: root

  // The project the window is on and its socket: the one it was opened on,
  // until another is opened; none, on the registry's socket, when it was
  // opened without one.
  Project {
    id: connection
    onReached: {
      listing.loadProjects()
      if (root.registry)
        return
      root.loadConversations()
      root.jobs.load()
      root.loadSetup()
      root.loadCapabilities()
    }
  }
  // Who the window acts as: the account whose requests wait on you.
  readonly property var me: connection.identity
  // The project's client, for what the kit asks one of.
  readonly property Project client: connection
  Registry {
    id: listing
    client: connection
    onConversationsStale: root.loadConversations()
  }
  // Whether the window is on no project yet, only on the server's registry.
  readonly property alias registry: connection.registry
  property alias socket: connection.socket
  property alias project: connection.project
  property alias base: connection.base
  property alias connected: connection.connected
  // What the window tells, as toasts.
  readonly property Notices notices: connection.notices
  readonly property Http http: connection.http
  // The project's scheduled jobs.
  readonly property JobsClient jobs: talking.jobs
  // The time zone of this computer, the one a new job's schedule starts in.
  property string timezone: ""
  Process {
    running: true
    command: ["timedatectl", "show", "-p", "Timezone", "--value"]
    stdout: StdioCollector { onStreamFinished: root.timezone = text.trim() }
  }
  // The project capabilities the member holds, such as project.manage_config.
  property var capabilities: []
  property var conversations: []
  readonly property var conversation: conversations.find(item => item.id === conversationId) || null
  readonly property string title: conversationId === "" ? "" : (summaries[conversationId] || {}).title || "new conversation"
  // What the conversation is called: its first root work's title, else what
  // was first said in it.
  readonly property string subject: {
    const first = works.find(work => !work.parent_id)
    return first && first.title ? first.title : title
  }
  // The project's setup, as the config route gives it: {root, agents, models,
  // workspaces, workspace, workflows, ...}; null until it answers.
  property var setup: null

  // The conversation on screen, as the kit models it: the `app` of the kit's
  // views. The project, setup and viewer it reads are the window's.
  Conversation {
    id: talking
    http: connection.http
    socket: connection.socket
    project: connection.project
    me: connection.identity
    notices: connection.notices
    theme: Theme
    setup: root.setup
    boardSetups: listing.boardSetups
    registry: listing
    onRecorded: event => root.record(event)
    onCleared: root.forget()
    onReplayed: eventLog.flush()
    onCreated: root.loadConversations()
    onSummarized: (id, summary) => listing.keep("summaries", id, summary)
    onActed: root.acted()
  }
  readonly property alias talk: talking

  // What of `talk` the console's pages read.
  readonly property alias conversationId: talking.conversationId
  property alias agent: talking.agent
  readonly property alias lastAgent: talking.lastAgent
  readonly property alias talkable: talking.talkable
  readonly property alias startAgent: talking.startAgent
  readonly property alias startHint: talking.startHint
  readonly property alias addressable: talking.addressable
  readonly property alias unaddressed: talking.unaddressed
  readonly property alias works: talking.works
  readonly property alias runs: talking.runs
  readonly property alias requests: talking.requests
  readonly property alias replies: talking.replies
  readonly property alias notes: talking.notes
  readonly property alias journeys: talking.journeys
  readonly property alias replaying: talking.replaying
  readonly property alias loaded: talking.loaded
  readonly property alias lastEventAt: talking.lastEventAt
  readonly property alias appended: talking.appended
  readonly property alias edited: talking.edited
  readonly property alias progress: talking.progress
  readonly property alias tick: talking.tick
  readonly property alias running: talking.running
  readonly property alias waiting: talking.waiting
  readonly property alias unread: talking.unread
  function open(id) { talking.open(id) }
  function close() { talking.close() }
  function send(text, work, files, done, failed) { talking.send(text, work, files, done, failed) }
  function markRead(inboxId) { talking.markRead(inboxId) }
  function copy(text) { talking.copy(text) }
  function inline(text) { return talking.inline(text) }
  function toneOf(name, project) { return talking.toneOf(name, project) }
  function work(id) { return talking.work(id) }
  function titleOf(id) { return talking.titleOf(id) }
  function thread(key) { return talking.thread(key) }
  function threadOf(work) { return talking.threadOf(work) }
  function laneOf(work) { return talking.laneOf(work) }
  function agentOf(work) { return talking.agentOf(work) }
  function asked(id) { return talking.asked(id) }
  function unreadFrom(id) { return talking.unreadFrom(id) }
  function workspaceOf(name) { return talking.workspaceOf(name) }

  // The person sent a message or answered a request: views follow the end.
  signal acted()

  // Every event of the open conversation as a row of the log page.
  property EventLog eventLog: EventLog {}
  // Request id -> how many questions it asked, for the log's sentences, and
  // who asked it, as the log names them.
  property var questionsOf: ({})
  property var askersOf: ({})

  // The registry, read by the kit: every project the window's socket lists,
  // with its works, setup, conversations and summaries. A work on the board
  // carries its `project`.
  property alias boardProjects: listing.boardProjects
  property alias boardWorks: listing.boardWorks
  property alias boardSetups: listing.boardSetups
  property alias boardConversations: listing.boardConversations
  property alias watching: listing.watching
  // Conversation id -> {title, running, waiting}, read from its snapshot.
  property alias summaries: listing.summaries
  readonly property alias projectRows: listing.projectRows
  readonly property alias elsewhere: listing.elsewhere
  readonly property alias board: listing.board
  readonly property alias boardBusy: listing.boardBusy
  readonly property alias projects: listing

  // Reads the project's setup on the local socket.
  function loadSetup() {
    const on = project
    http.setup(socket, on, read => {
      if (on === project)
        setup = read
    })
  }

  function loadCapabilities() {
    const on = project
    connection.call("GET", base + "/capabilities", null, false, data => {
      if (on === project)
        capabilities = data.items
    })
  }

  // Puts back the files the work `key` changed, in the workspace it ran in;
  // `done` follows once it did; a refusal is told as a sentence.
  function revert(key, done) {
    connection.call("POST", base + "/works/" + key + "/revert", {}, true, () => {
      connection.tell("reverted", false)
      done()
    })
  }

  // Runs the tool `name` with `args` on the local socket, as the local user;
  // `done` gets its output, and `failed`, when given, why it failed.
  function command(name, args, done, failed) {
    http.command(socket, name, args, done, failed)
  }

  // The model id an agent runs on, as configured, or "" before the setup.
  function modelOf(agent) {
    if (!setup)
      return ""
    const configured = setup.agents.find(item => item.name === agent)
    const model = configured ? setup.models.find(item => item.name === configured.model) : null
    return model ? model.model || model.name : configured ? configured.model : ""
  }

  function loadConversations() {
    const on = project
    connection.call("GET", base + "/conversations", null, false, data => {
      if (on !== project)
        return
      conversations = data.items.slice().sort((a, b) => b.created_at.localeCompare(a.created_at))
      listing.summarize({ id: project, socket: socket }, conversations.map(item => item.id))
    })
  }

  // What a conversation is called: what was first said in it, or when it began.
  function conversationLabel(id) {
    const said = (summaries[id] || {}).title
    const began = [].concat(conversations, ...Object.values(boardConversations)).find(item => item.id === id)
    return said || (began ? "conversation of " + Time.began(began.created_at, Date.now()) : "a conversation")
  }

  // Opens the window on another project the socket listed, as {id, socket},
  // or on none, the registry, with an empty id: the conversation on screen
  // closed, its agents going on; the project's conversations, setup and
  // capabilities are read once its socket answers.
  function switchProject(place) {
    if (place.id === project)
      return
    close()
    setup = null
    capabilities = []
    conversations = []
    connection.switchTo(place)
  }

  // The file of an agent's image, of the window's project or of another one
  // on the board, as a url, or "" while it has none or it is being fetched.
  function imageOf(name, place) {
    if (!place || place === project)
      return images.source(name)
    const keeper = boardImages.count > 0 ? boardImages.objectAt(boardProjects.findIndex(item => item.id === place)) : null
    return keeper ? keeper.source(name) : ""
  }
  AgentImages {
    id: images
    http: root.http
    socket: root.socket
    base: root.base
    agents: root.setup ? root.setup.agents : []
  }
  Instantiator {
    id: boardImages
    model: root.boardProjects
    delegate: AgentImages {
      required property var modelData
      http: root.http
      socket: modelData.socket
      base: "/v1/projects/" + modelData.id
      agents: (root.boardSetups[modelData.id] || { agents: [] }).agents
    }
  }

  // Says something on the status line.
  function tell(text, isError) { connection.tell(text, isError) }

  // The colour of a work's state: open in the accent, done, broken, cancelled,
  // and waiting in the warning colour.
  function stateTone(state) {
    return { open: Theme.primary, done: Theme.success, cancelled: Theme.dim, broken: Theme.error }[state] || Theme.warning
  }

  // How long ago a stamp was, as of `now` in milliseconds: now, 5m, 3h, 2d.
  function ago(stamp, now) {
    const seconds = Math.max(0, (now - Date.parse(stamp)) / 1000)
    return seconds < 60 ? "now" : seconds < 3600 ? Math.floor(seconds / 60) + "m" : seconds < 86400 ? Math.floor(seconds / 3600) + "h" : Math.floor(seconds / 86400) + "d"
  }

  // A sum of money as the provider reported it, in US dollars.
  function money(spent) { return Usage.money(spent) }

  // The log's rows leave with the conversation on screen.
  function forget() {
    questionsOf = {}
    askersOf = {}
    eventLog.clear()
  }

  // The event as a row of the log page.
  function record(event) {
    const body = event.body || {}
    if (event.type === "request" && event.request_id) {
      questionsOf[event.request_id] = Events.questions(body.reason)
      askersOf[event.request_id] = Events.party(body.requester, me)
    }
    const failed = event.type === "break" || (event.type === "tool" && body.ok === false && !Phrases.missed(body.name, body.output)) || (event.type === "end-run" && !!body.error)
    const who = event.type === "start-run" ? body.agent || "" : Progress.actorOf(event, me)
    eventLog.append({
      id: event.cursor || event.at + event.type,
      at: event.at,
      time: Time.second(event.at),
      type: event.type,
      kind: Events.kind(event.type, body),
      minor: Events.minor(event.type, body),
      who: who,
      run: event.run_id || "",
      work: event.work_id || "",
      what: Events.what(event.type, body, who, questionsOf, event.request_id, askersOf, talking.titles[event.work_id || ""] || "", me) + Events.released(event.released_by),
      ok: !failed,
      tool: event.type === "tool" && !Events.hook(body) ? body.name : event.type === "break" || event.type === "reopen" ? "break" : "",
      request: event.type === "request" && Requests.isMe(body.arbiter, me) ? event.request_id : "",
      raw: JSON.stringify(event)
    })
  }
}
