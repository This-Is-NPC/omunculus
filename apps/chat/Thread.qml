import QtQuick
import QtQuick.Layouts
import "kit/ui"

// Thread is the main area: the one chat of the project picked. The shell
// loads it, sized to the area under its header, while a project is picked
// (`Omunculus.project !== ""`); the header (name, summary, panel toggles) is
// the shell's. It stays instantiated while the person picks another project:
// it must reset what it holds when `project` changes. This file is the
// thread's alone; it may read, from the state singleton Omunculus
// (Omunculus.qml), and nothing else of it:
//   project       the project's id, and `place` its {id, socket}
//   chat          {conversation, create}: the project's chat as Chat.chat picks
//                 it, the oldest conversation of the project whoever may
//                 write in it; `create` is true while it has none;
//                 `conversationId` is its id, "" for none. What is shown reads
//                 `talk.conversationId` and `talk.loaded`, not this id, which
//                 names the chat before `talk` has read it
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
// What it shows now is that the conversation is not there yet.
Item {
  // The widest the text of the thread runs.
  readonly property int column: 600

  anchors.fill: parent

  ColumnLayout {
    anchors.centerIn: parent
    width: Math.min(parent.width - 2 * Theme.space.page, parent.column)
    spacing: Theme.space.gap

    Label {
      Layout.fillWidth: true
      horizontalAlignment: Text.AlignHCenter
      wrapMode: Text.WordWrap
      text: Omunculus.project
      font.pixelSize: Theme.type.cardBody.size
      font.bold: true
    }
    Label {
      Layout.fillWidth: true
      horizontalAlignment: Text.AlignHCenter
      wrapMode: Text.WordWrap
      text: "The conversation is not available in this build yet."
      color: Theme.dim
      font.pixelSize: Theme.type.log.size
    }
  }
}
