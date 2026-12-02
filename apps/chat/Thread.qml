import QtQuick
import QtQuick.Layouts
import "kit/client/Tree.js" as Tree
import "kit/client/ThreadRows.js" as ThreadRows
import "kit/ui"
import "kit/views"

// Thread is the main area: the one chat of the project picked. The shell
// loads it, sized to the area under its header, while a project is picked
// (`Omunculus.project !== ""`); the header (name, summary, panel toggles) is
// the shell's. It stays instantiated while the person picks another project:
// it must reset what it holds when `project` changes. This file is the
// thread's alone; it may read, from the state singleton Omunculus
// (Omunculus.qml), and nothing else of it:
//   project       the project's id, and `place` its {id, socket}
//   chat          {conversation, create}: the project's chat as Chat.chat picks
//                 it, the oldest conversation the person may write in unless
//                 they picked another (`chats`, `chatLabel`); `create` is true
//                 while it has none; `conversationId` is its id, "" for none.
//                 What is shown reads `talk.conversationId` and `talk.loaded`,
//                 not this id, which names the chat before `talk` has read it
//   chatStartedAt when the chat on screen began, for the thread's start line
//   canWrite      whether the person may write in the project, and
//                 `readOnlyReason`, why not ("" when they may): a project is
//                 readable and read-only until its capabilities are read
//   chatKnown     whether the project's conversations were read; a first
//                 message makes the chat only after, and only if `canWrite`
//   sendWork      the work a message goes to: the one in focus when it is of
//                 the chat, else "" (the chat): focus on a work of another
//                 conversation only looks at it, the composer sends to the chat
//   me            who the person is, {issuer, subject}
//   client        the project client, and `registry` the kit's Registry
//   focusId       the work in focus, "" for none; set it with
//                 Omunculus.focusWork(id), which lets go when it already is
//   panelTab      the panel's tab, "" while it is closed; set it with
//                 Omunculus.togglePanel(tab) or Omunculus.closePanel()
//   phone, size   the breakpoint flags: `phone` under 700 px (the panel is
//                 then a bottom sheet), `size` "wide", "medium" or "narrow"
//   talk          the chat's conversation, the kit's Conversation
//                 (kit/client/Conversation.qml): the one `app` of every kit
//                 view drawn here (`app: Omunculus.talk`), which also read it
//                 as they please. The singleton opens it on the project's chat
//                 and closes it when the project changes or the person
//                 leaves; this file never opens, closes or clears it.
// From `talk` the thread reads: conversationId, loaded, replaying; the
// entries, `thread(key)` ("" the main thread, else a work's) with `appended`
// and `edited`, which change when a thread does; `works`, `work(id)`,
// `titleOf(id)`, `threadOf(work)`, `agentOf(work)`, `laneOf(work)`, `progress`
// (where the works are, null until derived), `runs`, `running`, `busy(work)`,
// `requests`, `asking`, `asked(work)`, `waiting`, `inbox`, `unread`,
// `unreadFrom(work)`, `pending`, `replies`, `noted`, `sending`, `callsOf`,
// `tick`; who it talks to: `agent`, `lastAgent`, `talkable`, `startAgent`,
// `startHint`; the chat never asks whom to talk to: with no default agent a
// first message goes to the first talkable agent (`startAgent`); `composerDrafts`, `drafts`,
// `folded`; `toneOf(name)`. It calls: `send(text, work, files, done, failed)`
// with `work` set to `Omunculus.sendWork` ("" for the chat), which makes the
// project's chat with its first message, to `startAgent`; it says why it
// refused (read-only, still loading, a work of another conversation); `note(text,
// work)`, `reply(request, option, body, path)`, `escalate(request, reason)`,
// `fold(request, folded)`, `markRead(inbox)`, `copy(text)`,
// `openAttachment(file)`, `draftOf(key)`; it follows `acted()`, raised when
// the person sends or answers, to keep the end in view.
// It shows the chat as history (the kit's ThreadView, with its live line) and
// the Composer under it, or, while the project has no chat, one field that
// starts it. A work in focus narrows the history to it and the Composer names
// it: there is one focus banner, the composer's, and one way back to the whole
// chat. The thread shows the requests the agents make to each other only when
// Omunculus.showExchanges is on, through the kit's request view. It reads,
// besides the singleton, `tree` (the panel's works by state, for the title of a
// work of another conversation) and `chat`.
Item {
  id: root

  // The widest the text of the thread runs.
  readonly property int column: 600
  readonly property var talk: Omunculus.talk
  readonly property real margin: Omunculus.phone ? Theme.space.gap : Theme.space.page
  // The project has no chat yet: one field starts it.
  readonly property bool starting: Omunculus.chatKnown && Omunculus.chat.create && talk.conversationId === ""
  readonly property bool open: talk.conversationId !== ""
  // The work in focus, whether the chat holds it (else it is only looked at,
  // in the panel), and what the bar calls it.
  readonly property string focused: Omunculus.focusId
  readonly property bool inChat: focused !== "" && talk.work(focused) !== null
  readonly property string focusTitle: inChat ? talk.titleOf(focused)
    : ThreadRows.titleIn(Omunculus.tree, focused) || "the work"
  // Whether the work in focus is in the tree's groups, as Tree.focus finds it.
  readonly property bool known: Tree.focus(Omunculus.tree, focused) !== null

  anchors.fill: parent

  // Another project, or another conversation: what the thread held goes.
  Connections {
    target: Omunculus
    function onProjectChanged() { list.forget() }
  }
  Connections {
    target: root.talk
    function onConversationIdChanged() { list.forget() }
  }

  Item {
    id: body
    anchors { top: parent.top; bottom: parent.bottom; horizontalCenter: parent.horizontalCenter }
    width: Math.min(root.width - 2 * root.margin, root.column)

    // The project has no chat: what it needs, and the one field that sends it
    // to its concierge.
    ColumnLayout {
      visible: root.starting
      anchors.centerIn: parent
      width: parent.width
      spacing: Theme.space.gap

      Label {
        Layout.fillWidth: true
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        text: "What does " + Omunculus.project + " need?"
        font.pixelSize: Theme.type.cardBody.size
        font.bold: true
      }
      Label {
        Layout.fillWidth: true
        visible: !Omunculus.canWrite
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        text: Omunculus.readOnlyReason
        color: Theme.dim
        font.pixelSize: Theme.type.log.size
      }
      Composer {
        objectName: "startComposer"
        Layout.fillWidth: true
        app: root.talk
        starting: true
        enabled: Omunculus.canWrite
        onJobWanted: message => Omunculus.openJobForm(message)
      }
    }

    Label {
      visible: !root.starting && !root.open
      anchors.centerIn: parent
      width: parent.width
      horizontalAlignment: Text.AlignHCenter
      wrapMode: Text.WordWrap
      text: Omunculus.chatKnown ? "Opening the chat" : "Reading the project's chats"
      color: Theme.dim
      font.pixelSize: Theme.type.log.size
    }

    ColumnLayout {
      visible: root.open
      anchors.fill: parent
      spacing: Theme.space.gap

      // With a work in focus, the thread is that work's lines alone; the
      // composer under it names the work and leads back to the whole chat.
      ThreadView {
        id: list
        Layout.fillWidth: true
        Layout.fillHeight: true
        // A work of another conversation is only looked at: the chat holds none of its lines.
        visible: root.focused === "" || root.inChat
        app: root.talk
        me: Omunculus.me
        startedAt: Omunculus.chatStartedAt
        scope: root.inChat ? root.focused : ""
        lightRounds: true
        days: true
        inPlace: true
        exchange: exchangeRow
        showExchanges: Omunculus.showExchanges
        emptyText: root.talk.loaded ? "" : "Reading the conversation"
        onOpenWork: work => Omunculus.focusWork(work)
      }
      Label {
        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: !list.visible
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        wrapMode: Text.WordWrap
        text: !root.talk.loaded ? "" : root.known ? "This work is in another conversation of the project; its lines are in the panel." : "This work is not in the chat."
        color: Theme.dim
        font.pixelSize: Theme.type.log.size
      }

      Label {
        Layout.fillWidth: true
        visible: !Omunculus.canWrite
        wrapMode: Text.WordWrap
        text: Omunculus.readOnlyReason
        color: Theme.dim
        font.pixelSize: Theme.type.log.size
      }
      Composer {
        objectName: "chatComposer"
        Layout.fillWidth: true
        Layout.bottomMargin: Theme.space.gap
        app: root.talk
        work: Omunculus.sendWork
        focusTitle: root.focusTitle
        enabled: Omunculus.canWrite
        onFocusRestore: Omunculus.clearFocusWork()
        onJobWanted: message => Omunculus.openJobForm(message)
      }
    }
  }

  // An exchange between agents, where it was asked: the kit's request view,
  // drawn as history, folded to one line until chosen. The row's key and stamp
  // reach it through the cell the thread fills.
  Component {
    id: exchangeRow
    Item {
      id: exchangeCell
      property string key
      property string stamp
      implicitHeight: card.implicitHeight
      width: parent ? parent.width : 0
      RequestDecision {
        id: card
        width: exchangeCell.width
        app: root.talk
        key: exchangeCell.key
        stamp: exchangeCell.stamp
        collapsible: true
      }
    }
  }
}
