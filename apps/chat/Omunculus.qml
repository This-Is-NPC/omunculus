pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "kit/client"
import "kit/client/Chat.js" as Chat
import "kit/client/Mailbox.js" as Mailbox
import "kit/client/Requests.js" as Requests
import "kit/client/Sidebar.js" as Sidebar
import "kit/client/Time.js" as Time
import "kit/client/Tree.js" as Tree
import "kit/client/Usage.js" as Usage
import "kit/ui"
import "kit/ui/Breakpoints.js" as Breakpoints

// Omunculus is the chat app's one state: the server's registry, the project
// the person picked, the chat of it they see, and what the thread and the
// right panel share (the work in focus, the panel's tab, whether exchanges
// show, the fold of DONE). The picked project's chat is `talk`, the kit's
// Conversation, which the kit's views take as their `app`; opening a project
// lands on its primary chat, the oldest one the person may write in, and
// another chat is an explicit choice (`switchChat`) or a new one
// (`startChat`). A project is a row of the sidebar; its works live in the
// panel, not in the list. Every read goes through the kit's Registry or
// `talk`; read state is the server's per-principal read marks, so it follows
// the person across windows.
Singleton {
  id: root

  Project {
    id: connection
    onReached: listing.watchRegistry(true)
  }
  // The registry, read by the kit: every project the socket lists, with its
  // works, conversations and summaries, kept current from their streams.
  readonly property Registry registry: Registry {
    id: listing
    client: connection
  }
  // The project client, for what the kit asks one of.
  readonly property Project client: connection
  // Cross-project analytics and worktree conflict resolution clients.
  AnalyticsClient {
    id: analyticsClientItem
    http: connection.http
  }
  ConflictsClient {
    id: conflictsClientItem
    http: connection.http
  }
  property alias analyticsClient: analyticsClientItem
  property alias conflictsClient: conflictsClientItem

  // Active top-level workspace section:
  // "chat" | "approvals" | "artifacts" | "jobs" | "analytics" | "settings" | "conflicts"
  property string activeSection: "chat"
  // Work id currently loaded in ConflictResolverView.
  property string conflictWorkId: ""
  // Request id to highlight when jumping to ApprovalsView from the palette.
  property string pendingApprovalId: ""
  // Pending deep-link target for SettingsWorkbench: { section, subFilter, item, action }.
  property var pendingSettingsTarget: null
  // Project id -> true when the user dismissed OnboardingView for that empty project.
  property var onboardingDismissed: ({})
  // Ordered list of pinned project IDs persisted per XDG_STATE_HOME.
  // Defaults to ["central"] so the host-machine concierge starts pinned,
  // while allowing any project (including central) to be pinned or unpinned.
  property var pinnedProjects: ["central"]

  readonly property string pinnedStatePath: {
    const stateHome = Quickshell.env("XDG_STATE_HOME") || ((Quickshell.env("HOME") || "") + "/.local/state")
    return stateHome !== "" ? (stateHome + "/omunculus/chat-pinned.json") : ""
  }

  FileView {
    id: pinnedFile
    path: root.pinnedStatePath
    printErrors: false
    onLoaded: {
      try {
        const parsed = JSON.parse(text())
        if (Array.isArray(parsed)) {
          const clean = []
          for (let i = 0; i < parsed.length; i++) {
            const id = String(parsed[i] || "").trim()
            if (id !== "" && clean.indexOf(id) < 0)
              clean.push(id)
          }
          root.pinnedProjects = clean
        }
      } catch (e) {}
    }
  }

  Process {
    id: pinnedWriter
    property string payload: "[]"
    command: ["sh", "-c", "mkdir -p \"$(dirname \"$1\")\" && printf '%s\n' \"$2\" > \"$1\"", "sh", root.pinnedStatePath, payload]
  }

  function isPinned(projectId) {
    const id = String(projectId || "")
    return id !== "" && Array.isArray(pinnedProjects) && pinnedProjects.indexOf(id) >= 0
  }

  function togglePin(projectId) {
    const id = String(projectId || "").trim()
    if (id === "")
      return
    const next = Array.isArray(pinnedProjects) ? pinnedProjects.slice() : []
    const idx = next.indexOf(id)
    if (idx >= 0)
      next.splice(idx, 1)
    else
      next.push(id)
    pinnedProjects = next
    if (pinnedStatePath !== "") {
      pinnedWriter.payload = JSON.stringify(next)
      pinnedWriter.running = false
      pinnedWriter.running = true
    }
  }

  signal paletteRequested()
  function requestPalette() { paletteRequested() }

  function isOnboardingDismissed(projectId) {
    return !!onboardingDismissed[projectId || project]
  }

  function dismissOnboarding(projectId) {
    const key = projectId || project
    if (!key)
      return
    onboardingDismissed = Object.assign({}, onboardingDismissed, { [key]: true })
  }

  function navigate(section) {
    const valid = ["chat", "approvals", "artifacts", "jobs", "analytics", "settings", "conflicts"]
    const target = valid.indexOf(section) >= 0 ? section : "chat"
    activeSection = target
    if (target === "analytics") {
      const endpoint = socket !== "" ? socket : connection.socket
      if (endpoint !== "") {
        const nf = String(analyticsClientItem.nodeFilter || "").trim()
        if (nf === "" || nf === "__current__")
          analyticsClientItem.refresh(endpoint)
        else {
          const peer = (listing.nodes || []).find(n => n && n.id === nf)
          const peerEp = peer ? (peer.kind === "http" ? String(peer.url || "") : String(peer.socket || "")) : ""
          if (peerEp !== "")
            analyticsClientItem.refresh(peerEp)
        }
        if (project !== "")
          analyticsClientItem.fetchProjectResources(endpoint, project)
      }
    } else if (target === "jobs") {
      if (project !== "")
        talk.jobs.load()
    } else if (target === "approvals") {
      for (const placeObj of listing.boardProjects)
        listing.loadProjectRequests(placeObj)
    }
  }

  function openConflicts(workId, projectId) {
    const targetProject = projectId !== undefined && projectId !== null && String(projectId) !== "" ? String(projectId) : project
    const targetWork = String(workId || "")
    if (targetProject !== "" && targetProject !== project)
      pick(targetProject)
    conflictWorkId = targetWork
    activeSection = "conflicts"
    const placeObj = listing.boardProjects.find(each => each.id === targetProject)
    const endpoint = (placeObj && placeObj.socket) || socket || connection.socket
    if (endpoint !== "" && targetProject !== "" && targetWork !== "")
      conflictsClientItem.inspect(endpoint, targetProject, targetWork)
  }

  Connections {
    target: DeepLink
    function onActivated(url) { root.openDeepLink(url) }
  }

  function decodeDeepLinkPart(part) {
    try {
      return decodeURIComponent(String(part || ""))
    } catch (e) {
      return String(part || "")
    }
  }

  function hasProject(id) {
    const pid = String(id || "")
    if (pid === "")
      return false
    return entries.some(each => each.id === pid) || listing.boardProjects.some(each => each.id === pid)
  }

  function buildSettingsTarget(rest) {
    if (!rest || rest.length === 0)
      return { valid: true, target: null }
    const aliases = {
      mcp: { section: "tools", subFilter: "mcp" },
      skills: { section: "tools", subFilter: "skills" },
      auth: { section: "providers", subFilter: "" }
    }
    const validSections = ["projects", "agents", "workflows", "models", "tools", "providers", "secrets", "nodes", "policy"]
    const rawFirst = String(rest[0] || "").toLowerCase()
    let section = rawFirst
    let tail = rest.slice(1)

    if (aliases[rawFirst]) {
      const mapped = aliases[rawFirst]
      section = mapped.section
      if (mapped.subFilter !== "")
        tail = [mapped.subFilter].concat(tail)
    }

    if (validSections.indexOf(section) < 0)
      return { valid: false, target: null }

    if (section === "tools") {
      if (tail.length === 0)
        return { valid: true, target: { section: "tools", subFilter: "", item: "", action: "" } }
      const first = String(tail[0] || "")
      const firstLower = first.toLowerCase()
      if (firstLower === "secrets") {
        const next = tail.length >= 2 ? String(tail[1] || "") : ""
        if (next === "")
          return { valid: true, target: { section: "secrets", subFilter: "", item: "", action: "" } }
        if (next.toLowerCase() === "new")
          return { valid: true, target: { section: "secrets", subFilter: "", item: "", action: "new" } }
        return { valid: true, target: { section: "secrets", subFilter: "", item: next, action: "" } }
      }
      if (firstLower === "new")
        return { valid: true, target: { section: "tools", subFilter: "", item: "", action: "new" } }
      if (firstLower === "all" || firstLower === "tools" || firstLower === "mcp" || firstLower === "skills") {
        const next = tail.length >= 2 ? String(tail[1] || "") : ""
        if (next === "")
          return { valid: true, target: { section: "tools", subFilter: firstLower, item: "", action: "" } }
        if (next.toLowerCase() === "new")
          return { valid: true, target: { section: "tools", subFilter: firstLower, item: "", action: "new" } }
        return { valid: true, target: { section: "tools", subFilter: firstLower, item: next, action: "" } }
      }
      return { valid: true, target: { section: "tools", subFilter: "all", item: first, action: "" } }
    }

    if (tail.length === 0)
      return { valid: true, target: { section: section, subFilter: "", item: "", action: "" } }
    const second = String(tail[0] || "")
    if (second.toLowerCase() === "new")
      return { valid: true, target: { section: section, subFilter: "", item: "", action: "new" } }
    return { valid: true, target: { section: section, subFilter: "", item: second, action: "" } }
  }

  function openSettingsSegments(rest) {
    const parsed = buildSettingsTarget(rest)
    if (!parsed.valid)
      return false
    pendingSettingsTarget = parsed.target
    navigate("settings")
    return true
  }

  // Routes an internal `omunculus://` URL to the matching project, section,
  // work, conflict, approval, or Settings item. Returns true when handled.
  function openDeepLink(rawUrl) {
    const text = String(rawUrl || "").trim()
    if (!/^omunculus:\/\//i.test(text))
      return false
    let rest = text.replace(/^omunculus:\/\//i, "")
    const hashIdx = rest.indexOf("#")
    if (hashIdx >= 0)
      rest = rest.slice(0, hashIdx)
    const qIdx = rest.indexOf("?")
    const pathPart = qIdx >= 0 ? rest.slice(0, qIdx) : rest
    const queryPart = qIdx >= 0 ? rest.slice(qIdx + 1) : ""

    const params = {}
    if (queryPart !== "") {
      const pairs = queryPart.split("&")
      for (let i = 0; i < pairs.length; i++) {
        const pair = pairs[i]
        if (pair === "")
          continue
        const eq = pair.indexOf("=")
        const key = decodeDeepLinkPart(eq >= 0 ? pair.slice(0, eq) : pair)
        const val = eq >= 0 ? decodeDeepLinkPart(pair.slice(eq + 1)) : ""
        if (key !== "")
          params[key] = val
      }
    }

    const segments = pathPart.split("/").filter(part => part !== "").map(decodeDeepLinkPart)
    if (segments.length === 0)
      return false

    const head = String(segments[0] || "").toLowerCase()

    if (head === "projects") {
      if (segments.length < 2)
        return false
      const pid = String(segments[1] || "")
      if (!hasProject(pid))
        return false
      if (project !== pid)
        pick(pid)
      const sub = segments.length >= 3 ? String(segments[2] || "").toLowerCase() : "chat"
      if (sub === "chat") {
        navigate("chat")
        return true
      }
      if (sub === "settings")
        return openSettingsSegments(segments.slice(3))
      if (sub === "approvals") {
        if (segments.length >= 4 && segments[3] !== "")
          pendingApprovalId = segments[3]
        navigate("approvals")
        return true
      }
      if (sub === "artifacts" || sub === "jobs") {
        navigate(sub)
        return true
      }
      if (sub === "analytics") {
        analyticsClientItem.projectFilter = pid
        navigate("analytics")
        return true
      }
      if (sub === "conflicts") {
        if (segments.length < 4 || segments[3] === "")
          return false
        openConflicts(segments[3], pid)
        return true
      }
      if (sub === "works") {
        if (segments.length < 4 || segments[3] === "")
          return false
        navigate("chat")
        openWorkView(segments[3])
        return true
      }
      return false
    }

    const queryProject = String(params.project || "").trim()
    if (queryProject !== "" && hasProject(queryProject) && project !== queryProject)
      pick(queryProject)

    if (head === "settings")
      return openSettingsSegments(segments.slice(1))
    if (head === "chat") {
      navigate("chat")
      return true
    }
    if (head === "approvals") {
      if (segments.length >= 2 && segments[1] !== "")
        pendingApprovalId = segments[1]
      navigate("approvals")
      return true
    }
    if (head === "artifacts" || head === "jobs") {
      navigate(head)
      return true
    }
    if (head === "analytics") {
      const queryNode = String(params.node || "").trim()
      if (queryNode !== "")
        analyticsClientItem.nodeFilter = queryNode
      if (queryProject !== "")
        analyticsClientItem.projectFilter = queryProject
      navigate("analytics")
      return true
    }
    if (head === "conflicts") {
      if (segments.length < 2 || segments[1] === "")
        return false
      openConflicts(segments[1], project)
      return true
    }
    if (head === "works") {
      if (segments.length < 2 || segments[1] === "")
        return false
      navigate("chat")
      openWorkView(segments[1])
      return true
    }
    return false
  }

  // Who the window acts as, and whether the server answers.
  readonly property var me: connection.identity
  readonly property bool connected: connection.connected

  // The window's width, set by the shell, and the size class and flag the
  // layout follows: "wide", "medium" or "narrow" (Breakpoints.js).
  property real width: 0
  readonly property string size: Breakpoints.size(width)
  // A phone: the sidebar is the first screen and the panel is a bottom sheet.
  readonly property bool phone: size === "narrow"

  // The widths the layout keeps, in pixels: the sidebar, the strip it folds to
  // and the panel beside the thread. Only a wide window docks the panel next to
  // the thread; a medium one lays it over the thread's right and a phone's
  // rises from the bottom.
  readonly property int sidebarWidth: size === "wide" ? 268 : 244
  readonly property int stripWidth: 56
  readonly property int panelWidth: size === "wide" ? 440 : 340
  readonly property bool panelDocked: size === "wide"

  // Whether the sidebar is folded to one mark per project.
  property bool sidebarFolded: false
  // What the search box asks for; "" finds every project.
  property string query: ""
  // Now, in milliseconds, a minute at a time: the sidebar's "2 min" ages.
  property real now: Date.now()

  // Whether the project the window was opened on was picked.
  property bool opened: false
  // Every project as a sidebar row, in order (Sidebar.js), its groups under
  // the search, and every mark for the folded strip.
  readonly property var entries: Sidebar.entries({
    projects: listing.boardProjects, conversations: listing.boardConversations, works: listing.boardWorks,
    summaries: listing.summaries, unreachable: listing.unreachable, readMarks: listing.boardReadMarks
  }, now)
  readonly property var groups: Sidebar.groups(entries, query)
  readonly property var marks: Sidebar.marks(entries)
  onEntriesChanged: Qt.callLater(settle)

  // The project picked, "" for none; its sidebar row, and its address.
  property string project: ""
  readonly property var current: entries.find(each => each.id === project) || null
  // The project's id and socket: where its thread and panel read.
  readonly property var place: current ? { id: current.id, socket: current.socket } : null
  readonly property string socket: place ? place.socket : ""
  // The project's setup, as the config route gives it; null until it is read.
  readonly property var setup: listing.boardSetups[project] || null
  onProjectChanged: {
    focusId = ""
    codecChannelId = ""
    panelTab = ""
    selectedChat = ""
    fresh = false
    doneAll = false
    treeFilter = "all"
    treeQuery = ""
    settingsOpen = false
    talk.close()
    talk.lastAgent = ""
    madeId = ""
    madeAt = ""
    projectSpend = Usage.spend(null)
    Qt.callLater(follow)
    Qt.callLater(armAgent)
    Qt.callLater(loadProjectSpend)
  }

  // Project id -> whether the person may start a conversation and write in it,
  // from the project's capabilities; no entry until they were read.
  property var writable: ({})
  // Project id -> true while its capabilities could not be read: asked again.
  property var unreadable: ({})
  // Whether the person may write in the project: a conversation of it is
  // writable for all or none, as no server data tells it of one. Until the
  // capabilities are read, or when they cannot be, the project is readable and
  // not writable.
  readonly property bool canWrite: writable[project] === true
  // Why the person cannot write in the project now, "" when they can.
  readonly property string readOnlyReason: canWrite ? ""
    : writable[project] === false ? "you may not write in this project"
    : unreadable[project] ? "what you may do in this project could not be read; asking again"
    : "reading what you may do in this project"
  // Whether the project's conversations were read: until then a project with
  // no chat may only have none listed yet, so no message makes one.
  readonly property bool chatKnown: listing.boardConversations[project] !== undefined
  // The project's conversations as the registry lists them, and the chat the
  // window shows: the project's primary chat, the oldest one the person may
  // write in, unless they picked another of them (`selectedChat`) or asked for
  // a new one (`fresh`). {conversation, create}: `conversation` is null while
  // the project has no chat or a new one is to be made; the first message then
  // creates it, if `canWrite` and `chatKnown`.
  readonly property var conversations: listing.boardConversations[project] || []
  property string selectedChat: ""
  // The person asked for a new chat; its first message makes it.
  property bool fresh: false
  readonly property var chat: fresh ? { conversation: null, create: true } : Chat.chat(conversations, selectedChat)
  // The conversation the first message made, until the registry lists it, and
  // when the window saw it made: the thread's start line reads it until the
  // registry's own `created_at` is listed.
  property string madeId: ""
  property string madeAt: ""
  readonly property string conversationId: fresh ? "" : madeId !== "" ? madeId : (chat.conversation ? chat.conversation.id : "")
  // When the chat on screen began: the listed conversation's stamp, or the
  // made chat's as the window saw it made; "" before either is known.
  readonly property string chatStartedAt: fresh ? "" : chat.conversation && chat.conversation.id === conversationId ? chat.conversation.created_at : madeAt
  onConversationIdChanged: {
    codecChannelId = ""
    Qt.callLater(follow)
    Qt.callLater(armAgent)
  }
  // The made chat is listed: the registry holds it from here on.
  onConversationsChanged: {
    if (madeId !== "" && conversations.some(each => each.id === madeId)) {
      madeId = ""
      madeAt = ""
    }
  }
  onSocketChanged: Qt.callLater(follow)
  // The server answers again: a chat that could not be read is read again,
  // and read marks that did not answer are asked for.
  onConnectedChanged: if (connected) { Qt.callLater(follow); Qt.callLater(retryReadMarks) }

  // The chat of the project picked, the kit's Conversation on its socket: it
  // is opened once the project's chat is known and closed when the project
  // changes or the person leaves. With no chat yet, the first message makes
  // it, to the project's default agent; with a work in focus, a message goes
  // to that work (`talk.send(text, focusId, ...)`).
  readonly property Conversation talk: Conversation {
    http: connection.http
    socket: root.socket
    project: root.project
    me: root.me
    notices: connection.notices
    theme: Theme
    setup: root.setup
    boardSetups: listing.boardSetups
    registry: listing
    canWrite: root.canWrite
    canCreate: root.chatKnown
    conversations: root.conversations
    firstAgent: true
    onCreated: id => {
      root.madeId = id
      root.madeAt = new Date().toISOString()
      if (root.fresh) {
        root.fresh = false
        root.selectedChat = id
      }
    }
    onOpenFailed: root.talk.close()
  }

  // Opens `talk` on the project's chat when it has one that is not open; a
  // chat the first message just made is open already.
  function follow() {
    if (project !== "" && conversationId !== "" && talk.conversationId !== conversationId)
      talk.open(conversationId)
  }

  // Before the chat exists, its first message goes to the default agent, else
  // to the first agent that talks with the person: the chat never asks.
  function armAgent() {
    if (project !== "" && talk.conversationId === "" && talk.agent === "" && talk.startAgent !== "")
      talk.agent = talk.startAgent
  }
  Connections {
    target: root.talk
    function onStartAgentChanged() { root.armAgent() }
  }

  // The project's writable chats, oldest first (`talk.chats`), the one on
  // screen named in the header, and the chat of an id as the switcher lists it.
  readonly property var chats: talk.chats
  readonly property string primaryChatId: talk.primaryChat ? talk.primaryChat.id : ""
  // Where the chat on screen is among them; -1 for a made chat the registry
  // has not listed yet, which `chatLabel` numbers after the listed ones.
  readonly property int chatAt: chats.findIndex(each => each.id === conversationId)
  readonly property string chatLabel: fresh ? "new chat"
    : conversationId === "" ? "chat"
    : chatAt >= 0 ? "chat " + (chatAt + 1) : "chat " + (chats.length + 1)
  function chatName(id) {
    const at = chats.findIndex(each => each.id === id)
    if (at < 0)
      return "chat"
    const name = "chat " + (at + 1) + " · " + Time.clock(chats[at].created_at, root.now)
    return id === primaryChatId ? "primary · " + name : name
  }

  // Starts another chat in the project: its first message makes it, and the
  // window follows it once it is listed. Opening the project still lands on
  // the primary chat.
  function startChat() {
    if (!canWrite || !chatKnown)
      return
    selectedChat = ""
    madeId = ""
    madeAt = ""
    fresh = true
    focusId = ""
    talk.newChat()
  }

  // Shows the chat `id` of the project, another of the opt-in ones. An id the
  // person may not write in, or one the registry no longer lists, falls back to
  // the primary chat rather than opening a conversation that would fail and
  // close the chat on screen; `follow` opens the fallback.
  function switchChat(id) {
    const picked = Chat.chat(conversations, id)
    if (!picked.conversation || picked.conversation.id === conversationId)
      return
    fresh = false
    madeId = ""
    madeAt = ""
    selectedChat = picked.conversation.id
    focusId = ""
    follow()
  }

  // The work in focus, "" for none, and the tab the right panel shows, "" while
  // it is closed: "tree", "files", "cost", "jobs", or "more" on a phone.
  property string focusId: ""
  property string panelTab: ""
  readonly property var panelTabs: ["tree", "files", "cost", "jobs"]
  readonly property bool panelOpen: panelTab !== "" && panelTab !== "more"
  // TREE filter ("all", "needs-you", "working", "done") and path search query.
  property string treeFilter: "all"
  property string treeQuery: ""
  // A composer asked for a job: the message it starts with, whether the form
  // is still to open, and a tick that reaches a panel already open.
  property string jobFormMessage: ""
  property bool jobFormPending: false
  property int jobFormTick: 0
  function openJobForm(message) {
    activeSection = "chat"
    jobFormMessage = message || ""
    jobFormPending = true
    jobFormTick += 1
    panelTab = "jobs"
  }

  // The work a message goes to: the one in focus when it is of the chat,
  // else "", the chat itself; a work of another conversation is only looked at.
  readonly property string sendWork: talk.work(focusId) ? focusId : ""
  // Every readable conversation's works, runs and requests of the project
  // picked, with the open chat's fresher data laid over the registry's.
  readonly property var projectWorks: {
    const all = listing.boardWorks[project] || []
    if (!talk.loaded)
      return all
    return all.filter(work => work.conversation_id !== talk.conversationId)
      .concat(talk.works.map(work => Object.assign({ project: project }, work)))
  }
  readonly property var projectRuns: {
    const runs = (listing.boardProjectRuns[project] || []).slice()
    if (!talk.loaded)
      return runs
    const known = new Set(talk.runs.map(run => run.id))
    return runs.filter(run => !known.has(run.id)).concat(talk.runs)
  }
  readonly property var projectRequests: {
    const requests = (listing.boardProjectRequests[project] || []).slice()
    if (!talk.loaded)
      return requests
    const known = new Set(talk.requests.map(request => request.id))
    return requests.filter(request => !known.has(request.id)).concat(talk.requests)
  }
  // The project-wide tree: every readable conversation's works, runs and
  // requests, by state, as the kit computes it. No `rootAgent`: each
  // conversation's roots stay its own instead of nesting under the open chat's
  // front agent.
  property var tree: ({ "needs-you": [], working: [], done: [] })
  property var projectProgress: null
  function retree() {
    treeTimer.stop()
    const lanes = {}
    for (const work of projectWorks)
      lanes[work.id] = talk.laneOf(work)
    const result = Tree.projectByState(projectWorks, projectRuns.map(run => talk.runErrors[run.id] ? Object.assign({}, run, { error: talk.runErrors[run.id] }) : run), projectRequests, {
      lanes: lanes, calling: talk.calling, callArgs: talk.callArgs, asked: talk.pendingCalls,
      runStarts: talk.runStarts, journeys: talk.journeys, replies: talk.replies, noted: talk.noted,
      calls: talk.callsOf, me: me, now: talk.tick
    })
    projectProgress = result.progress
    tree = result.groups
  }
  onProjectWorksChanged: treeTimer.restart()
  onProjectRunsChanged: treeTimer.restart()
  onProjectRequestsChanged: treeTimer.restart()
  Connections {
    target: root.talk
    function onProgressChanged() { treeTimer.restart() }
  }
  Timer {
    id: treeTimer
    interval: 50
    onTriggered: root.retree()
  }

  // What every readable conversation of the project used and cost, read from
  // the project's usage; "" while none.
  property var projectSpend: Usage.spend(null)
  function loadProjectSpend() {
    if (project === "")
      return
    const on = project
    listing.http.call(socket, "GET", "/v1/projects/" + project + "/usage", null, false, data => {
      if (on === root.project)
        projectSpend = Usage.spend(data)
    }, () => {})
  }
  onPanelTabChanged: if (panelTab === "cost") loadProjectSpend()
  readonly property alias spendTimerRunning: spendTimer.running
  Timer {
    id: spendTimer
    interval: 15000
    repeat: true
    running: root.panelTab === "cost" && root.project !== ""
    onTriggered: root.loadProjectSpend()
  }

  // Cross-project human approval requests (pending and resolved), deduplicated
  // per project and excluding requests gathered under another request's origins.
  readonly property var approvalRequests: {
    const items = []
    const projects = listing.boardProjects || []
    const seenProjects = {}
    for (let i = 0; i < projects.length; i++) {
      const placeObj = projects[i]
      if (!placeObj || !placeObj.id)
        continue
      const pid = placeObj.id
      seenProjects[pid] = true
      let list = (listing.boardProjectRequests[pid] || []).slice()
      if (pid === project && talk.loaded) {
        const known = new Set(talk.requests.map(req => req.id))
        list = list.filter(req => !known.has(req.id)).concat(talk.requests)
      }
      const hidden = Requests.contained(list)
      const works = listing.boardWorks[pid] || []
      for (let j = 0; j < list.length; j++) {
        const req = list[j]
        if (!req || !req.id || hidden.has(req.id))
          continue
        const isHuman = me ? Requests.forYou(req, me) : Requests.human(req.arbiter)
        if (!isHuman)
          continue
        const workObj = req.work_id ? (works.find(w => w.id === req.work_id) || null) : null
        items.push({
          id: req.id,
          projectId: pid,
          socket: placeObj.socket || "",
          request: req,
          work: workObj,
          pending: Requests.pending(req),
          requester: Requests.asker(req),
          reason: Requests.question(req, false),
          shape: Requests.shape(req),
          shapeText: Requests.mark(req).text,
          shapeIcon: Requests.mark(req).icon,
          createdAt: req.created_at || ""
        })
      }
    }
    items.sort((a, b) => {
      if (a.pending !== b.pending)
        return a.pending ? -1 : 1
      return String(b.createdAt).localeCompare(String(a.createdAt))
    })
    return items
  }

  // Count of pending human requests waiting across all registry projects.
  readonly property int pendingApprovalsCount: {
    let total = 0
    for (let i = 0; i < approvalRequests.length; i++) {
      if (approvalRequests[i].pending)
        total += 1
    }
    return total
  }

  // Indexed items for CommandPalette: sections, projects, pending approvals,
  // and quick workflow/schedule actions.
  function paletteItems() {
    const out = []
    out.push({
      id: "section:chat",
      group: "Sections",
      title: "Project Chat",
      subtitle: project !== "" ? "Open conversation for " + project : "Conversation & work tree",
      badge: activeSection === "chat" ? "ACTIVE" : "",
      shortcut: "",
      icon: "send",
      kind: "section",
      section: "chat"
    })
    out.push({
      id: "section:approvals",
      group: "Sections",
      title: "Approvals Queue",
      subtitle: "Review pending human requests across all projects",
      badge: pendingApprovalsCount > 0 ? String(pendingApprovalsCount) : "",
      shortcut: "",
      icon: "approvals",
      kind: "section",
      section: "approvals"
    })
    out.push({
      id: "section:artifacts",
      group: "Sections",
      title: "Artifacts",
      subtitle: "Browse project files and generated outputs",
      badge: activeSection === "artifacts" ? "ACTIVE" : "",
      shortcut: "",
      icon: "artifacts",
      kind: "section",
      section: "artifacts"
    })
    out.push({
      id: "section:jobs",
      group: "Sections",
      title: "Scheduled Jobs",
      subtitle: "Inspect and manage recurring project schedules",
      badge: activeSection === "jobs" ? "ACTIVE" : "",
      shortcut: "",
      icon: "jobs",
      kind: "section",
      section: "jobs"
    })
    out.push({
      id: "section:analytics",
      group: "Sections",
      title: "Analytics",
      subtitle: "Cross-project usage, spend, models and resources",
      badge: activeSection === "analytics" ? "ACTIVE" : "",
      shortcut: "",
      icon: "analytics",
      kind: "section",
      section: "analytics"
    })
    out.push({
      id: "section:settings",
      group: "Sections",
      title: "Settings",
      subtitle: "Workspace, agents, providers and preferences",
      badge: activeSection === "settings" ? "ACTIVE" : "",
      shortcut: "",
      icon: "settings",
      kind: "section",
      section: "settings"
    })
    if (conflictWorkId !== "") {
      out.push({
        id: "section:conflicts",
        group: "Sections",
        title: "Conflict Resolver",
        subtitle: "Resolve merge conflicts for " + conflictWorkId,
        badge: "CONFLICT",
        shortcut: "",
        icon: "conflict",
        kind: "section",
        section: "conflicts"
      })
    }

    for (let i = 0; i < entries.length; i++) {
      const entry = entries[i]
      out.push({
        id: "project:" + entry.id,
        group: "Projects",
        title: entry.id,
        subtitle: entry.line || entry.group,
        badge: entry.id === project ? "OPEN" : (entry.group === "needs-you" ? "NEEDS YOU" : ""),
        shortcut: "",
        icon: "folder",
        kind: "project",
        projectId: entry.id
      })
    }

    for (let i = 0; i < approvalRequests.length; i++) {
      const item = approvalRequests[i]
      if (!item.pending)
        continue
      out.push({
        id: "approval:" + item.projectId + ":" + item.id,
        group: "Approvals",
        title: item.reason !== "" ? item.reason : "Pending approval request",
        subtitle: item.projectId + Theme.type.meta.separator + item.requester,
        badge: item.shapeText,
        shortcut: "",
        icon: item.shapeIcon || "approvals",
        kind: "approval",
        projectId: item.projectId,
        requestId: item.id
      })
    }

    out.push({
      id: "action:delivery",
      group: "Actions",
      title: "/delivery",
      subtitle: "Plan, implement, and verify a feature delivery",
      badge: "WORKFLOW",
      shortcut: "",
      icon: "workflow",
      kind: "prompt",
      prompt: "/delivery "
    })
    out.push({
      id: "action:fix",
      group: "Actions",
      title: "/fix",
      subtitle: "Investigate a defect and apply a verified fix",
      badge: "WORKFLOW",
      shortcut: "",
      icon: "tools",
      kind: "prompt",
      prompt: "/fix "
    })
    out.push({
      id: "action:job",
      group: "Actions",
      title: "/job",
      subtitle: "Schedule a recurring job in the active project",
      badge: "SCHEDULE",
      shortcut: "",
      icon: "clock",
      kind: "job"
    })
    if (project !== "") {
      out.push({
        id: "action:codec",
        group: "Actions",
        title: codecMode ? "Exit Codec View" : "Open Codec View",
        subtitle: "Switch between the thread and the visual Codec stage",
        badge: codecMode ? "ACTIVE" : "",
        shortcut: "",
        icon: "radio",
        kind: "toggle-codec"
      })
    }
    out.push({
      id: "action:new-project",
      group: "Actions",
      title: "New Project",
      subtitle: "Register a project workspace with the server",
      badge: "",
      shortcut: "",
      icon: "plus",
      kind: "new-project"
    })
    if (project !== "" && canWrite && chatKnown) {
      out.push({
        id: "action:new-chat",
        group: "Actions",
        title: "New Chat",
        subtitle: "Start an additional conversation in " + project,
        badge: "",
        shortcut: "",
        icon: "plus",
        kind: "new-chat"
      })
    }
    return out
  }

  // Picks the project `id`: marks it read and reads what it lets them write.
  function pick(id) {
    activeSection = "chat"
    project = id
    markProjectRead(id)
    loadCapabilities(id)
    Qt.callLater(follow)
  }

  // Back to the projects, on a phone.
  function leave() {
    if (activeSection !== "chat")
      activeSection = "chat"
    else
      project = ""
  }

  // Puts the work `id` in focus, or lets go when it already is.
  function focusWork(id) { focusId = Tree.select(focusId, id) }
  // Opens a work explicitly in the main Work Item View (closing the mobile tree screen).
  function openWorkView(id) {
    if (!id)
      return
    focusId = id
    if (phone)
      panelTab = ""
  }
  // Lets go of the work in focus: the composer's "Show chat" leads back to
  // the whole conversation.
  function clearFocusWork() { focusId = "" }

  // Opens the panel on `tab`, or closes it when that tab is the open one.
  function togglePanel(tab) { panelTab = panelTab === tab ? "" : tab }
  function openPanel(tab) { panelTab = tab || "" }
  function closePanel() { panelTab = "" }

  // Whether the thread shows the requests the project's agents make to each
  // other; off by default.
  property bool showExchanges: false
  // Whether the chat shows the Codec in place of the thread, and the channel
  // it is tuned to: "" is the direct one, else a work's id.
  property bool codecMode: false
  property string codecChannelId: ""
  function toggleCodec() {
    codecMode = !codecMode
    codecChannelId = ""
  }
  function tuneCodec(id) { codecChannelId = String(id || "") }
  // Whether the project's settings dialog is open.
  property bool settingsOpen: false
  function openSettings() { settingsOpen = true }
  function closeSettings() { settingsOpen = false }
  // Whether TREE's DONE group is opened past its latest few. It lives here,
  // not in the panel, so closing the panel does not fold it again.
  property bool doneAll: false

  // Marks every conversation of the project read up to the sequence the
  // registry has summarized, so the sidebar stops treating it as new. The
  // server write keeps the marks locally and publishes no event, so no
  // summary or work turns stale. The guard keeps a local mark update from
  // re-entering this through `settle()` while the loop is still running.
  property bool marking: false
  function markProjectRead(id) {
    if (marking)
      return
    const place = listing.boardProjects.find(each => each.id === id)
    const marks = listing.boardReadMarks[id]
    if (!place || marks === undefined)
      return
    marking = true
    try {
      for (const conversation of listing.boardConversations[id] || []) {
        const summary = listing.summaries[conversation.id]
        const sequence = summary ? (summary.sequence || 0) : 0
        const read = marks[conversation.id]
        const marked = read && read.read_sequence !== undefined ? Number(read.read_sequence) : 0
        if (sequence > marked)
          listing.markRead(place, conversation.id, sequence, "")
      }
    } finally {
      marking = false
    }
  }

  // The project the window was opened on is picked once it is listed; the one
  // open stays marked read as its conversations, summaries and read marks load
  // or advance, even before it holds any read mark or while it is not quiet.
  function settle() {
    if (!opened && project !== "")
      opened = true
    if (!opened && connection.project !== "" && entries.some(each => each.id === connection.project)) {
      opened = true
      pick(connection.project)
    }
    if (current)
      markProjectRead(project)
  }

  // A project whose read marks could not be read is asked again; until one
  // answers, `boardReadMarks` has no entry for it.
  readonly property bool readMarksMissing: listing.boardProjects.some(each => listing.boardReadMarks[each.id] === undefined)
  function retryReadMarks() {
    listing.boardProjects.filter(each => listing.boardReadMarks[each.id] === undefined).forEach(each => listing.loadReadMarks(each))
  }

  function loadCapabilities(id) {
    const place = listing.boardProjects.find(each => each.id === id)
    if (!place || writable[id] !== undefined)
      return
    listing.http.call(place.socket, "GET", "/v1/projects/" + id + "/capabilities", null, false, data => {
      writable = Object.assign({}, writable, { [id]: Mailbox.canWrite(data.items) })
      if (unreadable[id]) {
        const rest = Object.assign({}, unreadable)
        delete rest[id]
        unreadable = rest
      }
    }, () => unreadable = Object.assign({}, unreadable, { [id]: true }))
  }

  Timer { interval: 60000; repeat: true; running: true; onTriggered: root.now = Date.now() }
  // A project that did not answer is asked again, its capabilities, and the
  // read marks that could not be read.
  Timer {
    interval: 15000
    repeat: true
    running: Object.keys(listing.unreachable).length > 0 || Object.keys(unreadable).length > 0 || root.readMarksMissing
    onTriggered: {
      listing.boardProjects.filter(each => listing.unreachable[each.id]).forEach(each => listing.loadBoardConversations(each, true))
      Object.keys(unreadable).forEach(id => root.loadCapabilities(id))
      root.retryReadMarks()
    }
  }
}
