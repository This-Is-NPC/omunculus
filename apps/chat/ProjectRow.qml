import QtQuick
import QtQuick.Layouts
import "kit/ui"

// ProjectRow is one project of the sidebar: its name, in bold while it needs
// you, works or has news; under it what is happening, in one line; an inline
// pin toggle on hover/focus (or when pinned); and its mark at the right.
Item {
  id: row

  // A row of Sidebar.entries.
  required property var entry
  property bool pinned: false
  readonly property bool selected: Omunculus.project === entry.id
  readonly property bool off: entry.mark === "off"
  readonly property bool hovered: pointer.containsMouse || pinArea.containsMouse

  signal chosen()
  signal pinToggled()

  implicitHeight: Theme.size.row
  activeFocusOnTab: true
  Keys.onReturnPressed: row.chosen()
  Keys.onSpacePressed: row.chosen()

  Rectangle {
    anchors { fill: parent; leftMargin: Theme.space.tight; rightMargin: Theme.space.tight; topMargin: 1; bottomMargin: 1 }
    radius: Theme.space.row
    color: row.selected
      ? (row.pinned ? Qt.alpha(Theme.primary, 0.14) : Theme.highlight)
      : row.hovered
        ? (row.pinned ? Theme.elevated : Qt.alpha(Theme.foreground, 0.04))
        : (row.pinned ? Qt.alpha(Theme.primary, 0.05) : "transparent")
    border.color: row.pinned
      ? (row.selected ? Qt.alpha(Theme.primary, 0.55) : (row.entry.group === "needs-you" ? Qt.alpha(Theme.primary, 0.4) : Theme.rim))
      : "transparent"
    border.width: row.pinned ? 1 : 0
    Behavior on color { ColorAnimation { duration: Theme.reducedMotion ? 0 : 120 } }
    Behavior on border.color { ColorAnimation { duration: Theme.reducedMotion ? 0 : 120 } }
  }

  MouseArea {
    id: pointer
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    onClicked: row.chosen()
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
        font.bold: row.pinned || row.selected || row.entry.group !== "quiet" || row.entry.unread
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

    Item {
      id: pinButton
      visible: row.pinned || row.hovered || row.activeFocus || pinButton.activeFocus
      implicitWidth: Theme.size.mark
      implicitHeight: Theme.size.mark
      activeFocusOnTab: true
      Keys.onReturnPressed: row.pinToggled()
      Keys.onSpacePressed: row.pinToggled()

      Icon {
        anchors.centerIn: parent
        name: "pin"
        size: Theme.type.log.size
        color: row.pinned
          ? (pinArea.containsMouse ? Theme.foreground : Theme.primary)
          : (pinArea.containsMouse ? Theme.foreground : Theme.faint)
      }

      FocusRing {}

      MouseArea {
        id: pinArea
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: row.pinToggled()
      }

      Hint {
        active: pinArea.containsMouse
        text: row.pinned ? ("Unpin " + row.entry.id) : ("Pin " + row.entry.id)
      }
    }

    ProjectMark {
      Layout.preferredWidth: Theme.size.mark
      Layout.fillHeight: true
      kind: row.entry.mark
    }
  }

  FocusRing {}
}
