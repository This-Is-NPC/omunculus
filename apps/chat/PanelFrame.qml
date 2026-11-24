import QtQuick
import QtQuick.Layouts
import "kit/ui"

// PanelFrame is the right panel's frame, the shell's: the open tab's name (on a
// phone, whose sheet hides the header, the toggles of the tabs), a button that
// closes the panel and, under them, Panel.qml, loaded while the frame is on
// screen.
Rectangle {
  id: frame

  color: Theme.background

  ColumnLayout {
    anchors.fill: parent
    spacing: 0

    RowLayout {
      Layout.fillWidth: true
      Layout.leftMargin: Theme.space.inset
      Layout.rightMargin: Theme.space.gap
      PanelTabs { visible: Omunculus.phone }
      Item { visible: Omunculus.phone; Layout.fillWidth: true }
      Label {
        visible: !Omunculus.phone
        Layout.fillWidth: true
        text: Omunculus.panelTab.toUpperCase()
        color: Theme.dim
        font.pixelSize: Theme.type.section.size
        font.letterSpacing: Theme.type.section.tracking
        font.bold: true
      }
      IconButton {
        name: "close"
        tip: "close the panel"
        onClicked: Omunculus.closePanel()
      }
    }
    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.line }
    Loader {
      Layout.fillWidth: true
      Layout.fillHeight: true
      active: frame.visible
      source: "Panel.qml"
    }
  }
}
