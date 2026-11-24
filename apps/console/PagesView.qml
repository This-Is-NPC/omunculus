pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "kit/client/Jobs.js" as Jobs
import "kit/client/Requests.js" as Requests
import "kit/client/Shortcuts.js" as Shortcuts
import "kit/ui/Breakpoints.js" as Breakpoints
import "kit/ui"
import "kit/views"

// PagesView is the window's pages, one on screen at a time, in three levels.
// The registry's: the projects of the server, where one opens at its
// conversations and NEW PROJECT registers another, and the board of all
// their works. A project's: its conversations, and the board, its works
// first, every project's one click away, where a card opens its work on a
// page of its own, from where its conversation's tree opens; a new
// conversation is a screen of the conversations, where the first message,
// to the project's default agent unless TO says another, makes it. Each page
// of these two levels gives the commands of its bar and the count of its
// readout. A conversation's, once one is open, in place of the project's,
// under its head: its tabs.
// The chat, the whole history of the conversation, the dialogue with the root
// agent and the requests to you, answered in place; the tree, the agents by level, as a chart or an outline,
// and the work picked (TreePage); the log, every event a row; and
// what it cost. A work also opens as a scope: the chat kept to its branch,
// under the agents down to it, with WHOLE CONVERSATION to leave it. The log, the tree and the cost are loaded when first on
// screen. A conversation's pages have no bar: their rarer actions are the
// items of the masthead's menu (`more`), and their keys are chords. What
// waits on you is a card in the chat; on the tree and a work's page a request
// also has its decision, opened over the page. Every move into another level, conversation or project is
// remembered, so BACK, and Esc once the page has let go of what it holds,
// return to exactly where it was: the page, its level, its project, its
// conversation and the node picked; back from the first page entered is
// back to the start. While the pages are entered, every project of the
// registry is followed.
Item {
  id: view

  property bool active: false
  property bool short: false
  // Between the blocks of a page: the head, the tabs, the content.
  readonly property int gap: short ? Theme.space.blockShort : Theme.space.block
  // Back from the first page entered.
  signal startWanted()

  readonly property bool open: Omunculus.conversationId !== ""
  // The pages of a conversation open, in their order.
  readonly property var inConversation: ["chat", "tree", "log", "cost", "artifacts"]
  // The pages of a conversation: its own, and a work's thread, a page of the chat.
  readonly property var ofConversation: inConversation.concat(["thread"])
  // The level on screen: "registry", "project" or "conversation".
  property string level: "project"
  // The pages of the level on screen, in their order.
  readonly property var pages: level === "conversation" ? (open ? inConversation : ["chat"])
    : level === "registry" ? ["projects", "board"] : ["conversations", "board", "jobs"]
  // The one on screen: a page, or "new", the first message of a new
  // conversation, a screen of the conversations.
  property string page: "conversations"
  readonly property int tabIndex: pages.indexOf(({ new: "conversations", work: "board", thread: "chat", job: "jobs", "job-form": "jobs" })[page] || page)
  // Whether a conversation's pages are on screen, under its head and tabs.
  readonly property bool inside: level === "conversation"
  readonly property string title: page === "new" ? "new conversation" : page
  // What the masthead calls the conversation: the title of its first work
  // once it has one; before, whom it is with, never what was first said,
  // which its chat already shows.
  readonly property string named: {
    const first = Omunculus.works.find(work => !work.parent_id)
    const who = Omunculus.agent || Omunculus.lastAgent
    return first && first.title ? first.title : open && who !== "" ? "conversation with " + who : "new conversation"
  }
  // The way to the page, for the masthead, as {text, run}: on the registry
  // the page; on a project its id, which opens the projects, then the page;
  // in a conversation, then its name, which opens its chat, and on a
  // thread its work's title. A conversation's tabs name its page.
  readonly property var crumbs: {
    if (level === "registry")
      return [{ text: title }]
    const place = [{ text: Omunculus.project, run: () => view.go("projects") }]
    if (page === "job" || page === "job-form")
      return place.concat([{ text: "jobs", run: () => view.go("jobs") }], [{ text: page === "job" ? jobKey : jobForm.editing ? "change " + jobForm.draft.name : "new job" }])
    if (level === "project")
      return place.concat([{ text: title }])
    const subject = { text: named }
    if (page !== "chat")
      subject.run = () => view.wholeConversation()
    return place.concat([subject], page === "thread" ? [{ text: Omunculus.titleOf(threadWork) }] : [])
  }

  // The logged work the log is kept to, and, kept while the tree page is
  // not loaded, the work picked on it ("" for none).
  property string logFilter: ""
  property string pickedNode: ""
  // The work whose thread is on the thread page.
  property string threadWork: ""
  // The job on the job page, by its name.
  property string jobKey: ""

  // Whether the conversation open has said nothing yet.
  readonly property bool fresh: open && Omunculus.thread("").count === 0

  // Where the window was before each move, the last last, as {page, level,
  // project, socket, conversation, picked, work, thread}.
  property var history: []
  // The place the start was on when a project was entered from it, to go
  // back to with the start; null when the start was on the same one.
  property var startPlace: null

  function here() {
    return { page: page, level: level, project: Omunculus.project, socket: Omunculus.socket, conversation: Omunculus.conversationId, picked: pickedNode, work: workKey, thread: threadWork }
  }
  function remember() { history = history.concat([here()]).slice(-50) }

  // Puts a page on screen, at its level: the projects on the registry's,
  // the conversations and a new one's first message on a project's, the pages
  // of a conversation on its own; the board and a work's page on the level
  // they were reached from, a project's from a conversation.
  function show(name) {
    if (name === "conversations" && Omunculus.connected)
      Omunculus.loadConversations()
    level = name === "projects" ? "registry"
      : ofConversation.includes(name) ? "conversation"
      : ["conversations", "new", "jobs", "job", "job-form"].includes(name) || level === "conversation" ? "project"
      : level
    page = name
  }

  // Goes to a page: one of the level on screen in place of the one there,
  // another level remembering where it was.
  function go(name) {
    if (name === page)
      return
    if (!pages.includes(name))
      remember()
    show(name)
  }

  // Leaves the work the chat is kept to, for the whole conversation.
  function wholeConversation() {
    threadWork = ""
    go("chat")
  }

  // Chooses a page of the level by its place, round from either end, and
  // gives it the keyboard. The chat tab comes back to the work it was kept
  // to, while the conversation stays open, unless it is chosen on that work.
  function choose(index) {
    const name = pages[(index + pages.length) % pages.length]
    if (name !== "chat")
      go(name)
    else if (page === "thread" || threadWork === "")
      wholeConversation()
    else
      show("thread")
    Qt.callLater(focusEntry)
  }

  // Whether the last place remembered is a page of the conversation open, a
  // move down into it (a work's thread, a log kept to a work).
  function drilled() {
    const last = history.length > 0 ? history[history.length - 1] : null
    return last !== null && last.level === "conversation" && last.conversation === Omunculus.conversationId
  }

  // Leaves the conversation, up one level: an empty one for where it was
  // opened from, one with something said for the list, or, opened from
  // nowhere, the project's.
  function leave() {
    while (drilled())
      history = history.slice(0, -1)
    if (history.length === 0 && !fresh)
      go("conversations")
    else
      retreat()
  }

  // BACK: up one level. In a conversation, from a work's thread or a log kept
  // to a work, to the page it was opened from; from any other page, out of it.
  function back() {
    if (inside && !drilled())
      leave()
    else
      retreat()
  }

  // Enters the pages from the start, at a page, with nothing behind it.
  function enter(name) {
    history = []
    startPlace = null
    level = Omunculus.registry ? "registry" : "project"
    show(name)
  }

  // The projects, with the chip of a state lit, "" for ALL.
  function showProjects(chip) {
    go("projects")
    projectsList.filter = chip
  }

  // Opens a project at its conversations; the conversation on screen of
  // another one closes, and BACK returns to it; `chip` lights a filter.
  function openProject(place, chip) {
    remember()
    land(place, chip)
  }

  // Enters the pages from the start at a project's conversations, with
  // nothing behind it: BACK returns to the start.
  function enterProject(place, chip) {
    history = []
    startPlace = { id: Omunculus.project, socket: Omunculus.socket }
    land(place, chip)
  }

  function land(place, chip) {
    Omunculus.switchProject(place)
    conversations.filter = chip || ""
    show("conversations")
  }

  // Asks for a project to add to the server's registry.
  function newProject() { newProjectDialog.open() }

  // Back to where the window was before its last move, or to the start.
  // Leaving makes nothing.
  function retreat() {
    if (history.length === 0) {
      if (startPlace)
        Omunculus.switchProject(startPlace)
      startPlace = null
      startWanted()
      return
    }
    const at = history[history.length - 1]
    history = history.slice(0, -1)
    if (at.project !== Omunculus.project)
      Omunculus.switchProject({ id: at.project, socket: at.socket })
    if (at.conversation !== Omunculus.conversationId) {
      if (at.conversation === "")
        Omunculus.close()
      else
        Omunculus.open(at.conversation)
    }
    // A page of a conversation has one open.
    level = at.level
    show(ofConversation.includes(at.page) && at.conversation === "" ? "conversations" : at.page)
    pickedNode = at.picked
    workKey = at.work
    threadWork = at.thread
  }

  // Opens a conversation at one of its pages, its chat for none.
  function openConversation(id, at) {
    remember()
    if (id !== Omunculus.conversationId)
      Omunculus.open(id)
    show(at || "chat")
  }

  // The first message of a new conversation, to the default agent.
  function newConversation() {
    if (page === "new")
      return
    remember()
    Omunculus.close()
    show("new")
  }

  // The project the board was last opened on, "" on the registry's.
  property string boardLevel: ""

  // The work on the work page.
  property string workKey: ""

  // Reads a work's conversation, of its project, turning the window to that
  // project first when it is another one.
  function reach(work) {
    const place = Omunculus.boardProjects.find(item => item.id === work.project)
    if (place && place.id !== Omunculus.project)
      Omunculus.switchProject(place)
    if (Omunculus.conversationId !== work.conversation_id)
      Omunculus.open(work.conversation_id)
  }

  // Shows a work on its page.
  function showWork(work) {
    remember()
    reach(work)
    workKey = work.id
    show("work")
  }

  // Shows a job on its page.
  function showJob(job) {
    remember()
    jobKey = job.name
    show("job")
  }

  // Opens the form of a new job, a fixed conversation `conversation` when
  // one is given; `message` is what it starts with.
  function newJob(message, conversation) {
    if (page !== "job-form")
      remember()
    jobForm.reset(Jobs.blank({
      mode: conversation ? "fixed" : "new", conversation: conversation || "", target: Omunculus.agent || Omunculus.lastAgent || Omunculus.startAgent,
      message: message || "", timezone: Omunculus.timezone
    }), false)
    show("job-form")
  }

  // Opens the form of the job on its page, to change it.
  function editJob() {
    const job = Omunculus.jobs.find(jobKey)
    if (!job)
      return
    remember()
    jobForm.reset(Jobs.fromJob(job), true)
    show("job-form")
  }

  // The form made or changed a job: its page, which BACK leaves for where the
  // form was opened from; a change forgets the page it came from, which this one is.
  function jobSaved(name) {
    if (jobForm.editing)
      history = history.slice(0, -1)
    jobKey = name
    show("job")
  }

  // Does an action to the job on its page, and says it was done.
  function jobAct(action, said) {
    const job = Omunculus.jobs.find(jobKey)
    if (job)
      Omunculus.jobs.act(job.name, action, {}, () => Omunculus.tell(said, false), reason => Omunculus.tell(reason, true))
  }

  // Shows another work of the conversation open on the work page.
  function showOther(key) {
    remember()
    workKey = key
  }

  // Opens a work's conversation on its tree page, the work picked.
  function openWork(work) {
    remember()
    reach(work)
    pickedNode = work.id
    show("tree")
  }

  // Opens a work of the conversation open on its tree page.
  function openInTree(key) { openWork({ id: key, project: Omunculus.project, conversation_id: Omunculus.conversationId }) }

  // Opens the log kept to the events of a work; BACK returns.
  function showLog(work) {
    remember()
    logFilter = work
    show("log")
  }

  // Shows a work's thread as a page of its own, under the way down to it.
  function openThread(work) {
    if (work === threadWork && page === "thread")
      return
    remember()
    threadWork = work
    show("thread")
  }

  // The works from the conversation's root down to `work`, outermost first.
  function trailOf(work) {
    const chain = []
    for (let at = Omunculus.work(work); at; at = at.parent_id ? Omunculus.work(at.parent_id) : null)
      chain.unshift(at)
    return chain
  }

  // Answers what waits on you: on the tree, nearest the work picked; on a
  // work's page, what it asked; elsewhere in the conversation, in the chat,
  // on the oldest card that waits.
  function answer() {
    if (page === "tree") {
      if (replyTo !== "")
        decision.show(replyTo, false)
    } else if (page === "work") {
      if (workAsks.length > 0)
        decision.show(workAsks[0].id, false)
    } else {
      go("chat")
      Qt.callLater(timeline.showAsk)
    }
  }

  // Shows the oldest note to you on the chat and marks it read.
  function readNote() {
    const note = Omunculus.unread[0]
    if (!note)
      return
    go("chat")
    Qt.callLater(() => timeline.reveal(note.id))
    Omunculus.markRead(note.id)
  }

  // The tree page and the log, while they are loaded.
  readonly property TreePage tree: treePage.item as TreePage
  readonly property LogView events: logPage.item as LogView

  // The work picked on the tree page, or "" for none; its requests still
  // waiting, those on you first, those on you alone, and its notes to you
  // unread.
  readonly property string node: pickedNode
  readonly property var asked: node === "" ? [] : Omunculus.asked(node).slice().sort((a, b) => Requests.forYou(b, Omunculus.me) - Requests.forYou(a, Omunculus.me))

  // What the tree asks to be answered: what waits on you nearest the work
  // picked, else what the work asked, instead of whoever decides; "" for
  // nothing. A work's page answers what its work asked you.
  readonly property string nearest: page === "tree" && tree ? tree.nearestForYou() : ""
  readonly property string replyTo: nearest !== "" ? nearest : asked.length > 0 ? asked[0].id : ""
  readonly property var workAsks: page === "work" ? Omunculus.asked(workKey).filter(request => Requests.forYou(request, Omunculus.me)) : []

  // What the page on screen counts, at the end of its bar, as its list says it.
  readonly property string readout: page === "projects" ? projectsList.readout
    : page === "conversations" ? conversations.readout
    : page === "board" ? board.readout
    : page === "jobs" ? jobsList.readout
    : ""

  // The commands of the page on screen, as the PageBar takes them; those with
  // a `key` answer to it too. A conversation's pages have none.
  readonly property var commands: {
    if (inside)
      return []
    const last = history.length > 0 ? history[history.length - 1] : null
    const back = { text: "BACK", role: "back", tip: "back to the " + (last ? last.page : "start") + "  " + Shortcuts.label("back"),
      run: () => view.back() }
    if (page === "projects")
      return [
        back,
        { text: "NEW PROJECT", short: "NEW", icon: "plus", role: "primary", tip: "add a project to the server's registry", run: () => view.newProject() }
      ]
    if (page === "conversations")
      return [
        back,
        { text: "NEW CONVERSATION", short: "NEW", icon: "plus", role: "primary", tip: "start another conversation  " + Shortcuts.label("new-conversation"),
          run: () => view.newConversation() },
        { text: "PROJECTS", icon: "folder", tip: "every project of the server  " + Shortcuts.label("projects"), run: () => view.showProjects("") }
      ]
    if (page === "jobs")
      return [
        back,
        { text: "NEW JOB", short: "NEW", icon: "plus", role: "primary", tip: "make a job that runs on a schedule", run: () => view.newJob("", "") }
      ]
    if (page === "job") {
      const job = Omunculus.jobs.find(jobKey)
      const state = job ? job.state : ""
      return [
        back,
        { text: "EDIT", icon: "edit", role: "primary", enabled: state !== "" && state !== "archived", tip: "change its fields: each change is a new version", run: () => view.editJob() },
        state === "active"
          ? { text: "PAUSE", icon: "clock", tip: "stop its fires until it is resumed", run: () => view.jobAct("pause", "paused") }
          : { text: "RESUME", icon: "play", enabled: state === "paused" || state === "proposed", tip: "let it fire on its schedule again", run: () => view.jobAct("resume", "resumed") },
        { text: "RUN NOW", icon: "send", enabled: state === "active" || state === "paused", tip: "fire it once now, outside its schedule", run: () => view.jobAct("run", "running now") },
        { text: "DUPLICATE", icon: "copy", enabled: state !== "", tip: "copy it as a draft under another name", run: () => duplicateDialog.show(jobKey) },
        { text: "ARCHIVE", icon: "trash", enabled: state !== "" && state !== "archived", tip: "remove it; its history stays", run: () => archiveDialog.open() }
      ]
    }
    if (page === "board")
      return [
        back,
        { text: "BY STATE", short: "STATE", icon: "board", key: Shortcuts.chord("by-state"), group: "view", checked: board.group === "",
          tip: "the works by state alone  " + Shortcuts.label("by-state"), run: () => board.group = "" },
        { text: "BY AGENT", short: "AGENT", icon: "people", key: Shortcuts.chord("by-agent"), group: "view", checked: board.group === "agent",
          tip: "a lane per agent  " + Shortcuts.label("by-agent"), run: () => board.group = "agent" },
        { text: "BY PROJECT", short: "PROJECT", icon: "folder", key: Shortcuts.chord("by-project"), group: "view", checked: board.group === "project",
          tip: "a lane per project  " + Shortcuts.label("by-project"), run: () => board.group = "project" }
      ]
    return [back]
  }

  // The rarer actions of a conversation's page, as the masthead's ActionMenu
  // takes them, each with what it runs; those the page shows itself are not
  // repeated here.
  readonly property var more: {
    if (!inside)
      return []
    const items = []
    const add = (id, icon, text, run) => items.push({ id: id, icon: icon, text: text, run: run })
    if (page === "thread") {
      add("open-tree", "people", "OPEN IN TREE", () => view.openInTree(view.threadWork))
      add("log", "list", "ITS LOG", () => view.showLog(view.threadWork))
    }
    add("new", "plus", "NEW CONVERSATION", () => view.newConversation())
    return items
  }

  // The chords of the page that no command of its bar has: those of a work's
  // page, of a conversation's pages and its menu's, which a
  // field being written leaves to them. None is a bare key.
  readonly property var chords: {
    const chord = (id, run) => ({ key: Shortcuts.chord(id), run: run })
    if (page === "work")
      return [chord("reply", () => view.answer()), chord("open-tree", () => view.openInTree(view.workKey))]
    if (!inside)
      return []
    const all = [chord("reply", () => view.answer())]
    if (page === "chat" && Omunculus.unread.length > 0)
      all.push(chord("mark-read", () => view.readNote()))
    if (page === "thread")
      all.push(chord("open-tree", () => view.openInTree(view.threadWork)))
    return all
  }

  // The room a composer takes at the bottom of the page, which the toasts
  // stay above.
  readonly property real bottomRoom: page === "chat" ? mainComposer.height + gap
    : page === "thread" ? threadComposer.height + gap : 0

  // Whether the decision of a request or a new project is open over the page.
  readonly property bool dialogOpen: decision.visible || newProjectDialog.visible || duplicateDialog.visible || archiveDialog.visible

  function focusEntry() {
    if (page === "projects")
      projectsList.focusEntry()
    else if (page === "conversations")
      conversations.focusEntry()
    else if (page === "board")
      board.focusEntry()
    else if (page === "jobs")
      jobsList.focusEntry()
    else if (page === "job")
      jobPage.forceActiveFocus()
    else if (page === "job-form")
      jobForm.focusEntry()
    else if (page === "new")
      newPage.focusEntry()
    else if (page === "tree")
      treePage.forceActiveFocus()
    else if (page === "log")
      logPage.forceActiveFocus()
    else if (page === "cost")
      costPage.forceActiveFocus()
    else if (page === "artifacts")
      artifactsPage.forceActiveFocus()
    else if (page === "work")
      workPage.forceActiveFocus()
    else if (page === "thread")
      threadComposer.focusEntry()
    else if (Omunculus.unaddressed && Omunculus.addressable)
      chatRecipient.forceActiveFocus()
    else
      mainComposer.focusEntry()
  }

  focus: active
  onActiveChanged: {
    Omunculus.projects.watchRegistry(active)
    if (active)
      focusEntry()
  }
  Keys.onEscapePressed: back()
  onPageChanged: {
    if (page !== "log")
      logFilter = ""
    // The board opens on the level's works, every project's on the
    // registry's, the project's own on a project's; on the same level it
    // keeps what it was kept to.
    const kept = level === "registry" ? "" : Omunculus.project
    if (page === "board" && kept !== boardLevel) {
      board.project = kept
      boardLevel = kept
    }
    Qt.callLater(focusEntry)
  }
  // Once the first message makes the conversation, its chat takes the screen.
  Connections {
    target: Omunculus
    function onConversationIdChanged() {
      if (view.page === "new" && Omunculus.conversationId !== "")
        view.show("chat")
    }
  }
  Connections {
    target: Omunculus
    function onLoadedChanged() {
      if (Omunculus.loaded)
        Qt.callLater(view.focusEntry)
    }
    function onConversationIdChanged() {
      // The conversation's pages go with it.
      if (!view.open && view.ofConversation.includes(view.page))
        view.show("conversations")
      view.pickedNode = ""
      view.threadWork = ""
      if (view.events)
        view.events.picked = null
      Qt.callLater(view.focusEntry)
    }
  }

  // A conversation's head: its tabs.
  ColumnLayout {
    id: head
    anchors { left: parent.left; right: parent.right; top: parent.top }
    visible: view.inside
    spacing: view.gap

    // Before there is more than the chat, a lone tab gives no choice. On one
    // line: without their digits under 420 px, and scrolling sideways when
    // they still do not fit.
    RowLayout {
      Layout.fillWidth: true
      visible: view.pages.length > 1
      spacing: Theme.space.section

      Flickable {
        id: tabStrip
        Layout.fillWidth: true
        Layout.preferredHeight: tabRow.height
        visible: view.pages.length > 1
        contentWidth: tabRow.width
        contentHeight: tabRow.height
        clip: true
        flickableDirection: Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds
        // Brings a tab, at `left` and `size` wide, into view.
        function reveal(left, size) {
          if (left < contentX)
            contentX = left
          else if (left + size > contentX + width)
            contentX = left + size - width
        }
        Row {
          id: tabRow
          spacing: Theme.space.section
          Repeater {
            model: view.inside ? view.pages : []
            delegate: Tab {
              required property string modelData
              required property int index
              label: modelData
              digit: Breakpoints.tight(view.width) ? "" : String(index + 1).padStart(2, "0")
              current: view.tabIndex === index
              // The log says when a work failed.
              alert: modelData === "log" && !!Omunculus.progress && Omunculus.progress.state === "failed"
              onChosen: view.choose(index)
              onCurrentChanged: if (current) tabStrip.reveal(x, width)
            }
          }
        }
      }
    }
  }

  // The page on screen, under the head while there is one.
  Item {
    id: body
    anchors { left: parent.left; right: parent.right; bottom: parent.bottom; top: head.visible ? head.bottom : parent.top; topMargin: head.visible ? view.gap : 0 }

    Stage {
      anchors.fill: parent
      shown: view.page === "projects"

      ProjectsView {
        id: projectsList
        anchors.fill: parent
        active: parent.shown && view.active
        focus: view.page === "projects"
        onOpened: place => view.openProject(place)
        onLeave: view.back()
      }
    }

    Stage {
      anchors.fill: parent
      shown: view.page === "conversations"

      HistoryView {
        id: conversations
        anchors.fill: parent
        active: parent.shown && view.active
        focus: view.page === "conversations"
        onOpened: (id, at) => view.openConversation(id, at)
        onLeave: view.back()
      }
    }

    Stage {
      anchors.fill: parent
      shown: view.page === "chat"
      // The composer takes the keyboard once the chat can show it.
      onVisibleChanged: if (visible) Qt.callLater(view.focusEntry)

      Item {
        id: chat
        anchors.fill: parent
        ColumnLayout {
          anchors.fill: parent
          spacing: view.gap

          TimelineView {
            id: timeline
            Layout.fillWidth: true
            Layout.fillHeight: true
            emptyText: Omunculus.agent ? "WITH " + Omunculus.agent.toUpperCase() : ""
            onOpenWork: work => view.openThread(work)
            onOpenLog: work => view.showLog(work)
          }

          // Whom the message goes to; an empty conversation may still be
          // addressed to another agent.
          Recipient {
            id: chatRecipient
            to: Omunculus.addressable ? "" : Omunculus.agent
            visible: Omunculus.addressable || to !== ""
            Layout.fillWidth: true
            onPicked: mainComposer.focusEntry()
          }

          Composer {
            id: mainComposer
            app: Omunculus.talk
            Layout.fillWidth: true
            onJobWanted: message => view.newJob(message, Omunculus.conversationId)
          }
        }
      }
    }

    // A work as a scope: the agents down to it, its branch with the runs and
    // notes of its works, and the composer, which writes to the same agent as
    // the chat. WHOLE CONVERSATION goes back to the chat.
    Stage {
      anchors.fill: parent
      shown: view.page === "thread"

      ColumnLayout {
        anchors.fill: parent
        spacing: view.gap

        ScopeBar {
          readonly property var works: view.trailOf(view.threadWork)
          Layout.fillWidth: true
          trail: [{ agent: Omunculus.agent || Omunculus.lastAgent, tone: Omunculus.toneOf(Omunculus.agent || Omunculus.lastAgent) }]
            .concat(works.map(work => ({ agent: Omunculus.agentOf(work), tone: Omunculus.toneOf(Omunculus.agentOf(work)) })))
          level: works.length
          onWholeWanted: view.wholeConversation()
        }

        TimelineView {
          Layout.fillWidth: true
          Layout.fillHeight: true
          scope: view.threadWork
          emptyText: "NOTHING SAID HERE YET"
          onOpenWork: work => view.openThread(work)
          onOpenLog: work => view.showLog(work)
        }

        Recipient {
          to: threadComposer.addressee
          visible: to !== ""
          Layout.fillWidth: true
        }

        Composer {
          id: threadComposer
          app: Omunculus.talk
          Layout.fillWidth: true
          onJobWanted: message => view.newJob(message, Omunculus.conversationId)
        }
      }
    }

    // The first message of a new conversation, to whom TO says.
    Stage {
      anchors.fill: parent
      shown: view.page === "new"

      ColumnLayout {
        id: newPage
        anchors.fill: parent
        spacing: view.gap

        function focusEntry() {
          if (Omunculus.unaddressed)
            newRecipient.forceActiveFocus()
          else
            newComposer.focusEntry()
        }

        Label {
          Layout.fillWidth: true
          text: Omunculus.agent !== "" ? "Say what you need; it goes to " + Omunculus.agent + "." : Omunculus.startAgent !== "" ? "Say what you need; it goes to " + Omunculus.startAgent + " unless you choose another." : "Say what you need, and choose who gets it."
          color: Theme.foreground
          font.pixelSize: Theme.type.cardBody.size
          wrapMode: Text.Wrap
        }
        Recipient {
          id: newRecipient
          Layout.fillWidth: true
          onPicked: newComposer.focusEntry()
        }
        Composer {
          id: newComposer
          app: Omunculus.talk
          Layout.fillWidth: true
          starting: true
          onJobWanted: message => view.newJob(message, "")
        }
        Item { Layout.fillHeight: true }
      }
    }

    // The tree, the log and the cost are loaded while on screen.
    Stage {
      id: treeStage
      anchors.fill: parent
      shown: view.page === "tree"

      Loader {
        id: treePage
        anchors.fill: parent
        active: treeStage.shown || treeStage.visible
        focus: view.page === "tree"
        sourceComponent: TreePage {
          onLeave: view.back()
          onOpenLog: work => view.showLog(work)
          onOpenThread: work => view.openThread(work)
          onOpenCost: { view.remember(); view.show("cost") }
        }
      }
      // The work picked is kept here, so it outlives the page.
      Connections {
        target: view.tree
        function onPickedChanged() { view.pickedNode = view.tree.picked }
      }
      // A tree going away keeps its values, so nothing is written back from it.
      Binding {
        target: view.tree
        property: "picked"
        value: view.pickedNode
        when: view.tree !== null
        restoreMode: Binding.RestoreNone
      }
    }

    Stage {
      id: logStage
      anchors.fill: parent
      shown: view.page === "log"

      Loader {
        id: logPage
        anchors.fill: parent
        active: logStage.shown || logStage.visible
        focus: view.page === "log"
        sourceComponent: LogView {
          filter: view.logFilter
          onLeave: view.back()
        }
      }
    }

    Stage {
      id: costStage
      anchors.fill: parent
      shown: view.page === "cost"

      Loader {
        id: costPage
        anchors.fill: parent
        active: costStage.shown || costStage.visible
        focus: view.page === "cost"
        sourceComponent: CostView {
          app: Omunculus.talk
          onLeave: view.back()
        }
      }
    }

    Stage {
      id: artifactsStage
      anchors.fill: parent
      shown: view.page === "artifacts"

      Loader {
        id: artifactsPage
        anchors.fill: parent
        active: artifactsStage.shown || artifactsStage.visible
        focus: view.page === "artifacts"
        sourceComponent: ArtifactsView {
          app: Omunculus.talk
          shown: artifactsStage.shown
          onLeave: view.back()
        }
      }
    }

    Stage {
      anchors.fill: parent
      shown: view.page === "board"

      BoardView {
        id: board
        anchors.fill: parent
        focus: view.page === "board"
        onLeave: view.back()
        onOpened: work => view.showWork(work)
      }

    }

    Stage {
      anchors.fill: parent
      shown: view.page === "jobs"

      JobsView {
        id: jobsList
        anchors.fill: parent
        active: parent.shown && view.active
        focus: view.page === "jobs"
        onOpened: job => view.showJob(job)
        onNewWanted: view.newJob("", "")
        onLeave: view.back()
      }
    }

    Stage {
      anchors.fill: parent
      shown: view.page === "job"

      JobView {
        id: jobPage
        anchors.fill: parent
        active: parent.shown && view.active
        focus: view.page === "job"
        key: view.jobKey
        onOpenConversation: id => view.openConversation(id)
        onLeave: view.back()
      }
    }

    Stage {
      anchors.fill: parent
      shown: view.page === "job-form"

      JobForm {
        id: jobForm
        anchors.fill: parent
        focus: view.page === "job-form"
        onDone: name => view.jobSaved(name)
        onCancelled: view.back()
      }
    }

    Stage {
      anchors.fill: parent
      shown: view.page === "work"

      WorkView {
        id: workPage
        anchors.fill: parent
        focus: view.page === "work"
        key: view.workKey
        onLeave: view.back()
        onPicked: key => view.showOther(key)
        onAnswer: id => decision.show(id, false)
        onOpenTree: view.openInTree(view.workKey)
      }
    }
  }

  RequestDialog { id: decision }

  DuplicateJobDialog {
    id: duplicateDialog
    function show(name) {
      source = name
      open()
    }
    onCopied: name => {
      Omunculus.tell("copied as the draft " + name, false)
      view.go("jobs")
    }
  }

  ConfirmDialog {
    id: archiveDialog
    title: "archive " + view.jobKey
    question: "Archive this job? It stops firing and leaves the list; its history stays, and its name is free again."
    confirmText: "ARCHIVE"
    confirmIcon: "trash"
    onConfirmed: view.jobAct("archive", "archived")
  }

  // Once a project is registered, the projects are read again and its row
  // is picked.
  NewProjectDialog {
    id: newProjectDialog
    client: Omunculus.client
    onRegistered: id => {
      Omunculus.projects.loadProjects()
      projectsList.selected = id
    }
  }
}
