import QtQuick
import QtQuick.Dialogs
import QtQuick.Layouts
import Quickshell

// NewProjectDialog opens or creates a project on the local server through
// `client` (`Project`): either from any local folder (Git optional) or by
// cloning a Git / GitHub repository into a chosen parent directory.
ModalDialog {
  id: dialog

  property var client: null
  property bool sending: false
  property string mode: "folder"
  property bool gitInit: false
  property bool idTouched: false
  property string selectedPreset: "standard"
  property var presets: [{ name: "standard", description: "Standard multi-agent team preset" }]
  property bool loadingRepos: false
  property bool reposLoaded: false
  property bool ghReposAvailable: false
  property var ghRepos: []

  readonly property bool canSubmit: {
    if (sending || idField.input.text.trim() === "")
      return false
    if (mode === "git")
      return repoField.input.text.trim() !== "" && destInput.text.trim() !== ""
    return folderInput.text.trim() !== ""
  }

  readonly property var filteredRepos: {
    const query = repoFilter.text.trim().toLowerCase()
    if (!Array.isArray(ghRepos))
      return []
    if (query === "")
      return ghRepos
    return ghRepos.filter(repo => {
      const full = String(repo.full_name || "").toLowerCase()
      const desc = String(repo.description || "").toLowerCase()
      return full.indexOf(query) !== -1 || desc.indexOf(query) !== -1
    })
  }

  readonly property string cloneTargetPreview: {
    const parent = destInput.text.trim().replace(/\/+$/, "")
    const repo = repoFolderName(repoField.input.text)
    if (parent === "" || repo === "")
      return ""
    return parent + "/" + repo
  }

  signal registered(string id)

  maxWidth: Theme.size.modalWidth
  enter: null
  exit: null

  function slugify(text) {
    return String(text || "")
      .trim()
      .toLowerCase()
      .replace(/\.git$/i, "")
      .replace(/[^a-z0-9_-]+/g, "-")
      .replace(/^[-_]+|[-_]+$/g, "")
  }

  function repoFolderName(url) {
    const raw = String(url || "").trim().replace(/\/+$/, "")
    if (raw === "")
      return ""
    const parts = raw.split(/[\/:]/)
    const last = parts[parts.length - 1] || ""
    return last.replace(/\.git$/i, "")
  }

  function folderBasename(path) {
    const raw = String(path || "").trim().replace(/\/+$/, "")
    if (raw === "")
      return ""
    const parts = raw.split("/")
    return parts[parts.length - 1] || ""
  }

  function presetLabel(name) {
    for (let i = 0; i < presets.length; i++) {
      if (presets[i].name === name)
        return presets[i].description ? (presets[i].name + " — " + presets[i].description) : presets[i].name
    }
    return name
  }

  function presetOptions() {
    return Array.isArray(presets) ? presets.map(p => p.name) : ["standard"]
  }

  function syncDerivedId(sourceName) {
    if (idTouched)
      return
    const next = slugify(sourceName)
    if (next !== "")
      idField.input.text = next
  }

  function loadPresets() {
    if (!client || typeof client.listProjectPresets !== "function")
      return
    client.listProjectPresets(data => {
      const items = data && Array.isArray(data.items) ? data.items : []
      if (items.length > 0) {
        presets = items
        if (!items.some(p => p.name === selectedPreset))
          selectedPreset = items[0].name
      }
    }, () => {})
  }

  function loadGitHubRepos(force) {
    if (!client || typeof client.listGitHubRepos !== "function")
      return
    if (loadingRepos || (reposLoaded && !force))
      return
    loadingRepos = true
    client.listGitHubRepos(data => {
      loadingRepos = false
      reposLoaded = true
      ghReposAvailable = !!(data && data.available)
      ghRepos = data && Array.isArray(data.items) ? data.items : []
    }, () => {
      loadingRepos = false
      reposLoaded = true
      ghReposAvailable = false
      ghRepos = []
    })
  }

  function switchMode(nextMode) {
    if (mode === nextMode)
      return
    mode = nextMode
    failure.text = ""
    if (nextMode === "git") {
      loadGitHubRepos(false)
      syncDerivedId(repoFolderName(repoField.input.text))
      repoField.input.forceActiveFocus()
    } else {
      syncDerivedId(folderBasename(folderInput.text))
      folderInput.forceActiveFocus()
    }
  }

  function submit() {
    if (!canSubmit)
      return
    const id = idField.input.text.trim()
    const payload = mode === "git"
      ? {
          id: id,
          parent_dir: destInput.text.trim(),
          clone_url: repoField.input.text.trim(),
          preset: selectedPreset,
          reuse_existing: true
        }
      : {
          id: id,
          path: folderInput.text.trim(),
          preset: selectedPreset,
          git_init: gitInit,
          reuse_existing: true
        }

    sending = true
    failure.text = ""
    client.createProject(payload, created => {
      sending = false
      dialog.close()
      dialog.registered((created && created.id) || id)
    }, reason => {
      sending = false
      failure.text = reason
    })
  }

  onOpened: {
    mode = "folder"
    gitInit = false
    idTouched = false
    selectedPreset = "standard"
    folderInput.text = ""
    repoField.input.text = ""
    repoFilter.text = ""
    const home = Quickshell.env("HOME") || ""
    destInput.text = home !== "" ? (home + "/Projects") : ""
    idField.input.text = ""
    failure.text = ""
    sending = false
    reposLoaded = false
    ghReposAvailable = false
    ghRepos = []
    loadPresets()
    folderInput.forceActiveFocus()
  }

  contentItem: DialogPanel {
    dialogOpen: dialog.visible
    implicitHeight: form.implicitHeight + Theme.size.topbar + Theme.space.gap
    index: "+"
    title: "new project"
    active: true

    ColumnLayout {
      id: form
      anchors.fill: parent
      spacing: Theme.space.block

      RowLayout {
        Layout.fillWidth: true
        spacing: Theme.space.tight

        Chip {
          icon: "folder"
          text: "FOLDER"
          checked: dialog.mode === "folder"
          tip: "Any local folder — Git optional"
          onClicked: dialog.switchMode("folder")
        }

        Chip {
          icon: "git-branch"
          text: "GIT / GITHUB"
          checked: dialog.mode === "git"
          tip: "Clone a repository or pick from GitHub"
          onClicked: dialog.switchMode("git")
        }

        Item { Layout.fillWidth: true }
      }

      ColumnLayout {
        Layout.fillWidth: true
        visible: dialog.mode === "folder"
        spacing: Theme.space.tight

        Caption { text: "FOLDER" }

        RowLayout {
          Layout.fillWidth: true
          spacing: Theme.space.gap

          SyncedBox {
            id: folderInput
            Layout.fillWidth: true
            Layout.preferredHeight: Theme.size.formControl
            dense: true
            placeholderText: "/path/to/any/folder"
            onTextEdited: dialog.syncDerivedId(dialog.folderBasename(text))
            Keys.onReturnPressed: idField.input.forceActiveFocus()
          }

          TraceButton {
            role: "action"
            dense: true
            icon: "folder"
            text: "BROWSE"
            tip: "Choose a project folder"
            Layout.preferredHeight: Theme.size.formControl
            onClicked: folderPicker.open()
          }
        }
      }

      ColumnLayout {
        Layout.fillWidth: true
        visible: dialog.mode === "git"
        spacing: Theme.space.gap

        ColumnLayout {
          Layout.fillWidth: true
          visible: dialog.loadingRepos || dialog.ghReposAvailable
          spacing: Theme.space.tight

          Caption { text: "GITHUB REPOSITORIES" }

          Label {
            visible: dialog.loadingRepos
            text: "Loading repositories from gh CLI..."
            color: Theme.dim
            font.pixelSize: Theme.type.log.size
          }

          SyncedBox {
            id: repoFilter
            visible: dialog.ghReposAvailable
            Layout.fillWidth: true
            dense: true
            placeholderText: "Filter your GitHub repositories..."
          }

          Rectangle {
            visible: dialog.ghReposAvailable
            Layout.fillWidth: true
            implicitHeight: Math.min(Theme.size.row * 3, Math.max(Theme.size.row, dialog.filteredRepos.length * Theme.size.formControl))
            color: Theme.background
            border.width: 1
            border.color: Theme.rim
            radius: Theme.radius.ctrl
            clip: true

            Label {
              anchors.centerIn: parent
              visible: dialog.filteredRepos.length === 0
              text: "No matching repositories."
              color: Theme.dim
              font.pixelSize: Theme.type.log.size
            }

            ListView {
              anchors.fill: parent
              model: dialog.filteredRepos
              clip: true
              delegate: Rectangle {
                required property var modelData
                width: ListView.view.width
                height: Theme.size.formControl
                readonly property string targetRef: modelData.ssh_url || modelData.url || modelData.full_name
                readonly property bool selected: repoField.input.text === targetRef
                color: selected ? Theme.active : (repoMouse.containsMouse ? Theme.elevated : "transparent")

                RowLayout {
                  anchors.fill: parent
                  anchors.leftMargin: Theme.space.gap
                  anchors.rightMargin: Theme.space.gap
                  spacing: Theme.space.gap

                  Label {
                    text: modelData.full_name || ""
                    color: selected ? Theme.primary : Theme.foreground
                    font.pixelSize: Theme.type.body.size
                    Layout.maximumWidth: parent.width * 0.5
                    elide: Text.ElideRight
                  }

                  Label {
                    visible: modelData.private === true
                    text: "PRIVATE"
                    color: Theme.dim
                    font.pixelSize: Theme.type.header.size
                    font.letterSpacing: Theme.type.header.tracking
                  }

                  Label {
                    Layout.fillWidth: true
                    text: modelData.description || ""
                    color: Theme.dim
                    font.pixelSize: Theme.type.log.size
                    elide: Text.ElideRight
                  }
                }

                Rectangle {
                  anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                  height: 1
                  color: Theme.rim
                }

                MouseArea {
                  id: repoMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    repoField.input.text = targetRef
                    dialog.syncDerivedId(modelData.name || dialog.repoFolderName(targetRef))
                  }
                }
              }
            }
          }
        }

        Field {
          id: repoField
          Layout.fillWidth: true
          label: "REPOSITORY"
          placeholder: "owner/repo, https://github.com/..., or git@github.com:..."
          onEdited: text => dialog.syncDerivedId(dialog.repoFolderName(text))
          Connections {
            target: repoField.input
            function onAccepted() { destInput.forceActiveFocus() }
          }
        }

        Label {
          visible: !dialog.loadingRepos && !dialog.ghReposAvailable
          Layout.fillWidth: true
          text: "Paste any Git HTTPS/SSH URL or owner/repo. Sign in with gh CLI to list your GitHub repositories."
          color: Theme.dim
          font.pixelSize: Theme.type.log.size
          wrapMode: Text.WordWrap
        }

        ColumnLayout {
          Layout.fillWidth: true
          spacing: Theme.space.tight

          Caption { text: "DESTINATION PARENT FOLDER" }

          RowLayout {
            Layout.fillWidth: true
            spacing: Theme.space.gap

            SyncedBox {
              id: destInput
              Layout.fillWidth: true
              Layout.preferredHeight: Theme.size.formControl
              dense: true
              placeholderText: "/path/to/parent/folder"
              Keys.onReturnPressed: idField.input.forceActiveFocus()
            }

            TraceButton {
              role: "action"
              dense: true
              icon: "folder"
              text: "BROWSE"
              tip: "Choose where to clone the repository"
              Layout.preferredHeight: Theme.size.formControl
              onClicked: destPicker.open()
            }
          }

          Label {
            visible: dialog.cloneTargetPreview !== ""
            Layout.fillWidth: true
            text: "Will clone into " + dialog.cloneTargetPreview
            color: Theme.dim
            font.pixelSize: Theme.type.log.size
            elide: Text.ElideMiddle
          }
        }
      }

      Field {
        id: idField
        Layout.fillWidth: true
        label: "ID"
        placeholder: "my-project"
        onEdited: text => { dialog.idTouched = text.trim() !== "" }
        Connections {
          target: idField.input
          function onAccepted() { dialog.submit() }
        }
      }

      ColumnLayout {
        Layout.fillWidth: true
        spacing: Theme.space.tight

        Caption { text: "PRESET" }

        Dropdown {
          id: presetDropdown
          Layout.fillWidth: true
          options: dialog.presetOptions()
          current: dialog.selectedPreset
          label: dialog.presetLabel(dialog.selectedPreset)
          describe: option => dialog.presetLabel(option)
          onPicked: option => { dialog.selectedPreset = option }
        }
      }

      ColumnLayout {
        Layout.fillWidth: true
        visible: dialog.mode === "folder"
        spacing: Theme.space.tight

        RowLayout {
          Layout.fillWidth: true
          spacing: Theme.space.gap

          Chip {
            icon: "git-branch"
            text: "INITIALIZE GIT"
            checked: dialog.gitInit
            tip: "Optional: create a Git repository in the folder"
            onClicked: dialog.gitInit = !dialog.gitInit
          }

          Label {
            Layout.fillWidth: true
            text: "Optional — any folder works without Git. Existing setups are reused."
            color: Theme.dim
            font.pixelSize: Theme.type.log.size
            wrapMode: Text.WordWrap
          }
        }
      }

      FieldError { id: failure; Layout.fillWidth: true }

      RowLayout {
        Layout.fillWidth: true
        Layout.topMargin: Theme.space.tight
        spacing: Theme.space.gap

        Item { Layout.fillWidth: true }

        TraceButton {
          id: cancelButton
          role: "action"
          dense: true
          text: "CANCEL"
          Layout.preferredHeight: Theme.size.formControl
          onClicked: dialog.close()
        }

        TraceButton {
          id: submitButton
          role: "primary"
          dense: true
          icon: dialog.mode === "git" ? "download" : "plus"
          text: dialog.mode === "git" ? "CLONE & CREATE" : "CREATE PROJECT"
          Layout.preferredHeight: Theme.size.formControl
          busy: dialog.sending
          enabled: dialog.canSubmit
          onClicked: dialog.submit()
        }
      }
    }
  }

  FolderDialog {
    id: folderPicker
    title: "Select project folder"
    onAccepted: {
      const chosen = decodeURIComponent(String(selectedFolder).replace(/^file:\/\//, ""))
      folderInput.text = chosen
      dialog.syncDerivedId(dialog.folderBasename(chosen))
    }
  }

  FolderDialog {
    id: destPicker
    title: "Select destination parent folder"
    onAccepted: {
      destInput.text = decodeURIComponent(String(selectedFolder).replace(/^file:\/\//, ""))
    }
  }
}
