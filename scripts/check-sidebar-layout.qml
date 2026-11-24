import QtQuick
import Quickshell
import Quickshell.Io
import "kit/client/Projects.js" as Projects
import "kit/ui"

// A render loop of the chat's sidebar at 390 px: projects arrive in every state
// a row can have, change state (a row of another group, another line), and
// leave, and a second after each burst every row must sit under the one above
// it, inside the sidebar, and clear of the group titles. Prints
// "RESULT <rows checked> <faults>". Then the screens: a project from
// the three-depth snapshot (CHAT_SNAPSHOT) is picked, each tab of the panel is
// opened, then on a medium window and on a phone (a tab switched in the sheet), so
// the whole window, Thread and Panel included, loads;
// scripts/check-list-layout fails on any QML error in the log. A view that
// needs more state feeds it in `depth()` below.
ShellRoot {
  FloatingWindow {
    id: win
    implicitWidth: 400
    implicitHeight: 860
    color: Theme.background

    // The window opens wide and is narrowed, as a phone's is.
    Item {
      id: host
      width: 1240
      height: 800
      Sidebar { id: sidebar; anchors.fill: parent }
    }

    readonly property var kinds: ["ask", "review", "several", "stuck", "working", "unread", "quiet", "off", "reading"]
    readonly property var names: ["ana-bakery", "rui-landing", "studio-demo", "course-recovery", "logo-shop", "old-archive", "a-project-with-a-name-longer-than-the-sidebar-is-wide", "weekly-reports", "nine"]
    readonly property var titles: ["NEEDS YOU", "WORKING", "QUIET", "READING"]
    property int step: 0
    property int checked: 0
    property int faults: 0

    function asks(fields) {
      return Object.assign({ questions: 0, decisions: 0, permissions: 0, reviews: 0 }, fields)
    }

    function summary(kind) {
      const base = { started: true, running: 0, waiting: 0, finished: false, failed: false, since: "2026-11-24T11:58:00Z", agent: "seller", question: "", asks: asks({}) }
      if (kind === "ask") return Object.assign(base, { waiting: 1, asks: asks({ questions: 1 }) })
      if (kind === "review") return Object.assign(base, { waiting: 1, question: "publish the menu of the bakery with every price changed", asks: asks({ reviews: 1 }) })
      if (kind === "several") return Object.assign(base, { waiting: 3, asks: asks({ questions: 3 }) })
      if (kind === "working") return Object.assign(base, { running: 1 })
      return base
    }

    function works(kind, id) {
      const made = (state, stage) => ({ id: id + state, state: state, updated_at: "2026-11-24T11:00:00Z", title: "Menu update", stage: stage, assignee: "project-manager" })
      if (kind === "stuck") return [made("broken", "build")]
      if (kind === "working") return [made("open", null), made("open", null)]
      return [made("done", null)]
    }

    // The registry as `assign` (project id -> kind) would have it read.
    function apply(assign) {
      const registry = Omunculus.registry
      const ids = Object.keys(assign)
      const conversations = {}
      const all = {}
      const stamps = {}
      const off = {}
      const sums = {}
      for (const id of ids) {
        if (assign[id] === "reading")
          continue
        conversations[id] = [{ id: "c-" + id, created_at: "2026-11-20T10:00:00Z" }]
        sums["c-" + id] = summary(assign[id])
        all[id] = works(assign[id], id)
        if (assign[id] === "off")
          off[id] = true
        stamps[id] = assign[id] === "unread" ? "2026-11-23T00:00:00Z" : "2026-11-24T11:00:00Z"
      }
      Omunculus.seen = stamps
      registry.boardProjects = ids.map(id => ({ id: id, socket: "/none/" + id }))
      registry.boardConversations = conversations
      registry.boardWorks = all
      registry.summaries = sums
      registry.unreachable = off
    }

    function change() {
      step++
      const assign = {}
      const count = step === 4 ? names.length : names.length - 1
      for (let i = 0; i < count; i++)
        if (step !== 8 || i !== 2)
          assign[names[i]] = kinds[(i * 2 + step) % kinds.length]
      apply(assign)
    }

    function rows(item, found) {
      for (const child of item.children) {
        if (child.hasOwnProperty("entry") && child.visible)
          found.rows.push(child)
        else if (child.hasOwnProperty("text") && win.titles.includes(child.text) && child.visible)
          found.titles.push(child)
        rows(child, found)
      }
      return found
    }

    function inspect() {
      const found = rows(sidebar, { rows: [], titles: [] })
      const top = item => item.mapToItem(null, 0, 0).y
      const sorted = found.rows.sort((a, b) => top(a) - top(b))
      checked += sorted.length
      for (let i = 1; i < sorted.length; i++)
        if (top(sorted[i]) < top(sorted[i - 1]) + sorted[i - 1].height) {
          faults++
          console.log("FAULT row", i, "starts at", top(sorted[i]), "over a row that ends at", top(sorted[i - 1]) + sorted[i - 1].height)
        }
      for (const row of sorted)
        if (row.width > sidebar.width) {
          faults++
          console.log("FAULT row", row.entry.id, "is", row.width, "wide in", sidebar.width)
        }
      for (const title of found.titles)
        for (const row of sorted)
          if (top(title) < top(row) + row.height && top(title) + title.height > top(row)) {
            faults++
            console.log("FAULT title", title.text, "at", top(title), "over a row at", top(row))
          }
    }

    // The window's content at the width `screenWidth`, in a window of its own.
    property real screenWidth: 1240
    FloatingWindow {
      implicitWidth: 1240
      implicitHeight: 700
      color: Theme.background
      Item {
        width: win.screenWidth
        height: 640
        Main { anchors.fill: parent }
      }
    }

    FileView { id: snapshotFile; path: Quickshell.env("CHAT_SNAPSHOT"); blockLoading: true; printErrors: false }
    readonly property string depthId: "three-depth"
    property int stage: 0

    // The registry as one project with works at three depths, runs and prompts
    // read: the snapshot's works and conversation, and its summary.
    function depth() {
      const snapshot = JSON.parse(snapshotFile.text())
      const registry = Omunculus.registry
      registry.boardProjects = [{ id: depthId, socket: "/none/" + depthId }]
      registry.boardConversations = { [depthId]: [snapshot.conversation] }
      registry.boardWorks = { [depthId]: snapshot.works.map(work => Object.assign({ project: depthId }, work)) }
      registry.summaries = { [snapshot.conversation.id]: Projects.summary(snapshot, "", { kind: "human", issuer: "local", subject: "person" }) }
      registry.unreachable = {}
      Omunculus.seen = { [depthId]: "" }
    }

    function resize(width) {
      screenWidth = width
      Omunculus.width = width
    }

    // Wide: pick, then each tab; medium: open the panel over the thread; phone:
    // back, pick, one tab, then another inside the sheet.
    function screen() {
      const tabs = ["tree", "files", "cost", "jobs"]
      const at = stage++
      if (at === 0) {
        resize(1240)
        depth()
        Omunculus.pick(depthId)
      } else if (at <= 4) {
        Omunculus.togglePanel(tabs[at - 1])
      } else if (at === 5) {
        Omunculus.closePanel()
        resize(900)
      } else if (at === 6) {
        Omunculus.togglePanel("tree")
      } else if (at === 7) {
        Omunculus.closePanel()
        resize(390)
        Omunculus.leave()
      } else if (at === 8) {
        Omunculus.pick(depthId)
      } else if (at === 9) {
        Omunculus.togglePanel("tree")
      } else if (at === 10) {
        Omunculus.togglePanel("cost")
      }
    }

    Timer { interval: 11800; running: true; onTriggered: burst.running = false }
    Timer { interval: 12000; running: true; onTriggered: screens.start() }
    Timer { id: screens; interval: 700; repeat: true; onTriggered: win.screen() }
    Timer { interval: 300; running: true; onTriggered: { win.change(); host.width = 390; host.height = 844; Omunculus.width = 390 } }
    Timer { id: burst; interval: 1500; running: true; repeat: true; onTriggered: { first.start(); second.start(); third.start(); settle.start() } }
    Timer { id: first; interval: 100; onTriggered: win.change() }
    Timer { id: second; interval: 250; onTriggered: win.change() }
    Timer { id: third; interval: 400; onTriggered: win.change() }
    Timer { id: settle; interval: 1100; onTriggered: win.inspect() }
    Timer { interval: 21000; running: true; onTriggered: { console.log("RESULT", win.checked, win.faults); Qt.quit() } }
  }
}
