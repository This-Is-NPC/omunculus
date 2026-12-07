pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../client/Jobs.js" as Jobs
import "../ui/Breakpoints.js" as Breakpoints
import "../ui"

// Composer is where you write: in the main thread, to the root agent; in a
// work, to that work's agent, or a note its agents read without a new run,
// which Enter leaves while the box is noting. Over the box, the files the
// message carries; the clip in the box picks more, and a note carries none.
// It has no options of a request: those are answered on their cards in the chat.
// In the main thread, the words not sent are kept for the conversation
// they were written in, and come back when it is open again.
// SEND keeps its caption over the trace while the agent you write to is
// working, says so on hover, and still sends; the agents below it never
// hold it. It is dim while the box is empty. Input stays intact until the
// server accepts the message so unsent draft text is preserved on failure.
// Typing `/` at the start offers `/workflow` and `/job` completions; typing `@`
// offers `@agent` completions. While `streaming` is true, STOP emits
// `stopRequested()`. Under 420 px of its own width its buttons show their icons
// only.
ColumnLayout {
  id: composer

  // What it reads from the app: agent, busy(work), composerDrafts, conversationId, note(), send(), unaddressed, work(id).
  required property var app

  property bool compact: Breakpoints.tight(width)
  // The work written to, or "" for the main thread.
  property string work: ""
  // The title of the focused work, shown when the composer targets iteration on it.
  property string focusTitle: ""
  // Whether this is the first message of a new conversation, whose words are
  // kept by no conversation yet.
  property bool starting: false

  // Optional completion sources, streaming indicator, and custom draft key.
  property var workflows: []
  property var agents: []
  property bool streaming: !!(composer.app && composer.app.streaming)
  property string draftKey: ""

  property alias text: entry.text
  property alias attachments: files.paths

  signal focusRestore()
  signal stopRequested()
  signal submitted(string text)

  // The work this composer targets: the explicit work, else the app's focused work.
  readonly property string effectiveWork: work !== "" ? work : (typeof composer.app.focusedWork === "string" ? composer.app.focusedWork : "")
  // Whether the agent written to has a run open: the front agent's own,
  // in the main thread; the work's own in a work.
  readonly property bool busy: effectiveWork === "" ? composer.app.busy("") : composer.app.busy(effectiveWork)
  // The agent written to, "" when none is known yet.
  readonly property string addressee: effectiveWork === "" ? composer.app.agent : (composer.app.work(effectiveWork) || {}).assignee || ""
  // Whether the message has no agent to go to yet.
  readonly property bool unaddressed: effectiveWork === "" && composer.app.unaddressed
  readonly property bool focusActive: effectiveWork !== ""
  readonly property string focusLabel: {
    if (effectiveWork === "")
      return ""
    if (focusTitle !== "")
      return focusTitle
    const known = composer.app.work(effectiveWork)
    return known && known.title ? known.title : effectiveWork
  }
  readonly property string effectiveDraftKey: draftKey !== "" ? draftKey
    : (composer.effectiveWork === "" && !composer.starting && composer.app && composer.app.conversationId ? composer.app.conversationId : "")
  // Whether the box holds nothing to send.
  readonly property bool empty: entry.text.trim() === ""
  // Whether a message is on its way to the server.
  property bool sending: false

  // Whether Enter leaves a note rather than sends; once a note is left, or
  // on Esc, the box writes to the agent again.
  property bool noting: false

  // Autocomplete candidates for `/workflow` (plus `/job`) and `@agent`.
  readonly property var effectiveWorkflows: workflows && workflows.length > 0 ? workflows
    : (composer.app && composer.app.setup && Array.isArray(composer.app.setup.workflows) ? composer.app.setup.workflows : [])
  readonly property var effectiveAgents: agents && agents.length > 0 ? agents
    : (composer.app && composer.app.setup && Array.isArray(composer.app.setup.agents) ? composer.app.setup.agents : [])
  readonly property var completionMatch: {
    if (composer.noting || composer.sending)
      return null
    const raw = entry.text
    const wf = /^\/([A-Za-z0-9_.-]*)$/.exec(raw)
    if (wf)
      return { mode: "workflow", query: wf[1] }
    const ag = /(?:^|\s)@([A-Za-z0-9_.-]*)$/.exec(raw)
    if (ag)
      return { mode: "agent", query: ag[1] }
    return null
  }
  readonly property var completions: {
    const match = completionMatch
    if (!match)
      return []
    const q = match.query.toLowerCase()
    const list = []
    if (match.mode === "workflow") {
      list.push({ kind: "command", name: "job", label: "/job", detail: "schedule a recurring job" })
      const seen = { job: true }
      for (const wf of effectiveWorkflows) {
        const name = typeof wf === "string" ? wf : (wf && wf.name ? String(wf.name) : "")
        if (!name || seen[name])
          continue
        seen[name] = true
        const detail = wf && typeof wf === "object"
          ? (wf.description || (Array.isArray(wf.steps) && wf.steps.length > 0 ? wf.steps.map(s => s.name || s).join(" -> ") : "workflow"))
          : "workflow"
        list.push({ kind: "workflow", name: name, label: "/" + name, detail: String(detail) })
      }
    } else {
      const seen = {}
      for (const ag of effectiveAgents) {
        const name = typeof ag === "string" ? ag : (ag && ag.name ? String(ag.name) : "")
        if (!name || seen[name])
          continue
        seen[name] = true
        const detail = ag && typeof ag === "object" ? (ag.role || ag.model || "agent") : "agent"
        list.push({ kind: "agent", name: name, label: "@" + name, detail: String(detail) })
      }
    }
    return list
      .filter(item => q === "" || item.name.toLowerCase().includes(q))
      .sort((a, b) => {
        const aStarts = a.name.toLowerCase().startsWith(q) ? 0 : 1
        const bStarts = b.name.toLowerCase().startsWith(q) ? 0 : 1
        return aStarts - bStarts || a.name.localeCompare(b.name)
      })
      .slice(0, 6)
  }
  property int completionIndex: 0
  property bool completionDismissed: false
  readonly property bool completionsOpen: !completionDismissed && completions.length > 0

  onCompletionsChanged: {
    if (completionIndex >= completions.length)
      completionIndex = 0
  }

  spacing: Theme.space.tight

  function restoreDraft() {
    if (composer.sending)
      return
    if (effectiveDraftKey !== "" && composer.app && composer.app.composerDrafts)
      entry.text = composer.app.composerDrafts[effectiveDraftKey] || ""
  }

  onEffectiveDraftKeyChanged: restoreDraft()

  // A message on its way is not in the box, whatever opens.
  Connections {
    target: composer.app
    enabled: composer.draftKey === "" && composer.effectiveWork === "" && !composer.starting
    function onConversationIdChanged() {
      composer.restoreDraft()
    }
  }

  // The person asked for the form of a new job, with these words in it.
  signal jobWanted(string message)

  // Put the keyboard in the box; in a work, `note` makes Enter leave a note.
  function focusEntry(note) {
    noting = !!note && effectiveWork !== ""
    entry.forceActiveFocus()
  }

  // The text typed, trimmed; the box is emptied once there is any.
  function take() {
    const value = entry.text.trim()
    if (value)
      entry.clear()
    return value
  }

  function acceptCompletion(item) {
    if (!item || !completionMatch)
      return
    if (completionMatch.mode === "workflow")
      entry.text = "/" + item.name + " "
    else
      entry.text = entry.text.replace(/@([A-Za-z0-9_.-]*)$/, "@" + item.name + " ")
    completionDismissed = true
    entry.focusBox()
  }

  function submit() {
    // `/job` opens the form of a new job with the words after it: a way to the
    // form, not a message and not a second way to make a job.
    const job = Jobs.command(entry.text)
    if (job !== null) {
      entry.clear()
      composer.jobWanted(job)
      return
    }
    const value = entry.text.trim()
    if (!value || composer.sending || composer.unaddressed)
      return
    const picked = files.paths.slice()
    const key = composer.effectiveDraftKey
    composer.sending = true
    composer.app.send(value, composer.effectiveWork, picked, () => {
      entry.clear()
      files.paths = []
      if (key !== "" && composer.app && composer.app.composerDrafts)
        delete composer.app.composerDrafts[key]
      composer.sending = false
      composer.submitted(value)
    }, () => {
      // Refused: keep the unsent draft text and files intact for retry.
      composer.sending = false
      entry.focusBox()
    })
  }

  function note() {
    const value = take()
    if (!value)
      return
    composer.app.note(value, composer.effectiveWork)
    noting = false
  }

  RowLayout {
    Layout.fillWidth: true
    visible: composer.focusActive
    spacing: Theme.space.gap

    Label {
      Layout.fillWidth: true
      Layout.minimumWidth: 0
      elide: Text.ElideRight
      text: "Iterating on: " + composer.focusLabel
      color: Theme.dim
      font.pixelSize: Theme.type.log.size
    }
    Chip {
      text: composer.compact ? "All" : "Show chat"
      tip: "Show the whole chat again"
      onClicked: {
        if (composer.app.clearFocusWork)
          composer.app.clearFocusWork()
        composer.focusRestore()
      }
    }
  }

  FilePicker {
    id: files
    Layout.fillWidth: true
    Layout.minimumWidth: 0
    visible: paths.length > 0 && !composer.noting
  }

  // Autocomplete popover for `/workflow` (+ `/job`) and `@agent`.
  Rectangle {
    id: completionPopover
    objectName: "completionPopover"
    Layout.fillWidth: true
    Layout.minimumWidth: 0
    visible: composer.completionsOpen
    implicitHeight: completionColumn.implicitHeight + Theme.space.row * 2
    clip: true
    color: Theme.background
    border.width: 1
    border.color: Theme.line

    ColumnLayout {
      id: completionColumn
      anchors {
        left: parent.left
        right: parent.right
        top: parent.top
        margins: Theme.space.row
      }
      spacing: 0

      Repeater {
        model: composer.completions
        delegate: Rectangle {
          id: completionRow
          required property var modelData
          required property int index
          readonly property bool active: index === composer.completionIndex || rowPointer.containsMouse
          Layout.fillWidth: true
          implicitHeight: Theme.size.controlDense
          clip: true
          color: active ? Theme.highlight : "transparent"

          RowLayout {
            anchors {
              fill: parent
              leftMargin: Theme.space.inset
              rightMargin: Theme.space.inset
            }
            spacing: Theme.space.gap

            Label {
              text: completionRow.modelData.label
              color: completionRow.active ? Theme.primary : Theme.foreground
              font.bold: true
              font.pixelSize: Theme.type.body.size
            }
            Label {
              Layout.fillWidth: true
              Layout.minimumWidth: 0
              elide: Text.ElideRight
              text: completionRow.modelData.detail
              color: Theme.dim
              font.pixelSize: Theme.type.log.size
            }
          }

          MouseArea {
            id: rowPointer
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onEntered: composer.completionIndex = completionRow.index
            onClicked: composer.acceptCompletion(completionRow.modelData)
          }
        }
      }
    }
  }

  // While `/job` is typed Enter opens the form of a job, and sends nothing.
  Caption {
    Layout.fillWidth: true
    Layout.minimumWidth: 0
    visible: !composer.noting && text !== ""
    text: Jobs.commandHint(entry.text)
    color: Theme.primary
    elide: Text.ElideRight
  }

  InputFrame {
    Layout.fillWidth: true
    Layout.minimumWidth: 0
    Layout.minimumHeight: Theme.size.control
    implicitHeight: row.implicitHeight
    clip: true
    color: Theme.highlight
    focused: entry.focused

    // The chevron sits by the first line and the buttons by the last, each
    // centred on a box of one line.
    RowLayout {
      id: row
      anchors {
        left: parent.left
        right: parent.right
        leftMargin: composer.compact ? Theme.space.gap : Theme.space.inset
        rightMargin: Theme.space.trail
      }
      spacing: composer.compact ? Theme.space.tight : Theme.space.gap
      Icon {
        Layout.alignment: Qt.AlignTop
        Layout.topMargin: (Theme.size.control - Theme.type.input.chevron) / 2
        name: "chevron-right"
        size: Theme.type.input.chevron
        color: entry.focused ? Theme.primary : Theme.dim
      }
      TextArea {
        id: entry
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        framed: false
        maxLines: composer.compact ? 5 : 8
        sending: composer.sending
        placeholderText: composer.noting ? "a note for its agents, without a run" : composer.effectiveWork === "" ? composer.addressee ? "say to " + composer.addressee + " what you need" : "say what you need" : "write to " + (composer.addressee || "this work")
        onSubmitted: {
          if (composer.completionsOpen && composer.completions.length > 0 && Jobs.command(entry.text) === null)
            composer.acceptCompletion(composer.completions[Math.min(composer.completionIndex, composer.completions.length - 1)])
          else if (composer.noting)
            composer.note()
          else
            composer.submit()
        }
        onTextChanged: {
          composer.completionDismissed = false
          composer.completionIndex = 0
          if (composer.effectiveDraftKey !== "" && composer.app && composer.app.composerDrafts)
            composer.app.composerDrafts[composer.effectiveDraftKey] = text
        }
        Keys.onUpPressed: event => {
          if (composer.completionsOpen && composer.completions.length > 0) {
            composer.completionIndex = (composer.completionIndex + composer.completions.length - 1) % composer.completions.length
            event.accepted = true
          } else {
            event.accepted = false
          }
        }
        Keys.onDownPressed: event => {
          if (composer.completionsOpen && composer.completions.length > 0) {
            composer.completionIndex = (composer.completionIndex + 1) % composer.completions.length
            event.accepted = true
          } else {
            event.accepted = false
          }
        }
        Keys.onTabPressed: event => {
          if (composer.completionsOpen && composer.completions.length > 0) {
            composer.acceptCompletion(composer.completions[Math.min(composer.completionIndex, composer.completions.length - 1)])
            event.accepted = true
          } else {
            event.accepted = false
          }
        }
        Keys.onEscapePressed: event => {
          if (composer.completionsOpen) {
            composer.completionDismissed = true
            event.accepted = true
          } else if (composer.noting) {
            composer.noting = false
          } else {
            event.accepted = false
          }
        }
      }
      IconButton {
        Layout.alignment: Qt.AlignBottom
        Layout.bottomMargin: (Theme.size.control - height) / 2
        visible: !composer.noting
        name: "attach"
        size: Theme.type.input.chevron
        tip: "files to send with the message"
        onClicked: files.pick()
      }
      TraceButton {
        objectName: "stopButton"
        dense: true
        Layout.alignment: Qt.AlignBottom
        Layout.bottomMargin: (Theme.size.control - height) / 2
        role: "guarded"
        implicitWidth: composer.compact ? Breakpoints.target(Window.width) : 86
        visible: composer.streaming
        icon: "close"
        text: composer.compact ? "" : "STOP"
        tip: "Stop the active run"
        onClicked: composer.stopRequested()
      }
      TraceButton {
        dense: true
        Layout.alignment: Qt.AlignBottom
        Layout.bottomMargin: (Theme.size.control - height) / 2
        role: composer.noting ? "primary" : "progress"
        implicitWidth: composer.compact ? Breakpoints.target(Window.width) : 110
        visible: composer.effectiveWork !== ""
        icon: "plus"
        text: composer.compact ? "" : "NOTE"
        tip: "context for the work's agents, without a run"
        onClicked: composer.note()
      }
      TraceButton {
        dense: true
        Layout.alignment: Qt.AlignBottom
        Layout.bottomMargin: (Theme.size.control - height) / 2
        role: "progress"
        implicitWidth: composer.compact ? Breakpoints.target(Window.width) : 86
        busy: composer.busy || composer.sending
        allowClickWhileBusy: true
        reason: composer.empty ? "write something first" : composer.unaddressed ? "choose who it goes to" : ""
        icon: "enter"
        text: composer.compact ? "" : "SEND"
        tip: composer.busy ? (composer.addressee || "the agent") + " is working; SEND still sends" : "SEND"
        onClicked: composer.submit()
      }
    }
  }
}
