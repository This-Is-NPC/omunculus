import QtQuick
import QtQuick.Layouts
import "kit/ui"

// Panel is the right area: what the tab picked shows about the project. The
// shell loads it, sized to the frame under the panel's title and its close
// button, while the panel is open (`Omunculus.panelOpen`), at the side of the
// thread, over its right on a medium window or, on a phone, in a bottom sheet.
// It is created each time the panel opens and destroyed when it closes, so
// what it must keep (a fold, a scroll) cannot live in this file: it goes in the
// state singleton. This file is the panel's alone; it may read, from the state
// singleton Omunculus (Omunculus.qml), and nothing else of it:
//   panelTab      the open tab, "tree", "files", "cost" or "jobs"; set it with
//                 Omunculus.togglePanel(tab), which closes the panel when the
//                 tab is the open one, or Omunculus.closePanel()
//   project       the project's id, and `place` its {id, socket}
//   conversationId the project's chat conversation, "" for none; `chat` is
//                 {conversation, create}
//   focusId       the work in focus, "" for none; set it with
//                 Omunculus.focusWork(id), which lets go when it already is
//   registry      the kit's Registry: `boardWorks[project]`, `boardConversations`
//   me, client    who the person is, and the project client
//   phone, size   the breakpoint flags: `phone` under 700 px, `size` "wide",
//                 "medium" or "narrow"
// What it shows now is that the tab has nothing to show yet.
Item {
  anchors.fill: parent

  Label {
    anchors { fill: parent; margins: Theme.space.page }
    horizontalAlignment: Text.AlignHCenter
    verticalAlignment: Text.AlignVCenter
    wrapMode: Text.WordWrap
    text: "Nothing to show yet in " + Omunculus.panelTab.toUpperCase() + "."
    color: Theme.dim
    font.pixelSize: Theme.type.log.size
  }
}
