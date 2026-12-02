pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "kit/ui"

// Sidebar is the projects, top to bottom: the app's name and the fold, NEW
// PROJECT, the search by name, the projects in their groups, PROJECT SETUP, and
// who you are and whether the server answers. Folded, it is one mark per project:
// its first letters, a dot when it needs you or works, the one open filled. A
// project still being read waits in a group of its own until its group is
// known.
Rectangle {
  id: sidebar

  // Folded to the strip, never on a phone, where it is the first screen.
  readonly property bool strip: Omunculus.sidebarFolded && !Omunculus.phone
  // What the list says when it has no project to show.
  readonly property string empty: !Omunculus.connected ? "The server does not answer"
    : !Omunculus.registry.watching ? "Reading the projects…"
    : Omunculus.query !== "" ? "No project is named like that" : "No projects yet"

  signal newProject()

  color: Theme.background

  function search() {
    if (strip)
      Omunculus.sidebarFolded = false
    Qt.callLater(() => searchBox.forceActiveFocus())
  }

  ColumnLayout {
    anchors { fill: parent; topMargin: Theme.space.gap; bottomMargin: Theme.space.gap }
    visible: !sidebar.strip
    spacing: Theme.space.gap

    RowLayout {
      Layout.fillWidth: true
      Layout.leftMargin: Theme.space.inset
      Layout.rightMargin: Theme.space.gap
      Label { Layout.fillWidth: true; text: "omunculus"; font.bold: true; font.pixelSize: Theme.type.cardBody.size }
      IconButton {
        visible: !Omunculus.phone
        name: "chevron-left"
        tip: "fold the projects  ctrl+b"
        onClicked: Omunculus.sidebarFolded = true
      }
    }

    TraceButton {
      Layout.fillWidth: true
      Layout.leftMargin: Theme.space.inset
      Layout.rightMargin: Theme.space.inset
      role: "action"
      icon: "plus"
      text: "NEW PROJECT"
      tip: "register a project with the server"
      enabled: Omunculus.connected
      onClicked: sidebar.newProject()
    }

    FilterBox {
      id: searchBox
      Layout.fillWidth: true
      Layout.leftMargin: Theme.space.inset
      Layout.rightMargin: Theme.space.inset
      dense: !Omunculus.phone
      placeholderText: "search projects  /"
      onApplied: value => Omunculus.query = value.trim()
      onLeave: list.forceActiveFocus()
    }

    ScrollPage {
      id: list
      Layout.fillWidth: true
      Layout.fillHeight: true
      contentHeight: groupsColumn.implicitHeight

      Column {
        id: groupsColumn
        width: list.width

        Repeater {
          model: Omunculus.groups
          delegate: Column {
            id: group
            required property var modelData
            width: groupsColumn.width

            // The group's name, and how many projects it holds.
            Item {
              width: parent.width
              height: Theme.size.rule + Theme.space.gap
              Label {
                anchors { left: parent.left; leftMargin: Theme.space.inset; bottom: parent.bottom; bottomMargin: Theme.space.line }
                text: group.modelData.label
                color: group.modelData.name === "needs-you" ? Theme.primary : Theme.dim
                font.pixelSize: Theme.type.section.size
                font.letterSpacing: Theme.type.section.tracking
                font.bold: true
              }
              Label {
                anchors { right: parent.right; rightMargin: Theme.space.inset; bottom: parent.bottom; bottomMargin: Theme.space.line }
                text: group.modelData.entries.length
                color: group.modelData.name === "needs-you" ? Theme.primary : Theme.dim
                font.pixelSize: Theme.type.section.size
                font.bold: true
              }
            }
            Repeater {
              model: group.modelData.entries
              delegate: ProjectRow {
                required property var modelData
                width: group.width
                entry: modelData
                onChosen: Omunculus.pick(modelData.id)
              }
            }
          }
        }
      }

      Label {
        anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: Theme.space.page }
        width: parent.width - 2 * Theme.space.inset
        visible: Omunculus.groups.length === 0
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        text: sidebar.empty
        color: Theme.dim
        font.pixelSize: Theme.type.log.size
      }
    }

    Chip {
      Layout.leftMargin: Theme.space.inset
      Layout.rightMargin: Theme.space.inset
      Layout.alignment: Qt.AlignLeft
      text: "PROJECT SETUP"
      icon: "info"
      tip: "the project's setup, read-only"
      reason: Omunculus.project === "" ? "pick a project first" : ""
      onClicked: Omunculus.openSettings()
    }

    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.line }
    Account {
      Layout.fillWidth: true
      Layout.leftMargin: Theme.space.inset
      Layout.rightMargin: Theme.space.inset
    }
  }

  // Folded: a mark per project.
  ColumnLayout {
    anchors { fill: parent; topMargin: Theme.space.gap; bottomMargin: Theme.space.gap }
    visible: sidebar.strip
    spacing: Theme.space.gap

    IconButton {
      Layout.alignment: Qt.AlignHCenter
      name: "chevron-right"
      tip: "unfold the projects  ctrl+b"
      onClicked: Omunculus.sidebarFolded = false
    }
    IconButton {
      Layout.alignment: Qt.AlignHCenter
      name: "plus"
      tip: "new project"
      enabled: Omunculus.connected
      onClicked: sidebar.newProject()
    }
    IconButton {
      Layout.alignment: Qt.AlignHCenter
      name: "search"
      tip: "search projects  /"
      onClicked: sidebar.search()
    }
    IconButton {
      Layout.alignment: Qt.AlignHCenter
      name: "info"
      tip: "project setup"
      reason: Omunculus.project === "" ? "pick a project first" : ""
      onClicked: Omunculus.openSettings()
    }
    ScrollPage {
      id: marksPage
      Layout.fillWidth: true
      Layout.fillHeight: true
      contentHeight: marksColumn.implicitHeight

      Column {
        id: marksColumn
        width: marksPage.width
        spacing: Theme.space.tight

        Repeater {
          model: Omunculus.marks
          delegate: Rectangle {
            id: mark
            required property var modelData
            readonly property bool selected: Omunculus.project === modelData.id
            anchors.horizontalCenter: parent.horizontalCenter
            width: Theme.size.control
            height: Theme.size.control
            radius: Theme.space.gap
            color: selected ? Qt.alpha(Theme.foreground, 0.1) : markPointer.containsMouse ? Qt.alpha(Theme.foreground, 0.04) : "transparent"
            border.color: selected ? Theme.dim : Theme.line
            activeFocusOnTab: true
            Keys.onReturnPressed: Omunculus.pick(modelData.id)
            Keys.onSpacePressed: Omunculus.pick(modelData.id)

            Label {
              anchors.centerIn: parent
              text: mark.modelData.short
              font.bold: true
              font.pixelSize: Theme.type.body.size
            }
            ProjectMark { anchors.right: parent.right; anchors.top: parent.top; kind: mark.modelData.mark }
            FocusRing {}
            MouseArea {
              id: markPointer
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: Omunculus.pick(mark.modelData.id)
            }
            Hint { active: markPointer.containsMouse; text: mark.modelData.id }
          }
        }
      }
    }
    Account {
      Layout.alignment: Qt.AlignHCenter
      compact: true
    }
  }
}
