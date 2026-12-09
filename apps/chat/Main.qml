pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "kit/client/Requests.js" as Requests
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

  // Ephemeral secret prompt state (dismissed IDs do not re-pop automatically).
  property var dismissedSecretIds: ({})
  property var activeSecretEntry: null
  property var cachedOmapassAccounts: []
  property bool omapassLoaded: false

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

  function loadOmapassAccounts(targetSocket) {
    if (omapassLoaded)
      return
    const endpoint = targetSocket || Omunculus.socket || Omunculus.client.socket
    if (!endpoint || endpoint === "")
      return
    omapassLoaded = true
    Omunculus.client.http.command(endpoint, "omapass", {}, output => {
      try {
        const parsed = JSON.parse(output)
        if (parsed && parsed.installed && Array.isArray(parsed.accounts))
          cachedOmapassAccounts = parsed.accounts
      } catch (e) {}
    }, () => {
      omapassLoaded = false
    })
  }

  function findPendingSecret() {
    const activeReqs = Omunculus.projectRequests || []
    for (let i = 0; i < activeReqs.length; i++) {
      const req = activeReqs[i]
      if (!req || !req.id || dismissedSecretIds[req.id])
        continue
      if (Requests.pending(req) && Requests.forYou(req, Omunculus.me)) {
        const spec = Requests.secretInput(req)
        if (spec)
          return { projectId: Omunculus.project, socket: Omunculus.socket, request: req, spec: spec }
      }
    }
    const approvals = Omunculus.approvalRequests || []
    for (let i = 0; i < approvals.length; i++) {
      const entry = approvals[i]
      const req = entry && entry.request ? entry.request : null
      if (!req || !req.id || dismissedSecretIds[req.id])
        continue
      if (Requests.pending(req) && Requests.forYou(req, Omunculus.me)) {
        const spec = Requests.secretInput(req)
        if (spec)
          return { projectId: entry.projectId, socket: entry.socket, request: req, spec: spec }
      }
    }
    return null
  }

  function isSecretStillPending(requestId) {
    if (!requestId)
      return false
    const activeReqs = Omunculus.projectRequests || []
    for (let i = 0; i < activeReqs.length; i++) {
      const req = activeReqs[i]
      if (req && req.id === requestId)
        return Requests.pending(req)
    }
    const approvals = Omunculus.approvalRequests || []
    for (let i = 0; i < approvals.length; i++) {
      const entry = approvals[i]
      if (entry && entry.id === requestId)
        return !!entry.pending
    }
    return false
  }

  function syncSecretPrompt() {
    if (secretPromptDialog.open && activeSecretEntry && activeSecretEntry.request) {
      if (!isSecretStillPending(activeSecretEntry.request.id)) {
        secretPromptDialog.open = false
        secretPromptDialog.sending = false
        secretPromptDialog.errorText = ""
        activeSecretEntry = null
      } else {
        return
      }
    }
    const next = findPendingSecret()
    if (!next)
      return
    activeSecretEntry = next
    loadOmapassAccounts(next.socket)
    const spec = next.spec || {}
    secretPromptDialog.projectId = next.projectId || ""
    secretPromptDialog.requestId = next.request.id || ""
    secretPromptDialog.secretName = String(spec.name || "")
    secretPromptDialog.secretLabel = String(spec.label || spec.name || "")
    secretPromptDialog.reason = Requests.question(next.request, false) || String(spec.reason || "")
    secretPromptDialog.oneShot = spec.one_shot !== undefined ? !!spec.one_shot : true
    secretPromptDialog.ttlSeconds = spec.ttl_seconds !== undefined ? Number(spec.ttl_seconds) : 300
    secretPromptDialog.sending = false
    secretPromptDialog.errorText = ""
    secretPromptDialog.open = true
  }

  Component.onCompleted: syncSecretPrompt()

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
    if (codecLoader.item && codecLoader.visible && typeof codecLoader.item.fillComposer === "function") {
      codecLoader.item.fillComposer(prompt)
      return true
    }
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
    } else if (item.kind === "toggle-codec") {
      Omunculus.navigate("chat")
      Omunculus.toggleCodec()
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
          visible: active && !main.showOnboarding && !Omunculus.codecMode && (!Omunculus.phone || Omunculus.panelTab === "")
          source: "Thread.qml"
        }

        // The Codec: the conversation as portraits, a signal and a message box,
        // with the works that run beside it.
        Loader {
          id: codecLoader
          anchors.fill: parent
          active: main.inChat && Omunculus.project !== "" && Omunculus.codecMode
          visible: active && (!Omunculus.phone || Omunculus.panelTab === "")
          source: "CodecView.qml"
        }

        // First-run onboarding view for empty projects (keeps Composer live).
        Loader {
          id: onboardingLoader
          anchors.fill: parent
          active: main.showOnboarding && !Omunculus.codecMode && (!Omunculus.phone || Omunculus.panelTab === "")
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
          Row {
            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: Theme.space.tight
            spacing: Theme.space.gap

            TraceButton {
              role: "primary"
              dense: true
              maximumWidth: Infinity
              text: "COMMAND PALETTE  Ctrl+K"
              onClicked: main.openCommandPalette()
            }
            TraceButton {
              role: "action"
              dense: true
              maximumWidth: Infinity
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

  SecretPromptDialog {
    id: secretPromptDialog
    omapassAccounts: main.cachedOmapassAccounts
    onSubmitted: (value, omapassAccount) => {
      const entry = main.activeSecretEntry
      if (!entry || !entry.request)
        return
      const endpoint = entry.socket || Omunculus.socket || Omunculus.client.socket
      const payload = omapassAccount !== "" ? { omapass_account: omapassAccount } : { value: value }
      secretPromptDialog.sending = true
      secretPromptDialog.errorText = ""
      Omunculus.client.http.provideSecret(endpoint, entry.projectId, entry.request.id, payload, () => {
        secretPromptDialog.sending = false
        secretPromptDialog.open = false
        main.activeSecretEntry = null
        Omunculus.registry.loadProjectRequests({ id: entry.projectId, socket: endpoint })
        if (entry.projectId === Omunculus.project && Omunculus.talk.loaded)
          Omunculus.talk.refresh()
        Omunculus.client.tell("Provided ephemeral secret for " + (entry.spec && entry.spec.name ? entry.spec.name : "request"), false)
        Qt.callLater(main.syncSecretPrompt)
      }, reason => {
        secretPromptDialog.sending = false
        secretPromptDialog.errorText = String(reason || "Failed to provide secret")
      })
    }
    onDenied: {
      const entry = main.activeSecretEntry
      if (!entry || !entry.request) {
        secretPromptDialog.open = false
        main.activeSecretEntry = null
        return
      }
      const req = entry.request
      const convId = req.conversation_id || ""
      const endpoint = entry.socket || Omunculus.socket || Omunculus.client.socket
      if (convId === "" || endpoint === "") {
        main.dismissedSecretIds = Object.assign({}, main.dismissedSecretIds, { [req.id]: true })
        secretPromptDialog.open = false
        main.activeSecretEntry = null
        return
      }
      const opts = req.options || {}
      const denyOption = Object.prototype.hasOwnProperty.call(opts, "deny") ? "deny" : ""
      const payload = Requests.answer(denyOption, "deny", [])
      const path = "/v1/projects/" + encodeURIComponent(entry.projectId)
        + "/conversations/" + encodeURIComponent(convId)
        + "/requests/" + encodeURIComponent(req.id) + "/reply"
      secretPromptDialog.sending = true
      secretPromptDialog.errorText = ""
      Omunculus.client.http.call(endpoint, "POST", path, payload, true, () => {
        secretPromptDialog.sending = false
        secretPromptDialog.open = false
        main.activeSecretEntry = null
        Omunculus.registry.loadProjectRequests({ id: entry.projectId, socket: endpoint })
        if (entry.projectId === Omunculus.project && Omunculus.talk.loaded)
          Omunculus.talk.refresh()
        Omunculus.client.tell("Denied secret request in " + entry.projectId, false)
        Qt.callLater(main.syncSecretPrompt)
      }, reason => {
        secretPromptDialog.sending = false
        secretPromptDialog.errorText = String(reason || "Failed to deny secret request")
      })
    }
    onDismissed: {
      if (main.activeSecretEntry && main.activeSecretEntry.request && main.activeSecretEntry.request.id) {
        main.dismissedSecretIds = Object.assign({}, main.dismissedSecretIds, { [main.activeSecretEntry.request.id]: true })
      }
      main.activeSecretEntry = null
      Qt.callLater(main.syncSecretPrompt)
    }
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
    function onProjectRequestsChanged() {
      main.syncSecretPrompt()
    }
    function onApprovalRequestsChanged() {
      main.syncSecretPrompt()
    }
  }
  Connections {
    target: Omunculus.talk
    function onRequestsChanged() {
      main.syncSecretPrompt()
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
