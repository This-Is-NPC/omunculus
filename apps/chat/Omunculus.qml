pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "kit/client"
import "kit/client/Chat.js" as Chat
import "kit/client/Mailbox.js" as Mailbox
import "kit/client/Sidebar.js" as Sidebar
import "kit/client/Tree.js" as Tree
import "kit/ui/Breakpoints.js" as Breakpoints

// Omunculus is the chat app's one state: the server's registry, the project
// the person picked, the one chat that project has, and what the thread and
// the right panel share (the work in focus, the panel's tab). The kit's views
// read it as their `app`. A project is a row of the sidebar; its works live in
// the panel, not in the list. Every read goes through the kit's Registry; what
// the app keeps itself, in Quickshell's state directory, is which projects the
// person looked at (`seen.json`), as the server has no read mark.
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
  onEntriesChanged: settle()

  // The project picked, "" for none; its sidebar row, and its address.
  property string project: ""
  readonly property var current: entries.find(each => each.id === project) || null
  // The project's id and socket: where its thread and panel read.
  readonly property var place: current ? { id: current.id, socket: current.socket } : null
  onProjectChanged: {
    focusId = ""
    panelTab = ""
  }

  // Project id -> whether the person may start a conversation and write in it,
  // from the project's capabilities; no entry until they were read.
  property var writable: ({})
  // Whether the person may write in the project: a conversation of it is
  // writable for all or none, as no server data tells it of one.
  readonly property bool canWrite: writable[project] === true
  // The project's chat, as Chat.chat picks it from its conversations:
  // {conversation, create}. `conversation` is null while the project has none
  // the person may write in; the first message then creates it.
  readonly property var chat: Chat.chat((listing.boardConversations[project] || [])
    .map(each => Object.assign({}, each, { canWrite: writable[project] })))
  readonly property string conversationId: chat.conversation ? chat.conversation.id : ""

  // The work in focus, "" for none, and the tab the right panel shows, "" while
  // it is closed: "tree", "files", "cost" or "jobs".
  property string focusId: ""
  property string panelTab: ""
  readonly property var panelTabs: ["tree", "files", "cost", "jobs"]
  readonly property bool panelOpen: panelTab !== ""

  // Picks the project `id`: records that the person looked at it and reads
  // what it lets them write.
  function pick(id) {
    project = id
    const row = entries.find(each => each.id === id)
    if (row)
      look(row)
    loadCapabilities(id)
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
    })
  }

  Timer { interval: 60000; repeat: true; running: true; onTriggered: root.now = Date.now() }
  // A project that did not answer is asked again.
  Timer {
    interval: 15000
    repeat: true
    running: Object.keys(listing.unreachable).length > 0
    onTriggered: listing.boardProjects.filter(each => listing.unreachable[each.id]).forEach(each => listing.loadBoardConversations(each, true))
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
