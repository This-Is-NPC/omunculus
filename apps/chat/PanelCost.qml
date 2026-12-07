pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "kit/ui"
import "kit/views"

// PanelCost is the COST tab: exposes CostView's upgraded BY WORK / BY AGENT
// views and built-in Model Cost Ledger across every readable conversation of
// the project, plus a quick jump into full Analytics.
Item {
  id: page
  objectName: "panelCost"

  property alias by: costView.by
  property alias ledgerExpanded: costView.ledgerExpanded

  signal leave()

  function openAnalytics() {
    if (typeof Omunculus.navigate === "function") {
      Omunculus.navigate("analytics")
      Omunculus.closePanel()
    }
  }

  ColumnLayout {
    anchors.fill: parent
    spacing: Theme.space.gap

    // Compact action strip: toggle CostView's Model Ledger + jump to Analytics
    Rectangle {
      id: headerCard
      Layout.fillWidth: true
      implicitHeight: headerGrid.implicitHeight + Theme.space.gap * 2
      clip: true
      radius: Theme.radius.panel
      color: Theme.surface
      border.color: Theme.rim
      border.width: 1

      GridLayout {
        id: headerGrid
        anchors { fill: parent; leftMargin: Theme.space.inset; rightMargin: Theme.space.inset; topMargin: Theme.space.gap; bottomMargin: Theme.space.gap }
        columns: headerCard.width < 380 ? 1 : 2
        columnSpacing: Theme.space.tight
        rowSpacing: Theme.space.tight

        RowLayout {
          Layout.fillWidth: true
          Layout.minimumWidth: 0
          spacing: Theme.space.tight

          Icon { name: "cost"; size: Theme.type.body.size; color: Theme.primary }
          Label {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: costView.modelLedger && costView.modelLedger.length > 0
              ? (costView.modelLedger.length + (costView.modelLedger.length === 1 ? " MODEL" : " MODELS"))
              : "PROJECT SPEND"
            color: Theme.foreground
            font.bold: true
            font.pixelSize: Theme.type.meta.size
            font.letterSpacing: Theme.type.meta.tracking
            elide: Text.ElideRight
          }
        }

        Flow {
          Layout.fillWidth: headerCard.width < 380
          Layout.alignment: headerCard.width < 380 ? Qt.AlignLeft : Qt.AlignVCenter
          spacing: Theme.space.tight

          Chip {
            visible: costView.modelLedger && costView.modelLedger.length > 0
            tonal: true
            text: costView.ledgerExpanded ? "HIDE LEDGER" : "MODEL LEDGER"
            checked: costView.ledgerExpanded
            onClicked: costView.ledgerExpanded = !costView.ledgerExpanded
          }
          Chip {
            tonal: true
            icon: "analytics"
            text: "ANALYTICS"
            tip: "open full analytics workbench"
            onClicked: page.openAnalytics()
          }
        }
      }
    }

    // Core upgraded CostView (BY WORK / BY AGENT + Model Cost Ledger)
    CostView {
      id: costView
      Layout.fillWidth: true
      Layout.fillHeight: true
      app: Omunculus.talk
      scope: "project"
      spend: Omunculus.projectSpend
      progress: Omunculus.projectProgress
      onLeave: {
        page.leave()
        Omunculus.closePanel()
      }
    }
  }
}
