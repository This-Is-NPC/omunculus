pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "kit/ui"

// PhoneNav is the thumb-friendly bottom navigation bar on phones (< 700 px):
// CHAT, TREE, FILES and MORE. Active state uses a clean tonal surface fill +
// crisp bold ink with zero horizontal selection bars.
Rectangle {
  id: nav

  readonly property var items: [
    { key: "", label: "CHAT" },
    { key: "tree", label: "TREE" },
    { key: "files", label: "FILES" },
    { key: "more", label: "MORE" }
  ]

  function isActive(key) {
    if (key === "more")
      return Omunculus.panelTab === "more" || Omunculus.panelTab === "cost" || Omunculus.panelTab === "jobs"
    return Omunculus.panelTab === key
  }

  function dotTone(key) {
    if (key === "tree" && Omunculus.tree.working.length > 0)
      return Theme.secondary
    if (key === "" && Omunculus.current && Omunculus.current.group === "needs-you")
      return Theme.primary
    return "transparent"
  }

  implicitHeight: Theme.size.row
  color: Theme.background

  Rectangle {
    anchors { left: parent.left; right: parent.right; top: parent.top }
    height: 1
    color: Theme.line
  }

  RowLayout {
    anchors { fill: parent; topMargin: 1; leftMargin: Theme.space.tight; rightMargin: Theme.space.tight }
    spacing: Theme.space.line

    Repeater {
      model: nav.items
      delegate: Item {
        id: tab
        required property var modelData
        readonly property bool active: nav.isActive(modelData.key)
        readonly property color badge: nav.dotTone(modelData.key)

        Layout.fillWidth: true
        Layout.fillHeight: true

        Rectangle {
          anchors { fill: parent; topMargin: Theme.space.tight; bottomMargin: Theme.space.tight; leftMargin: Theme.space.line; rightMargin: Theme.space.line }
          radius: Theme.space.row
          color: tab.active ? Theme.highlight : (area.containsMouse ? Qt.alpha(Theme.foreground, 0.04) : "transparent")
          Behavior on color { ColorAnimation { duration: 120 } }
        }

        Row {
          anchors.centerIn: parent
          spacing: Theme.space.line
          Label {
            anchors.verticalCenter: parent.verticalCenter
            text: tab.modelData.label
            color: tab.active ? Theme.foreground : Theme.faint
            font.bold: tab.active
            font.pixelSize: Theme.type.meta.size
            font.letterSpacing: Theme.type.meta.tracking
          }
          Dot {
            anchors.verticalCenter: parent.verticalCenter
            visible: tab.badge.a > 0 && !tab.active
            size: Theme.space.tight
            tone: tab.badge
          }
        }

        MouseArea {
          id: area
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: Omunculus.openPanel(tab.modelData.key)
        }
      }
    }
  }
}
