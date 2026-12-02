import QtQuick
import Quickshell
import Quickshell.Io
import "kit/client/Projects.js" as Projects
import "kit/client/Usage.js" as Usage
import "kit/ui"

// A render loop of the chat's sidebar at 390 px: projects arrive in every state
// a row can have, change state (a row of another group, another line), and
// leave, and a second after each burst every row must sit under the one above
// it, inside the sidebar, and clear of the group titles. Prints
// "RESULT <rows checked> <faults>". Then the screens: a project from
// the three-depth snapshot (CHAT_SNAPSHOT) is picked, its chat's conversation
// takes that snapshot as the server's would arrive, each tab of the panel is
// opened, then on a medium window and on a phone (a tab switched in the sheet), so
// the whole window, Thread and Panel included, loads with works at three depths,
// and a composer's `/job` opens the job form over it;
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
      const base = { started: true, running: 0, waiting: 0, finished: false, failed: false, since: "2026-11-24T11:58:00Z", agent: "seller", question: "", asks: asks({}), sequence: 1 }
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
      const marks = {}
      const off = {}
      const sums = {}
      for (const id of ids) {
        if (assign[id] === "reading")
          continue
        const cid = "c-" + id
        conversations[id] = [{ id: cid, created_at: "2026-11-20T10:00:00Z" }]
        sums[cid] = summary(assign[id])
        all[id] = works(assign[id], id)
        if (assign[id] === "off")
          off[id] = true
        marks[id] = assign[id] === "unread" ? {} : { [cid]: { conversation_id: cid, read_sequence: sums[cid].sequence || 1 } }
      }
      registry.boardProjects = ids.map(id => ({ id: id, socket: "/none/" + id }))
      registry.boardConversations = conversations
      registry.boardWorks = all
      registry.summaries = sums
      registry.boardReadMarks = marks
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
      id: screenWin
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
    FileView { id: eventsFile; path: Quickshell.env("CHAT_EVENTS"); blockLoading: true; printErrors: false }
    readonly property string depthId: "three-depth"
    readonly property string otherId: "second-project"
    readonly property string noChatId: "no-chat"
    property int stage: 0

    // The registry as one project with works at three depths, runs and prompts
    // read (and a second quiet project to exercise project switching): the
    // snapshot's works and conversation, its summary, and the read marks the
    // server keeps per person.
    function depth() {
      const snapshot = JSON.parse(snapshotFile.text())
      const registry = Omunculus.registry
      const snap = Projects.summary(snapshot, "", { kind: "human", issuer: "local", subject: "person" })
      registry.boardProjects = [{ id: depthId, socket: "/none/" + depthId }, { id: otherId, socket: "/none/" + otherId }]
      registry.boardConversations = {
        [depthId]: [snapshot.conversation],
        [otherId]: [{ id: "c-" + otherId, created_at: "2026-11-20T10:00:00Z" }]
      }
      registry.boardWorks = {
        [depthId]: snapshot.works.map(work => Object.assign({ project: depthId }, work)),
        [otherId]: works("quiet", otherId)
      }
      registry.summaries = {
        [snapshot.conversation.id]: snap,
        ["c-" + otherId]: summary("quiet")
      }
      registry.boardReadMarks = {
        [depthId]: { [snapshot.conversation.id]: { conversation_id: snapshot.conversation.id, read_sequence: snap.sequence || 1 } },
        [otherId]: { ["c-" + otherId]: { conversation_id: "c-" + otherId, read_sequence: 1 } }
      }
      registry.unreachable = {}
    }

    // Everything the thread and the panel read is fed here, from two fixtures
    // (test/support/fixtures/three_depth_snapshot.json and
    // three_depth_events.json: events, the pending request, an inbox note, a
    // usage and two jobs), by the paths the app takes: the history through
    // `handle` as `open` replays it, the snapshot through `take`. A view that
    // needs more data gets it from those fixtures, not from edits here. What a
    // view fetches itself with `talk.call` (the artifacts list) is not fed.
    function feed() {
      const snapshot = JSON.parse(snapshotFile.text())
      const more = JSON.parse(eventsFile.text())
      const talk = Omunculus.talk
      // The sockets here answer nothing, so the chat's own `open` fails and
      // closes it: the reset it makes is made here.
      if (Omunculus.conversationId !== snapshot.conversation.id) {
        faults++
        console.log("FAULT the project's chat is", Omunculus.conversationId, "not", snapshot.conversation.id)
        return
      }
      talk.clear(snapshot.conversation.id)
      talk.replaying = true
      more.events.forEach(event => talk.handle(event))
      talk.replaying = false
      talk.loaded = true
      talk.replayed()
      talk.take(Object.assign({}, snapshot, { requests: more.requests, inbox: more.inbox }))
      talk.spend = Usage.spend(more.usage)
      talk.jobs.items = more.jobs
      talk.jobs.loaded = true
      treeCheck.start()
    }

    // The artifacts view fetches its list with `talk.call`; feed it here so the
    // FILES tab renders work and file rows and logs no QML warning.
    function feedArtifacts() {
      const view = findArtifacts(screenWin.contentItem)
      if (!view)
        return false
      view.items = [{
        name: "plan.md", kind: "document",
        versions: [{ version: 1, bytes: 42, at: "2026-11-24T16:49:58Z", by: "concierge", work_id: "11e973e0fbb0d3bb65d378642698d2b1", media_type: "text/markdown" }]
      }]
      view.loading = false
      return true
    }

    function findArtifacts(item) {
      if (!item)
        return null
      if ("by" in item && "items" in item && "works" in item && "shown" in item)
        return item
      const kids = item.data || []
      for (let i = 0; i < kids.length; i++) {
        const found = findArtifacts(kids[i])
        if (found)
          return found
      }
      return null
    }

    Timer {
      id: artifactsFeed
      interval: 200
      repeat: true
      property int tries: 0
      onTriggered: {
        tries++
        if (win.feedArtifacts() || tries > 20)
          stop()
      }
    }

    // How many levels the panel's tree has under `list`.
    function levels(list) {
      return list.reduce((deepest, entry) => Math.max(deepest, 1 + win.levels(entry.kids)), 0)
    }
    Timer {
      id: treeCheck
      interval: 400
      onTriggered: {
        const snapshot = JSON.parse(snapshotFile.text())
        const snap = Projects.summary(snapshot, "", { kind: "human", issuer: "local", subject: "person" })
        const groups = Object.values(Omunculus.tree)
        const deepest = groups.reduce((most, list) => Math.max(most, win.levels(list)), 0)
        const talk = Omunculus.talk
        if (talk.thread("").count === 0 || talk.spend.total.usd <= 0 || talk.jobs.items.length === 0 || talk.requests.length === 0) {
          win.faults++
          console.log("FAULT the events did not reach the chat: entries", talk.thread("").count, "jobs", talk.jobs.items.length)
        }
        if (!Omunculus.talk.progress || Omunculus.talk.works.length !== snapshot.works.length || Omunculus.talk.prompts.length !== snapshot.prompts.length
            || Omunculus.talk.runs.length !== snapshot.runs.length || deepest < 2 || !Omunculus.projectProgress) {
          win.faults++
          console.log("FAULT the fixture did not reach the chat: works", Omunculus.talk.works.length, "tree levels", deepest)
        }
        const marks = Omunculus.registry.boardReadMarks
        const depthMark = (marks[win.depthId] || {})[snapshot.conversation.id]
        if (!depthMark || (depthMark.read_sequence || 0) < (snap.sequence || 0)) {
          win.faults++
          console.log("FAULT read mark missing for the three-depth project:", JSON.stringify(marks[win.depthId]))
        }
      }
    }

    function resize(width) {
      screenWidth = width
      Omunculus.width = width
    }

    // Wide: settle, pick one project, switch to the unread three-depth one,
    // then each tab; medium: open the panel over the thread; phone: back, pick,
    // one tab, then another inside the sheet.
    function screen() {
      const tabs = ["tree", "files", "cost", "jobs"]
      const at = stage++
      if (at === 0) {
        resize(1240)
        depth()
      } else if (at === 1) {
        Omunculus.pick(otherId)
      } else if (at === 2) {
        Omunculus.pick(depthId)
        feed()
        Omunculus.togglePanel(tabs[0])
      } else if (at <= 5) {
        Omunculus.togglePanel(tabs[at - 2])
        if (tabs[at - 2] === "files") {
          artifactsFeed.tries = 0
          artifactsFeed.start()
        }
      } else if (at === 6) {
        Omunculus.closePanel()
        resize(900)
      } else if (at === 7) {
        Omunculus.togglePanel("tree")
      } else if (at === 8) {
        Omunculus.closePanel()
        resize(390)
        Omunculus.leave()
      } else if (at === 9) {
        Omunculus.pick(depthId)
      } else if (at === 10) {
        feed()
        Omunculus.togglePanel("tree")
      } else if (at === 11) {
        Omunculus.togglePanel("cost")
      } else if (at === 12) {
        Omunculus.closePanel()
        const registry = Omunculus.registry
        registry.boardProjects = registry.boardProjects.concat([{ id: noChatId, socket: "/none/" + noChatId }])
        registry.boardConversations = Object.assign({}, registry.boardConversations, { [noChatId]: [] })
        registry.boardWorks = Object.assign({}, registry.boardWorks, { [noChatId]: [] })
        registry.boardSetups = Object.assign({}, registry.boardSetups, {
          [noChatId]: { agents: [{ name: "concierge", depth: 0, workflow_only: false }], default_agent: "concierge", workflows: [], workspaces: [], workspace: "", root: "" }
        })
        registry.boardReadMarks = Object.assign({}, registry.boardReadMarks, { [noChatId]: {} })
      } else if (at === 13) {
        Omunculus.pick(noChatId)
      } else if (at === 14) {
        if (Omunculus.talk.agent !== "concierge" || Omunculus.conversationId !== "") {
          win.faults++
          console.log("FAULT first-chat agent", Omunculus.talk.agent, "conversation", Omunculus.conversationId)
        }
        Omunculus.madeId = "c-no-chat"
      } else if (at === 15) {
        Omunculus.pick(otherId)
      } else if (at === 16) {
        if (Omunculus.talk.agent !== "") {
          win.faults++
          console.log("FAULT switched project agent", Omunculus.talk.agent)
        }
        Omunculus.pick(noChatId)
      } else if (at === 17) {
        if (Omunculus.talk.agent !== "concierge") {
          win.faults++
          console.log("FAULT rearmed agent", Omunculus.talk.agent)
        }
      } else if (at === 18) {
        Omunculus.openJobForm("every morning")
      } else if (at === 19) {
        if (Omunculus.panelTab !== "jobs" || Omunculus.jobFormPending) {
          win.faults++
          console.log("FAULT the job form did not open:", Omunculus.panelTab, Omunculus.jobFormPending)
        }
      }
    }

    Timer { interval: 11800; running: true; onTriggered: burst.running = false }
    Timer { interval: 12000; running: true; onTriggered: screens.start() }
    Timer { id: screens; interval: 600; repeat: true; onTriggered: win.screen() }
    Timer { interval: 300; running: true; onTriggered: { win.change(); host.width = 390; host.height = 844; Omunculus.width = 390 } }
    Timer { id: burst; interval: 1500; running: true; repeat: true; onTriggered: { first.start(); second.start(); third.start(); settle.start() } }
    Timer { id: first; interval: 100; onTriggered: win.change() }
    Timer { id: second; interval: 250; onTriggered: win.change() }
    Timer { id: third; interval: 400; onTriggered: win.change() }
    Timer { id: settle; interval: 1100; onTriggered: win.inspect() }
    Timer { interval: 25000; running: true; onTriggered: { console.log("RESULT", win.checked, win.faults); Qt.quit() } }
  }
}
