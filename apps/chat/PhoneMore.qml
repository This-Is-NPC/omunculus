pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "kit/ui"

// PhoneMore is the mobile MORE screen: one-tap access to COST, JOBS, the
// EXCHANGES toggle, read-only PROJECT SETUP and starting a new chat.
ScrollPage {
  id: page
  objectName: "phoneMore"

  contentWidth: width
  contentHeight: col.implicitHeight + Theme.space.page * 2
  flickableDirection: Flickable.VerticalFlick

  ColumnLayout {
    id: col
    x: Theme.space.inset
    y: Theme.space.inset
    width: page.width - Theme.space.inset * 2
    spacing: Theme.space.tight

    Kicker {
      Layout.fillWidth: true
      text: "MORE" + Theme.type.meta.separator + "PROJECT VIEWS"
      tone: Theme.primary
    }

    component MoreRow: Item {
      id: item
      property string title: ""
      property string subtitle: ""
      property bool accent: false
      property bool toggleable: false
      property bool toggled: false
      signal triggered()

      Layout.fillWidth: true
      implicitHeight: Theme.size.row

      Rectangle {
        anchors.fill: parent
        radius: Theme.space.row
        color: area.containsMouse ? Qt.alpha(Theme.foreground, 0.05) : "transparent"
      }

      RowLayout {
        anchors { fill: parent; leftMargin: Theme.space.gap; rightMargin: Theme.space.gap }
        spacing: Theme.space.gap

        ColumnLayout {
          Layout.fillWidth: true
          Layout.minimumWidth: 0
          spacing: Theme.space.row
          Label {
            Layout.fillWidth: true
            text: item.title
            color: item.accent ? Theme.primary : Theme.foreground
            font.bold: true
            font.pixelSize: Theme.type.body.size
            font.letterSpacing: Theme.type.header.tracking
            elide: Text.ElideRight
          }
          Label {
            Layout.fillWidth: true
            text: item.subtitle
            color: Theme.dim
            font.pixelSize: Theme.type.log.size
            elide: Text.ElideRight
          }
        }

        Dot {
          visible: item.toggleable
          filled: item.toggled
          size: Theme.space.gap
          tone: item.toggled ? Theme.primary : Theme.faint
        }
        Icon {
          visible: !item.toggleable
          name: "chevron-right"
          size: Theme.type.body.size
          color: Theme.faint
        }
      }

      Rectangle {
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: 1
        color: Theme.line
      }

      MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: item.triggered()
      }
    }

    MoreRow {
      title: "COST"
      subtitle: Omunculus.projectSpend.total.usd > 0
        ? "US$ " + Omunculus.projectSpend.total.usd.toFixed(2) + Theme.type.meta.separator + Omunculus.projectSpend.total.replies + " replies"
        : "Project-wide token usage & spend"
      onTriggered: Omunculus.openPanel("cost")
    }

    MoreRow {
      title: "JOBS"
      subtitle: Omunculus.talk.jobs.items.length > 0
        ? Omunculus.talk.jobs.items.length + (Omunculus.talk.jobs.items.length === 1 ? " scheduled job" : " scheduled jobs")
        : "Scheduled jobs & /job triggers"
      onTriggered: Omunculus.openPanel("jobs")
    }

    MoreRow {
      title: "EXCHANGES"
      subtitle: "Agent-to-agent requests" + Theme.type.meta.separator + (Omunculus.showExchanges ? "ON" : "OFF")
      toggleable: true
      toggled: Omunculus.showExchanges
      onTriggered: Omunculus.showExchanges = !Omunculus.showExchanges
    }

    MoreRow {
      title: "PROJECT SETUP"
      subtitle: "Read-only team, workspaces & workflows"
      onTriggered: Omunculus.openSettings()
    }

    MoreRow {
      visible: Omunculus.canWrite && Omunculus.chatKnown
      title: "+ NEW CHAT"
      subtitle: "Start an additional conversation in " + Omunculus.project
      accent: true
      onTriggered: {
        Omunculus.startChat()
        Omunculus.closePanel()
      }
    }
  }
}
