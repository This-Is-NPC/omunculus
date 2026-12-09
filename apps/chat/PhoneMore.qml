pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "kit/client/Usage.js" as Usage
import "kit/ui"

// PhoneMore is the full Obsidian mobile menu sheet giving instant 1-tap access
// to Analytics, Scheduled Jobs, Settings (9/9), Cost, Exchanges toggle,
// Command Palette (Ctrl+K), Project Setup, and + New Chat.
ScrollPage {
  id: page
  objectName: "phoneMore"

  signal commandPaletteRequested()

  function navigateWorkbench(section, fallbackPanel, fallbackSettings) {
    if (typeof Omunculus.navigate === "function") {
      Omunculus.navigate(section)
      Omunculus.closePanel()
    } else if (fallbackPanel) {
      Omunculus.openPanel(fallbackPanel)
    } else if (fallbackSettings) {
      Omunculus.openSettings()
    }
  }

  function triggerPalette() {
    commandPaletteRequested()
    if (typeof Omunculus.requestPalette === "function") {
      Omunculus.closePanel()
      Omunculus.requestPalette()
    } else if (typeof Omunculus.openPalette === "function") {
      Omunculus.closePanel()
      Omunculus.openPalette()
    } else if ("paletteOpen" in Omunculus) {
      Omunculus.closePanel()
      Omunculus.paletteOpen = true
    } else {
      fallbackPalette.open()
    }
  }

  contentWidth: width
  contentHeight: col.implicitHeight + Theme.space.page * 2
  flickableDirection: Flickable.VerticalFlick

  ColumnLayout {
    id: col
    x: Theme.space.inset
    y: Theme.space.inset
    width: Math.max(0, page.width - Theme.space.inset * 2)
    spacing: Theme.space.tight

    Kicker {
      Layout.fillWidth: true
      text: "MORE" + Theme.type.meta.separator + "WORKBENCHES"
      tone: Theme.primary
    }

    component MoreRow: Rectangle {
      id: item
      property string icon: ""
      property string title: ""
      property string subtitle: ""
      property string badge: ""
      property bool accent: false
      property bool toggleable: false
      property bool toggled: false
      signal triggered()

      Layout.fillWidth: true
      implicitHeight: Theme.size.row
      radius: Theme.radius.card
      color: area.containsMouse ? Theme.elevated : Theme.surface
      border.color: item.accent ? Qt.alpha(Theme.primary, 0.4) : Theme.rim
      border.width: 1
      Behavior on color { ColorAnimation { duration: Theme.reducedMotion ? 0 : 120 } }

      RowLayout {
        anchors { fill: parent; leftMargin: Theme.space.inset; rightMargin: Theme.space.inset }
        spacing: Theme.space.gap

        Icon {
          visible: item.icon !== ""
          name: item.icon
          size: Theme.type.cardBody.size
          color: item.accent ? Theme.primary : (item.toggleable && item.toggled ? Theme.primary : Theme.secondary)
        }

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

        Rectangle {
          visible: item.badge !== ""
          implicitWidth: badgeLbl.implicitWidth + Theme.space.gap
          implicitHeight: Theme.size.mark + Theme.space.row
          radius: Theme.radius.tag
          color: Qt.alpha(Theme.primary, 0.14)
          border.color: Qt.alpha(Theme.primary, 0.4)
          border.width: 1
          Label {
            id: badgeLbl
            anchors.centerIn: parent
            text: item.badge
            color: Theme.primary
            font.pixelSize: Theme.type.header.size
            font.letterSpacing: Theme.type.header.tracking
            font.bold: true
          }
        }

        Dot {
          visible: item.toggleable
          filled: item.toggled
          size: Theme.size.dot
          tone: item.toggled ? Theme.primary : Theme.faint
        }
        Icon {
          visible: !item.toggleable
          name: "chevron-right"
          size: Theme.type.body.size
          color: Theme.faint
        }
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
      icon: "analytics"
      title: "ANALYTICS"
      subtitle: "Cross-project spend, usage trends & telemetry"
      onTriggered: page.navigateWorkbench("analytics", "cost", false)
    }

    MoreRow {
      icon: "jobs"
      title: "SCHEDULED JOBS"
      subtitle: Omunculus.talk.jobs.items.length > 0
        ? Omunculus.talk.jobs.items.length + (Omunculus.talk.jobs.items.length === 1 ? " scheduled job" : " scheduled jobs")
        : "Scheduled jobs & /job triggers"
      onTriggered: page.navigateWorkbench("jobs", "jobs", false)
    }

    MoreRow {
      icon: "settings"
      title: "SETTINGS"
      subtitle: "Workspace, Capabilities, Access & Runtime"
      badge: "9/9"
      onTriggered: page.navigateWorkbench("settings", null, true)
    }

    Kicker {
      Layout.fillWidth: true
      Layout.topMargin: Theme.space.tight
      text: "INSPECTOR & TOOLS"
      tone: Theme.secondary
    }

    MoreRow {
      icon: "cost"
      title: "COST"
      subtitle: Omunculus.projectSpend.total.usd > 0
        ? Usage.money(Omunculus.projectSpend.total.usd) + Theme.type.meta.separator + Omunculus.projectSpend.total.replies + " replies"
        : "Project-wide token usage & model ledger"
      onTriggered: Omunculus.openPanel("cost")
    }

    MoreRow {
      icon: "compare"
      title: "EXCHANGES"
      subtitle: "Agent-to-agent requests" + Theme.type.meta.separator + (Omunculus.showExchanges ? "ON" : "OFF")
      toggleable: true
      toggled: Omunculus.showExchanges
      onTriggered: Omunculus.showExchanges = !Omunculus.showExchanges
    }

    MoreRow {
      icon: "step"
      title: "COMMAND PALETTE"
      subtitle: "Quick jump to views, panels & actions"
      badge: "CTRL+K"
      onTriggered: page.triggerPalette()
    }

    MoreRow {
      icon: "info"
      title: "PROJECT SETUP"
      subtitle: "Read-only team, workspaces & workflows summary"
      onTriggered: Omunculus.openSettings()
    }

    Kicker {
      visible: Omunculus.canWrite && Omunculus.chatKnown
      Layout.fillWidth: true
      Layout.topMargin: Theme.space.tight
      text: "SESSION"
      tone: Theme.dim
    }

    MoreRow {
      visible: Omunculus.canWrite && Omunculus.chatKnown
      icon: "plus"
      title: "NEW CHAT"
      subtitle: "Start an additional conversation in " + Omunculus.project
      accent: true
      onTriggered: {
        Omunculus.startChat()
        Omunculus.closePanel()
      }
    }
  }

  CommandPalette {
    id: fallbackPalette
    items: [
      { id: "chat", group: "Navigate", title: "Chat", subtitle: "Return to conversation thread", icon: "quote" },
      { id: "approvals", group: "Navigate", title: "Approvals", subtitle: "Pending requests waiting on you", icon: "approvals" },
      { id: "artifacts", group: "Navigate", title: "Artifacts Workbench", subtitle: "Browse project artifacts & versions", icon: "artifacts" },
      { id: "analytics", group: "Navigate", title: "Analytics", subtitle: "Usage, spend & telemetry", icon: "analytics" },
      { id: "jobs", group: "Navigate", title: "Scheduled Jobs", subtitle: "View and schedule recurring jobs", icon: "jobs" },
      { id: "settings", group: "Navigate", title: "Settings (9/9)", subtitle: "Unified project settings workbench", icon: "settings" },
      { id: "cost", group: "Panels", title: "Cost & Model Ledger", subtitle: "Open project spend panel", icon: "cost" },
      { id: "tree", group: "Panels", title: "Work Tree", subtitle: "Open branch & agent work explorer", icon: "git-branch" },
      { id: "setup", group: "Actions", title: "Project Setup", subtitle: "Open read-only setup dialog", icon: "info" },
      { id: "exchanges", group: "Actions", title: "Toggle Exchanges", subtitle: Omunculus.showExchanges ? "Hide agent exchanges" : "Show agent exchanges", icon: "compare" },
      { id: "new-chat", group: "Actions", title: "New Chat", subtitle: "Start a fresh conversation", icon: "plus" }
    ]
    onPicked: entry => {
      if (!entry) return
      if (entry.id === "chat") page.navigateWorkbench("chat", "", false)
      else if (entry.id === "approvals") page.navigateWorkbench("approvals", "", false)
      else if (entry.id === "artifacts") page.navigateWorkbench("artifacts", "files", false)
      else if (entry.id === "analytics") page.navigateWorkbench("analytics", "cost", false)
      else if (entry.id === "jobs") page.navigateWorkbench("jobs", "jobs", false)
      else if (entry.id === "settings") page.navigateWorkbench("settings", null, true)
      else if (entry.id === "cost") Omunculus.openPanel("cost")
      else if (entry.id === "tree") Omunculus.openPanel("tree")
      else if (entry.id === "setup") Omunculus.openSettings()
      else if (entry.id === "exchanges") Omunculus.showExchanges = !Omunculus.showExchanges
      else if (entry.id === "new-chat") { Omunculus.startChat(); Omunculus.closePanel() }
    }
  }
}
