import QtQuick
import QtQuick.Layouts
import "kit/ui"

// PanelFrame frames the active project view (TREE, FILES, COST, JOBS):
// - On desktop: tab heading + close button above Panel.qml.
// - On a phone: clean sub-header when opened from MORE (COST / JOBS) with a
//   ← MORE back control, while TREE and FILES stay full-bleed with zero
//   redundant chrome between Header and PhoneNav.
Rectangle {
  id: frame

  readonly property bool phoneSubView: Omunculus.phone && (Omunculus.panelTab === "cost" || Omunculus.panelTab === "jobs")
  readonly property bool showBar: !Omunculus.phone || phoneSubView

  color: Theme.background

  ColumnLayout {
    anchors.fill: parent
    spacing: 0

    RowLayout {
      visible: frame.showBar
      Layout.fillWidth: true
      Layout.leftMargin: Theme.space.inset
      Layout.rightMargin: Theme.space.gap
      Layout.topMargin: Theme.space.tight
      Layout.bottomMargin: Theme.space.tight
      spacing: Theme.space.tight

      Chip {
        visible: frame.phoneSubView
        tonal: true
        icon: "chevron-left"
        text: "MORE"
        tip: "back to more views"
        onClicked: Omunculus.openPanel("more")
      }
      Label {
        Layout.fillWidth: true
        text: Omunculus.panelTab.toUpperCase()
        color: Theme.dim
        font.pixelSize: Theme.type.section.size
        font.letterSpacing: Theme.type.section.tracking
        font.bold: true
      }
      IconButton {
        visible: !Omunculus.phone
        name: "close"
        quiet: true
        tip: "close the panel"
        onClicked: Omunculus.closePanel()
      }
    }
    Rectangle { visible: frame.showBar; Layout.fillWidth: true; height: 1; color: Theme.line }
    Loader {
      Layout.fillWidth: true
      Layout.fillHeight: true
      active: frame.visible
      source: "Panel.qml"
    }
  }
}
