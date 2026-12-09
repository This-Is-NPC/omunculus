import QtQuick
import QtQuick.Layouts
import "kit/ui"

// SettingsDialog is the project's setup as the server read it: where the window
// is bound, who talks with the person, the agents at each depth, and the
// workspaces and workflows the project runs. It is read-only: the Settings workbench owns
// editing, and there is no launch path from this window. The kit has no
// settings dialog, so the setup the chat already reads is framed by the kit's
// ModalDialog and DialogPanel; long lists scroll. It closes with its button,
// Esc, or a press outside, at any width.
ModalDialog {
  id: dialog
  objectName: "settingsDialog"

  contentItem: DialogPanel {
    dialogOpen: dialog.visible
    implicitHeight: form.implicitHeight + Theme.size.control + Theme.space.section
    index: "·"
    title: "project setup"
    active: true

    ColumnLayout {
      id: form
      anchors.fill: parent
      spacing: Theme.space.gap

      readonly property var setup: Omunculus.setup
      readonly property var agents: setup && setup.agents ? setup.agents : []
      readonly property var workspaces: setup && setup.workspaces ? setup.workspaces : []
      readonly property var workflows: setup && setup.workflows ? setup.workflows : []
      readonly property string agent: setup && setup.default_agent ? setup.default_agent : ""

      Kicker { Layout.fillWidth: true; text: "project" }
      Label {
        Layout.fillWidth: true
        text: Omunculus.project
        font.bold: true
        font.pixelSize: Theme.type.cardBody.size
        elide: Text.ElideRight
      }
      Label {
        Layout.fillWidth: true
        text: "read-only · edit it in Settings"
        color: Theme.dim
        font.pixelSize: Theme.type.log.size
        elide: Text.ElideRight
      }
      Label {
        Layout.fillWidth: true
        text: Omunculus.me ? String(Omunculus.me.subject) + " · " + (Omunculus.connected ? "connected" : "server not reachable") : "no identity"
        color: Theme.dim
        font.pixelSize: Theme.type.log.size
        elide: Text.ElideRight
      }
      Label {
        Layout.fillWidth: true
        text: Omunculus.socket
        color: Theme.faint
        font.pixelSize: Theme.type.stamp.size
        font.letterSpacing: Theme.type.stamp.tracking
        elide: Text.ElideMiddle
      }

      // The setup itself, in a page that scrolls when it outgrows the room,
      // so a long list of agents or workspaces never runs off screen, even on
      // a window near the app's minimum height.
      ScrollPage {
        id: details
        Layout.fillWidth: true
        Layout.preferredHeight: Math.min(detailsColumn.implicitHeight, Window.height * 0.4)
        contentWidth: width
        contentHeight: detailsColumn.implicitHeight

        ColumnLayout {
          id: detailsColumn
          width: details.width
          spacing: Theme.space.gap

          Kicker { Layout.fillWidth: true; text: "team" }
          Label {
            Layout.fillWidth: true
            visible: form.agent !== ""
            text: "default · " + form.agent
            font.pixelSize: Theme.type.body.size
            elide: Text.ElideRight
          }
          Repeater {
            model: form.agents
            delegate: RowLayout {
              required property var modelData
              Layout.fillWidth: true
              spacing: Theme.space.gap
              Label {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: modelData.name
                font.pixelSize: Theme.type.body.size
                elide: Text.ElideRight
              }
              Label {
                text: "L" + modelData.depth + (modelData.workflow_only ? " · workflow only" : "") + (modelData.model ? " · " + modelData.model : "")
                color: Theme.dim
                font.pixelSize: Theme.type.log.size
                elide: Text.ElideRight
              }
            }
          }
          Label {
            Layout.fillWidth: true
            visible: form.setup === null
            text: "reading the project's configuration"
            color: Theme.dim
            font.pixelSize: Theme.type.log.size
          }

          Kicker { Layout.fillWidth: true; text: "workspaces" }
          Repeater {
            model: form.workspaces
            delegate: RowLayout {
              required property var modelData
              Layout.fillWidth: true
              spacing: Theme.space.gap
              Label {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: modelData.name
                font.pixelSize: Theme.type.body.size
                elide: Text.ElideRight
              }
              Label {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: modelData.root
                color: Theme.dim
                font.pixelSize: Theme.type.log.size
                horizontalAlignment: Text.AlignRight
                elide: Text.ElideMiddle
              }
            }
          }
          Label {
            Layout.fillWidth: true
            visible: form.workspaces.length === 0
            text: "none"
            color: Theme.dim
            font.pixelSize: Theme.type.log.size
          }

          Kicker { Layout.fillWidth: true; text: "workflows" }
          Label {
            Layout.fillWidth: true
            text: form.workflows.length > 0 ? form.workflows.map(step => step.name).join(", ") : "none"
            color: form.workflows.length > 0 ? Theme.foreground : Theme.dim
            font.pixelSize: Theme.type.log.size
            wrapMode: Text.WordWrap
          }
        }
      }

      RowLayout {
        Layout.fillWidth: true
        Layout.topMargin: Theme.space.gap
        Item { Layout.fillWidth: true }
        Chip { text: "CLOSE"; onClicked: dialog.close() }
      }
    }
  }
}
