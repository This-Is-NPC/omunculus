import QtQuick
import QtQuick.Layouts
import "kit/ui"

// ProjectRow is one project of the sidebar: its name, in bold while it needs
// you, works or has news; under it what is happening, in one line; and its
// mark at the right. Active selection uses a clean inset tonal surface fill
// with zero vertical selection bars.
Item {
  id: row

  // A row of Sidebar.entries.
  required property var entry
  readonly property bool selected: Omunculus.project === entry.id
  readonly property bool off: entry.mark === "off"

  signal chosen()

  implicitHeight: Theme.size.row
  activeFocusOnTab: true
  Keys.onReturnPressed: row.chosen()
  Keys.onSpacePressed: row.chosen()

  Rectangle {
    anchors { fill: parent; leftMargin: Theme.space.tight; rightMargin: Theme.space.tight; topMargin: 1; bottomMargin: 1 }
    radius: Theme.space.row
    color: row.selected ? Theme.highlight : pointer.containsMouse ? Qt.alpha(Theme.foreground, 0.04) : "transparent"
    Behavior on color { ColorAnimation { duration: 120 } }
  }

  RowLayout {
    anchors { fill: parent; leftMargin: Theme.space.inset; rightMargin: Theme.space.inset }
    spacing: Theme.space.gap

    ColumnLayout {
      Layout.fillWidth: true
      Layout.minimumWidth: 0
      spacing: Theme.space.row
      Label {
        Layout.fillWidth: true
        text: row.entry.id
        color: row.off ? Theme.dim : Theme.foreground
        font.pixelSize: Theme.type.body.size
        font.bold: row.selected || row.entry.group !== "quiet" || row.entry.unread
        elide: Text.ElideRight
      }
      Label {
        Layout.fillWidth: true
        text: row.entry.line
        color: row.off ? Theme.faint : (row.entry.group === "needs-you" ? Theme.primary : Theme.dim)
        font.pixelSize: Theme.type.log.size
        elide: Text.ElideRight
      }
    }

    ProjectMark {
      Layout.preferredWidth: Theme.size.mark
      Layout.fillHeight: true
      kind: row.entry.mark
    }
  }

  FocusRing {}

  MouseArea {
    id: pointer
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    onClicked: row.chosen()
  }
}
