pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "kit/client/Artifacts.js" as Artifacts
import "kit/client/Time.js" as Time
import "kit/ui"

// ArtifactsWorkbench is the cross-project Artifacts Workbench:
// - Left master list with FilterBox, All/Saved/Temp retention chips, project
//   filter, and Theme.size.masterCard rows aggregating artifacts across
//   Omunculus.registry projects and the active project.
// - Right detail area with an action-first header card (Open, Compare v1 <-> v2
//   toggle, overflow menu), a toggleable Side-by-Side Version Compare pane when
//   >=2 versions exist, clean single-version preview, and a provenance metadata
//   footer (SHA-256, author agent, work, retention policy).
Rectangle {
  id: workbench
  objectName: "artifactsWorkbench"

  property bool phone: Omunculus.phone
  readonly property bool compactLayout: phone || width < 760

  color: Theme.canvas

  // Project id -> array of artifact objects from GET /v1/projects/:id/artifacts.
  property var artifactsByProject: ({})
  // Cache key -> { state: "loading"|"ready"|"error", text: string, error: string }.
  property var contentCache: ({})
  property int loadingCount: 0
  property int refreshGen: 0

  property string searchQuery: ""
  property string retentionFilter: "all"
  property string projectFilter: ""
  property string selectedKey: ""
  property bool detailOpen: false

  // Version inspection & side-by-side compare state.
  property int activeVersionNumber: 0
  property bool compareMode: false
  property int leftVersionNumber: 0
  property int rightVersionNumber: 0

  readonly property var projectPlaces: {
    const byId = {}
    const list = (Omunculus.registry && Omunculus.registry.boardProjects) ? Omunculus.registry.boardProjects : []
    for (const place of list) {
      if (place && place.id)
        byId[place.id] = place
    }
    if (Omunculus.project && Omunculus.project !== "" && !byId[Omunculus.project])
      byId[Omunculus.project] = { id: Omunculus.project, socket: Omunculus.socket || "" }
    return Object.values(byId).sort((a, b) => String(a.id).localeCompare(String(b.id)))
  }

  readonly property var projectOptions: {
    const ids = new Set()
    for (const place of projectPlaces)
      ids.add(place.id)
    for (const id of Object.keys(artifactsByProject || {}))
      ids.add(id)
    return [""].concat(Array.from(ids).sort((a, b) => a.localeCompare(b)))
  }

  function placeFor(projectId) {
    return projectPlaces.find(p => p.id === projectId) || { id: projectId, socket: Omunculus.socket || "", token: "" }
  }

  function normalizeRetention(value) {
    return value === "temp" ? "temp" : "saved"
  }

  function retentionTone(retention) {
    return retention === "temp" ? Theme.warning : Theme.success
  }

  function formatSize(bytes) {
    const n = typeof bytes === "number" ? bytes : 0
    return n < 1024 ? n + " B" : n < 1048576 ? (n / 1024).toFixed(1) + " KB" : (n / 1048576).toFixed(1) + " MB"
  }

  function formatByteDelta(leftBytes, rightBytes) {
    const diff = (rightBytes || 0) - (leftBytes || 0)
    if (diff === 0)
      return "0 B"
    return (diff > 0 ? "+" : "-") + formatSize(Math.abs(diff))
  }

  function workTitleFor(projectId, workId) {
    if (!workId)
      return "direct (no work)"
    const works = (Omunculus.registry && Omunculus.registry.boardWorks && Omunculus.registry.boardWorks[projectId]) || []
    const found = works.find(w => w.id === workId)
    if (found && found.title)
      return found.title
    if (projectId === Omunculus.project && Omunculus.talk) {
      const local = Omunculus.talk.work(workId)
      if (local && local.title)
        return local.title
    }
    return workId.length > 14 ? workId.slice(0, 12) + "…" : workId
  }

  function isTextPreviewable(name, version) {
    if (!version)
      return false
    if ((version.bytes || 0) > 262144)
      return false
    const mt = String(version.media_type || "").toLowerCase()
    if (mt.startsWith("text/") || mt.includes("json") || mt.includes("xml") || mt.includes("yaml") || mt.includes("javascript") || mt.includes("toml"))
      return true
    const lower = String(name || "").toLowerCase()
    return /\.(md|txt|json|ex|exs|qml|js|ts|tsx|py|sh|css|html|csv|yml|yaml|sql|rs|go|c|h|cpp|diff|patch)$/.test(lower)
  }

  function cacheKeyFor(artifact, version) {
    if (!artifact || !version)
      return ""
    return [artifact.projectId, version.conversation_id || "", artifact.name, version.version, version.sha256 || ""].join(":")
  }

  function contentEntryFor(artifact, version) {
    const key = cacheKeyFor(artifact, version)
    return key !== "" && contentCache[key] ? contentCache[key] : null
  }

  readonly property var allArtifacts: {
    const list = []
    const map = artifactsByProject || {}
    for (const projectId of Object.keys(map)) {
      const place = placeFor(projectId)
      const items = map[projectId] || []
      for (const raw of items) {
        if (!raw || !raw.name)
          continue
        const sorted = (raw.versions || []).slice().sort((a, b) => (a.version || 0) - (b.version || 0))
        if (sorted.length === 0)
          continue
        const latest = sorted[sorted.length - 1]
        const previous = sorted.length >= 2 ? sorted[sorted.length - 2] : null
        const retention = normalizeRetention(latest.retention || raw.retention)
        list.push({
          key: projectId + "::" + raw.name,
          projectId: projectId,
          socket: place.socket || "",
          token: place.token || "",
          name: raw.name,
          kind: raw.kind || "",
          retention: retention,
          versions: sorted.map(v => Object.assign({}, v, { retention: normalizeRetention(v.retention || raw.retention) })),
          versionCount: sorted.length,
          latest: Object.assign({}, latest, { retention: retention }),
          previous: previous ? Object.assign({}, previous, { retention: normalizeRetention(previous.retention || raw.retention) }) : null,
          latestAt: latest.at || "",
          latestBytes: latest.bytes || 0,
          latestBy: latest.by || "",
          latestSha: latest.sha256 || "",
          latestMediaType: latest.media_type || "",
          latestWorkId: latest.work_id || "",
          latestConversationId: latest.conversation_id || ""
        })
      }
    }
    return list.sort((a, b) => String(b.latestAt).localeCompare(String(a.latestAt)) || a.projectId.localeCompare(b.projectId) || a.name.localeCompare(b.name))
  }

  readonly property var projectScopedArtifacts: {
    const q = searchQuery.trim().toLowerCase()
    return allArtifacts.filter(entry => {
      if (projectFilter !== "" && entry.projectId !== projectFilter)
        return false
      if (q !== "") {
        const hay = [entry.name, entry.projectId, entry.kind, entry.latestBy, entry.latestMediaType].join(" ").toLowerCase()
        if (!hay.includes(q))
          return false
      }
      return true
    })
  }

  readonly property int countAll: projectScopedArtifacts.length
  readonly property int countSaved: projectScopedArtifacts.filter(e => e.retention === "saved").length
  readonly property int countTemp: projectScopedArtifacts.filter(e => e.retention === "temp").length

  readonly property var filteredArtifacts: projectScopedArtifacts.filter(entry => {
    if (retentionFilter === "all")
      return true
    return entry.retention === retentionFilter
  })

  readonly property var selected: {
    if (filteredArtifacts.length === 0)
      return null
    const found = filteredArtifacts.find(e => e.key === selectedKey)
    return found || filteredArtifacts[0]
  }

  readonly property bool canCompare: selected !== null && selected.versionCount >= 2

  readonly property var activeVersion: {
    if (!selected)
      return null
    if (activeVersionNumber > 0) {
      const exact = selected.versions.find(v => v.version === activeVersionNumber)
      if (exact)
        return exact
    }
    return selected.latest
  }

  readonly property var leftVersion: {
    if (!selected || !canCompare)
      return null
    if (leftVersionNumber > 0) {
      const exact = selected.versions.find(v => v.version === leftVersionNumber)
      if (exact)
        return exact
    }
    return selected.previous
  }

  readonly property var rightVersion: {
    if (!selected || !canCompare)
      return null
    if (rightVersionNumber > 0) {
      const exact = selected.versions.find(v => v.version === rightVersionNumber)
      if (exact)
        return exact
    }
    return selected.latest
  }

  readonly property string compareButtonLabel: {
    if (!canCompare || !leftVersion || !rightVersion)
      return "Compare v1 ↔ v2"
    return "Compare v" + leftVersion.version + " ↔ v" + rightVersion.version
  }

  // Computes aligned side-by-side line diff rows:
  // { leftNum, leftText, leftKind, rightNum, rightText, rightKind }
  // where kind is "same" | "remove" | "add" | "empty".
  function computeSideBySideDiff(leftText, rightText) {
    const a = String(leftText || "").split("\n")
    const b = String(rightText || "").split("\n")
    const rows = []
    let added = 0
    let removed = 0
    let unchanged = 0

    // Guard LCS memory for very large files; fall back to direct line alignment.
    if (a.length * b.length > 250000) {
      const maxLen = Math.max(a.length, b.length)
      for (let i = 0; i < maxLen; i++) {
        const hasL = i < a.length
        const hasR = i < b.length
        if (hasL && hasR && a[i] === b[i]) {
          unchanged++
          rows.push({ leftNum: String(i + 1), leftText: a[i], leftKind: "same", rightNum: String(i + 1), rightText: b[i], rightKind: "same" })
        } else {
          if (hasL) removed++
          if (hasR) added++
          rows.push({
            leftNum: hasL ? String(i + 1) : "",
            leftText: hasL ? a[i] : "",
            leftKind: hasL ? "remove" : "empty",
            rightNum: hasR ? String(i + 1) : "",
            rightText: hasR ? b[i] : "",
            rightKind: hasR ? "add" : "empty"
          })
        }
      }
      return { rows: rows, added: added, removed: removed, unchanged: unchanged }
    }

    const m = a.length
    const n = b.length
    const dp = new Array(m + 1)
    for (let i = 0; i <= m; i++)
      dp[i] = new Int32Array(n + 1)
    for (let i = m - 1; i >= 0; i--) {
      for (let j = n - 1; j >= 0; j--) {
        if (a[i] === b[j])
          dp[i][j] = dp[i + 1][j + 1] + 1
        else
          dp[i][j] = dp[i + 1][j] >= dp[i][j + 1] ? dp[i + 1][j] : dp[i][j + 1]
      }
    }

    let i = 0
    let j = 0
    const pendingLeft = []
    const pendingRight = []
    const flushPending = () => {
      const count = Math.max(pendingLeft.length, pendingRight.length)
      for (let k = 0; k < count; k++) {
        const l = k < pendingLeft.length ? pendingLeft[k] : null
        const r = k < pendingRight.length ? pendingRight[k] : null
        rows.push({
          leftNum: l ? String(l.num) : "",
          leftText: l ? l.text : "",
          leftKind: l ? "remove" : "empty",
          rightNum: r ? String(r.num) : "",
          rightText: r ? r.text : "",
          rightKind: r ? "add" : "empty"
        })
      }
      pendingLeft.length = 0
      pendingRight.length = 0
    }

    while (i < m && j < n) {
      if (a[i] === b[j]) {
        flushPending()
        unchanged++
        rows.push({ leftNum: String(i + 1), leftText: a[i], leftKind: "same", rightNum: String(j + 1), rightText: b[j], rightKind: "same" })
        i++
        j++
      } else if (dp[i + 1][j] >= dp[i][j + 1]) {
        removed++
        pendingLeft.push({ num: i + 1, text: a[i] })
        i++
      } else {
        added++
        pendingRight.push({ num: j + 1, text: b[j] })
        j++
      }
    }
    while (i < m) {
      removed++
      pendingLeft.push({ num: i + 1, text: a[i] })
      i++
    }
    while (j < n) {
      added++
      pendingRight.push({ num: j + 1, text: b[j] })
      j++
    }
    flushPending()
    return { rows: rows, added: added, removed: removed, unchanged: unchanged }
  }

  readonly property var activeContentEntry: contentEntryFor(selected, activeVersion)
  readonly property var leftContentEntry: contentEntryFor(selected, leftVersion)
  readonly property var rightContentEntry: contentEntryFor(selected, rightVersion)

  readonly property var activePreviewLines: {
    if (!activeContentEntry || activeContentEntry.state !== "ready")
      return []
    return String(activeContentEntry.text || "").split("\n")
  }

  readonly property var diffResult: {
    if (!compareMode || !canCompare || !selected || !leftVersion || !rightVersion)
      return { rows: [], added: 0, removed: 0, unchanged: 0 }
    if (!isTextPreviewable(selected.name, leftVersion) || !isTextPreviewable(selected.name, rightVersion))
      return { rows: [], added: 0, removed: 0, unchanged: 0 }
    if (!leftContentEntry || leftContentEntry.state !== "ready" || !rightContentEntry || rightContentEntry.state !== "ready")
      return { rows: [], added: 0, removed: 0, unchanged: 0 }
    return computeSideBySideDiff(leftContentEntry.text, rightContentEntry.text)
  }

  function selectArtifact(entry) {
    if (!entry)
      return
    selectedKey = entry.key
    activeVersionNumber = entry.latest ? entry.latest.version : 0
    leftVersionNumber = entry.previous ? entry.previous.version : 0
    rightVersionNumber = entry.latest ? entry.latest.version : 0
    if (entry.versionCount < 2)
      compareMode = false
    if (compactLayout)
      detailOpen = true
    ensureVisibleContentLoaded()
  }

  function toggleCompare() {
    if (!canCompare)
      return
    compareMode = !compareMode
    ensureVisibleContentLoaded()
  }

  function swapCompareVersions() {
    if (!leftVersion || !rightVersion)
      return
    const prevLeft = leftVersion.version
    const prevRight = rightVersion.version
    leftVersionNumber = prevRight
    rightVersionNumber = prevLeft
    ensureVisibleContentLoaded()
  }

  function openVersion(artifact, version) {
    if (!artifact || !version)
      return
    const conv = version.conversation_id || ""
    if (conv === "" || artifact.socket === "") {
      Omunculus.talk.tell("artifact cannot be opened offline", true)
      return
    }
    const path = Artifacts.openPath("/v1/projects/" + encodeURIComponent(artifact.projectId), conv, artifact.name, version.version)
    Omunculus.client.http.openAttachment(artifact.socket, path, { name: artifact.name, sha256: version.sha256 || "" }, artifact.token)
    Omunculus.talk.tell("opening " + artifact.name + " v" + version.version, false)
  }

  function refreshAll() {
    const places = projectPlaces
    const gen = ++refreshGen
    if (places.length === 0)
      return
    loadingCount = places.length
    for (const place of places) {
      if (!place.socket) {
        loadingCount = Math.max(0, loadingCount - 1)
        continue
      }
      Omunculus.registry.http.call(place.socket, "GET", "/v1/projects/" + encodeURIComponent(place.id) + "/artifacts", null, false, data => {
        if (gen !== refreshGen)
          return
        const next = Object.assign({}, artifactsByProject)
        next[place.id] = (data && data.items) ? data.items : []
        artifactsByProject = next
        loadingCount = Math.max(0, loadingCount - 1)
        ensureVisibleContentLoaded()
      }, () => {
        if (gen !== refreshGen)
          return
        loadingCount = Math.max(0, loadingCount - 1)
      }, place.token || "")
    }
  }

  function fetchVersionContent(artifact, version, force) {
    if (!artifact || !version)
      return
    if (!isTextPreviewable(artifact.name, version))
      return
    const key = cacheKeyFor(artifact, version)
    if (key === "")
      return
    if (!force && contentCache[key])
      return
    const conv = version.conversation_id || ""
    if (conv === "" || !artifact.socket || artifact.socket.startsWith("/none/")) {
      const next = Object.assign({}, contentCache)
      next[key] = { state: "error", text: "", error: "Preview unavailable offline" }
      contentCache = next
      return
    }
    const pending = Object.assign({}, contentCache)
    pending[key] = { state: "loading", text: "", error: "" }
    contentCache = pending

    const http = Omunculus.client.http
    const addr = http.targetAddress(artifact.socket)
    const args = ["curl", "-sS"]
    if (!http.isHttpTarget(addr))
      args.push("--unix-socket", addr)
    const auth = http.targetToken(artifact.socket, artifact.token)
    if (auth !== "")
      args.push("-H", "Authorization: Bearer " + auth)
    const path = Artifacts.openPath("/v1/projects/" + encodeURIComponent(artifact.projectId), conv, artifact.name, version.version)
    args.push("-w", "\n%{http_code}", http.baseUrl(addr) + path)
    contentFetcher.createObject(workbench, { cacheKey: key, command: args })
  }

  function ensureVisibleContentLoaded() {
    if (!selected)
      return
    if (compareMode && canCompare) {
      fetchVersionContent(selected, leftVersion, false)
      fetchVersionContent(selected, rightVersion, false)
    } else {
      fetchVersionContent(selected, activeVersion, false)
    }
  }

  function handleOverflowAction(actionId) {
    if (!selected || !activeVersion)
      return
    if (actionId === "copy-sha") {
      if (activeVersion.sha256)
        Omunculus.talk.copy(activeVersion.sha256)
    } else if (actionId === "copy-name") {
      Omunculus.talk.copy(selected.projectId + "/" + selected.name + "@v" + activeVersion.version)
    } else if (actionId === "open-project") {
      if (selected.projectId !== "")
        Omunculus.pick(selected.projectId)
      if (typeof Omunculus["navigate"] === "function")
        Omunculus["navigate"]("chat")
    } else if (actionId === "refresh-content") {
      if (compareMode && canCompare) {
        fetchVersionContent(selected, leftVersion, true)
        fetchVersionContent(selected, rightVersion, true)
      } else {
        fetchVersionContent(selected, activeVersion, true)
      }
    }
  }

  Component {
    id: contentFetcher
    Process {
      id: proc
      property string cacheKey: ""
      running: true
      stdout: StdioCollector {
        onStreamFinished: {
          const split = text.lastIndexOf("\n")
          const status = split >= 0 ? parseInt(text.slice(split + 1), 10) : 0
          const payload = split >= 0 ? text.slice(0, split) : text
          const next = Object.assign({}, workbench.contentCache)
          if (status >= 200 && status < 300)
            next[proc.cacheKey] = { state: "ready", text: payload, error: "" }
          else
            next[proc.cacheKey] = { state: "error", text: "", error: "Could not load artifact preview (HTTP " + (isNaN(status) ? "0" : status) + ")" }
          workbench.contentCache = next
          Qt.callLater(() => proc.destroy())
        }
      }
    }
  }

  function syncSelectionVersions() {
    if (!selected)
      return
    if (activeVersionNumber <= 0 || !selected.versions.some(v => v.version === activeVersionNumber))
      activeVersionNumber = selected.latest ? selected.latest.version : 0
    if (selected.versionCount < 2) {
      compareMode = false
      leftVersionNumber = 0
      rightVersionNumber = 0
    } else {
      if (leftVersionNumber <= 0 || !selected.versions.some(v => v.version === leftVersionNumber))
        leftVersionNumber = selected.previous ? selected.previous.version : selected.versions[0].version
      if (rightVersionNumber <= 0 || !selected.versions.some(v => v.version === rightVersionNumber))
        rightVersionNumber = selected.latest.version
    }
    ensureVisibleContentLoaded()
  }

  Component.onCompleted: refreshAll()
  onProjectPlacesChanged: Qt.callLater(refreshAll)
  onSelectedChanged: Qt.callLater(syncSelectionVersions)
  onCompareModeChanged: Qt.callLater(ensureVisibleContentLoaded)

  RowLayout {
    anchors.fill: parent
    spacing: 0

    // LEFT MASTER LIST
    Rectangle {
      id: masterPane
      visible: !workbench.compactLayout || !workbench.detailOpen
      Layout.fillHeight: true
      Layout.fillWidth: workbench.compactLayout
      Layout.preferredWidth: workbench.compactLayout ? workbench.width : Math.min(348, Math.max(276, workbench.width * 0.34))
      color: Theme.rail

      ColumnLayout {
        anchors { fill: parent; margins: Theme.space.inset }
        spacing: Theme.space.gap

        // Master header row
        RowLayout {
          Layout.fillWidth: true
          spacing: Theme.space.tight

          Icon { name: "artifacts"; size: Theme.type.input.size; color: Theme.primary }
          Label {
            text: "ARTIFACTS"
            color: Theme.foreground
            font.bold: true
            font.pixelSize: Theme.type.tab.size
            font.letterSpacing: Theme.type.section.tracking
          }
          Rectangle {
            implicitWidth: countLbl.implicitWidth + Theme.space.gap
            implicitHeight: countLbl.implicitHeight + Theme.space.line
            radius: Theme.radius.tag
            color: Theme.elevated
            border.color: Theme.rim
            Label {
              id: countLbl
              anchors.centerIn: parent
              text: String(workbench.filteredArtifacts.length)
              color: Theme.dim
              font.bold: true
              font.pixelSize: Theme.type.header.size
            }
          }
          Item { Layout.fillWidth: true }
          IconButton {
            name: "spinner"
            quiet: true
            tip: "refresh artifacts across all projects"
            onClicked: workbench.refreshAll()
          }
        }

        // Search input
        FilterBox {
          id: searchInput
          Layout.fillWidth: true
          placeholderText: "Search artifacts, projects, authors…"
          onApplied: value => workbench.searchQuery = value
          onLeave: masterList.forceActiveFocus()
        }

        // Retention chips: All / Saved / Temp
        Flow {
          Layout.fillWidth: true
          spacing: Theme.space.tight

          Chip {
            tonal: true
            text: "All (" + workbench.countAll + ")"
            checked: workbench.retentionFilter === "all"
            tip: "show saved and temporary artifacts"
            onClicked: workbench.retentionFilter = "all"
          }
          Chip {
            tonal: true
            text: "Saved (" + workbench.countSaved + ")"
            swatch: Theme.success
            accent: Theme.success
            checked: workbench.retentionFilter === "saved"
            tip: "permanent deliverables kept indefinitely"
            onClicked: workbench.retentionFilter = "saved"
          }
          Chip {
            tonal: true
            text: "Temp (" + workbench.countTemp + ")"
            swatch: Theme.warning
            accent: Theme.warning
            checked: workbench.retentionFilter === "temp"
            tip: "ephemeral scratch artifacts eligible for cleanup"
            onClicked: workbench.retentionFilter = "temp"
          }
        }

        // Cross-project filter dropdown
        RowLayout {
          Layout.fillWidth: true
          spacing: Theme.space.tight

          Label {
            text: "PROJECT"
            color: Theme.faint
            font.pixelSize: Theme.type.header.size
            font.letterSpacing: Theme.type.header.tracking
          }
          Dropdown {
            Layout.fillWidth: true
            options: workbench.projectOptions
            current: workbench.projectFilter
            describe: id => id === "" ? "All projects (" + Math.max(0, workbench.projectOptions.length - 1) + ")" : id
            onPicked: id => workbench.projectFilter = id
          }
        }

        Rectangle { Layout.fillWidth: true; height: 1; color: Theme.rim }

        // Master artifact cards list
        ListView {
          id: masterList
          Layout.fillWidth: true
          Layout.fillHeight: true
          Layout.minimumHeight: 0
          clip: true
          spacing: Theme.space.tight
          model: workbench.filteredArtifacts
          keyNavigationEnabled: true

          delegate: Rectangle {
            id: card
            required property var modelData
            required property int index
            readonly property bool isSelected: workbench.selected !== null && workbench.selected.key === modelData.key
            readonly property color policyTone: workbench.retentionTone(modelData.retention)

            width: masterList.width
            height: Theme.size.masterCard
            radius: Theme.radius.card
            color: isSelected ? Theme.active : cardHover.containsMouse ? Theme.elevated : Theme.surface
            border.color: isSelected ? Qt.alpha(Theme.primary, 0.55) : Theme.rim

            Behavior on color { ColorAnimation { duration: 120 } }
            Behavior on border.color { ColorAnimation { duration: 120 } }

            // Active selection left indicator bar
            Rectangle {
              visible: card.isSelected
              anchors { left: parent.left; top: parent.top; bottom: parent.bottom; margins: Theme.space.tight }
              width: Theme.space.row
              radius: Theme.radius.tag
              color: Theme.primary
            }

            ColumnLayout {
              anchors {
                fill: parent
                leftMargin: Theme.space.inset
                rightMargin: Theme.space.inset
                topMargin: Theme.space.gap
                bottomMargin: Theme.space.gap
              }
              spacing: Theme.space.line

              RowLayout {
                Layout.fillWidth: true
                spacing: Theme.space.tight

                Label {
                  Layout.fillWidth: true
                  Layout.minimumWidth: 0
                  text: card.modelData.name
                  color: card.isSelected ? Theme.foreground : Theme.foreground
                  font.bold: true
                  font.pixelSize: Theme.type.body.size
                  elide: Text.ElideRight
                }

                Rectangle {
                  implicitWidth: rowPolicyLbl.implicitWidth + Theme.space.tight * 2
                  implicitHeight: rowPolicyLbl.implicitHeight + Theme.space.row * 2
                  radius: Theme.radius.tag
                  color: Qt.alpha(card.policyTone, 0.14)
                  border.color: Qt.alpha(card.policyTone, 0.45)
                  Label {
                    id: rowPolicyLbl
                    anchors.centerIn: parent
                    text: card.modelData.retention.toUpperCase()
                    color: card.policyTone
                    font.bold: true
                    font.pixelSize: Theme.type.header.size
                    font.letterSpacing: Theme.type.header.tracking
                  }
                }
              }

              RowLayout {
                Layout.fillWidth: true
                spacing: Theme.space.tight

                Label {
                  Layout.fillWidth: true
                  Layout.minimumWidth: 0
                  text: [
                    card.modelData.projectId,
                    card.modelData.versionCount > 1 ? ("v1–v" + card.modelData.latest.version) : ("v" + card.modelData.latest.version),
                    workbench.formatSize(card.modelData.latestBytes)
                  ].join(Theme.type.meta.separator)
                  color: Theme.dim
                  font.pixelSize: Theme.type.header.size
                  elide: Text.ElideRight
                }

                Label {
                  text: Time.clock(card.modelData.latestAt, Date.now())
                  color: Theme.faint
                  font.pixelSize: Theme.type.header.size
                }
              }
            }

            MouseArea {
              id: cardHover
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: workbench.selectArtifact(card.modelData)
            }
          }

          Column {
            anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: Theme.space.page }
            visible: masterList.count === 0
            spacing: Theme.space.gap

            Label {
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              text: workbench.loadingCount > 0 ? "Loading artifacts across projects…" : "No matching artifacts found."
              color: Theme.dim
              font.pixelSize: Theme.type.log.size
              wrapMode: Text.Wrap
            }
          }
        }
      }
    }

    // Divider between master list and detail pane
    Rectangle {
      visible: !workbench.compactLayout
      Layout.fillHeight: true
      width: 1
      color: Theme.rim
    }

    // RIGHT DETAIL AREA
    Item {
      id: detailPane
      visible: !workbench.compactLayout || workbench.detailOpen
      Layout.fillWidth: true
      Layout.fillHeight: true

      // Empty state when no artifact is selected
      ColumnLayout {
        anchors.centerIn: parent
        visible: workbench.selected === null
        width: Math.min(parent.width - Theme.space.page * 2, 420)
        spacing: Theme.space.gap

        Icon {
          Layout.alignment: Qt.AlignHCenter
          name: "artifacts"
          size: Theme.size.avatarMd
          color: Theme.faint
        }
        Label {
          Layout.fillWidth: true
          horizontalAlignment: Text.AlignHCenter
          text: "Select an artifact to inspect or compare versions"
          color: Theme.foreground
          font.bold: true
          font.pixelSize: Theme.type.cardBody.size
          wrapMode: Text.Wrap
        }
        Label {
          Layout.fillWidth: true
          horizontalAlignment: Text.AlignHCenter
          text: "Artifacts from all active projects appear on the left with SAVED and TEMP retention badges."
          color: Theme.dim
          font.pixelSize: Theme.type.log.size
          wrapMode: Text.Wrap
        }
      }

      // Populated detail workbench
      ColumnLayout {
        visible: workbench.selected !== null && workbench.activeVersion !== null
        anchors { fill: parent; margins: Theme.space.inset }
        spacing: Theme.space.block

        // Action-first header card (Theme.size.headerCard)
        Rectangle {
          id: headerCard
          Layout.fillWidth: true
          implicitHeight: Math.max(Theme.size.headerCard, detailHeaderCol.implicitHeight + Theme.space.insetTop * 2)
          radius: Theme.radius.card
          color: Theme.surface
          border.color: Theme.rim
          clip: true

          ColumnLayout {
            id: detailHeaderCol
            anchors {
              left: parent.left
              right: parent.right
              verticalCenter: parent.verticalCenter
              leftMargin: Theme.space.inset
              rightMargin: Theme.space.inset
            }
            spacing: Theme.space.gap

            RowLayout {
              Layout.fillWidth: true
              spacing: Theme.space.gap

              IconButton {
                visible: workbench.compactLayout
                name: "chevron-left"
                quiet: true
                tip: "back to artifacts list"
                onClicked: workbench.detailOpen = false
              }

              ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: Theme.space.line

                RowLayout {
                  Layout.fillWidth: true
                  spacing: Theme.space.tight

                  Label {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: workbench.selected ? workbench.selected.name : ""
                    color: Theme.foreground
                    font.bold: true
                    font.pixelSize: Theme.type.cardBody.size
                    elide: Text.ElideRight
                  }

                  Rectangle {
                    readonly property string policy: workbench.activeVersion ? workbench.activeVersion.retention : "saved"
                    readonly property color badgeTone: workbench.retentionTone(policy)
                    implicitWidth: detailBadgeLbl.implicitWidth + Theme.space.gap
                    implicitHeight: detailBadgeLbl.implicitHeight + Theme.space.line
                    radius: Theme.radius.tag
                    color: Qt.alpha(badgeTone, 0.14)
                    border.color: Qt.alpha(badgeTone, 0.45)

                    Label {
                      id: detailBadgeLbl
                      anchors.centerIn: parent
                      text: parent.policy.toUpperCase()
                      color: parent.badgeTone
                      font.bold: true
                      font.pixelSize: Theme.type.header.size
                      font.letterSpacing: Theme.type.header.tracking
                    }
                  }
                }

                Label {
                  Layout.fillWidth: true
                  Layout.minimumWidth: 0
                  text: workbench.selected && workbench.activeVersion
                    ? [
                        workbench.selected.projectId,
                        "v" + workbench.activeVersion.version + (workbench.selected.versionCount > 1 ? (" of " + workbench.selected.versionCount) : ""),
                        Artifacts.format(workbench.activeVersion.media_type),
                        workbench.formatSize(workbench.activeVersion.bytes),
                        Time.clock(workbench.activeVersion.at, Date.now())
                      ].join(Theme.type.meta.separator)
                    : ""
                  color: Theme.dim
                  font.pixelSize: Theme.type.meta.size
                  elide: Text.ElideRight
                }
              }
            }

            // Primary actions: Open, Compare v1 <-> v2 toggle, Overflow menu
            Flow {
              Layout.fillWidth: true
              spacing: Theme.space.tight

              TraceButton {
                dense: true
                role: "primary"
                icon: "open"
                text: "Open"
                tip: "download and open this artifact version"
                onClicked: workbench.openVersion(workbench.selected, workbench.activeVersion)
              }

              TraceButton {
                dense: true
                role: "action"
                icon: "compare"
                text: workbench.compareMode ? "Single View" : workbench.compareButtonLabel
                armed: workbench.compareMode
                reason: workbench.canCompare ? "" : "artifact only has 1 version"
                tip: workbench.compareMode ? "return to single-version preview" : "toggle side-by-side version diff"
                onClicked: workbench.toggleCompare()
              }

              ActionMenu {
                tip: "more artifact actions"
                items: [
                  { id: "copy-sha", icon: "copy", text: "Copy SHA-256" },
                  { id: "copy-name", icon: "copy", text: "Copy project/name@version" },
                  { id: "refresh-content", icon: "spinner", text: "Reload preview" },
                  { id: "open-project", icon: "folder", text: "Open project chat" }
                ]
                onChosen: id => workbench.handleOverflowAction(id)
              }
            }
          }
        }

        // Compare mode toolbar: Left version <-> Right version pickers + diff delta pills
        Rectangle {
          visible: workbench.compareMode && workbench.canCompare
          Layout.fillWidth: true
          implicitHeight: compareBar.implicitHeight + Theme.space.gap * 2
          radius: Theme.radius.ctrl
          color: Theme.elevated
          border.color: Theme.rim

          Flow {
            id: compareBar
            anchors { fill: parent; margins: Theme.space.gap }
            spacing: Theme.space.gap

            Row {
              spacing: Theme.space.tight
              Label {
                anchors.verticalCenter: parent.verticalCenter
                text: "BASE"
                color: Theme.faint
                font.pixelSize: Theme.type.header.size
                font.letterSpacing: Theme.type.header.tracking
              }
              Dropdown {
                anchors.verticalCenter: parent.verticalCenter
                options: workbench.selected ? workbench.selected.versions.map(v => String(v.version)) : []
                current: workbench.leftVersion ? String(workbench.leftVersion.version) : ""
                describe: v => "v" + v
                onPicked: v => {
                  workbench.leftVersionNumber = parseInt(v, 10) || 0
                  workbench.ensureVisibleContentLoaded()
                }
              }
              IconButton {
                anchors.verticalCenter: parent.verticalCenter
                name: "compare"
                quiet: true
                tip: "swap left and right versions"
                onClicked: workbench.swapCompareVersions()
              }
              Label {
                anchors.verticalCenter: parent.verticalCenter
                text: "TARGET"
                color: Theme.faint
                font.pixelSize: Theme.type.header.size
                font.letterSpacing: Theme.type.header.tracking
              }
              Dropdown {
                anchors.verticalCenter: parent.verticalCenter
                options: workbench.selected ? workbench.selected.versions.map(v => String(v.version)) : []
                current: workbench.rightVersion ? String(workbench.rightVersion.version) : ""
                describe: v => "v" + v
                onPicked: v => {
                  workbench.rightVersionNumber = parseInt(v, 10) || 0
                  workbench.ensureVisibleContentLoaded()
                }
              }
            }

            Row {
              spacing: Theme.space.tight
              Rectangle {
                implicitWidth: addLbl.implicitWidth + Theme.space.gap
                implicitHeight: Theme.size.chip
                radius: Theme.radius.tag
                color: Qt.alpha(Theme.success, 0.14)
                border.color: Qt.alpha(Theme.success, 0.4)
                Label {
                  id: addLbl
                  anchors.centerIn: parent
                  text: "+" + workbench.diffResult.added + " added"
                  color: Theme.success
                  font.bold: true
                  font.pixelSize: Theme.type.header.size
                }
              }
              Rectangle {
                implicitWidth: remLbl.implicitWidth + Theme.space.gap
                implicitHeight: Theme.size.chip
                radius: Theme.radius.tag
                color: Qt.alpha(Theme.error, 0.14)
                border.color: Qt.alpha(Theme.error, 0.4)
                Label {
                  id: remLbl
                  anchors.centerIn: parent
                  text: "-" + workbench.diffResult.removed + " removed"
                  color: Theme.error
                  font.bold: true
                  font.pixelSize: Theme.type.header.size
                }
              }
              Rectangle {
                implicitWidth: deltaLbl.implicitWidth + Theme.space.gap
                implicitHeight: Theme.size.chip
                radius: Theme.radius.tag
                color: Theme.surface
                border.color: Theme.rim
                Label {
                  id: deltaLbl
                  anchors.centerIn: parent
                  text: workbench.leftVersion && workbench.rightVersion
                    ? workbench.formatByteDelta(workbench.leftVersion.bytes, workbench.rightVersion.bytes)
                    : "0 B"
                  color: Theme.dim
                  font.pixelSize: Theme.type.header.size
                }
              }
            }
          }
        }

        // MODE A: SIDE-BY-SIDE VERSION COMPARE PANE
        Rectangle {
          id: compareCard
          visible: workbench.compareMode && workbench.canCompare
          Layout.fillWidth: true
          Layout.fillHeight: true
          Layout.minimumHeight: 0
          radius: Theme.radius.card
          color: Theme.surface
          border.color: Theme.rim
          clip: true

          readonly property bool textDiffAvailable: workbench.selected !== null && workbench.leftVersion !== null && workbench.rightVersion !== null
            && workbench.isTextPreviewable(workbench.selected.name, workbench.leftVersion)
            && workbench.isTextPreviewable(workbench.selected.name, workbench.rightVersion)
          readonly property bool loadingDiff: textDiffAvailable && ((workbench.leftContentEntry && workbench.leftContentEntry.state === "loading") || (workbench.rightContentEntry && workbench.rightContentEntry.state === "loading"))
          readonly property bool diffReady: textDiffAvailable && workbench.leftContentEntry && workbench.leftContentEntry.state === "ready" && workbench.rightContentEntry && workbench.rightContentEntry.state === "ready"

          ColumnLayout {
            anchors.fill: parent
            spacing: 0

            // Split pane headers
            RowLayout {
              Layout.fillWidth: true
              spacing: 0

              Rectangle {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                Layout.minimumWidth: 0
                implicitHeight: Theme.size.rule + Theme.space.gap
                color: Theme.elevated
                RowLayout {
                  anchors { fill: parent; leftMargin: Theme.space.inset; rightMargin: Theme.space.inset }
                  spacing: Theme.space.tight
                  Label {
                    text: workbench.leftVersion ? ("v" + workbench.leftVersion.version) : ""
                    color: Theme.error
                    font.bold: true
                    font.pixelSize: Theme.type.meta.size
                  }
                  Label {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: workbench.leftVersion ? [workbench.leftVersion.by || "", workbench.formatSize(workbench.leftVersion.bytes), Time.clock(workbench.leftVersion.at, Date.now())].filter(s => s !== "").join(Theme.type.meta.separator) : ""
                    color: Theme.dim
                    font.pixelSize: Theme.type.header.size
                    elide: Text.ElideRight
                  }
                  Label {
                    text: workbench.leftVersion ? workbench.leftVersion.retention.toUpperCase() : ""
                    color: workbench.leftVersion ? workbench.retentionTone(workbench.leftVersion.retention) : Theme.dim
                    font.bold: true
                    font.pixelSize: Theme.type.header.size
                  }
                }
              }

              Rectangle { Layout.fillHeight: true; width: 1; color: Theme.rim }

              Rectangle {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                Layout.minimumWidth: 0
                implicitHeight: Theme.size.rule + Theme.space.gap
                color: Theme.elevated
                RowLayout {
                  anchors { fill: parent; leftMargin: Theme.space.inset; rightMargin: Theme.space.inset }
                  spacing: Theme.space.tight
                  Label {
                    text: workbench.rightVersion ? ("v" + workbench.rightVersion.version) : ""
                    color: Theme.success
                    font.bold: true
                    font.pixelSize: Theme.type.meta.size
                  }
                  Label {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: workbench.rightVersion ? [workbench.rightVersion.by || "", workbench.formatSize(workbench.rightVersion.bytes), Time.clock(workbench.rightVersion.at, Date.now())].filter(s => s !== "").join(Theme.type.meta.separator) : ""
                    color: Theme.dim
                    font.pixelSize: Theme.type.header.size
                    elide: Text.ElideRight
                  }
                  Label {
                    text: workbench.rightVersion ? workbench.rightVersion.retention.toUpperCase() : ""
                    color: workbench.rightVersion ? workbench.retentionTone(workbench.rightVersion.retention) : Theme.dim
                    font.bold: true
                    font.pixelSize: Theme.type.header.size
                  }
                }
              }
            }

            Rectangle { Layout.fillWidth: true; height: 1; color: Theme.rim }

            // Synchronized side-by-side text diff ListView
            ListView {
              id: diffList
              visible: compareCard.diffReady
              Layout.fillWidth: true
              Layout.fillHeight: true
              Layout.minimumHeight: 0
              clip: true
              model: workbench.diffResult.rows

              delegate: RowLayout {
                id: drow
                required property var modelData
                width: diffList.width
                spacing: 0

                // Left cell
                Rectangle {
                  Layout.fillWidth: true
                  Layout.preferredWidth: diffList.width * 0.5
                  Layout.minimumWidth: 0
                  implicitHeight: Math.max(leftTextLbl.implicitHeight, rightTextLbl.implicitHeight) + Theme.space.line
                  color: drow.modelData.leftKind === "remove"
                    ? Qt.alpha(Theme.error, 0.14)
                    : drow.modelData.leftKind === "empty" ? Qt.alpha(Theme.foreground, 0.025) : "transparent"

                  RowLayout {
                    anchors { fill: parent; leftMargin: Theme.space.tight; rightMargin: Theme.space.tight }
                    spacing: Theme.space.tight
                    Label {
                      Layout.preferredWidth: Theme.size.avatarMd
                      horizontalAlignment: Text.AlignRight
                      text: drow.modelData.leftNum
                      color: drow.modelData.leftKind === "remove" ? Theme.error : Theme.faint
                      font.pixelSize: Theme.type.header.size
                    }
                    Label {
                      Layout.preferredWidth: Theme.space.gap
                      text: drow.modelData.leftKind === "remove" ? "-" : " "
                      color: Theme.error
                      font.bold: true
                      font.pixelSize: Theme.type.log.size
                    }
                    Label {
                      id: leftTextLbl
                      Layout.fillWidth: true
                      Layout.minimumWidth: 0
                      text: drow.modelData.leftText
                      color: drow.modelData.leftKind === "remove" ? Theme.foreground : Theme.dim
                      font.pixelSize: Theme.type.log.size
                      wrapMode: Text.WrapAnywhere
                    }
                  }
                }

                Rectangle { Layout.fillHeight: true; width: 1; color: Theme.rim }

                // Right cell
                Rectangle {
                  Layout.fillWidth: true
                  Layout.preferredWidth: diffList.width * 0.5
                  Layout.minimumWidth: 0
                  implicitHeight: Math.max(leftTextLbl.implicitHeight, rightTextLbl.implicitHeight) + Theme.space.line
                  color: drow.modelData.rightKind === "add"
                    ? Qt.alpha(Theme.success, 0.14)
                    : drow.modelData.rightKind === "empty" ? Qt.alpha(Theme.foreground, 0.025) : "transparent"

                  RowLayout {
                    anchors { fill: parent; leftMargin: Theme.space.tight; rightMargin: Theme.space.tight }
                    spacing: Theme.space.tight
                    Label {
                      Layout.preferredWidth: Theme.size.avatarMd
                      horizontalAlignment: Text.AlignRight
                      text: drow.modelData.rightNum
                      color: drow.modelData.rightKind === "add" ? Theme.success : Theme.faint
                      font.pixelSize: Theme.type.header.size
                    }
                    Label {
                      Layout.preferredWidth: Theme.space.gap
                      text: drow.modelData.rightKind === "add" ? "+" : " "
                      color: Theme.success
                      font.bold: true
                      font.pixelSize: Theme.type.log.size
                    }
                    Label {
                      id: rightTextLbl
                      Layout.fillWidth: true
                      Layout.minimumWidth: 0
                      text: drow.modelData.rightText
                      color: drow.modelData.rightKind === "add" ? Theme.foreground : Theme.dim
                      font.pixelSize: Theme.type.log.size
                      wrapMode: Text.WrapAnywhere
                    }
                  }
                }
              }
            }

            // Loading / binary / offline metadata diff fallback
            ColumnLayout {
              visible: !compareCard.diffReady
              Layout.fillWidth: true
              Layout.fillHeight: true
              Layout.margins: Theme.space.page
              spacing: Theme.space.block

              Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: compareCard.loadingDiff
                  ? "Loading v" + (workbench.leftVersion ? workbench.leftVersion.version : "") + " and v" + (workbench.rightVersion ? workbench.rightVersion.version : "") + " for side-by-side comparison…"
                  : compareCard.textDiffAvailable
                    ? "Live text content unavailable offline — showing version metadata comparison."
                    : "Binary or large artifact — showing version metadata comparison."
                color: Theme.dim
                font.pixelSize: Theme.type.log.size
                wrapMode: Text.Wrap
              }

              GridLayout {
                Layout.fillWidth: true
                columns: workbench.compactLayout ? 1 : 2
                columnSpacing: Theme.space.gap
                rowSpacing: Theme.space.gap

                Repeater {
                  model: workbench.leftVersion && workbench.rightVersion ? [workbench.leftVersion, workbench.rightVersion] : []
                  delegate: Rectangle {
                    id: metaDiffCard
                    required property var modelData
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    implicitHeight: metaDiffCol.implicitHeight + Theme.space.inset * 2
                    radius: Theme.radius.card
                    color: Theme.elevated
                    border.color: Theme.rim

                    ColumnLayout {
                      id: metaDiffCol
                      anchors { fill: parent; margins: Theme.space.inset }
                      spacing: Theme.space.tight

                      RowLayout {
                        Layout.fillWidth: true
                        Label {
                          text: "v" + metaDiffCard.modelData.version
                          color: Theme.foreground
                          font.bold: true
                          font.pixelSize: Theme.type.cardBody.size
                        }
                        Item { Layout.fillWidth: true }
                        TraceButton {
                          dense: true
                          role: "action"
                          icon: "open"
                          text: "Open"
                          onClicked: workbench.openVersion(workbench.selected, metaDiffCard.modelData)
                        }
                      }
                      Label {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: "Size: " + workbench.formatSize(metaDiffCard.modelData.bytes)
                        color: Theme.dim
                        font.pixelSize: Theme.type.log.size
                        elide: Text.ElideRight
                      }
                      Label {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: "Media: " + (metaDiffCard.modelData.media_type || "-")
                        color: Theme.dim
                        font.pixelSize: Theme.type.log.size
                        elide: Text.ElideRight
                      }
                      Label {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: "Author: " + (metaDiffCard.modelData.by || "unknown")
                        color: Theme.dim
                        font.pixelSize: Theme.type.log.size
                        elide: Text.ElideRight
                      }
                      Label {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: "SHA-256: " + String(metaDiffCard.modelData.sha256 || "-").slice(0, 24)
                        color: Theme.faint
                        font.pixelSize: Theme.type.header.size
                        elide: Text.ElideRight
                      }
                    }
                  }
                }
              }

              Item { Layout.fillHeight: true }
            }
          }
        }

        // MODE B: SINGLE-VERSION PREVIEW PANE
        ColumnLayout {
          visible: !workbench.compareMode || !workbench.canCompare
          Layout.fillWidth: true
          Layout.fillHeight: true
          spacing: Theme.space.gap

          // Version selector chips when multiple versions exist
          ChipStrip {
            visible: workbench.selected !== null && workbench.selected.versionCount > 1
            Layout.fillWidth: true
            Repeater {
              model: workbench.selected ? workbench.selected.versions : []
              delegate: Chip {
                required property var modelData
                tonal: true
                text: "v" + modelData.version + " · " + workbench.formatSize(modelData.bytes)
                swatch: workbench.retentionTone(modelData.retention)
                checked: workbench.activeVersion !== null && workbench.activeVersion.version === modelData.version
                tip: (modelData.by || "agent") + " · " + Time.clock(modelData.at, Date.now())
                onClicked: {
                  workbench.activeVersionNumber = modelData.version
                  workbench.ensureVisibleContentLoaded()
                }
              }
            }
          }

          // Optional author note banner
          Rectangle {
            visible: workbench.activeVersion !== null && String(workbench.activeVersion.note || "").trim() !== ""
            Layout.fillWidth: true
            implicitHeight: noteLbl.implicitHeight + Theme.space.gap * 2
            radius: Theme.radius.ctrl
            color: Theme.elevated
            border.color: Theme.rim

            Label {
              id: noteLbl
              anchors { fill: parent; margins: Theme.space.gap }
              text: "NOTE" + Theme.type.meta.separator + (workbench.activeVersion ? String(workbench.activeVersion.note || "") : "")
              color: Theme.dim
              font.pixelSize: Theme.type.log.size
              wrapMode: Text.Wrap
            }
          }

          // Preview card body
          Rectangle {
            id: previewCard
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            radius: Theme.radius.card
            color: Theme.surface
            border.color: Theme.rim
            clip: true

            readonly property bool canText: workbench.selected !== null && workbench.activeVersion !== null
              && workbench.isTextPreviewable(workbench.selected.name, workbench.activeVersion)
            readonly property bool ready: canText && workbench.activeContentEntry !== null && workbench.activeContentEntry.state === "ready"
            readonly property bool busy: canText && workbench.activeContentEntry !== null && workbench.activeContentEntry.state === "loading"

            ListView {
              id: previewList
              visible: previewCard.ready
              anchors { fill: parent; margins: Theme.space.gap }
              clip: true
              model: workbench.activePreviewLines
              spacing: 0

              delegate: RowLayout {
                required property string modelData
                required property int index
                width: previewList.width
                spacing: Theme.space.gap

                Label {
                  Layout.preferredWidth: Theme.size.avatarMd
                  horizontalAlignment: Text.AlignRight
                  text: String(index + 1)
                  color: Theme.faint
                  font.pixelSize: Theme.type.header.size
                }
                Label {
                  Layout.fillWidth: true
                  Layout.minimumWidth: 0
                  text: modelData
                  color: Theme.foreground
                  font.pixelSize: Theme.type.log.size
                  wrapMode: Text.WrapAnywhere
                }
              }
            }

            ColumnLayout {
              visible: !previewCard.ready
              anchors.centerIn: parent
              width: Math.min(parent.width - Theme.space.page * 2, 420)
              spacing: Theme.space.gap

              Icon {
                Layout.alignment: Qt.AlignHCenter
                name: previewCard.busy ? "spinner" : "file"
                size: Theme.size.avatarMd
                color: Theme.dim
              }
              Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: previewCard.busy
                  ? "Loading artifact preview…"
                  : previewCard.canText
                    ? (workbench.activeContentEntry && workbench.activeContentEntry.error ? workbench.activeContentEntry.error : "Preview unavailable.")
                    : ("Binary / " + Artifacts.format(workbench.activeVersion ? workbench.activeVersion.media_type : "") + " artifact (" + workbench.formatSize(workbench.activeVersion ? workbench.activeVersion.bytes : 0) + ")")
                color: Theme.dim
                font.pixelSize: Theme.type.log.size
                wrapMode: Text.Wrap
              }
              TraceButton {
                Layout.alignment: Qt.AlignHCenter
                visible: !previewCard.busy
                dense: true
                role: "primary"
                icon: "open"
                text: "Open External"
                onClicked: workbench.openVersion(workbench.selected, workbench.activeVersion)
              }
            }
          }
        }

        // PROVENANCE METADATA FOOTER (SHA-256, author agent, work, retention policy)
        Rectangle {
          Layout.fillWidth: true
          implicitHeight: provCol.implicitHeight + Theme.space.gap * 2
          radius: Theme.radius.card
          color: Theme.surface
          border.color: Theme.rim
          clip: true

          ColumnLayout {
            id: provCol
            anchors { fill: parent; leftMargin: Theme.space.inset; rightMargin: Theme.space.inset; topMargin: Theme.space.gap; bottomMargin: Theme.space.gap }
            spacing: Theme.space.tight

            Label {
              text: "PROVENANCE & RETENTION"
              color: Theme.faint
              font.bold: true
              font.pixelSize: Theme.type.header.size
              font.letterSpacing: Theme.type.section.tracking
            }

            Flow {
              id: provFlow
              Layout.fillWidth: true
              spacing: Theme.space.section

              // SHA-256
              Column {
                spacing: Theme.space.row
                Label {
                  width: Math.min(implicitWidth, provFlow.width)
                  text: "SHA-256"
                  color: Theme.faint
                  font.pixelSize: Theme.type.header.size
                  font.letterSpacing: Theme.type.header.tracking
                  elide: Text.ElideRight
                }
                Label {
                  readonly property string sha: workbench.activeVersion ? String(workbench.activeVersion.sha256 || "") : ""
                  width: Math.min(implicitWidth, provFlow.width)
                  text: sha !== "" ? sha.slice(0, 16) + "…" : "—"
                  color: Theme.foreground
                  font.pixelSize: Theme.type.log.size
                  elide: Text.ElideRight
                  MouseArea {
                    anchors.fill: parent
                    cursorShape: parent.sha !== "" ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: if (parent.sha !== "") Omunculus.talk.copy(parent.sha)
                  }
                }
              }

              // Author agent
              Column {
                spacing: Theme.space.row
                Label {
                  width: Math.min(implicitWidth, provFlow.width)
                  text: "AUTHOR AGENT"
                  color: Theme.faint
                  font.pixelSize: Theme.type.header.size
                  font.letterSpacing: Theme.type.header.tracking
                  elide: Text.ElideRight
                }
                Label {
                  readonly property string author: workbench.activeVersion ? String(workbench.activeVersion.by || "") : ""
                  width: Math.min(implicitWidth, provFlow.width)
                  text: author !== "" ? author : "unknown"
                  color: author !== "" && workbench.selected ? Omunculus.talk.toneOf(author, workbench.selected.projectId) : Theme.dim
                  font.bold: true
                  font.pixelSize: Theme.type.log.size
                  elide: Text.ElideRight
                }
              }

              // Work
              Column {
                spacing: Theme.space.row
                Label {
                  width: Math.min(implicitWidth, provFlow.width)
                  text: "WORK"
                  color: Theme.faint
                  font.pixelSize: Theme.type.header.size
                  font.letterSpacing: Theme.type.header.tracking
                  elide: Text.ElideRight
                }
                Label {
                  width: Math.min(implicitWidth, provFlow.width)
                  text: workbench.selected && workbench.activeVersion
                    ? workbench.workTitleFor(workbench.selected.projectId, workbench.activeVersion.work_id)
                    : "—"
                  color: Theme.foreground
                  font.pixelSize: Theme.type.log.size
                  elide: Text.ElideRight
                }
              }

              // Retention policy
              Column {
                spacing: Theme.space.row
                Label {
                  width: Math.min(implicitWidth, provFlow.width)
                  text: "RETENTION POLICY"
                  color: Theme.faint
                  font.pixelSize: Theme.type.header.size
                  font.letterSpacing: Theme.type.header.tracking
                  elide: Text.ElideRight
                }
                Label {
                  readonly property string policy: workbench.activeVersion ? workbench.activeVersion.retention : "saved"
                  width: Math.min(implicitWidth, provFlow.width)
                  text: policy === "temp" ? "TEMP · eligible for GC cleanup" : "SAVED · kept permanently"
                  color: workbench.retentionTone(policy)
                  font.bold: true
                  font.pixelSize: Theme.type.log.size
                  elide: Text.ElideRight
                }
              }

              // Media type
              Column {
                spacing: Theme.space.row
                Label {
                  width: Math.min(implicitWidth, provFlow.width)
                  text: "MEDIA TYPE"
                  color: Theme.faint
                  font.pixelSize: Theme.type.header.size
                  font.letterSpacing: Theme.type.header.tracking
                  elide: Text.ElideRight
                }
                Label {
                  width: Math.min(implicitWidth, provFlow.width)
                  text: workbench.activeVersion && workbench.activeVersion.media_type ? workbench.activeVersion.media_type : "—"
                  color: Theme.dim
                  font.pixelSize: Theme.type.log.size
                  elide: Text.ElideRight
                }
              }
            }
          }
        }
      }
    }
  }
}
