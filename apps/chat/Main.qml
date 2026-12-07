pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "kit/ui"

// Main is the unified Obsidian workspace content:
// - Desktop (wide): left rail Sidebar, top Header bar, active section view
//   (Project Chat with Thread/Onboarding + docked right Panel, Approvals Queue,
//   Artifacts Workbench, Scheduled Jobs, Analytics, Settings, or Conflict
//   Resolver), plus global Ctrl+K CommandPalette overlay.
// - Desktop (medium): right panel overlays the thread's right edge.
// - Phone (< 700 px): sidebar is the first screen; picking a project or
//   workspace section opens it full-screen with a back chevron and PhoneNav.
Rectangle {
  id: main
  objectName: "chatMain"

  // How wide a toast may be.
  readonly property int toastWidth: 340
  // Whether the settings dialog is on screen, and its size, for the harness.
  readonly property alias settingsVisible: settings.visible
  readonly property alias settingsWidth: settings.width
  readonly property alias settingsHeight: settings.height

  readonly property bool inChat: Omunculus.activeSection === "chat"
  readonly property bool showMainPane: !Omunculus.phone || Omunculus.project !== "" || !inChat
  readonly property bool showHeader: Omunculus.project !== "" || !inChat
  readonly property bool showOnboarding: inChat
    && Omunculus.project !== ""
    && Omunculus.chatKnown
    && Omunculus.chat.create
    && Omunculus.talk.conversationId === ""
    && !Omunculus.isOnboardingDismissed(Omunculus.project)

  color: Theme.canvas
  border.color: Theme.rim

  function openCommandPalette() {
    commandPalette.items = Omunculus.paletteItems()
    commandPalette.open()
  }

  function findChildNamed(item, name) {
    if (!item)
      return null
    if (item.objectName === name)
      return item
    const kids = item.data || []
    for (let i = 0; i < kids.length; i++) {
      const found = findChildNamed(kids[i], name)
      if (found)
        return found
    }
    return null
  }

  function fillActiveComposer(prompt) {
    if (onboardingLoader.item && onboardingLoader.visible && typeof onboardingLoader.item.fillComposer === "function") {
      onboardingLoader.item.fillComposer(prompt)
      return true
    }
    const target = findChildNamed(threadLoader.item, "chatComposer")
      || findChildNamed(threadLoader.item, "startComposer")
    if (target) {
      target.text = prompt
      target.forceActiveFocus()
      return true
    }
    return false
  }

  function handleStarter(prompt) {
    const text = String(prompt || "")
    if (text === "")
      return
    if (text.trim() === "/job") {
      Omunculus.openJobForm("")
      return
    }
    if (text.trim().startsWith("/") || text.endsWith(" ")) {
      if (!fillActiveComposer(text)) {
        Omunculus.dismissOnboarding(Omunculus.project)
        Qt.callLater(() => fillActiveComposer(text))
      }
      return
    }
    if (Omunculus.canWrite && Omunculus.chatKnown) {
      Omunculus.talk.send(text, Omunculus.sendWork, [])
    } else {
      fillActiveComposer(text)
    }
  }

  function runPaletteItem(item) {
    if (!item)
      return
    if (item.kind === "section") {
      Omunculus.navigate(item.section)
    } else if (item.kind === "project") {
      Omunculus.pick(item.projectId)
    } else if (item.kind === "approval") {
      Omunculus.pendingApprovalId = item.requestId || ""
      Omunculus.navigate("approvals")
    } else if (item.kind === "job") {
      if (Omunculus.project !== "")
        Omunculus.openJobForm("")
      else
        Omunculus.navigate("jobs")
    } else if (item.kind === "prompt") {
      Omunculus.navigate("chat")
      if (Omunculus.project === "" && Omunculus.entries.length > 0)
        Omunculus.pick(Omunculus.entries[0].id)
      Qt.callLater(() => handleStarter(item.prompt || ""))
    } else if (item.kind === "new-project") {
      newProject.open()
    } else if (item.kind === "new-chat") {
      Omunculus.navigate("chat")
      Omunculus.startChat()
    }
  }

  RowLayout {
    anchors { fill: parent; margins: 1 }
    spacing: 0

    Sidebar {
      id: sidebar
      visible: !Omunculus.phone || !main.showMainPane
      Layout.fillHeight: true
      Layout.fillWidth: Omunculus.phone
      Layout.preferredWidth: sidebar.strip ? Omunculus.stripWidth : Omunculus.sidebarWidth
      onNewProject: newProject.open()
    }
    Rectangle { visible: !Omunculus.phone; Layout.fillHeight: true; width: 1; color: Theme.rim }

    // The active workspace section or calm launch screen.
    ColumnLayout {
      visible: main.showMainPane
      Layout.fillWidth: true
      Layout.fillHeight: true
      spacing: 0

      Header {
        visible: main.showHeader
        Layout.fillWidth: true
      }
      Rectangle { visible: main.showHeader; Layout.fillWidth: true; height: 1; color: Theme.rim }

      Item {
        clip: true
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: 0
        Layout.preferredHeight: 0

        // Main thread (always active when a project is open in chat; hidden
        // while OnboardingView is shown or on phone while a panel tab is shown).
        Loader {
          id: threadLoader
          anchors.fill: parent
          active: main.inChat && Omunculus.project !== ""
          visible: active && !main.showOnboarding && (!Omunculus.phone || Omunculus.panelTab === "")
          source: "Thread.qml"
        }

        // First-run onboarding view for empty projects (keeps Composer live).
        Loader {
          id: onboardingLoader
          anchors.fill: parent
          active: main.showOnboarding && (!Omunculus.phone || Omunculus.panelTab === "")
          visible: active
          source: "OnboardingView.qml"
        }
        Connections {
          target: onboardingLoader.item
          ignoreUnknownSignals: true
          function onStarterPicked(prompt) { main.handleStarter(prompt) }
          function onDismissed() { Omunculus.dismissOnboarding(Omunculus.project) }
        }

        // Calm minimal launch state when no project is selected in Project Chat.
        ColumnLayout {
          anchors.centerIn: parent
          visible: main.inChat && Omunculus.project === ""
          width: Math.min(parent.width - Theme.space.page * 2, 520)
          spacing: Theme.space.gap

          Label {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: "OMUNCULUS" + Theme.type.meta.separator + "WORKSPACE"
            color: Theme.faint
            font.bold: true
            font.pixelSize: Theme.type.header.size
            font.letterSpacing: Theme.type.section.tracking
          }
          Label {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: "Pick a project from the rail or jump anywhere with Ctrl+K."
            color: Theme.foreground
            font.pixelSize: Theme.type.cardBody.size
          }
          Flow {
            Layout.alignment: Qt.AlignHCenter
            Layout.maximumWidth: parent.width
            Layout.topMargin: Theme.space.tight
            spacing: Theme.space.gap

            Chip {
              text: "COMMAND PALETTE  Ctrl+K"
              onClicked: main.openCommandPalette()
            }
            Chip {
              tonal: true
              icon: "plus"
              text: "NEW PROJECT"
              enabled: Omunculus.connected
              onClicked: newProject.open()
            }
          }
          Label {
            visible: !Omunculus.phone
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: "Ctrl+K command palette" + Theme.type.meta.separator + "Ctrl+B fold rail" + Theme.type.meta.separator + "/ search projects"
            color: Theme.faint
            font.pixelSize: Theme.type.log.size
          }
        }

        // Cross-project Approvals Queue.
        Loader {
          anchors.fill: parent
          active: Omunculus.activeSection === "approvals"
          visible: active
          source: "ApprovalsView.qml"
        }

        // Artifacts Workbench (self-contained component).
        Loader {
          anchors.fill: parent
          active: Omunculus.activeSection === "artifacts"
          visible: active
          source: "ArtifactsWorkbench.qml"
        }

        // Analytics Dashboard (self-contained component).
        Loader {
          anchors.fill: parent
          active: Omunculus.activeSection === "analytics"
          visible: active
          source: "AnalyticsView.qml"
        }

        // Settings Workbench (self-contained component).
        Loader {
          anchors.fill: parent
          active: Omunculus.activeSection === "settings"
          visible: active
          source: "SettingsWorkbench.qml"
        }

        // Merge Conflict Resolver.
        Loader {
          anchors.fill: parent
          active: Omunculus.activeSection === "conflicts"
          visible: active
          source: "ConflictResolverView.qml"
        }

        // Dedicated Scheduled Jobs view.
        Item {
          anchors.fill: parent
          visible: Omunculus.activeSection === "jobs"

          Loader {
            anchors { fill: parent; margins: Theme.space.page }
            active: Omunculus.activeSection === "jobs" && Omunculus.project !== ""
            visible: active
            source: "PanelJobs.qml"
          }

          ColumnLayout {
            anchors.centerIn: parent
            visible: Omunculus.activeSection === "jobs" && Omunculus.project === ""
            width: Math.min(parent.width - Theme.space.page * 2, 480)
            spacing: Theme.space.gap

            Label {
              Layout.fillWidth: true
              horizontalAlignment: Text.AlignHCenter
              text: "SCHEDULED JOBS"
              color: Theme.faint
              font.bold: true
              font.pixelSize: Theme.type.header.size
              font.letterSpacing: Theme.type.section.tracking
            }
            Label {
              Layout.fillWidth: true
              horizontalAlignment: Text.AlignHCenter
              wrapMode: Text.WordWrap
              text: "Select a project to view and manage its scheduled jobs."
              color: Theme.dim
              font.pixelSize: Theme.type.body.size
            }
            Flow {
              Layout.alignment: Qt.AlignHCenter
              Layout.maximumWidth: parent.width
              spacing: Theme.space.tight
              Repeater {
                model: Omunculus.entries
                delegate: Chip {
                  required property var modelData
                  tonal: true
                  icon: "folder"
                  text: modelData.id
                  onClicked: {
                    Omunculus.pick(modelData.id)
                    Omunculus.navigate("jobs")
                  }
                }
              }
            }
          }
        }

        // On a medium window the panel lays over the thread's right.
        PanelFrame {
          visible: main.inChat && Omunculus.size === "medium" && Omunculus.panelOpen
          anchors { top: parent.top; right: parent.right; bottom: parent.bottom }
          width: Omunculus.panelWidth
          border.color: Theme.rim
        }

        // On a phone, TREE / FILES / COST / JOBS fill the main pane cleanly.
        PanelFrame {
          visible: main.inChat && Omunculus.phone && Omunculus.panelOpen
          anchors.fill: parent
        }

        // On a phone, MORE fills the main pane cleanly.
        Loader {
          anchors.fill: parent
          active: main.inChat && Omunculus.phone && Omunculus.panelTab === "more"
          visible: active
          source: "PhoneMore.qml"
        }
      }

      // 1st-class Mobile Bottom Navigation Bar (CHAT · TREE · FILES · MORE)
      PhoneNav {
        visible: main.inChat && Omunculus.phone && Omunculus.project !== ""
        Layout.fillWidth: true
      }
    }

    Rectangle { visible: main.inChat && Omunculus.panelDocked && Omunculus.panelOpen; Layout.fillHeight: true; width: 1; color: Theme.rim }
    PanelFrame {
      visible: main.inChat && Omunculus.panelDocked && Omunculus.panelOpen
      Layout.fillHeight: true
      Layout.preferredWidth: Omunculus.panelWidth
    }
  }

  ToastStack {
    anchors { right: parent.right; bottom: parent.bottom; margins: Theme.space.page }
    width: Math.min(main.toastWidth, main.width - 2 * Theme.space.page)
    maxHeight: main.height / 2
    notices: Omunculus.client.notices.items
    onDismissed: id => Omunculus.client.notices.dismiss(id)
  }

  CommandPalette {
    id: commandPalette
    placeholder: "Jump to project, section, approval, or /action..."
    onPicked: item => main.runPaletteItem(item)
  }

  NewProjectDialog {
    id: newProject
    client: Omunculus.client
    onRegistered: id => Omunculus.registry.loadProjects()
  }

  SettingsDialog {
    id: settings
  }
  Connections {
    target: Omunculus
    function onSettingsOpenChanged() {
      if (Omunculus.settingsOpen)
        settings.open()
      else
        settings.close()
    }
    function onPaletteRequested() {
      main.openCommandPalette()
    }
  }
  // The dialog's own closed signal, listened to beside the kit's handler
  // rather than replacing it: its hint timer and focus return still run.
  Connections {
    target: settings
    function onClosed() { Omunculus.closeSettings() }
  }

  Shortcut { sequences: ["Ctrl+K"]; onActivated: main.openCommandPalette() }
  Shortcut { sequence: "Ctrl+B"; enabled: !Omunculus.phone; onActivated: Omunculus.sidebarFolded = !Omunculus.sidebarFolded }
  Shortcut { sequence: "/"; enabled: !Omunculus.phone || Omunculus.project === ""; onActivated: sidebar.search() }
}
