import QtQuick
import "kit/ui"

// ProjectMark is a project's state as a mark, in a row and on the folded
// strip: an accent dot while it waits for you, an accent warning while a work
// broke, a filled dot while it works, a ring while news was not opened, a
// dash while its server does not answer, nothing otherwise. `kind` is the
// `mark` of a Sidebar.js entry.
Item {
  id: mark

  property string kind
  readonly property int dotSize: 8
  readonly property int waitSize: 9
  readonly property int iconSize: 14

  implicitWidth: Theme.size.mark
  implicitHeight: Theme.size.mark

  Dot { anchors.centerIn: parent; visible: mark.kind === "you"; size: mark.waitSize; tone: Theme.primary }
  Icon { anchors.centerIn: parent; visible: mark.kind === "stuck"; name: "warning"; size: mark.iconSize; color: Theme.primary }
  Dot { anchors.centerIn: parent; visible: mark.kind === "work"; size: mark.dotSize; tone: Theme.foreground }
  Dot { anchors.centerIn: parent; visible: mark.kind === "unread"; filled: false; size: mark.dotSize; tone: Theme.foreground }
  Rectangle { anchors.centerIn: parent; visible: mark.kind === "off"; width: Theme.space.gap; height: 1; color: Theme.faint }
}
