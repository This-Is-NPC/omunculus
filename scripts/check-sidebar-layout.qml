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
// and a composer's `/job` opens the job form over it. The screens also prove
// the v2 controls: a second chat is picked and a new one started, a done work
// is iterated on and the composer restores the whole chat, exchanges stay off
// until turned on, Settings opens and closes at both widths, TREE's DONE
// fold survives the panel closing, and the Codec view loads, writes, and tunes
// a parallel work channel. scripts/check-list-layout fails on any QML error in
// the log. A view that needs more state feeds it in `depth()` below.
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
    property int unreadRows: 0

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
        const mark = sums[cid].sequence || 1
        marks[id] = assign[id] === "unread"
          ? { [cid]: { conversation_id: cid, read_sequence: Math.max(0, mark - 1) } }
          : { [cid]: { conversation_id: cid, read_sequence: mark } }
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
      const unread = sorted.filter(row => row.entry && row.entry.mark === "unread").length
      if (unread > unreadRows)
        unreadRows = unread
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

    // A dialog of its own in a real 390 × 844 window: the phone's width is
    // what lays it out, not a phone-sized item inside the wide window.
    FloatingWindow {
      id: phoneWin
      implicitWidth: 390
      implicitHeight: 844
      color: Theme.background
      SettingsDialog { id: phoneSettings }
      Connections {
        target: Omunculus
        function onSettingsOpenChanged() {
          if (Omunculus.settingsOpen)
            phoneSettings.open()
          else
            phoneSettings.close()
        }
      }
      Connections {
        target: phoneSettings
        function onClosed() { Omunculus.closeSettings() }
      }
    }

    FileView { id: snapshotFile; path: Quickshell.env("CHAT_SNAPSHOT"); blockLoading: true; printErrors: false }
    FileView { id: eventsFile; path: Quickshell.env("CHAT_EVENTS"); blockLoading: true; printErrors: false }
    readonly property string depthId: "three-depth"
    readonly property string otherId: "second-project"
    readonly property string noChatId: "no-chat"
    // The project's configuration as the server would read it, for the
    // settings dialog and the chat's start agent: a team and workspaces longer
    // than the dialog's half window, so the setup page scrolls.
    readonly property var setup: {
      const agents = [{ name: "concierge", depth: 0, workflow_only: false }]
      for (let i = 1; i <= 11; i++)
        agents.push({ name: "agent-" + i, depth: 0, workflow_only: false })
      const workspaces = [{ name: "project", root: "/tmp/project" }]
      for (let i = 1; i <= 7; i++)
        workspaces.push({ name: "workspace-" + i, root: "/tmp/project/" + i })
      return {
        agents: agents, default_agent: "concierge", workspaces: workspaces,
        workflows: [], workspace: "project", root: "/tmp/project"
      }
    }
    property int stage: 0
    property string secondChatId: ""
    property string codecTargetId: ""

    // The registry as one project with works at three depths, runs and prompts
    // read (and a second quiet project to exercise project switching): the
    // snapshot's works and conversation, its summary, and read marks that are
    // behind the summary, so picking the project must write the mark.
    function depth() {
      const snapshot = JSON.parse(snapshotFile.text())
      const registry = Omunculus.registry
      const snap = Projects.summary(snapshot, "", { kind: "human", issuer: "local", subject: "person" })
      if (!snap.sequence || snap.sequence <= 0) {
        faults++
        console.log("FAULT Projects.summary did not decode snapshot cursor in QML:", snapshot.cursor, snap.sequence)
      }
      const sequence = Math.max(1, snap.sequence || 0)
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
        [depthId]: { [snapshot.conversation.id]: { conversation_id: snapshot.conversation.id, read_sequence: sequence - 1 } },
        [otherId]: { ["c-" + otherId]: { conversation_id: "c-" + otherId, read_sequence: 1 } }
      }
      registry.boardSetups = { [depthId]: win.setup, [otherId]: win.setup }
      registry.unreachable = {}
      // The sockets do not answer, so capabilities are fed here, as read.
      Omunculus.writable = { [depthId]: true, [otherId]: true }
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
      // The registry's project-wide runs and requests: the open chat's are the
      // same ids as `talk`'s, so the merge must keep one of each.
      const registry = Omunculus.registry
      const on = Omunculus.project
      registry.boardProjectRuns = Object.assign({}, registry.boardProjectRuns, { [on]: snapshot.runs })
      registry.boardProjectRequests = Object.assign({}, registry.boardProjectRequests, { [on]: more.requests })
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

    function findNamed(item, name) {
      if (!item)
        return null
      if (item.objectName === name)
        return item
      const kids = item.data || []
      for (let i = 0; i < kids.length; i++) {
        const found = findNamed(kids[i], name)
        if (found)
          return found
      }
      return null
    }

    function findVisibleNamed(item, name) {
      if (!item)
        return null
      if (item.objectName === name && item.visible)
        return item
      const kids = item.data || []
      for (let i = 0; i < kids.length; i++) {
        const found = findVisibleNamed(kids[i], name)
        if (found)
          return found
      }
      return null
    }

    // A TreeOutline inside `item`, found by what only it holds.
    function findTreeOutline(item) {
      if (!item)
        return null
      if ("roots" in item && "folds" in item && "picked" in item && "opened" in item)
        return item
      const kids = item.data || []
      for (let i = 0; i < kids.length; i++) {
        const found = findTreeOutline(kids[i])
        if (found)
          return found
      }
      return null
    }

    // The kit's ThreadView, found by what only it holds.
    function findThreadView(item) {
      if (!item)
        return null
      if ("showExchanges" in item && "stream" in item && "rowMap" in item && "refresh" in item)
        return item
      const kids = item.data || []
      for (let i = 0; i < kids.length; i++) {
        const found = findThreadView(kids[i])
        if (found)
          return found
      }
      return null
    }

    // A row of the thread, the delegate whose `key` is `key`.
    function findRow(item, key) {
      if (!item)
        return null
      if (item.key === key && "drawn" in item)
        return item
      const kids = item.data || []
      for (let i = 0; i < kids.length; i++) {
        const found = findRow(kids[i], key)
        if (found)
          return found
      }
      return null
    }

    // Whether any label on screen starts with `text`.
    function hasText(item, text) {
      if (!item)
        return false
      if (item.text !== undefined && String(item.text).startsWith(text))
        return true
      const kids = item.data || []
      for (let i = 0; i < kids.length; i++)
        if (hasText(kids[i], text))
          return true
      return false
    }

    // Three more finished works, so DONE has more than the latest few and its
    // fold chip shows: children of a finished topic, as the server hands them
    // down.
    function moreDone() {
      const registry = Omunculus.registry
      if ((registry.boardWorks[win.depthId] || []).some(work => work.id === "extra-root"))
        return
      const made = (id, parent, title) => ({
        id: id, parent_id: parent, project: win.depthId, conversation_id: "extra-conversation",
        state: "done", updated_at: "2026-11-24T17:10:00Z", title: title, stage: null, assignee: "project-manager"
      })
      const extra = [made("extra-root", null, "Archive the page")]
        .concat([1, 2, 3].map(n => made("extra-done-" + n, "extra-root", "Archive the page " + n)))
      registry.boardWorks = Object.assign({}, registry.boardWorks, { [win.depthId]: (registry.boardWorks[win.depthId] || []).concat(extra) })
      Omunculus.retree()
    }

    // A request one agent made to another: what the exchange toggle shows.
    function teamRequest() {
      const request = {
        id: "team-chat", status: "pending", created_at: "2026-11-24T16:55:00Z",
        requester: { kind: "agent", agent: "builder" }, arbiter: { kind: "agent", agent: "project-manager" },
        work_id: "54d8ffc366906c5bac88b87213c009d8", reason: "Which footer should the page carry?",
        options: { short: [], long: [] }
      }
      const talk = Omunculus.talk
      talk.requests = talk.requests.filter(each => each.id !== request.id).concat([request])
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
        // Internal `agent:memory` / `via: "nap"` compaction events must never
        // render as visible bubbles in the main chat thread.
        const beforeNap = talk.thread("").count
        talk.handle({
          cursor: "nap-test-model", type: "model", run_id: "r-nap-test", work_id: null,
          at: "2026-11-24T12:00:00Z", actor: { kind: "agent", id: "memory" },
          body: { content: "Internal summary text", usage: { input_tokens: 10, output_tokens: 5 } }
        })
        talk.handle({
          cursor: "nap-test-end", type: "end-run", run_id: "r-nap-test", work_id: null,
          at: "2026-11-24T12:00:01Z", actor: { kind: "harness" }, body: {}
        })
        if (talk.thread("").count !== beforeNap) {
          win.faults++
          console.log("FAULT internal memory compaction event rendered in chat thread:", beforeNap, "->", talk.thread("").count)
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
        // B1: the chat's jobs client must watch the same registry the project
        // stream writes to, and a job tick must restart its refresh.
        const registry = Omunculus.registry
        if (talk.jobs.registry !== registry) {
          win.faults++
          console.log("FAULT jobs client has no registry:", talk.jobs.registry)
        }
        registry.jobsStale(Omunculus.project, { type: "job" })
        if (!talk.jobs.settle.running) {
          win.faults++
          console.log("FAULT a job tick did not reach the jobs client")
        }
        // The merge keeps one work, run and request per id.
        for (const list of [Omunculus.projectWorks, Omunculus.projectRuns, Omunculus.projectRequests]) {
          const ids = list.map(each => each.id)
          if (new Set(ids).size !== ids.length) {
            win.faults++
            console.log("FAULT the project merge duplicates an id:", ids.join(","))
          }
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
        if (at === 4 && !Omunculus.spendTimerRunning) {
          win.faults++
          console.log("FAULT the cost poll did not start")
        }
        if (at === 5 && Omunculus.spendTimerRunning) {
          win.faults++
          console.log("FAULT the cost poll did not stop")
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
        Omunculus.talk.jobs.items = [{
          id: "job-brief", name: "brief", state: "active", schedule: "every day at 09:00", timezone: "UTC",
          next_fire: null, last_fire: null, fires: { fires: 0, success_rate: 0, usd: 0 },
          owner: null, origin: { channel: "console" }, version: 1, message: "every morning", agent: "concierge"
        }]
        Omunculus.talk.jobs.loaded = true
        Omunculus.openJobForm("every morning")
      } else if (at === 19) {
        if (Omunculus.panelTab !== "jobs" || Omunculus.jobFormPending) {
          win.faults++
          console.log("FAULT the job form did not open:", Omunculus.panelTab, Omunculus.jobFormPending)
        }
        const panel = win.findNamed(screenWin.contentItem, "jobsPanel")
        if (!panel) {
          win.faults++
          console.log("FAULT the jobs panel is not loaded")
        } else {
          if (!panel.formOpen) {
            win.faults++
            console.log("FAULT the job form is not visible")
          }
          if (panel.draft.message !== "every morning") {
            win.faults++
            console.log("FAULT the job form did not take /job's words:", panel.draft.message)
          }
          panel.set("name", "brief")
          panel.set("schedule", "every day at 09:00")
          panel.set("timezone", "UTC")
          if (panel.problem !== "") {
            win.faults++
            console.log("FAULT the job form is not submittable:", panel.problem)
          } else {
            panel.submit()
            if (!panel.sending) {
              win.faults++
              console.log("FAULT create did not start")
            }
          }
          const job = panel.jobs.items[0]
          if (!job) {
            win.faults++
            console.log("FAULT no job to manage")
          } else {
            panel.manageRef = job.name
            if (panel.managed !== job) {
              win.faults++
              console.log("FAULT the manage controls are not bound to", job.name)
            }
            panel.editJob(job)
            if (!panel.editing || !panel.formOpen || panel.draft.name !== job.name) {
              win.faults++
              console.log("FAULT edit did not open", job.name)
            }
            panel.actJob("run")
          }
        }
      } else if (at === 20) {
        // A second chat of the project is an explicit pick.
        Omunculus.closePanel()
        resize(1240)
        Omunculus.pick(win.depthId)
        win.secondChatId = "c-second-chat"
        const registry = Omunculus.registry
        registry.boardConversations = Object.assign({}, registry.boardConversations, {
          [win.depthId]: registry.boardConversations[win.depthId].concat([{ id: win.secondChatId, created_at: "2026-11-25T09:00:00Z" }])
        })
        Omunculus.switchChat(win.secondChatId)
      } else if (at === 21) {
        const first = JSON.parse(snapshotFile.text()).conversation.id
        if (Omunculus.conversationId !== win.secondChatId || Omunculus.chatLabel !== "chat 2" || Omunculus.chats.length !== 2) {
          win.faults++
          console.log("FAULT the second chat was not picked:", Omunculus.conversationId, Omunculus.chatLabel, Omunculus.chats.length)
        }
        // An unknown or stale id never opens a conversation: the primary chat
        // stays exactly as it was.
        Omunculus.switchChat(first)
        Omunculus.talk.clear(first)
        const open = Omunculus.talk.conversationId
        Omunculus.switchChat("no-such-chat")
        if (Omunculus.conversationId !== first || Omunculus.talk.conversationId !== open) {
          win.faults++
          console.log("FAULT an unknown chat closed the visible one:", Omunculus.conversationId, Omunculus.talk.conversationId, open)
        }
        // A new chat starts empty, with the project's default agent, and the
        // primary chat is still what the project opens on.
        Omunculus.startChat()
        if (!Omunculus.fresh || Omunculus.conversationId !== "" || Omunculus.talk.agent !== "concierge") {
          win.faults++
          console.log("FAULT the new chat did not start:", Omunculus.fresh, Omunculus.conversationId, Omunculus.talk.agent)
        }
        // The made chat's label and start date before the registry lists it,
        // and the same after: no `chat N+1` drift and no primary date.
        Omunculus.talk.created("c-made-chat")
        const expected = "chat " + (Omunculus.chats.length + 1)
        if (Omunculus.madeId !== "c-made-chat" || Omunculus.madeAt === "" || Omunculus.chatStartedAt !== Omunculus.madeAt || Omunculus.chatLabel !== expected) {
          win.faults++
          console.log("FAULT the made chat is mislabelled before listing:", Omunculus.madeId, Omunculus.chatLabel, expected, Omunculus.chatStartedAt)
        }
        Omunculus.registry.boardConversations = Object.assign({}, Omunculus.registry.boardConversations, {
          [win.depthId]: Omunculus.registry.boardConversations[win.depthId].concat([{ id: "c-made-chat", created_at: "2026-11-25T10:00:00Z" }])
        })
        if (Omunculus.madeId !== "" || Omunculus.chatLabel !== expected || Omunculus.chatStartedAt !== "2026-11-25T10:00:00Z") {
          win.faults++
          console.log("FAULT the made chat is mislabelled after listing:", Omunculus.madeId, Omunculus.chatLabel, expected, Omunculus.chatStartedAt)
        }
        Omunculus.switchChat(first)
      } else if (at === 22) {
        const first = JSON.parse(snapshotFile.text()).conversation.id
        if (Omunculus.fresh || Omunculus.conversationId !== first) {
          win.faults++
          console.log("FAULT the primary chat was not restored:", Omunculus.fresh, Omunculus.conversationId, first)
        }
        feed()
        Omunculus.focusWork("54d8ffc366906c5bac88b87213c009d8")
      } else if (at === 23) {
        const composer = win.findNamed(screenWin.contentItem, "chatComposer")
        const view = win.findThreadView(screenWin.contentItem)
        if (!composer || composer.effectiveWork !== "54d8ffc366906c5bac88b87213c009d8" || composer.focusLabel !== "Build the page") {
          win.faults++
          console.log("FAULT the done work is not the composer's target:", composer ? composer.effectiveWork : "no composer", composer ? composer.focusLabel : "")
        }
        if (!view || view.scope !== "54d8ffc366906c5bac88b87213c009d8" || view.showExchanges) {
          win.faults++
          console.log("FAULT the thread is not scoped to the work with exchanges off:", view ? view.scope : "no view", view ? view.showExchanges : "")
        }
        if (win.hasText(screenWin.contentItem, "Showing only")) {
          win.faults++
          console.log("FAULT the old focus banner is still on screen")
        }
        win.teamRequest()
      } else if (at === 24) {
        const view = win.findThreadView(screenWin.contentItem)
        const row = view ? win.findRow(view, "ask:team-chat") : null
        const listed = view ? view.stream.some(each => each.key === "ask:team-chat") : false
        if (!view || view.showExchanges || listed || (row && row.drawn)) {
          win.faults++
          console.log("FAULT the exchange stayed in the rows while off:", view ? view.showExchanges : "no view", listed, row ? row.drawn : "no row")
        }
        Omunculus.showExchanges = true
        if (view)
          view.reveal("ask:team-chat", true)
      } else if (at === 25) {
        const view = win.findThreadView(screenWin.contentItem)
        const row = view ? win.findRow(view, "ask:team-chat") : null
        const listed = view ? view.stream.some(each => each.key === "ask:team-chat") : false
        if (!view || !view.showExchanges || !listed || !row || !row.drawn) {
          win.faults++
          console.log("FAULT the exchange did not show while on:", view ? view.showExchanges : "no view", listed, row ? row.drawn : "no row")
        }
        // The composer's one banner leads back to the whole chat.
        const composer = win.findNamed(screenWin.contentItem, "chatComposer")
        if (composer)
          composer.focusRestore()
        if (Omunculus.focusId !== "" || !composer || composer.effectiveWork !== "") {
          win.faults++
          console.log("FAULT the composer did not restore the chat:", Omunculus.focusId, composer ? composer.effectiveWork : "")
        }
        Omunculus.showExchanges = false
      } else if (at === 26) {
        Omunculus.openSettings()
      } else if (at === 27) {
        const main = win.findNamed(screenWin.contentItem, "chatMain")
        if (!main || !main.settingsVisible) {
          win.faults++
          console.log("FAULT settings did not open on a wide window:", main ? main.settingsVisible : "no main")
        } else if (main.settingsWidth > main.width || main.settingsHeight > main.height) {
          win.faults++
          console.log("FAULT the settings dialog outgrew the wide window:", main.settingsWidth, main.settingsHeight, main.width, main.height)
        }
        Omunculus.closeSettings()
      } else if (at === 28) {
        const main = win.findNamed(screenWin.contentItem, "chatMain")
        if (main && main.settingsVisible) {
          win.faults++
          console.log("FAULT settings did not close on a wide window")
        }
        win.moreDone()
        Omunculus.togglePanel("tree")
      } else if (at === 29) {
        const bar = win.findVisibleNamed(screenWin.contentItem, "panelFrameBar")
        const chatHeader = win.findNamed(screenWin.contentItem, "chatHeader")
        if (!bar || !chatHeader || Math.abs(bar.height - chatHeader.height) > 1 || Math.abs(bar.mapToItem(null, 0, 0).y - chatHeader.mapToItem(null, 0, 0).y) > 1) {
          win.faults++
          console.log("FAULT docked panel bar and chat header mismatch:", bar ? bar.height : "missing", chatHeader ? chatHeader.height : "missing")
        }
        const panel = win.findNamed(screenWin.contentItem, "panelTree")
        if (!panel || panel.all) {
          win.faults++
          console.log("FAULT DONE did not start folded:", panel ? panel.all : "no panel")
        }
        if (Omunculus.tree.done.length <= 3) {
          win.faults++
          console.log("FAULT DONE does not hold more than its latest few:", Omunculus.tree.done.length)
        }
        // Clicking the open icon on a TreeOutline row emits `opened`, which must focus the work.
        const outline = win.findTreeOutline(panel)
        if (!outline) {
          win.faults++
          console.log("FAULT no TreeOutline inside panelTree")
        } else {
          const targetWork = "54d8ffc366906c5bac88b87213c009d8"
          outline.opened(targetWork)
          if (Omunculus.focusId !== targetWork) {
            win.faults++
            console.log("FAULT PanelTree ignored TreeOutline.opened:", Omunculus.focusId)
          }
          outline.opened(targetWork)
          if (Omunculus.focusId !== "") {
            win.faults++
            console.log("FAULT PanelTree did not toggle focus on second TreeOutline.opened:", Omunculus.focusId)
          }
        }
        Omunculus.doneAll = true
      } else if (at === 30) {
        Omunculus.closePanel()
      } else if (at === 31) {
        Omunculus.togglePanel("tree")
      } else if (at === 32) {
        const panel = win.findNamed(screenWin.contentItem, "panelTree")
        if (!panel || !panel.all) {
          win.faults++
          console.log("FAULT DONE folded again when the panel reopened:", panel ? panel.all : "no panel")
        }
        Omunculus.doneAll = false
        Omunculus.closePanel()
        resize(390)
      } else if (at === 33) {
        Omunculus.openSettings()
      } else if (at === 34) {
        if (!phoneSettings.visible) {
          win.faults++
          console.log("FAULT settings did not open in the phone window")
        } else {
          console.log("PHONE", phoneWin.width, phoneWin.height, "settings", phoneSettings.width, phoneSettings.height)
          if (phoneSettings.width > phoneWin.width || phoneSettings.height > phoneWin.height) {
            win.faults++
            console.log("FAULT the settings dialog outgrew the phone window:", phoneSettings.width, phoneSettings.height, phoneWin.width, phoneWin.height)
          }
        }
        phoneSettings.close()
      } else if (at === 35) {
        // The dialog's own close reaches the state, so the kit's cleanup ran
        // beside it instead of being replaced.
        if (Omunculus.settingsOpen || phoneSettings.visible) {
          win.faults++
          console.log("FAULT closing the dialog did not reach the state:", Omunculus.settingsOpen, phoneSettings.visible)
        }
        // A newly created conversation in a previously empty project (no prior
        // read marks) gets marked read once its summary arrives while open.
        Omunculus.pick(win.noChatId)
        const registry = Omunculus.registry
        registry.boardReadMarks = Object.assign({}, registry.boardReadMarks, { [win.noChatId]: {} })
        registry.boardConversations = Object.assign({}, registry.boardConversations, {
          [win.noChatId]: [{ id: "c-no-chat-mark", created_at: "2026-11-25T11:00:00Z" }]
        })
        registry.summaries = Object.assign({}, registry.summaries, {
          "c-no-chat-mark": Object.assign(summary("quiet"), { sequence: 7 })
        })
      } else if (at === 36) {
        const createdMark = (Omunculus.registry.boardReadMarks[win.noChatId] || {})["c-no-chat-mark"]
        if (!createdMark || Number(createdMark.read_sequence) !== 7) {
          win.faults++
          console.log("FAULT newly created conversation in empty project was not marked read:", JSON.stringify(Omunculus.registry.boardReadMarks[win.noChatId]))
        }
        // Verify Work Item View, file-path TREE filter/search, Artifacts BY NAME,
        // and 1st-class phone MORE + bottom navigation.
        Omunculus.pick(win.depthId)
        feed()
        Omunculus.openPanel("more")
      } else if (at === 37) {
        const more = win.findNamed(screenWin.contentItem, "phoneMore")
        if (!more || !more.visible || Omunculus.panelTab !== "more") {
          win.faults++
          console.log("FAULT phone MORE view did not open:", Omunculus.panelTab, !!more)
        }
        Omunculus.openPanel("tree")
        Omunculus.treeFilter = "done"
        Omunculus.treeQuery = "build"
      } else if (at === 38) {
        const panel = win.findNamed(screenWin.contentItem, "panelTree")
        if (!panel || Omunculus.treeFilter !== "done" || Omunculus.treeQuery !== "build") {
          win.faults++
          console.log("FAULT TREE filter/search state did not apply:", Omunculus.treeFilter, Omunculus.treeQuery)
        }
        Omunculus.treeFilter = "all"
        Omunculus.treeQuery = ""
        Omunculus.openWorkView("54d8ffc366906c5bac88b87213c009d8")
      } else if (at === 39) {
        const workHeader = win.findNamed(screenWin.contentItem, "workItemHeader")
        if (Omunculus.panelTab !== "" || Omunculus.focusId !== "54d8ffc366906c5bac88b87213c009d8" || !workHeader || !workHeader.visible) {
          win.faults++
          console.log("FAULT Work Item View did not open on phone:", Omunculus.panelTab, Omunculus.focusId, !!workHeader)
        }
        Omunculus.clearFocusWork()
        Omunculus.openPanel("files")
        artifactsFeed.tries = 0
        artifactsFeed.start()
      } else if (at === 40) {
        const art = findArtifacts(screenWin.contentItem)
        if (!art) {
          win.faults++
          console.log("FAULT phone FILES / Artifacts view did not load")
        } else {
          art.by = "name"
        }
      } else if (at === 41) {
        const art = findArtifacts(screenWin.contentItem)
        if (!art || art.by !== "name") {
          win.faults++
          console.log("FAULT Artifacts BY NAME mode did not activate:", art ? art.by : "no art")
        }
        Omunculus.closePanel()
      } else if (at === 42) {
        resize(1240)
        Omunculus.pick(win.depthId)
        feed()
        Omunculus.toggleCodec()
      } else if (at === 43) {
        const sidebarTopbar = win.findNamed(screenWin.contentItem, "sidebarTopbar")
        const chatHeader = win.findNamed(screenWin.contentItem, "chatHeader")
        const searchBox = win.findNamed(screenWin.contentItem, "sidebarSearch")
        const navRow = win.findNamed(screenWin.contentItem, "sidebarNavRow")
        if (!sidebarTopbar || !chatHeader || Math.abs(sidebarTopbar.height - chatHeader.height) > 1) {
          win.faults++
          console.log("FAULT Sidebar topbar and chat header heights mismatch:", sidebarTopbar ? sidebarTopbar.height : "missing", chatHeader ? chatHeader.height : "missing")
        } else if (Math.abs(sidebarTopbar.mapToItem(null, 0, 0).y - chatHeader.mapToItem(null, 0, 0).y) > 1) {
          win.faults++
          console.log("FAULT Sidebar topbar and chat header vertical origins mismatch")
        }
        if (!searchBox || !navRow || Math.abs(searchBox.mapToItem(null, 0, 0).x - navRow.mapToItem(null, 0, 0).x) > 1 || Math.abs(searchBox.width - navRow.width) > 1) {
          win.faults++
          console.log("FAULT Sidebar search and nav rows horizontal alignment mismatch:", searchBox ? searchBox.width : "missing", navRow ? navRow.width : "missing")
        }
        const codecView = win.findNamed(screenWin.contentItem, "codecView")
        if (!codecView || !codecView.visible || !codecView.current) {
          win.faults++
          console.log("FAULT Codec view did not load with an active channel:", !!codecView, codecView ? codecView.visible : false)
        } else {
          const rail = win.findNamed(codecView, "codecRail")
          const railHeader = win.findNamed(codecView, "codecRailHeader")
          const trio = win.findNamed(codecView, "codecTrio")
          const box = win.findNamed(codecView, "codecBox")
          if (!rail || !rail.visible || !railHeader || railHeader.y > 24) {
            win.faults++
            console.log("FAULT Codec rail header drifted or stayed hidden:", rail ? rail.visible : "missing", railHeader ? railHeader.y : "missing")
          }
          if (!trio || !box || Math.abs(trio.width - box.width) > 2) {
            win.faults++
            console.log("FAULT Codec trio/box widths mismatch:", trio ? trio.width : "none", box ? box.width : "none")
          }
          if (box && box.width < Math.min(codecView.width - 321 - 48, 1040) * 0.9) {
            win.faults++
            console.log("FAULT Codec box failed to fill stage width:", box.width, codecView.width)
          }
          if (box && box.height < 200) {
            win.faults++
            console.log("FAULT Codec box is too short:", box.height)
          }
          if (codecView.parallel.length === 0) {
            win.faults++
            console.log("FAULT Codec parallel rail has no handed-down works")
          }
          if (codecView.totalMessages > 1) {
            codecView.historyBack = 1
            if (!codecView.viewingHistory) {
              win.faults++
              console.log("FAULT Codec failed to step to older transmission")
            }
          }
          if (codecView.writing) {
            win.faults++
            console.log("FAULT Codec composer should start hidden")
          }
          codecView.startWriting()
          if (!codecView.writing) {
            win.faults++
            console.log("FAULT Codec startWriting() did not open composer")
          }
        }
      } else if (at === 44) {
        const codecView = win.findNamed(screenWin.contentItem, "codecView")
        const composer = codecView ? win.findNamed(codecView, "codecComposer") : null
        const writeBtn = codecView ? win.findNamed(codecView, "codecWriteButton") : null
        if (composer && writeBtn && Math.abs(writeBtn.height - composer.height) > 2) {
          win.faults++
          console.log("FAULT Codec write button and composer heights mismatch:", writeBtn.height, composer.height)
        }
        if (codecView && codecView.parallel.length > 0) {
          win.codecTargetId = codecView.parallel[0].id
          Omunculus.tuneCodec(win.codecTargetId)
        }
      } else if (at === 45) {
        const codecView = win.findNamed(screenWin.contentItem, "codecView")
        if (!codecView || codecView.currentId !== win.codecTargetId || codecView.writing || codecView.historyBack !== 0) {
          win.faults++
          console.log("FAULT Codec did not tune target or reset state:", codecView ? codecView.currentId : "none", win.codecTargetId, codecView ? codecView.writing : false, codecView ? codecView.historyBack : -1)
        }
        Omunculus.pick(win.otherId)
      } else if (at === 46) {
        const codecView = win.findNamed(screenWin.contentItem, "codecView")
        const rail = codecView ? win.findNamed(codecView, "codecRail") : null
        if (!codecView || (codecView.parallel.length === 0 && rail && rail.visible)) {
          win.faults++
          console.log("FAULT Codec rail stayed visible when no parallel works exist")
        }
        Omunculus.toggleCodec()
        if (Omunculus.codecMode) {
          win.faults++
          console.log("FAULT Codec mode did not toggle off")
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
    Timer { interval: 45000; running: true; onTriggered: { if (win.unreadRows === 0) { win.faults++; console.log("FAULT no unread row rendered") } console.log("RESULT", win.checked, win.faults); Qt.quit() } }
  }
}
