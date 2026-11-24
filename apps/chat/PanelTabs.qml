import QtQuick
import "kit/ui"

// PanelTabs is the toggles of the right panel: one chip per tab, the open one
// checked, each closing the panel when its tab is the one open. A selected tab
// is a plain state, not the accent, which marks only what waits for you.
Row {
  spacing: Theme.space.tight

  Repeater {
    model: Omunculus.panelTabs
    delegate: Chip {
      required property string modelData
      text: modelData.toUpperCase()
      checked: Omunculus.panelTab === modelData
      accent: Theme.foreground
      implicitHeight: Omunculus.phone ? Theme.size.control : Theme.size.chip
      onClicked: Omunculus.togglePanel(modelData)
    }
  }
}
