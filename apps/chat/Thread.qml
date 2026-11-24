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
//                 it; `create` is true while it has none, and the first
//                 message makes it; `conversationId` is its id, "" for none
//   canWrite      whether the person may write in the project
//   me            who the person is, {issuer, subject}
//   client        the project client, and `registry` the kit's Registry
//   focusId       the work in focus, "" for none; set it with
//                 Omunculus.focusWork(id), which lets go when it already is
//   panelTab      the panel's tab, "" while it is closed; set it with
//                 Omunculus.togglePanel(tab) or Omunculus.closePanel()
//   phone, size   the breakpoint flags: `phone` under 700 px (the panel is
//                 then a bottom sheet), `size` "wide", "medium" or "narrow"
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
