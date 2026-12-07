pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "kit/ui"
import "kit/views"

// PanelFiles is the FILES tab: the project's artifacts across every readable
// conversation, by work or by name, framed with an action-first header showing
// live retention badges and a quick jump into the full Artifacts Workbench.
Item {
  id: page
  objectName: "panelFiles"

  signal leave()

  readonly property var retentionCounts: {
    const items = Array.isArray(artifactsView.items) ? artifactsView.items : []
    let saved = 0
    let temp = 0
    for (const art of items) {
      if (!art)
        continue
      const versions = Array.isArray(art.versions) ? art.versions : []
      const latest = versions.length > 0 ? versions[versions.length - 1] : null
      const ret = String(art.retention || (latest && latest.retention) || "saved").toLowerCase()
      if (ret === "temp" || ret === "temporary")
        temp++
      else
        saved++
    }
    return { saved: saved, temp: temp, total: items.length }
  }

  function openWorkbench() {
    if (typeof Omunculus.navigate === "function") {
      Omunculus.navigate("artifacts")
      Omunculus.closePanel()
    }
  }

  ColumnLayout {
    anchors.fill: parent
    spacing: Theme.space.gap

    // Action-first header with SAVED/TEMP retention badges + Open Workbench button
    Rectangle {
      Layout.fillWidth: true
      implicitHeight: headerRow.implicitHeight + Theme.space.gap * 2
      radius: Theme.radius.panel
      color: Theme.surface
      border.color: Theme.rim
      border.width: 1

      RowLayout {
        id: headerRow
        anchors { fill: parent; leftMargin: Theme.space.inset; rightMargin: Theme.space.inset; topMargin: Theme.space.gap; bottomMargin: Theme.space.gap }
        spacing: Theme.space.tight

        Icon { name: "artifacts"; size: Theme.type.body.size; color: Theme.primary }

        // Saved retention pill
        Rectangle {
          visible: page.retentionCounts.saved > 0
          implicitWidth: savedLbl.implicitWidth + Theme.space.gap
          implicitHeight: Theme.size.mark + Theme.space.row
          radius: Theme.radius.tag
          color: Qt.alpha(Theme.success, 0.14)
          border.color: Qt.alpha(Theme.success, 0.4)
          border.width: 1
          Label {
            id: savedLbl
            anchors.centerIn: parent
            text: "SAVED " + page.retentionCounts.saved
            color: Theme.success
            font.pixelSize: Theme.type.header.size
            font.letterSpacing: Theme.type.header.tracking
            font.bold: true
          }
        }

        // Temporary retention pill
        Rectangle {
          visible: page.retentionCounts.temp > 0
          implicitWidth: tempLbl.implicitWidth + Theme.space.gap
          implicitHeight: Theme.size.mark + Theme.space.row
          radius: Theme.radius.tag
          color: Qt.alpha(Theme.warning, 0.14)
          border.color: Qt.alpha(Theme.warning, 0.4)
          border.width: 1
          Label {
            id: tempLbl
            anchors.centerIn: parent
            text: "TEMP " + page.retentionCounts.temp
            color: Theme.warning
            font.pixelSize: Theme.type.header.size
            font.letterSpacing: Theme.type.header.tracking
            font.bold: true
          }
        }

        Label {
          visible: page.retentionCounts.total === 0
          text: "ARTIFACTS"
          color: Theme.dim
          font.pixelSize: Theme.type.meta.size
          font.letterSpacing: Theme.type.meta.tracking
        }

        Item { Layout.fillWidth: true }

        Chip {
          tonal: true
          icon: "open"
          text: "OPEN WORKBENCH"
          tip: "open the full Artifacts Workbench"
          onClicked: page.openWorkbench()
        }
      }
    }

    // ArtifactsView kept directly discoverable in the visual tree for harness checks.
    ArtifactsView {
      id: artifactsView
      Layout.fillWidth: true
      Layout.fillHeight: true
      app: Omunculus.talk
      scope: "project"
      progress: Omunculus.projectProgress
      // Set once `app` is, so the view reads the files then.
      Component.onCompleted: shown = true
      onLeave: {
        page.leave()
        Omunculus.closePanel()
      }
    }
  }
}
