import QtQuick
import QtQuick.Layouts
import "kit/ui"

// Header is the main area's top, the shell's: the project's name, one line of
// what is happening in it (in the accent while it needs you), a way back to
// the projects on a phone and the toggles that open the right panel on its
// tabs, each closing it again when its tab is the one open.
GridLayout {
  id: head

  columns: Omunculus.phone ? 1 : 2
  columnSpacing: Theme.space.gap
  rowSpacing: Theme.space.tight

  RowLayout {
    Layout.fillWidth: true
    spacing: Theme.space.tight

    IconButton {
      visible: Omunculus.phone
      name: "chevron-left"
      tip: "back to the projects"
      onClicked: Omunculus.leave()
    }
    ColumnLayout {
      Layout.fillWidth: true
      Layout.minimumWidth: 0
      spacing: Theme.space.row
      Label {
        Layout.fillWidth: true
        text: Omunculus.project
        font.bold: true
        font.pixelSize: Theme.type.body.size
        elide: Text.ElideRight
      }
      Label {
        Layout.fillWidth: true
        text: Omunculus.current ? Omunculus.current.line : ""
        color: Omunculus.current && Omunculus.current.group === "needs-you" ? Theme.primary : Theme.dim
        font.pixelSize: Theme.type.log.size
        elide: Text.ElideRight
      }
    }
  }

  PanelTabs {}
}
