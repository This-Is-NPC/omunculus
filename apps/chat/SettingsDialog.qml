import QtQuick
import QtQuick.Layouts
import "kit/ui"

// SettingsDialog is the project's configuration as the server read it: where
// the window is bound, who talks with the person, the agents at each depth,
// and the workspaces and workflows the project runs. The kit has no settings
// dialog of its own; this one frames the project's setup in the kit's dialog,
// and the studio is where it is edited. It closes with its button, Esc, or a
// press outside, at any width.
ModalDialog {
  id: dialog
  objectName: "settingsDialog"
  maxWidth: 520

  contentItem: DialogPanel {
    dialogOpen: dialog.visible
    implicitHeight: form.implicitHeight + Theme.size.control + Theme.space.section
    index: "·"
    title: "settings"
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

      Kicker { Layout.fillWidth: true; text: "team" }
      Label {
        Layout.fillWidth: true
        visible: form.agent !== ""
        text: "default · " + form.agent
        font.pixelSize: Theme.type.body.size
        elide: Text.ElideRight
      }
      Repeater {
        model: form.agents.slice(0, 6)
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
        visible: form.agents.length > 6
        text: "+" + (form.agents.length - 6) + " more agents, edited in the studio"
        color: Theme.dim
        font.pixelSize: Theme.type.log.size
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
        model: form.workspaces.slice(0, 4)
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

      RowLayout {
        Layout.fillWidth: true
        Layout.topMargin: Theme.space.gap
        Item { Layout.fillWidth: true }
        Chip { text: "CLOSE"; onClicked: dialog.close() }
      }
    }
  }
}
