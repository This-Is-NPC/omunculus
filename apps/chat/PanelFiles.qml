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
      implicitHeight: headerFlow.implicitHeight + Theme.space.gap * 2
      clip: true
      radius: Theme.radius.panel
      color: Theme.surface
      border.color: Theme.rim
      border.width: 1

      Flow {
        id: headerFlow
        anchors {
          left: parent.left
          right: parent.right
          top: parent.top
          leftMargin: Theme.space.inset
          rightMargin: Theme.space.inset
          topMargin: Theme.space.gap
        }
        spacing: Theme.space.tight

        Item {
          implicitWidth: Theme.type.body.size
          implicitHeight: Theme.size.chip
          Icon {
            anchors.centerIn: parent
            name: "artifacts"
            size: Theme.type.body.size
            color: Theme.primary
          }
        }

        // Saved retention pill
        Item {
          visible: page.retentionCounts.saved > 0
          implicitWidth: savedPill.implicitWidth
          implicitHeight: Theme.size.chip

          Rectangle {
            id: savedPill
            anchors.verticalCenter: parent.verticalCenter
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
        }

        // Temporary retention pill
        Item {
          visible: page.retentionCounts.temp > 0
          implicitWidth: tempPill.implicitWidth
          implicitHeight: Theme.size.chip

          Rectangle {
            id: tempPill
            anchors.verticalCenter: parent.verticalCenter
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
        }

        Item {
          visible: page.retentionCounts.total === 0
          implicitWidth: emptyLbl.implicitWidth
          implicitHeight: Theme.size.chip

          Label {
            id: emptyLbl
            anchors.verticalCenter: parent.verticalCenter
            text: "ARTIFACTS"
            color: Theme.dim
            font.pixelSize: Theme.type.meta.size
            font.letterSpacing: Theme.type.meta.tracking
          }
        }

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
