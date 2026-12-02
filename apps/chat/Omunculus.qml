pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "kit/client"
import "kit/client/Chat.js" as Chat
import "kit/client/Mailbox.js" as Mailbox
import "kit/client/Sidebar.js" as Sidebar
import "kit/client/Tree.js" as Tree
import "kit/ui"
import "kit/ui/Breakpoints.js" as Breakpoints

// Omunculus is the chat app's one state: the server's registry, the project
// the person picked, the one chat that project has, and what the thread and
// the right panel share (the work in focus, the panel's tab). The picked
// project's chat is `talk`, the kit's Conversation, which the kit's views take
// as their `app`. A project is a row of the sidebar; its works live in the
// panel, not in the list. Every read goes through the kit's Registry or
// `talk`; what the app keeps itself, in Quickshell's state directory, is which
// projects the person looked at (`seen.json`), as the server has no read mark.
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
  readonly property int sidebarWidth: size === "wide" ? 300 : 260
  readonly property int stripWidth: 72
  readonly property int panelWidth: size === "wide" ? 380 : 300
  readonly property bool panelDocked: size === "wide"

  // Whether the sidebar is folded to one mark per project.
  property bool sidebarFolded: false
  // What the search box asks for; "" finds every project.
  property string query: ""
  // Now, in milliseconds, a minute at a time: the sidebar's "2 min" ages.
  property real now: Date.now()

  // Project id -> the stamp of the newest activity the person looked at.
  property var seen: ({})
  property bool seenRead: false
  // Whether the project the window was opened on was picked.
  property bool opened: false
  // Every project as a sidebar row, in order (Sidebar.js), its groups under
  // the search, and every mark for the folded strip.
  readonly property var entries: Sidebar.entries({
    projects: listing.boardProjects, conversations: listing.boardConversations, works: listing.boardWorks,
    summaries: listing.summaries, unreachable: listing.unreachable, seen: seen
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
    panelTab = ""
    talk.close()
    talk.lastAgent = ""
    madeId = ""
    Qt.callLater(follow)
    Qt.callLater(armAgent)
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
  // The project's chat, as Chat.chat picks it from its conversations: the
  // oldest one, whoever may write in it, so what the person may read stays on
  // screen. {conversation, create}: `conversation` is null while the project
  // has none; the first message then creates it, if `canWrite` and `chatKnown`.
  readonly property var chat: Chat.chat(listing.boardConversations[project] || [])
  // The conversation the first message made, until the registry lists it.
  property string madeId: ""
  readonly property string conversationId: chat.conversation ? chat.conversation.id : madeId
  onConversationIdChanged: { Qt.callLater(follow); Qt.callLater(armAgent) }
  onSocketChanged: Qt.callLater(follow)
  // The server answers again: a chat that could not be read is read again.
  onConnectedChanged: if (connected) Qt.callLater(follow)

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
    canWrite: root.canWrite
    canCreate: root.chatKnown
    firstAgent: true
    onCreated: id => root.madeId = id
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

  // The work in focus, "" for none, and the tab the right panel shows, "" while
  // it is closed: "tree", "files", "cost" or "jobs".
  property string focusId: ""
  property string panelTab: ""
  readonly property var panelTabs: ["tree", "files", "cost", "jobs"]
  readonly property bool panelOpen: panelTab !== ""

  // The works of every conversation of the project picked: the registry's, but
  // the chat's own, which `talk` holds fresher. Only the chat's runs and
  // requests are read (`talk.runs`, `talk.requests`); the project's other
  // conversations count by their works alone.
  // While `talk` reads the chat, the registry's works of it stand in.
  readonly property var projectWorks: {
    const others = (listing.boardWorks[project] || []).filter(work => !talk.loaded || work.conversation_id !== talk.conversationId)
    return talk.loaded ? others.concat(talk.works.map(work => Object.assign({ project: project }, work))) : others
  }
  // The work a message goes to: the one in focus when it is of the chat,
  // else "", the chat itself; a work of another conversation is only looked at.
  readonly property string sendWork: talk.work(focusId) ? focusId : ""
  // The project's works by state for the panel's tree, as Tree.byState gives
  // them: {"needs-you", working, done}; kept soon after what it derives from
  // changes.
  property var tree: Tree.byState(null, null)
  // Where those works are, as Conversation.derive gives it: the progress a
  // TreeOutline draws, with `roots` the works of a group.
  property var projectProgress: null
  function retree() {
    treeTimer.stop()
    projectProgress = talk.derive(projectWorks, talk.runs, talk.requests)
    tree = Tree.byState(projectProgress, { works: projectWorks, runs: talk.runs })
  }
  onProjectWorksChanged: treeTimer.restart()
  Connections {
    target: root.talk
    function onProgressChanged() { treeTimer.restart() }
  }
  Timer {
    id: treeTimer
    interval: 50
    onTriggered: root.retree()
  }

  // Picks the project `id`: records that the person looked at it and reads
  // what it lets them write.
  function pick(id) {
    project = id
    const row = entries.find(each => each.id === id)
    if (row)
      look(row)
    loadCapabilities(id)
    Qt.callLater(follow)
  }

  // Back to the projects, on a phone.
  function leave() { project = "" }

  // Puts the work `id` in focus, or lets go when it already is.
  function focusWork(id) { focusId = Tree.select(focusId, id) }

  // Opens the panel on `tab`, or closes it when that tab is the open one.
  function togglePanel(tab) { panelTab = panelTab === tab ? "" : tab }
  function closePanel() { panelTab = "" }

  function look(row) {
    if (seen[row.id] === row.at)
      return
    seen = Object.assign({}, seen, { [row.id]: row.at })
    seenFile.setText(JSON.stringify(seen))
  }

  // The projects met for the first time are not news; the one open is not
  // unread while it is open.
  function settle() {
    if (!seenRead)
      return
    // The window was opened on a project: its chat opens once it is listed.
    // A project the person picked meanwhile stays.
    if (!opened && project !== "")
      opened = true
    if (!opened && connection.project !== "" && entries.some(each => each.id === connection.project)) {
      opened = true
      pick(connection.project)
    }
    const next = Sidebar.baseline(entries, seen)
    if (next) {
      seen = next
      seenFile.setText(JSON.stringify(seen))
    }
    if (current && current.unread)
      look(current)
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
  // A project that did not answer is asked again, and its capabilities.
  Timer {
    interval: 15000
    repeat: true
    running: Object.keys(listing.unreachable).length > 0 || Object.keys(unreadable).length > 0
    onTriggered: {
      listing.boardProjects.filter(each => listing.unreachable[each.id]).forEach(each => listing.loadBoardConversations(each, true))
      Object.keys(unreadable).forEach(id => root.loadCapabilities(id))
    }
  }

  FileView {
    id: seenFile
    path: Quickshell.statePath("seen.json")
    printErrors: false
    onLoaded: {
      try {
        const read = JSON.parse(text())
        if (read !== null && typeof read === "object" && !Array.isArray(read))
          root.seen = read
      } catch (e) {}
      root.seenRead = true
      root.settle()
    }
    onLoadFailed: {
      root.seenRead = true
      root.settle()
    }
  }
}
