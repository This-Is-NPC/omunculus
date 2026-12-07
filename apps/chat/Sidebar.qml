pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "kit/ui"

// Sidebar is the Obsidian left navigation rail: workspace sections at top
// (Project Chat, Approvals with pending badge, Artifacts, Scheduled Jobs,
// Analytics), projects grouped by attention under PROJECTS, Settings at the
// bottom, and the account footer. Folded, it collapses to compact marks.
Rectangle {
  id: sidebar

  // Folded to the strip, never on a phone, where it is the first screen.
  readonly property bool strip: Omunculus.sidebarFolded && !Omunculus.phone
  // What the list says when it has no project to show.
  readonly property string empty: !Omunculus.connected ? "The server does not answer"
    : !Omunculus.registry.watching ? "Reading the projects…"
    : Omunculus.query !== "" ? "No project is named like that" : "No projects yet"

  readonly property var navItems: [
    { key: "chat", label: "Project Chat", icon: "send" },
    { key: "approvals", label: "Approvals", icon: "approvals" },
    { key: "artifacts", label: "Artifacts", icon: "artifacts" },
    { key: "jobs", label: "Scheduled Jobs", icon: "jobs" },
    { key: "analytics", label: "Analytics", icon: "analytics" }
  ]

  signal newProject()

  color: Theme.rail

  function search() {
    if (strip)
      Omunculus.sidebarFolded = false
    Qt.callLater(() => searchBox.forceActiveFocus())
  }

  component NavRow: Rectangle {
    id: navRow

    property string sectionKey: ""
    property string labelText: ""
    property string iconName: ""
    property int badgeCount: 0
    readonly property bool active: Omunculus.activeSection === sectionKey
    readonly property bool hovered: navPointer.containsMouse

    signal activated()

    Layout.fillWidth: true
    Layout.leftMargin: Theme.space.tight
    Layout.rightMargin: Theme.space.tight
    implicitHeight: Theme.size.controlDense
    radius: Theme.radius.ctrl
    color: active ? Theme.active : hovered ? Theme.surface : "transparent"
    border.color: active ? Theme.rim : "transparent"
    border.width: 1
    activeFocusOnTab: true
    Keys.onReturnPressed: navRow.activated()
    Keys.onSpacePressed: navRow.activated()

    Behavior on color { ColorAnimation { duration: Theme.reducedMotion ? 0 : 100 } }

    RowLayout {
      anchors {
        fill: parent
        leftMargin: Theme.space.gap
        rightMargin: Theme.space.gap
      }
      spacing: Theme.space.gap

      Icon {
        name: navRow.iconName
        size: 13
        color: navRow.active ? Theme.primary : (navRow.badgeCount > 0 ? Theme.primary : Theme.dim)
      }

      Label {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        text: navRow.labelText
        color: navRow.active ? Theme.foreground : (navRow.hovered ? Theme.foreground : Theme.dim)
        font.pixelSize: Theme.type.body.size
        font.bold: navRow.active || navRow.badgeCount > 0
        elide: Text.ElideRight
      }

      Rectangle {
        visible: navRow.badgeCount > 0
        implicitWidth: Math.max(Theme.size.mark, badgeLabel.implicitWidth + Theme.space.tight)
        implicitHeight: Theme.size.mark
        radius: Theme.radius.tag
        color: Qt.alpha(Theme.primary, 0.16)
        border.color: Qt.alpha(Theme.primary, 0.45)
        border.width: 1

        Label {
          id: badgeLabel
          anchors.centerIn: parent
          text: String(navRow.badgeCount)
          color: Theme.primary
          font.pixelSize: Theme.type.header.size
          font.bold: true
        }
      }
    }

    FocusRing {}

    MouseArea {
      id: navPointer
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: navRow.activated()
    }
  }

  ColumnLayout {
    anchors { fill: parent; topMargin: Theme.space.gap; bottomMargin: Theme.space.gap }
    visible: !sidebar.strip
    spacing: Theme.space.tight

    RowLayout {
      Layout.fillWidth: true
      Layout.leftMargin: Theme.space.inset
      Layout.rightMargin: Theme.space.gap
      spacing: Theme.space.line
      Label { Layout.fillWidth: true; text: "omunculus"; font.bold: true; font.pixelSize: Theme.type.cardBody.size }
      IconButton {
        name: "plus"
        quiet: true
        tip: "new project"
        enabled: Omunculus.connected
        onClicked: sidebar.newProject()
      }
      IconButton {
        visible: !Omunculus.phone
        name: "chevron-left"
        quiet: true
        tip: "fold the sidebar  ctrl+b"
        onClicked: Omunculus.sidebarFolded = true
      }
    }
    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.rim }

    // Top Workspace Navigation
    ColumnLayout {
      Layout.fillWidth: true
      Layout.topMargin: Theme.space.line
      spacing: Theme.space.row

      Repeater {
        model: sidebar.navItems
        delegate: NavRow {
          required property var modelData
          sectionKey: modelData.key
          labelText: modelData.label
          iconName: modelData.icon
          badgeCount: modelData.key === "approvals" ? Omunculus.pendingApprovalsCount : 0
          onActivated: Omunculus.navigate(modelData.key)
        }
      }
    }

    Rectangle {
      Layout.fillWidth: true
      Layout.topMargin: Theme.space.line
      height: 1
      color: Theme.rim
    }

    // PROJECTS section heading
    RowLayout {
      Layout.fillWidth: true
      Layout.leftMargin: Theme.space.inset
      Layout.rightMargin: Theme.space.inset
      Layout.topMargin: Theme.space.line
      spacing: Theme.space.tight

      Label {
        Layout.fillWidth: true
        text: "PROJECTS"
        color: Theme.faint
        font.pixelSize: Theme.type.section.size
        font.letterSpacing: Theme.type.section.tracking
        font.bold: true
      }

      Label {
        text: String(Omunculus.entries.length)
        color: Theme.faint
        font.pixelSize: Theme.type.section.size
      }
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

    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.rim }

    RowLayout {
      Layout.fillWidth: true
      Layout.rightMargin: Theme.space.tight
      spacing: Theme.space.line

      NavRow {
        Layout.fillWidth: true
        sectionKey: "settings"
        labelText: "Settings"
        iconName: "settings"
        onActivated: Omunculus.navigate("settings")
      }

      IconButton {
        name: "info"
        quiet: true
        tip: "project setup, read-only"
        reason: Omunculus.project === "" ? "pick a project first" : ""
        onClicked: Omunculus.openSettings()
      }
    }

    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.rim }
    Account {
      Layout.fillWidth: true
      Layout.leftMargin: Theme.space.inset
      Layout.rightMargin: Theme.space.inset
    }
  }

  // Folded: workspace icons and one mark per project.
  ColumnLayout {
    anchors { fill: parent; topMargin: Theme.space.gap; bottomMargin: Theme.space.gap }
    visible: sidebar.strip
    spacing: Theme.space.tight

    IconButton {
      Layout.alignment: Qt.AlignHCenter
      name: "chevron-right"
      tip: "unfold the sidebar  ctrl+b"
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
    Rectangle {
      Layout.fillWidth: true
      Layout.leftMargin: Theme.space.gap
      Layout.rightMargin: Theme.space.gap
      height: 1
      color: Theme.rim
    }
    Repeater {
      model: sidebar.navItems
      delegate: IconButton {
        required property var modelData
        Layout.alignment: Qt.AlignHCenter
        name: modelData.icon
        quiet: Omunculus.activeSection !== modelData.key
        tip: modelData.key === "approvals" && Omunculus.pendingApprovalsCount > 0
          ? modelData.label + " (" + Omunculus.pendingApprovalsCount + ")"
          : modelData.label
        onClicked: Omunculus.navigate(modelData.key)
      }
    }
    Rectangle {
      Layout.fillWidth: true
      Layout.leftMargin: Theme.space.gap
      Layout.rightMargin: Theme.space.gap
      height: 1
      color: Theme.rim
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
            radius: Theme.radius.ctrl
            color: selected ? Theme.active : markPointer.containsMouse ? Theme.surface : "transparent"
            border.color: selected ? Theme.rim : "transparent"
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
    IconButton {
      Layout.alignment: Qt.AlignHCenter
      name: "settings"
      quiet: Omunculus.activeSection !== "settings"
      tip: "Settings"
      onClicked: Omunculus.navigate("settings")
    }
    Account {
      Layout.alignment: Qt.AlignHCenter
      compact: true
    }
  }
}
