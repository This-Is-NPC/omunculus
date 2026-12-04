pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "kit/ui"

// Main is the chat's window content:
// - Desktop (wide): sidebar, main chat/Work Item View under its single-row
//   header, and a spacious docked right panel (TREE, FILES, COST, JOBS).
// - Desktop (medium): right panel overlays the thread's right edge.
// - Phone (< 700 px): first screen is projects; picking a project opens a
//   clean 1-row header + full-screen CHAT / TREE / FILES / MORE view +
//   thumb-friendly PhoneNav bottom bar (zero cramped bottom sheets).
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

    // The chat/views of the project picked, or the calm launch screen.
    ColumnLayout {
      visible: !Omunculus.phone || Omunculus.project !== ""
      Layout.fillWidth: true
      Layout.fillHeight: true
      spacing: 0

      Header {
        visible: Omunculus.project !== ""
        Layout.fillWidth: true
        Layout.leftMargin: Omunculus.phone ? Theme.space.gap : Theme.space.page
        Layout.rightMargin: Omunculus.phone ? Theme.space.gap : Theme.space.page
        Layout.topMargin: Theme.space.gap
        Layout.bottomMargin: Theme.space.gap
      }
      Rectangle { visible: Omunculus.project !== ""; Layout.fillWidth: true; height: 1; color: Theme.line }

      Item {
        Layout.fillWidth: true
        Layout.fillHeight: true

        // Main thread (always active when a project is open; on phone hidden
        // while a full-screen tab like TREE/FILES/MORE is displayed).
        Loader {
          anchors.fill: parent
          active: Omunculus.project !== ""
          visible: !Omunculus.phone || Omunculus.panelTab === ""
          source: "Thread.qml"
        }

        // Calm minimal launch state
        ColumnLayout {
          anchors.centerIn: parent
          visible: Omunculus.project === ""
          width: Math.min(parent.width - Theme.space.page * 2, 520)
          spacing: Theme.space.gap

          Label {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: "OMUNCULUS" + Theme.type.meta.separator + "CHAT"
            color: Theme.faint
            font.bold: true
            font.pixelSize: Theme.type.header.size
            font.letterSpacing: Theme.type.section.tracking
          }
          Label {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: "Pick a project to talk to its team."
            color: Theme.foreground
            font.pixelSize: Theme.type.cardBody.size
          }
          Label {
            visible: !Omunculus.phone
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: "Ctrl+B fold rail" + Theme.type.meta.separator + "/ search projects"
            color: Theme.faint
            font.pixelSize: Theme.type.log.size
          }
        }

        // On a medium window the panel lays over the thread's right.
        PanelFrame {
          visible: Omunculus.size === "medium" && Omunculus.panelOpen
          anchors { top: parent.top; right: parent.right; bottom: parent.bottom }
          width: Omunculus.panelWidth
          border.color: Theme.line
        }

        // On a phone, TREE / FILES / COST / JOBS fill the main pane cleanly.
        PanelFrame {
          visible: Omunculus.phone && Omunculus.panelOpen
          anchors.fill: parent
        }

        // On a phone, MORE fills the main pane cleanly.
        Loader {
          anchors.fill: parent
          active: Omunculus.phone && Omunculus.panelTab === "more"
          visible: active
          source: "PhoneMore.qml"
        }
      }

      // 1st-class Mobile Bottom Navigation Bar (CHAT · TREE · FILES · MORE)
      PhoneNav {
        visible: Omunculus.phone && Omunculus.project !== ""
        Layout.fillWidth: true
      }
    }

    Rectangle { visible: Omunculus.panelDocked && Omunculus.panelOpen; Layout.fillHeight: true; width: 1; color: Theme.line }
    PanelFrame {
      visible: Omunculus.panelDocked && Omunculus.panelOpen
      Layout.fillHeight: true
      Layout.preferredWidth: Omunculus.panelWidth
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
