pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "kit/ui"

// Main is the chat's window content: the sidebar, the chat of the project
// picked under its header, and the right panel (beside the chat on a wide
// window, over its right on a medium one, a bottom sheet on a phone).
Rectangle {
  id: main
  objectName: "chatMain"

  // How wide a toast may be.
  readonly property int toastWidth: 340
  // Whether the settings dialog is on screen, and its size, for the harness.
  readonly property alias settingsVisible: settings.visible
  readonly property alias settingsWidth: settings.width
  readonly property alias settingsHeight: settings.height

  color: Theme.background
  border.color: Theme.line

  RowLayout {
    anchors { fill: parent; margins: 1 }
    spacing: 0

    Sidebar {
      id: sidebar
      visible: !Omunculus.phone || Omunculus.project === ""
      Layout.fillHeight: true
      Layout.fillWidth: Omunculus.phone
      Layout.preferredWidth: sidebar.strip ? Omunculus.stripWidth : Omunculus.sidebarWidth
      onNewProject: newProject.open()
    }
    Rectangle { visible: !Omunculus.phone; Layout.fillHeight: true; width: 1; color: Theme.line }

    // The chat of the project picked, or what to do first.
    ColumnLayout {
      visible: !Omunculus.phone || Omunculus.project !== ""
      Layout.fillWidth: true
      Layout.fillHeight: true
      spacing: 0

      Header {
        visible: Omunculus.project !== ""
        Layout.fillWidth: true
        Layout.margins: Omunculus.phone ? Theme.space.gap : Theme.space.page
      }
      Rectangle { visible: Omunculus.project !== ""; Layout.fillWidth: true; height: 1; color: Theme.line }
      Item {
        Layout.fillWidth: true
        Layout.fillHeight: true

        Loader {
          anchors.fill: parent
          active: Omunculus.project !== ""
          source: "Thread.qml"
        }
        Label {
          anchors.fill: parent
          visible: Omunculus.project === ""
          horizontalAlignment: Text.AlignHCenter
          verticalAlignment: Text.AlignVCenter
          text: "Pick a project to talk to its team."
          color: Theme.dim
        }
        // On a medium window the panel lies over the thread's right.
        PanelFrame {
          visible: Omunculus.size === "medium" && Omunculus.panelOpen
          anchors { top: parent.top; right: parent.right; bottom: parent.bottom }
          width: Omunculus.panelWidth
          border.color: Theme.line
        }
      }
    }

    Rectangle { visible: Omunculus.panelDocked && Omunculus.panelOpen; Layout.fillHeight: true; width: 1; color: Theme.line }
    PanelFrame {
      visible: Omunculus.panelDocked && Omunculus.panelOpen
      Layout.fillHeight: true
      Layout.preferredWidth: Omunculus.panelWidth
    }
  }

  // On a phone the panel rises from the bottom, over a veil that closes it.
  Item {
    anchors.fill: parent
    visible: Omunculus.phone && Omunculus.panelOpen
    Rectangle {
      anchors.fill: parent
      color: Qt.alpha(Theme.background, 0.7)
      MouseArea { anchors.fill: parent; onClicked: Omunculus.closePanel() }
    }
    Rectangle {
      anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
      height: parent.height * 0.7
      color: Theme.background
      border.color: Theme.line
      PanelFrame { anchors { fill: parent; margins: 1 } }
    }
  }

  ToastStack {
    anchors { right: parent.right; bottom: parent.bottom; margins: Theme.space.page }
    width: Math.min(main.toastWidth, main.width - 2 * Theme.space.page)
    maxHeight: main.height / 2
    notices: Omunculus.client.notices.items
    onDismissed: id => Omunculus.client.notices.dismiss(id)
  }

  NewProjectDialog {
    id: newProject
    client: Omunculus.client
    onRegistered: id => Omunculus.registry.loadProjects()
  }

  SettingsDialog {
    id: settings
  }
  Connections {
    target: Omunculus
    function onSettingsOpenChanged() {
      if (Omunculus.settingsOpen)
        settings.open()
      else
        settings.close()
    }
  }
  // The dialog's own closed signal, listened to beside the kit's handler
  // rather than replacing it: its hint timer and focus return still run.
  Connections {
    target: settings
    function onClosed() { Omunculus.closeSettings() }
  }

  Shortcut { sequence: "Ctrl+B"; enabled: !Omunculus.phone; onActivated: Omunculus.sidebarFolded = !Omunculus.sidebarFolded }
  Shortcut { sequence: "/"; enabled: !Omunculus.phone || Omunculus.project === ""; onActivated: sidebar.search() }
}
