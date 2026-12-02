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
// hold it. It is dim while the box is empty. The box empties at once and the words show in the thread, dim, until the
// server's copy takes their place; they come back to the box to be sent
// again if the server refused them. Under 420 px of its own width its buttons show their icons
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

  signal focusRestore()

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
  // Whether the box holds nothing to send.
  readonly property bool empty: entry.text.trim() === ""
  // Whether a message is on its way to the server: the box is already empty
  // and the thread shows the words, and SEND shows busy, until the server
  // takes it or refuses it.
  property bool sending: false

  // Whether Enter leaves a note rather than sends; once a note is left, or
  // on Esc, the box writes to the agent again.
  property bool noting: false

  spacing: Theme.space.tight

  // A message on its way is not in the box, whatever opens.
  Connections {
    target: composer.app
    enabled: composer.effectiveWork === "" && !composer.starting
    function onConversationIdChanged() {
      if (!composer.sending)
        entry.text = composer.app.composerDrafts[composer.app.conversationId] || ""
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
    const picked = files.take()
    entry.clear()
    composer.sending = true
    composer.app.send(value, composer.effectiveWork, picked, () => {
      composer.sending = false
    }, () => {
      // Refused: the words come back, ahead of anything typed since.
      entry.text = entry.text.trim() === "" ? value : value + "\n" + entry.text
      files.paths = picked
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
    visible: paths.length > 0 && !composer.noting
  }

  // While `/job` is typed Enter opens the form of a job, and sends nothing.
  Caption {
    Layout.fillWidth: true
    visible: !composer.noting && text !== ""
    text: Jobs.commandHint(entry.text)
    color: Theme.primary
  }

  InputFrame {
    Layout.fillWidth: true
    implicitHeight: row.implicitHeight
    color: Theme.highlight
    focused: entry.focused

    // The chevron sits by the first line and the buttons by the last, each
    // centred on a box of one line.
    RowLayout {
      id: row
      anchors { left: parent.left; right: parent.right; leftMargin: Theme.space.inset; rightMargin: Theme.space.trail }
      spacing: Theme.space.gap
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
        framed: false
        placeholderText: composer.noting ? "a note for its agents, without a run" : composer.effectiveWork === "" ? composer.addressee ? "say to " + composer.addressee + " what you need" : "say what you need" : "write to " + (composer.addressee || "this work")
        onSubmitted: composer.noting ? composer.note() : composer.submit()
        onTextChanged: if (composer.effectiveWork === "" && !composer.starting && composer.app.conversationId !== "") composer.app.composerDrafts[composer.app.conversationId] = text
        Keys.onEscapePressed: event => {
          if (composer.noting)
            composer.noting = false
          else
            event.accepted = false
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
