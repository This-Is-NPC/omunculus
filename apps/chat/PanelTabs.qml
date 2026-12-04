import QtQuick
import "kit/ui"

// PanelTabs is the navigation strip for CHAT and the project views (TREE,
// FILES, COST, JOBS). Active selection uses a plain tonal pill fill with zero
// underlines or accent bars; the accent stays reserved for what waits on you.
Row {
  spacing: Theme.space.line

  Chip {
    visible: !Omunculus.phone
    tonal: true
    text: "CHAT"
    checked: Omunculus.panelTab === ""
    tip: "show the conversation"
    implicitHeight: Theme.size.chip
    onClicked: Omunculus.closePanel()
  }

  Repeater {
    model: Omunculus.panelTabs
    delegate: Chip {
      required property string modelData
      tonal: true
      text: modelData.toUpperCase()
      checked: Omunculus.panelTab === modelData
      implicitHeight: Omunculus.phone ? Theme.size.control : Theme.size.chip
      onClicked: Omunculus.togglePanel(modelData)
    }
  }
}
