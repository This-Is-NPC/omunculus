pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../client/Progress.js" as Progress
import "../client/Pending.js" as Pending
import "../client/Tree.js" as Tree
import "../client/ThreadRows.js" as ThreadRows
import "../client/Time.js" as Time
import "../ui/focus.js" as Focus
import "../ui"

// ThreadView is the chat: the conversation as a lineage stream, the rows of
// Tree.stream. What you and the agent you write to said come first, in time
// order; each work handed down hangs under them as a level of the hierarchy
// (LineageRow), with the stages of its workflow (StagePath), the requests it
// made (RequestDecision, TeamRow, attached by a connector from their level and
// answered in place), and what it handed down: a work, finished works folded
// into one line, or works that ran at once as lanes (ForkBlock). A chevron
// folds or unfolds a level; its arrow opens the work as a scope of its own:
// `scope` set to a work, the view shows only that branch, and in it each work's
// own thread, its runs with their tool calls and the notes its agents left.
// Like a chat, it sits on the bottom and grows upwards, and it follows new
// entries unless you scrolled up to read; then a pill counts what arrived out
// of view and leads back to it. A turn streaming taller than the view is held
// by its top, so its first words stay readable. The conversation opens, above
// its first entry, on a mark that says where it starts. From the keyboard, Tab
// reaches it on the newest row: up/down and PgUp/PgDn move, Home goes to the
// first and End back to the newest, and Tab moves into the tools of the row it
// is on. While an agent works, a live line at its end says who, from the agent
// you wrote to down to the one at work, what that one does, in a plain verb,
// and for how long, unless that agent's own turn streams here and says it.
Item {
  id: root

  // What it reads from the app: what ThreadRow and its views read, and
  // agent, lastAgent, acted(), appended, edited, lastEventAt, loaded,
  // progress, replaying, requests, runs, tick, thread(), threadOf(), works.
  required property var app
  // Who the person is, {issuer, subject}.
  property var me: null
  // When the conversation began (an ISO stamp), for the line that opens it;
  // none leaves it out.
  property string startedAt: ""
  // Whether the work lines draw a work's rounds lighter than its work items.
  property bool lightRounds: false
  // Whether a day marker stands before the first line of each day.
  property bool days: false
  // Whether the arrow of a work opens its own thread under it, in place,
  // rather than asking for the work as a scope (`openWork`).
  property bool inPlace: false
  // How a request between agents is drawn (see ThreadRow); none leaves it out.
  property Component exchange: null
  // Whether exchanges between agents are shown; default off in the chat. A
  // hidden exchange leaves no row behind, so navigation never lands on one.
  property bool showExchanges: exchange !== null

  // The work the view is kept to: "" for the whole conversation, whose words
  // come first, or a work, whose branch alone shows.
  property string scope: ""
  property string emptyText: ""
  // Whether requests show where they were made; beside the map they show on
  // the node that asked instead.
  property bool requestsShown: true
  // Whether this is the whole conversation, the dialogue.
  readonly property bool dialogue: scope === ""
  // The thread of the scope's own work, whose entries the live line reads.
  readonly property string thread: dialogue ? "" : app.threadOf(scope)
  readonly property ListModel model: app.thread(thread)
  // Counts the entries added or removed in any thread, and every change to
  // them, a turn streaming included.
  readonly property int revision: app.appended
  readonly property int changes: app.appended + app.edited
  // Folds and unfolds the person made, row key -> bool: a work's, "fold:<work>".
  property var opened: ({})
  // The works whose own thread the person opened in place (`inPlace`), work -> bool.
  property var inside: ({})
  // Each work's kind by id, while `lightRounds`.
  property var kinds: ({})
  // The rows, from Tree.stream, and the same by key.
  property var stream: []
  property var rowMap: ({})

  // How many rows lie below the view: the ones the NEW pill counts. A row
  // that draws nothing, an empty turn, is not news, and a thread that fits has
  // none.
  readonly property int below: {
    if (changes < 0 || timeline.contentHeight < 0 || timeline.contentHeight + timeline.edge <= timeline.height)
      return 0
    const last = timeline.indexAt(1, timeline.contentY + timeline.height - 2)
    let count = 0
    for (let row = last < 0 ? timeline.count : last + 1; row < timeline.count; row++) {
      const entry = timeline.itemAtIndex(row)
      if (!entry || entry.drawn)
        count++
    }
    return count
  }
  // The key of the streaming turn whose top the view holds, and of the one
  // you jumped to the end of, which it does not hold.
  property string held: ""
  property string released: ""
  // A work is wanted as a scope of its own.
  signal openWork(string work)
  // The log of a work is wanted ("" for the conversation's own).
  signal openLog(string work)

  // Builds the rows again, once however much changed at once.
  function refresh() {
    const flat = app.progress ? app.progress.flat : []
    const counts = {}
    for (const node of flat) {
      const key = app.threadOf(node.work)
      counts[node.work] = key !== "" ? app.thread(key).count : 0
    }
    const said = work => app.threadOf(work) === "" ? [] : Tree.spoken(app.thread(app.threadOf(work)))
    let built = Tree.stream({
      progress: app.progress, scope: scope, opened: opened, me: me, counts: counts, pause: pause,
      requests: requestsShown ? app.requests : [],
      dialogue: dialogue ? Tree.spoken(app.thread("")) : [],
      details: said
    })
    if (dialogue && inPlace)
      built = ThreadRows.expand(built, inside, said)
    // Exchanges hidden are not rows at all: nothing to land on from the
    // keyboard, no gap in the stream.
    built = ThreadRows.exchanges(built, showExchanges)
    if (dialogue && days)
      built = ThreadRows.days(built, Date.now())
    stream = built
    if (lightRounds)
      kinds = ThreadRows.kinds(app.works, app.runs)
    const map = {}
    for (const row of stream)
      map[row.key] = row
    rowMap = map
    for (const edit of Tree.edits(rows, stream.map(row => row.key))) {
      if (edit.kind === "move")
        rows.move(edit.from, edit.to, 1)
      else if (edit.kind === "insert")
        rows.insert(edit.at, { key: stream[edit.at].key, kind: stream[edit.at].kind, fresh: app.loaded && !app.replaying })
      else
        rows.remove(edit.at, edit.count)
    }
    syncLayout()
  }
  // Builds once however much changed at once; goes with the view.
  function later() { rebuild.restart() }
  function syncLayout() { layoutSync.restart() }
  Timer { id: rebuild; interval: 0; onTriggered: root.refresh() }
  Timer { id: layoutSync; interval: 0; onTriggered: timeline.recheck() }

  ListModel { id: rows }

  Component.onCompleted: refresh()
  onScopeChanged: reset()
  onOpenedChanged: later()
  onInsideChanged: later()
  onMeChanged: later()
  onRequestsShownChanged: later()
  onShowExchangesChanged: later()
  onExchangeChanged: later()
  onVisibleChanged: if (visible) syncLayout()
  onHeightChanged: if (height > 0) syncLayout()
  Connections {
    target: root.app
    function onProgressChanged() { root.later() }
    function onRequestsChanged() { root.later() }
    function onAppendedChanged() { root.later() }
    function onEditedChanged() { root.syncLayout() }
    function onCleared() { root.forget() }
    function onReplayed() { root.refresh(); root.syncLayout() }
    // What the person sends or answers is seen at once, never as news.
    function onActed() { root.jump() }
  }

  // Starts the rows again, on the end.
  function reset() {
    rows.clear()
    timeline.following = true
    held = ""
    released = ""
    refresh()
  }
  // Forgets the folds too, for another conversation.
  function forget() {
    opened = ({})
    inside = ({})
    reset()
  }

  // Folds or unfolds a level; a fold unfolds into its works.
  function toggle(key, now) {
    opened = Tree.toggled(opened, key, now)
  }
  // Opens or closes the thread of a work, in place.
  function look(work) {
    inside = Tree.toggled(inside, work, !inside[work])
  }
  // A work's line or a lane was chosen: a fork's lane opens its work, a work
  // folds what it handed down, or opens its own thread when it handed down none.
  function choose(row, work) {
    if (row.kind === "fork")
      openWork(work)
    else if (row.kind === "work" && row.kids > 0)
      toggle(work, !row.open)
    else if (row.kind === "work" && inPlace)
      look(work)
  }
  // The arrow of a work: its own thread in place, else the work as a scope.
  function enter(row, work) {
    if (inPlace && row.kind === "work" && dialogue)
      look(work)
    else
      openWork(work)
  }

  // The row of the view showing `key`: a row's own key, a request's id or an
  // entry's key; -1 for none.
  function rowOf(key) {
    for (let row = 0; row < rows.count; row++) {
      const shown = stream[row]
      if (shown.key === key || shown.id === key || (shown.kind === "entry" && app.thread(shown.thread).get(shown.index).key === key))
        return row
    }
    return -1
  }

  // Brings the row of `key` into view, and stops following the end unless the
  // keyboard is inside a row, where the view stays as it is kept. A row that
  // takes the keyboard, or is taller than most of the view, starts at its top,
  // so a form shows its first questions.
  function reveal(key, top = false) {
    const row = rowOf(key)
    if (row < 0)
      return
    if (!inEntry)
      timeline.following = false
    // A row added while the view was hidden has no item until it lays out.
    timeline.forceLayout()
    timeline.syncHeight()
    const entry = timeline.itemAtIndex(row)
    timeline.positionViewAtIndex(row, top || (entry && entry.height > timeline.height * 0.6) ? ListView.Beginning : ListView.Center)
  }

  // Brings the oldest request waiting on you into view and puts the keyboard
  // in it; false when none waits.
  function showAsk() {
    const first = Pending.queue(app.requests, me)[0]
    const row = first ? rowOf(first.id) : -1
    if (row < 0)
      return false
    reveal(first.id, true)
    Qt.callLater(() => {
      const entry = timeline.itemAtIndex(row)
      if (entry && entry.content && entry.content.focusFirst)
        entry.content.focusFirst()
    })
    return true
  }

  // The key of the newest note a work's agent left in the dialogue, or "".
  readonly property string newestNote: {
    if (revision < 0)
      return ""
    for (let row = stream.length - 1; row >= 0; row--) {
      if (stream[row].kind === "entry" && stream[row].role === "note" && stream[row].thread === "")
        return stream[row].key
    }
    return ""
  }
  // Whether the conversation's work is done: its closing note shows whole.
  readonly property bool finished: !!app.progress && app.progress.state === "done"
  // Goes to the end and follows it again, past a turn still streaming.
  function jump() {
    const newest = timeline.count > 0 ? timeline.itemAtIndex(timeline.count - 1) : null
    root.released = newest && newest.streaming ? newest.key : ""
    root.held = ""
    timeline.following = true
    if (timeline.currentIndex >= 0)
      timeline.currentIndex = timeline.count - 1
    timeline.positionViewAtEnd()
  }

  // Who works for this thread, as {chain, agent, doing, since, round}
  // (Progress.live); null when no one does, or while that agent's own turn
  // streams here and shows it. In the dialogue it is whoever works, down the
  // team, at every width.
  readonly property var working: changes < 0 ? null : Progress.working(app.progress, scope, app.agent || app.lastAgent, model)

  // The keyboard is inside a row, in a form being written, not on the list.
  readonly property bool inEntry: !timeline.activeFocus && Focus.within(Window.activeFocusItem, timeline.contentItem)

  // The keyboard is on the timeline or in the row it is on.
  readonly property bool keyboard: timeline.activeFocus || (timeline.currentItem !== null && Focus.within(Window.activeFocusItem, timeline.currentItem))

  // Seconds of silence after which a working team is said to have no news.
  readonly property int quiet: 600

  // Seconds of silence after which a speaker's next line starts a new turn.
  readonly property int pause: 120

  implicitHeight: timeline.contentSpan + timeline.edge

  ListView {
    id: timeline

    property bool following: true
    // Deferred copy of contentHeight so resizing the ListView (which refills
    // delegates and updates contentHeight synchronously) never re-enters the
    // `height` or `scrolls` bindings.
    property real contentSpan: 0
    function syncHeight() {
      const next = Math.max(0, contentHeight)
      if (contentSpan !== next)
        contentSpan = next
    }

    // Re-lays out delegates after live streaming edits or visibility changes
    // so a turn transitioning from empty to non-empty immediately takes
    // positive height and updates contentSpan.
    function recheck() {
      if (count > 0)
        forceLayout()
      syncHeight()
      if (following)
        follow()
    }

    // Keeps the newest row in view: its end, or the top of a turn streaming
    // taller than the view.
    function follow() {
      syncHeight()
      if (!following)
        return
      const last = count - 1
      const entry = itemAtIndex(last)
      if (entry && entry.streaming && entry.key !== root.released && entry.height > root.height - topMargin - bottomMargin)
        root.held = entry.key
      const heldRow = root.held !== "" ? root.rowOf(root.held) : -1
      // A held row that fits shows whole, its bottom with it.
      const held = heldRow >= 0 ? itemAtIndex(heldRow) : null
      if (heldRow >= 0 && !(held && held.height <= root.height - topMargin - bottomMargin)) {
        positionViewAtIndex(heldRow, ListView.Beginning)
        // The row before it shows whole above it, never cut by the view.
        const before = heldRow > 0 ? itemAtIndex(heldRow - 1) : null
        if (before)
          contentY = Math.max(originY - topMargin, contentY - before.height)
      } else
        positionViewAtEnd()
    }

    anchors { left: parent.left; right: parent.right; bottom: parent.bottom; bottomMargin: newerBand }
    height: Math.max(0, Math.min(root.height - earlierBand - newerBand, contentSpan + edge))
    clip: true
    // A row's outline never lies on the clip's edge, where a fractional scale
    // would cut it. Once the thread outgrows the view, each end has a band for
    // a pill, so a pill never covers a row; the band does not follow the
    // pill, whose count follows the view.
    readonly property bool scrolls: root.height > 0 && contentSpan + edge > Math.min(root.height, Window.height / 2)
    // The two pixels of a row's outline, one at each end.
    readonly property int edge: 2
    // The bands above and below the view hold the pills, so none covers a line.
    readonly property real earlierBand: scrolls ? earlier.height + Theme.space.gap + Theme.space.gap : 0
    readonly property real newerBand: scrolls ? newer.anchors.bottomMargin + newer.height + Theme.space.gap : 0
    topMargin: edge / 2
    bottomMargin: edge / 2
    spacing: 0
    model: rows
    header: root.dialogue ? startMark : null
    footer: workingRow
    // Only the person's own scrolling ends it, and the end is within a row:
    // the live row under the rows changes height as work goes on.
    onMovementEnded: following = contentHeight - (contentY + height) < Theme.size.control
    onContentHeightChanged: {
      Qt.callLater(syncHeight)
      if (following)
        Qt.callLater(follow)
    }
    onCountChanged: if (following) Qt.callLater(follow)
    Component.onCompleted: Qt.callLater(syncHeight)

    // No row is current until the keyboard comes, so nothing pulls the view.
    currentIndex: -1
    activeFocusOnTab: true
    keyNavigationEnabled: true
    // Only the list itself taking the keyboard picks a row: a field inside
    // a row also makes the list's activeFocus true, and making a row
    // current would take the keyboard from that field.
    onActiveFocusChanged: if (activeFocus && Window.activeFocusItem === timeline && (currentIndex < 0 || currentIndex >= count)) currentIndex = count - 1
    onCurrentIndexChanged: if (!root.inEntry && currentIndex >= 0) following = currentIndex === count - 1
    // Rows beyond the view are kept for two views each way, so a form
    // scrolled away from while written in is not rebuilt.
    cacheBuffer: Window.height * 2
    Keys.onPressed: event => {
      const page = { [Qt.Key_PageDown]: 5, [Qt.Key_PageUp]: -5 }[event.key]
      if (page !== undefined)
        currentIndex = Math.max(0, Math.min(count - 1, currentIndex + page))
      else if (event.key === Qt.Key_Home)
        currentIndex = 0
      else if (event.key === Qt.Key_End)
        root.jump()
      else
        return
      event.accepted = true
    }

    // Removed rows fade; what they leave behind closes up instead of jumping.
    remove: Transition {
      NumberAnimation { property: "opacity"; to: 0; duration: 140 }
    }
    displaced: Transition {
      NumberAnimation { property: "y"; duration: 180; easing.type: Easing.OutCubic }
    }

    delegate: ThreadRow {
      id: entry
      app: root.app
      rowMap: root.rowMap
      changes: root.changes
      scope: root.scope
      kinds: root.kinds
      resultKey: root.finished ? root.newestNote : ""
      selected: ListView.isCurrentItem && root.keyboard
      exchange: root.exchange
      showExchanges: root.showExchanges
      onToggled: (key, open) => root.toggle(key, open)
      onChosen: work => root.choose(entry.row, work)
      onOpened: work => root.enter(entry.row, work)
      onLogged: work => root.openLog(work)
    }
  }

  // The start of the dialogue, as the first thing in it once the view is
  // scrolled up to it.
  Component {
    id: startMark
    Item {
      readonly property string began: root.startedAt !== "" ? Time.began(root.startedAt, Date.now()) : ""
      width: timeline.width
      height: timeline.count > 0 ? mark.implicitHeight + Theme.space.gap : 0
      visible: timeline.count > 0
      Kicker {
        id: mark
        width: parent.width
        // Short where the line would not fit.
        text: (width < 460 ? "Started" : "Start of the conversation") + (began !== "" ? Theme.type.meta.separator + began : "")
      }
    }
  }

  // The live line: who works for the thread, the one at work last, in its
  // tone, with its clock; what it does under them; a long silence after it.
  Component {
    id: workingRow
    Item {
      readonly property var at: root.working
      readonly property real silence: root.app.lastEventAt > 0 ? root.app.tick - root.app.lastEventAt : 0
      width: timeline.width
      height: at ? line.y + line.implicitHeight : 0
      visible: at !== null
      LogLine {
        id: line
        app: root.app
        y: Theme.space.inset
        width: parent.width
        live: true
        tone: parent.at ? root.app.toneOf(parent.at.agent) : Theme.dim
        names: parent.at ? parent.at.chain.concat([parent.at.agent]) : []
        text: parent.at ? "working" + (parent.at.since !== null ? " " + Progress.clock(root.app.tick - parent.at.since) : "") + (parent.at.round > 1 ? " · round " + parent.at.round : "") : ""
        detail: parent.at ? Progress.lively(parent.at.doing, parent.at.since, root.app.tick) + (parent.silence > root.quiet ? " · no news for " + Progress.duration(parent.silence) : "") : ""
      }
    }
  }

  // The entries above the view: an opened conversation lands at its end, and
  // this says that the history goes on above, and leads to its start.
  NewPill {
    id: earlier
    anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: Theme.space.gap }
    above: true
    neutral: true
    word: "EARLIER"
    tip: "Show the start of the conversation"
    count: root.revision < 0 || timeline.contentY <= timeline.originY + 4 ? 0 : Math.max(0, timeline.indexAt(1, timeline.contentY + 2))
    onClicked: {
      timeline.following = false
      timeline.positionViewAtBeginning()
    }
  }

  NewPill {
    id: newer
    anchors {
      horizontalCenter: parent.horizontalCenter
      bottom: parent.bottom
      bottomMargin: Theme.space.gap
    }
    count: root.below
    onClicked: root.jump()
  }

  Label {
    anchors.centerIn: parent
    visible: timeline.count === 0
    text: root.emptyText
    color: Theme.dim
    font.pixelSize: Theme.type.meta.size
    font.letterSpacing: Theme.type.meta.tracking
  }
}
