pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "kit/client"
import "kit/client/Usage.js" as Usage
import "kit/ui"

// AnalyticsView is the configurable Cross-Project Analytics Dashboard:
// - Top bar with range chips (7d, 30d, 90d), node selector (All nodes,
//   local (this node), or registered peer), project selector, Refresh, and
//   Configure Layout toggle.
// - KPI summary strip (Total Spend USD, Total Runs/Works, Commits & LOC,
//   Artifacts Saved/Temp).
// - Configurable Widget Grid supporting 1x1 and 2x1 spans with 6 built-in
//   widget types (Top Agents, Top Projects, Top Models, Daily Activity,
//   Git Velocity & Deliverables, Project Process Resources CPU/RAM with high
//   memory warning highlight).
// - Configure Layout Edit Mode: reorder Up/Down, resize 1x1/2x1, remove
//   widget, right-side Add Widget Drawer, and 3 quick presets (Overview,
//   FinOps & Models, Engineering & Resources).
Rectangle {
  id: dashboard
  objectName: "analyticsView"

  property bool phone: Omunculus.phone
  readonly property bool singleColumn: phone || width < 780

  color: Theme.canvas

  // Uses the shared Omunculus.analyticsClient when available, with a local fallback.
  AnalyticsClient {
    id: fallbackClient
    http: Omunculus.client.http
  }
  readonly property var analyticsClient: Omunculus["analyticsClient"] || fallbackClient

  // Optional direct payload override for offline previews/testing; otherwise reads analyticsClient.data.
  property var payloadOverride: null
  readonly property var report: payloadOverride !== null ? payloadOverride : (analyticsClient.data || ({}))
  readonly property var totals: report.totals || ({
    spend_usd: 0, input_tokens: 0, output_tokens: 0, cache_read_tokens: 0,
    runs: 0, works: 0, done_works: 0, artifacts: 0, saved_artifacts: 0,
    temp_artifacts: 0, commits: 0, lines_added: 0, lines_removed: 0
  })
  readonly property var topAgents: report.top_agents || []
  readonly property var topProjects: report.top_projects || []
  readonly property var topModels: report.top_models || []
  readonly property var dailyPoints: report.daily || []
  readonly property var resourceRows: report.resources || []

  // High memory warning & critical thresholds (512 MiB / 1 GiB).
  readonly property real highMemoryWarnBytes: 536870912
  readonly property real highMemoryCritBytes: 1073741824

  property int selectedDays: analyticsClient.days || 7
  property string selectedNode: analyticsClient.nodeFilter || ""
  property string selectedProject: analyticsClient.projectFilter || ""
  property bool editMode: false
  property string activePreset: "overview"
  property string dailyMetric: "spend" // "spend" | "runs" | "works"
  property int hoveredDailyIndex: -1

  readonly property var widgetCatalog: [
    { id: "daily_activity", title: "Daily Activity", icon: "analytics", defaultSpan: 2, summary: "Daily spend, runs and works trend bar chart with hover inspection." },
    { id: "top_agents", title: "Top Agents", icon: "people", defaultSpan: 1, summary: "Busiest agents ranked by runs, works, tokens and spend." },
    { id: "top_projects", title: "Top Projects", icon: "folder", defaultSpan: 1, summary: "Cross-project spend, runs, artifacts and peak memory." },
    { id: "top_models", title: "Top Models", icon: "spark", defaultSpan: 1, summary: "Model call volume, token usage, cache hit % and USD spend." },
    { id: "git_velocity", title: "Git Velocity & Deliverables", icon: "git-branch", defaultSpan: 1, summary: "Commits, lines added/removed and Saved vs Temp deliverables." },
    { id: "process_resources", title: "Project Process Resources (CPU / RAM)", icon: "cpu", defaultSpan: 2, summary: "Live and peak RSS memory plus CPU time with high-memory alerts." }
  ]

  readonly property var presets: ({
    overview: [
      { id: "daily_activity", span: 2 },
      { id: "top_agents", span: 1 },
      { id: "top_projects", span: 1 },
      { id: "top_models", span: 1 },
      { id: "git_velocity", span: 1 },
      { id: "process_resources", span: 2 }
    ],
    finops: [
      { id: "top_models", span: 2 },
      { id: "daily_activity", span: 2 },
      { id: "top_projects", span: 1 },
      { id: "top_agents", span: 1 }
    ],
    engineering: [
      { id: "process_resources", span: 2 },
      { id: "git_velocity", span: 2 },
      { id: "daily_activity", span: 1 },
      { id: "top_agents", span: 1 }
    ]
  })

  property var layoutWidgets: [
    { id: "daily_activity", span: 2 },
    { id: "top_agents", span: 1 },
    { id: "top_projects", span: 1 },
    { id: "top_models", span: 1 },
    { id: "git_velocity", span: 1 },
    { id: "process_resources", span: 2 }
  ]

  readonly property var hiddenWidgets: {
    const active = new Set(layoutWidgets.map(w => w.id))
    return widgetCatalog.filter(spec => !active.has(spec.id))
  }

  readonly property var nodeOptions: {
    const ids = new Set()
    const nodes = (Omunculus.registry && Array.isArray(Omunculus.registry.nodes)) ? Omunculus.registry.nodes : []
    for (const n of nodes) {
      if (n && n.id)
        ids.add(String(n.id))
    }
    return ["", "__current__"].concat(Array.from(ids).sort((a, b) => a.localeCompare(b)))
  }

  function describeNode(id) {
    if (id === "")
      return "All nodes"
    if (id === "__current__")
      return "local (this node)"
    return String(id)
  }

  readonly property var projectOptions: {
    const ids = new Set()
    const reg = Omunculus.registry
    if (selectedNode === "__current__") {
      const localList = (reg && Array.isArray(reg.localProjects)) ? reg.localProjects : []
      for (const p of localList) {
        if (p && p.id)
          ids.add(p.id)
      }
      if (Omunculus.project && Omunculus.project !== "") {
        const board = (reg && Array.isArray(reg.boardProjects)) ? reg.boardProjects : []
        const cur = board.find(p => p && p.id === Omunculus.project)
        if (!cur || !cur.nodeId)
          ids.add(Omunculus.project)
      }
    } else if (selectedNode !== "") {
      const remoteList = (reg && reg.remoteProjectsByNode && Array.isArray(reg.remoteProjectsByNode[selectedNode]))
        ? reg.remoteProjectsByNode[selectedNode]
        : []
      for (const p of remoteList) {
        if (p && p.id)
          ids.add(p.id)
      }
    } else {
      const board = (reg && Array.isArray(reg.boardProjects)) ? reg.boardProjects : []
      for (const p of board) {
        if (p && p.id)
          ids.add(p.id)
      }
      if (Omunculus.project && Omunculus.project !== "")
        ids.add(Omunculus.project)
    }
    for (const p of topProjects) {
      if (p && p.project_id)
        ids.add(p.project_id)
    }
    return [""].concat(Array.from(ids).sort((a, b) => a.localeCompare(b)))
  }

  function widgetMeta(id) {
    return widgetCatalog.find(w => w.id === id) || { id: id, title: id, icon: "analytics", defaultSpan: 1, summary: "" }
  }

  function applyPreset(name) {
    const list = presets[name]
    if (!list)
      return
    activePreset = name
    layoutWidgets = list.map(item => ({ id: item.id, span: item.span }))
  }

  function moveWidget(index, delta) {
    const target = index + delta
    if (index < 0 || target < 0 || index >= layoutWidgets.length || target >= layoutWidgets.length)
      return
    const next = layoutWidgets.slice()
    const tmp = next[index]
    next[index] = next[target]
    next[target] = tmp
    activePreset = "custom"
    layoutWidgets = next
  }

  function toggleSpan(index) {
    if (index < 0 || index >= layoutWidgets.length)
      return
    const next = layoutWidgets.map((item, i) => i === index ? ({ id: item.id, span: item.span === 2 ? 1 : 2 }) : item)
    activePreset = "custom"
    layoutWidgets = next
  }

  function removeWidget(index) {
    if (index < 0 || index >= layoutWidgets.length)
      return
    activePreset = "custom"
    layoutWidgets = layoutWidgets.filter((_, i) => i !== index)
  }

  function addWidget(id, span) {
    if (layoutWidgets.some(w => w.id === id))
      return
    const meta = widgetMeta(id)
    const chosenSpan = span === 1 || span === 2 ? span : meta.defaultSpan
    activePreset = "custom"
    layoutWidgets = layoutWidgets.concat([{ id: id, span: chosenSpan }])
  }

  function analyticsEndpoint() {
    if (Omunculus.client && Omunculus.client.socket)
      return Omunculus.client.socket
    if (Omunculus.socket)
      return Omunculus.socket
    const board = (Omunculus.registry && Omunculus.registry.boardProjects) ? Omunculus.registry.boardProjects : []
    return board.length > 0 ? (board[0].socket || "") : ""
  }

  function nodeTargets() {
    const targets = []
    const localEp = String(analyticsEndpoint() || "").trim()
    const hasLocal = localEp !== "" && !localEp.startsWith("/none/")
    const peers = (Omunculus.registry && Array.isArray(Omunculus.registry.nodes)) ? Omunculus.registry.nodes : []

    if (selectedNode === "__current__") {
      if (hasLocal)
        targets.push({ nodeId: "", endpoint: localEp, token: "" })
      return targets
    }

    if (selectedNode !== "") {
      const peer = peers.find(n => n && n.id === selectedNode)
      if (peer) {
        const ep = peer.kind === "http" ? String(peer.url || "").trim() : String(peer.socket || "").trim()
        if (ep !== "" && !ep.startsWith("/none/"))
          targets.push({ nodeId: String(peer.id), endpoint: ep, token: "" })
      }
      return targets
    }

    const seenEndpoints = {}
    if (hasLocal) {
      seenEndpoints[localEp] = true
      targets.push({ nodeId: "", endpoint: localEp, token: "" })
    }
    for (const peer of peers) {
      if (!peer)
        continue
      const ep = peer.kind === "http" ? String(peer.url || "").trim() : String(peer.socket || "").trim()
      if (ep !== "" && !ep.startsWith("/none/") && !seenEndpoints[ep]) {
        seenEndpoints[ep] = true
        targets.push({ nodeId: String(peer.id || ""), endpoint: ep, token: "" })
      }
    }
    return targets
  }

  function refreshData() {
    analyticsClient.days = selectedDays
    analyticsClient.projectFilter = selectedProject
    analyticsClient.nodeFilter = selectedNode
    const targets = nodeTargets()
    if (targets.length === 0)
      return
    analyticsClient.refreshMany(targets)
  }

  function setRange(days) {
    if (selectedDays === days)
      return
    selectedDays = days
    hoveredDailyIndex = -1
    refreshData()
  }

  function setNode(nodeId) {
    if (selectedNode === nodeId)
      return
    selectedNode = nodeId
    if (selectedProject !== "" && projectOptions.indexOf(selectedProject) < 0)
      selectedProject = ""
    hoveredDailyIndex = -1
    refreshData()
  }

  function setProject(projectId) {
    if (selectedProject === projectId)
      return
    selectedProject = projectId
    hoveredDailyIndex = -1
    refreshData()
  }

  function formatBytes(bytes) {
    const n = typeof bytes === "number" ? bytes : 0
    if (n >= 1073741824)
      return (n / 1073741824).toFixed(2) + " GB"
    if (n >= 1048576)
      return (n / 1048576).toFixed(1) + " MB"
    if (n >= 1024)
      return (n / 1024).toFixed(0) + " KB"
    return n + " B"
  }

  function formatCpu(ms) {
    const n = typeof ms === "number" ? ms : 0
    if (n >= 60000)
      return (n / 60000).toFixed(1) + "m"
    if (n >= 1000)
      return (n / 1000).toFixed(1) + "s"
    return n + "ms"
  }

  function maxOf(list, getter) {
    let best = 0
    for (const item of list || []) {
      const v = Number(getter(item)) || 0
      if (v > best)
        best = v
    }
    return best > 0 ? best : 1
  }

  function memorySeverity(row) {
    const peak = Math.max(Number(row.peak_rss_bytes) || 0, Number(row.rss_bytes) || 0)
    if (peak >= highMemoryCritBytes)
      return "critical"
    if (peak >= highMemoryWarnBytes)
      return "warn"
    return "normal"
  }

  readonly property real totalTokens: (totals.input_tokens || 0) + (totals.output_tokens || 0)
  readonly property int totalCachePct: (totals.input_tokens || 0) > 0
    ? Math.round(((totals.cache_read_tokens || 0) / totals.input_tokens) * 100)
    : 0
  readonly property int workDonePct: (totals.works || 0) > 0
    ? Math.round(((totals.done_works || 0) / totals.works) * 100)
    : 0
  readonly property real maxAgentSpend: maxOf(topAgents, item => item.spend_usd || item.runs)
  readonly property real maxProjectSpend: maxOf(topProjects, item => item.spend_usd || item.runs)
  readonly property real maxModelSpend: maxOf(topModels, item => item.spend_usd || item.tokens)
  readonly property real maxDailyValue: maxOf(dailyPoints, item => dailyMetric === "spend" ? item.spend_usd : dailyMetric === "runs" ? item.runs : item.works)
  readonly property real maxResourceRss: Math.max(highMemoryWarnBytes, maxOf(resourceRows, item => Math.max(item.peak_rss_bytes || 0, item.rss_bytes || 0)))
  readonly property var visibleDailyPoints: dailyPoints.length > 21 ? dailyPoints.slice(dailyPoints.length - 21) : dailyPoints
  readonly property var inspectedDailyPoint: {
    if (visibleDailyPoints.length === 0)
      return null
    if (hoveredDailyIndex >= 0 && hoveredDailyIndex < visibleDailyPoints.length)
      return visibleDailyPoints[hoveredDailyIndex]
    return visibleDailyPoints[visibleDailyPoints.length - 1]
  }

  Component.onCompleted: refreshData()
  Connections {
    target: Omunculus
    function onConnectedChanged() {
      if (Omunculus.connected && !dashboard.analyticsClient.data)
        dashboard.refreshData()
    }
  }
  Connections {
    target: dashboard.analyticsClient
    ignoreUnknownSignals: true
    function onNodeFilterChanged() {
      if (dashboard.selectedNode !== dashboard.analyticsClient.nodeFilter) {
        dashboard.selectedNode = dashboard.analyticsClient.nodeFilter
        if (dashboard.selectedProject !== "" && dashboard.projectOptions.indexOf(dashboard.selectedProject) < 0)
          dashboard.selectedProject = ""
        dashboard.hoveredDailyIndex = -1
        dashboard.refreshData()
      }
    }
  }
  Connections {
    target: Omunculus.registry
    ignoreUnknownSignals: true
    function onNodesChanged() {
      if (dashboard.selectedNode !== "" && dashboard.nodeOptions.indexOf(dashboard.selectedNode) < 0) {
        dashboard.selectedNode = ""
        dashboard.refreshData()
      }
    }
  }

  ColumnLayout {
    anchors.fill: parent
    spacing: 0

    // TOP CONTROL BAR
    Rectangle {
      Layout.fillWidth: true
      clip: true
      implicitHeight: Math.max(Theme.size.strip, topBarRow.implicitHeight + Theme.space.gap * 2)
      color: Theme.surface

      RowLayout {
        id: topBarRow
        anchors {
          left: parent.left
          right: parent.right
          verticalCenter: parent.verticalCenter
          leftMargin: Theme.space.page
          rightMargin: Theme.space.page
        }
        spacing: Theme.space.gap

        Flow {
          Layout.fillWidth: true
          Layout.minimumWidth: 0
          spacing: Theme.space.gap

          Row {
            height: Theme.size.controlDense
            spacing: Theme.space.line
            Repeater {
              model: [7, 30, 90]
              delegate: Chip {
                required property int modelData
                anchors.verticalCenter: parent.verticalCenter
                tonal: true
                text: modelData + "d"
                checked: dashboard.selectedDays === modelData
                tip: "last " + modelData + " days"
                onClicked: dashboard.setRange(modelData)
              }
            }
          }

          Dropdown {
            options: dashboard.nodeOptions
            current: dashboard.selectedNode
            describe: id => dashboard.describeNode(id)
            onPicked: id => dashboard.setNode(id)
          }

          Dropdown {
            options: dashboard.projectOptions
            current: dashboard.selectedProject
            describe: id => id === "" ? "All projects" : id
            onPicked: id => dashboard.setProject(id)
          }
        }

        Row {
          Layout.alignment: Qt.AlignVCenter
          spacing: Theme.space.tight

          TraceButton {
            anchors.verticalCenter: parent.verticalCenter
            dense: true
            role: "action"
            icon: "spinner"
            text: "Refresh"
            busy: dashboard.analyticsClient.loading
            allowClickWhileBusy: true
            tip: "reload cross-project analytics"
            onClicked: dashboard.refreshData()
          }

          TraceButton {
            anchors.verticalCenter: parent.verticalCenter
            dense: true
            role: dashboard.editMode ? "primary" : "action"
            icon: "settings"
            text: dashboard.editMode ? "Done Editing" : "Configure Layout"
            armed: dashboard.editMode
            tip: "reorder, resize, add/remove widgets or apply a preset"
            onClicked: dashboard.editMode = !dashboard.editMode
          }
        }
      }
    }

    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.rim }

    // CONFIGURE LAYOUT EDIT-MODE PRESET BAR
    Rectangle {
      visible: dashboard.editMode
      Layout.fillWidth: true
      clip: true
      implicitHeight: editBarRow.implicitHeight + Theme.space.gap * 2
      color: Qt.alpha(Theme.primary, 0.08)

      Flow {
        id: editBarRow
        anchors {
          left: parent.left
          right: parent.right
          verticalCenter: parent.verticalCenter
          leftMargin: Theme.space.inset
          rightMargin: Theme.space.inset
        }
        spacing: Theme.space.gap

        Row {
          height: Theme.size.chip
          spacing: Theme.space.tight
          Icon { anchors.verticalCenter: parent.verticalCenter; name: "settings"; size: Theme.type.body.size; color: Theme.primary }
          Label {
            anchors.verticalCenter: parent.verticalCenter
            text: "LAYOUT EDIT MODE"
            color: Theme.primary
            font.bold: true
            font.pixelSize: Theme.type.header.size
            font.letterSpacing: Theme.type.section.tracking
          }
        }

        Label {
          height: Theme.size.chip
          verticalAlignment: Text.AlignVCenter
          text: "PRESETS"
          color: Theme.faint
          font.pixelSize: Theme.type.header.size
          font.letterSpacing: Theme.type.header.tracking
        }

        Chip {
          tonal: true
          text: "Overview"
          checked: dashboard.activePreset === "overview"
          tip: "balanced view across spend, models, velocity and resources"
          onClicked: dashboard.applyPreset("overview")
        }
        Chip {
          tonal: true
          text: "FinOps & Models"
          checked: dashboard.activePreset === "finops"
          tip: "focus on model costs, cache efficiency and daily spend"
          onClicked: dashboard.applyPreset("finops")
        }
        Chip {
          tonal: true
          text: "Engineering & Resources"
          checked: dashboard.activePreset === "engineering"
          tip: "focus on process CPU/RAM, git velocity and deliverables"
          onClicked: dashboard.applyPreset("engineering")
        }
      }
    }

    Rectangle { visible: dashboard.editMode; Layout.fillWidth: true; height: 1; color: Qt.alpha(Theme.primary, 0.35) }

    // MAIN BODY: DASHBOARD SCROLL + OPTIONAL RIGHT ADD WIDGET DRAWER
    RowLayout {
      Layout.fillWidth: true
      Layout.fillHeight: true
      spacing: 0

      ScrollPage {
        id: mainScroll
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: 0
        Layout.preferredHeight: 0
        contentWidth: width
        flickableDirection: Flickable.VerticalFlick
        contentHeight: mainColumn.implicitHeight + Theme.space.page * 2

        ColumnLayout {
          id: mainColumn
          x: Theme.space.page
          y: Theme.space.page
          width: mainScroll.width - Theme.space.page * 2
          spacing: Theme.space.block

          // Error banner when analytics endpoint fails
          Rectangle {
            visible: dashboard.analyticsClient.error !== "" && dashboard.payloadOverride === null
            Layout.fillWidth: true
            implicitHeight: errRow.implicitHeight + Theme.space.gap * 2
            radius: Theme.radius.ctrl
            color: Qt.alpha(Theme.error, 0.10)
            border.color: Qt.alpha(Theme.error, 0.40)

            RowLayout {
              id: errRow
              anchors { fill: parent; margins: Theme.space.gap }
              spacing: Theme.space.gap
              Icon { name: "warning"; size: Theme.type.body.size; color: Theme.error }
              Label {
                Layout.fillWidth: true
                text: dashboard.analyticsClient.error
                color: Theme.error
                font.pixelSize: Theme.type.log.size
                wrapMode: Text.Wrap
              }
              Chip {
                tonal: true
                text: "Retry"
                onClicked: dashboard.refreshData()
              }
            }
          }

          // KPI SUMMARY STRIP (4 cards)
          GridLayout {
            Layout.fillWidth: true
            columns: dashboard.singleColumn ? 2 : 4
            columnSpacing: Theme.space.gap
            rowSpacing: Theme.space.gap

            // KPI 1: Total Spend USD
            Rectangle {
              Layout.fillWidth: true
              Layout.fillHeight: true
              Layout.minimumWidth: 0
              clip: true
              implicitHeight: Math.max(Theme.size.cardMin, kpiSpendCol.implicitHeight + Theme.space.inset * 2)
              radius: Theme.radius.card
              color: Theme.surface
              border.color: Theme.rim

              ColumnLayout {
                id: kpiSpendCol
                anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.space.inset }
                spacing: Theme.space.line

                RowLayout {
                  Layout.fillWidth: true
                  Label {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    elide: Text.ElideRight
                    text: "TOTAL SPEND"
                    color: Theme.faint
                    font.pixelSize: Theme.type.header.size
                    font.letterSpacing: Theme.type.header.tracking
                  }
                  Icon { name: "cost"; size: Theme.type.body.size; color: Theme.primary }
                }
                Label {
                  Layout.fillWidth: true
                  Layout.minimumWidth: 0
                  text: Usage.money(Number(dashboard.totals.spend_usd) || 0)
                  color: Theme.primary
                  font.bold: true
                  font.pixelSize: Theme.type.input.size
                  elide: Text.ElideRight
                }
                Label {
                  Layout.fillWidth: true
                  Layout.minimumWidth: 0
                  text: Usage.tokens(dashboard.totalTokens) + " tokens · " + dashboard.totalCachePct + "% cache"
                  color: Theme.dim
                  font.pixelSize: Theme.type.header.size
                  elide: Text.ElideRight
                }
              }
            }

            // KPI 2: Total Runs / Works
            Rectangle {
              Layout.fillWidth: true
              Layout.fillHeight: true
              Layout.minimumWidth: 0
              clip: true
              implicitHeight: Math.max(Theme.size.cardMin, kpiRunsCol.implicitHeight + Theme.space.inset * 2)
              radius: Theme.radius.card
              color: Theme.surface
              border.color: Theme.rim

              ColumnLayout {
                id: kpiRunsCol
                anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.space.inset }
                spacing: Theme.space.line

                RowLayout {
                  Layout.fillWidth: true
                  Label {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    elide: Text.ElideRight
                    text: "RUNS & WORKS"
                    color: Theme.faint
                    font.pixelSize: Theme.type.header.size
                    font.letterSpacing: Theme.type.header.tracking
                  }
                  Icon { name: "play"; size: Theme.type.body.size; color: Theme.secondary }
                }
                Label {
                  Layout.fillWidth: true
                  Layout.minimumWidth: 0
                  text: String(dashboard.totals.runs || 0) + " runs · " + String(dashboard.totals.works || 0) + " works"
                  color: Theme.foreground
                  font.bold: true
                  font.pixelSize: Theme.type.input.size
                  elide: Text.ElideRight
                }
                Label {
                  Layout.fillWidth: true
                  Layout.minimumWidth: 0
                  text: String(dashboard.totals.done_works || 0) + " done (" + dashboard.workDonePct + "%)"
                  color: Theme.dim
                  font.pixelSize: Theme.type.header.size
                  elide: Text.ElideRight
                }
              }
            }

            // KPI 3: Commits & LOC
            Rectangle {
              Layout.fillWidth: true
              Layout.fillHeight: true
              Layout.minimumWidth: 0
              clip: true
              implicitHeight: Math.max(Theme.size.cardMin, kpiGitCol.implicitHeight + Theme.space.inset * 2)
              radius: Theme.radius.card
              color: Theme.surface
              border.color: Theme.rim

              ColumnLayout {
                id: kpiGitCol
                anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.space.inset }
                spacing: Theme.space.line

                RowLayout {
                  Layout.fillWidth: true
                  Label {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    elide: Text.ElideRight
                    text: "COMMITS & LOC"
                    color: Theme.faint
                    font.pixelSize: Theme.type.header.size
                    font.letterSpacing: Theme.type.header.tracking
                  }
                  Icon { name: "git-branch"; size: Theme.type.body.size; color: Theme.success }
                }
                Label {
                  Layout.fillWidth: true
                  Layout.minimumWidth: 0
                  text: String(dashboard.totals.commits || 0) + (dashboard.totals.commits === 1 ? " commit" : " commits")
                  color: Theme.foreground
                  font.bold: true
                  font.pixelSize: Theme.type.input.size
                  elide: Text.ElideRight
                }
                RowLayout {
                  Layout.fillWidth: true
                  spacing: Theme.space.tight
                  Label {
                    Layout.minimumWidth: 0
                    elide: Text.ElideRight
                    text: "+" + String(dashboard.totals.lines_added || 0)
                    color: Theme.success
                    font.bold: true
                    font.pixelSize: Theme.type.header.size
                  }
                  Label {
                    Layout.minimumWidth: 0
                    elide: Text.ElideRight
                    text: "-" + String(dashboard.totals.lines_removed || 0)
                    color: Theme.error
                    font.bold: true
                    font.pixelSize: Theme.type.header.size
                  }
                  Item { Layout.fillWidth: true }
                }
              }
            }

            // KPI 4: Artifacts Saved / Temp
            Rectangle {
              Layout.fillWidth: true
              Layout.fillHeight: true
              Layout.minimumWidth: 0
              clip: true
              implicitHeight: Math.max(Theme.size.cardMin, kpiArtCol.implicitHeight + Theme.space.inset * 2)
              radius: Theme.radius.card
              color: Theme.surface
              border.color: Theme.rim

              ColumnLayout {
                id: kpiArtCol
                anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.space.inset }
                spacing: Theme.space.line

                RowLayout {
                  Layout.fillWidth: true
                  Label {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    elide: Text.ElideRight
                    text: "ARTIFACTS"
                    color: Theme.faint
                    font.pixelSize: Theme.type.header.size
                    font.letterSpacing: Theme.type.header.tracking
                  }
                  Icon { name: "artifacts"; size: Theme.type.body.size; color: Theme.warning }
                }
                Label {
                  Layout.fillWidth: true
                  Layout.minimumWidth: 0
                  text: String(dashboard.totals.artifacts || 0) + " deliverables"
                  color: Theme.foreground
                  font.bold: true
                  font.pixelSize: Theme.type.input.size
                  elide: Text.ElideRight
                }
                RowLayout {
                  Layout.fillWidth: true
                  spacing: Theme.space.tight
                  Label {
                    Layout.minimumWidth: 0
                    elide: Text.ElideRight
                    text: String(dashboard.totals.saved_artifacts || 0) + " SAVED"
                    color: Theme.success
                    font.bold: true
                    font.pixelSize: Theme.type.header.size
                  }
                  Label {
                    text: "·"
                    color: Theme.faint
                    font.pixelSize: Theme.type.header.size
                  }
                  Label {
                    Layout.minimumWidth: 0
                    elide: Text.ElideRight
                    text: String(dashboard.totals.temp_artifacts || 0) + " TEMP"
                    color: Theme.warning
                    font.bold: true
                    font.pixelSize: Theme.type.header.size
                  }
                  Item { Layout.fillWidth: true }
                }
              }
            }
          }

          // CONFIGURABLE WIDGET GRID (supports 1x1 and 2x1 spans)
          GridLayout {
            id: widgetGrid
            Layout.fillWidth: true
            columns: dashboard.singleColumn ? 1 : 2
            columnSpacing: Theme.space.block
            rowSpacing: Theme.space.block

            Repeater {
              model: dashboard.layoutWidgets
              delegate: Rectangle {
                id: widgetCard
                required property var modelData
                required property int index
                readonly property var meta: dashboard.widgetMeta(modelData.id)

                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumWidth: 0
                Layout.columnSpan: dashboard.singleColumn ? 1 : modelData.span
                clip: true
                implicitHeight: Math.max(Theme.size.cardTall, cardColumn.implicitHeight + Theme.space.inset * 2)
                radius: Theme.radius.card
                color: Theme.surface
                border.color: dashboard.editMode ? Qt.alpha(Theme.primary, 0.45) : Theme.rim

                ColumnLayout {
                  id: cardColumn
                  anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.space.inset }
                  spacing: Theme.space.gap

                  // Widget header + Edit mode controls (Up/Down, 1x1/2x1, Remove)
                  RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space.tight

                    Icon { name: widgetCard.meta.icon; size: Theme.type.body.size; color: Theme.primary }
                    Label {
                      Layout.fillWidth: true
                      Layout.minimumWidth: 0
                      text: widgetCard.meta.title.toUpperCase()
                      color: Theme.foreground
                      font.bold: true
                      font.pixelSize: Theme.type.header.size
                      font.letterSpacing: Theme.type.section.tracking
                      elide: Text.ElideRight
                    }

                    // Daily activity metric toggle (when not in edit mode)
                    Row {
                      visible: widgetCard.modelData.id === "daily_activity" && !dashboard.editMode
                      spacing: Theme.space.line
                      Repeater {
                        model: [{ id: "spend", label: "USD" }, { id: "runs", label: "Runs" }, { id: "works", label: "Works" }]
                        delegate: Chip {
                          required property var modelData
                          tonal: true
                          text: modelData.label
                          checked: dashboard.dailyMetric === modelData.id
                          onClicked: dashboard.dailyMetric = modelData.id
                        }
                      }
                    }

                    // Edit-mode controls: Reorder Up/Down, Resize 1x1 / 2x1, Remove
                    RowLayout {
                      visible: dashboard.editMode
                      spacing: Theme.space.line

                      IconButton {
                        name: "chevron-up"
                        quiet: true
                        enabled: widgetCard.index > 0
                        tip: "move widget up"
                        onClicked: dashboard.moveWidget(widgetCard.index, -1)
                      }
                      IconButton {
                        name: "chevron-down"
                        quiet: true
                        enabled: widgetCard.index < dashboard.layoutWidgets.length - 1
                        tip: "move widget down"
                        onClicked: dashboard.moveWidget(widgetCard.index, 1)
                      }
                      Chip {
                        tonal: true
                        text: widgetCard.modelData.span === 2 ? "2×1" : "1×1"
                        checked: widgetCard.modelData.span === 2
                        tip: "toggle widget width between 1×1 and 2×1"
                        onClicked: dashboard.toggleSpan(widgetCard.index)
                      }
                      IconButton {
                        name: "close"
                        quiet: true
                        tone: Theme.error
                        tip: "remove widget from dashboard"
                        onClicked: dashboard.removeWidget(widgetCard.index)
                      }
                    }
                  }

                  Rectangle { Layout.fillWidth: true; height: 1; color: Theme.rim }

                  // WIDGET 1: TOP AGENTS
                  ColumnLayout {
                    visible: widgetCard.modelData.id === "top_agents"
                    Layout.fillWidth: true
                    spacing: Theme.space.tight

                    Label {
                      visible: dashboard.topAgents.length === 0
                      Layout.fillWidth: true
                      text: "No agent activity in this range."
                      color: Theme.dim
                      font.pixelSize: Theme.type.log.size
                    }

                    Repeater {
                      model: dashboard.topAgents.slice(0, 6)
                      delegate: ColumnLayout {
                        id: agentRow
                        required property var modelData
                        readonly property color agentTone: Omunculus.talk.toneOf(modelData.agent, modelData.project_id)
                        readonly property real ratio: Math.min(1, ((Number(modelData.spend_usd) || Number(modelData.runs) || 0) / dashboard.maxAgentSpend))
                        Layout.fillWidth: true
                        spacing: Theme.space.row

                        RowLayout {
                          Layout.fillWidth: true
                          spacing: Theme.space.tight
                          Label {
                            Layout.minimumWidth: 0
                            Layout.maximumWidth: widgetCard.width * 0.45
                            elide: Text.ElideRight
                            text: agentRow.modelData.agent || "agent"
                            color: agentRow.agentTone
                            font.bold: true
                            font.pixelSize: Theme.type.log.size
                          }
                          Label {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: [agentRow.modelData.project_id || "", agentRow.modelData.model || ""].filter(s => s !== "").join(" · ")
                            color: Theme.faint
                            font.pixelSize: Theme.type.header.size
                            elide: Text.ElideRight
                          }
                          Label {
                            text: Usage.money(Number(agentRow.modelData.spend_usd) || 0)
                            color: Theme.primary
                            font.bold: true
                            font.pixelSize: Theme.type.meta.size
                          }
                        }

                        RowLayout {
                          Layout.fillWidth: true
                          spacing: Theme.space.gap
                          Rectangle {
                            Layout.fillWidth: true
                            Layout.minimumWidth: Theme.size.mark
                            height: Theme.size.progress
                            radius: Theme.radius.tag
                            color: Theme.elevated
                            Rectangle {
                              width: parent.width * agentRow.ratio
                              height: parent.height
                              radius: Theme.radius.tag
                              color: agentRow.agentTone
                            }
                          }
                          Label {
                            Layout.minimumWidth: 0
                            Layout.maximumWidth: widgetCard.width * 0.65
                            elide: Text.ElideRight
                            text: (agentRow.modelData.runs || 0) + "r · " + (agentRow.modelData.works || 0) + "w · " + Usage.tokens(agentRow.modelData.tokens || 0)
                            color: Theme.dim
                            font.pixelSize: Theme.type.header.size
                          }
                        }
                      }
                    }
                  }

                  // WIDGET 2: TOP PROJECTS
                  ColumnLayout {
                    visible: widgetCard.modelData.id === "top_projects"
                    Layout.fillWidth: true
                    spacing: Theme.space.tight

                    Label {
                      visible: dashboard.topProjects.length === 0
                      Layout.fillWidth: true
                      text: "No project telemetry in this range."
                      color: Theme.dim
                      font.pixelSize: Theme.type.log.size
                    }

                    Repeater {
                      model: dashboard.topProjects.slice(0, 6)
                      delegate: ColumnLayout {
                        id: projRow
                        required property var modelData
                        readonly property real ratio: Math.min(1, ((Number(modelData.spend_usd) || Number(modelData.runs) || 0) / dashboard.maxProjectSpend))
                        Layout.fillWidth: true
                        spacing: Theme.space.row

                        RowLayout {
                          Layout.fillWidth: true
                          spacing: Theme.space.tight
                          Label {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: projRow.modelData.project_id || "project"
                            color: Theme.foreground
                            font.bold: true
                            font.pixelSize: Theme.type.log.size
                            elide: Text.ElideRight
                          }
                          Label {
                            text: Usage.money(Number(projRow.modelData.spend_usd) || 0)
                            color: Theme.primary
                            font.bold: true
                            font.pixelSize: Theme.type.meta.size
                          }
                        }

                        RowLayout {
                          Layout.fillWidth: true
                          spacing: Theme.space.gap
                          Rectangle {
                            Layout.fillWidth: true
                            Layout.minimumWidth: Theme.size.mark
                            height: Theme.size.progress
                            radius: Theme.radius.tag
                            color: Theme.elevated
                            Rectangle {
                              width: parent.width * projRow.ratio
                              height: parent.height
                              radius: Theme.radius.tag
                              color: Theme.primary
                            }
                          }
                          Label {
                            Layout.minimumWidth: 0
                            Layout.maximumWidth: widgetCard.width * 0.7
                            elide: Text.ElideRight
                            text: (projRow.modelData.runs || 0) + " runs · " + (projRow.modelData.artifacts || 0) + " art · " + dashboard.formatBytes(projRow.modelData.peak_rss_bytes || 0)
                            color: Theme.dim
                            font.pixelSize: Theme.type.header.size
                          }
                        }
                      }
                    }
                  }

                  // WIDGET 3: TOP MODELS
                  ColumnLayout {
                    visible: widgetCard.modelData.id === "top_models"
                    Layout.fillWidth: true
                    spacing: Theme.space.tight

                    Label {
                      visible: dashboard.topModels.length === 0
                      Layout.fillWidth: true
                      text: "No model calls recorded in this range."
                      color: Theme.dim
                      font.pixelSize: Theme.type.log.size
                    }

                    Repeater {
                      model: dashboard.topModels.slice(0, 6)
                      delegate: ColumnLayout {
                        id: modelRow
                        required property var modelData
                        readonly property real ratio: Math.min(1, ((Number(modelData.spend_usd) || Number(modelData.tokens) || 0) / dashboard.maxModelSpend))
                        readonly property int cachePct: Math.round(Number(modelData.cache_hit_pct) || 0)
                        Layout.fillWidth: true
                        spacing: Theme.space.row

                        RowLayout {
                          Layout.fillWidth: true
                          spacing: Theme.space.tight
                          Label {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: (modelRow.modelData.model || "unknown") + (modelRow.modelData.provider && modelRow.modelData.provider !== modelRow.modelData.model ? " (" + modelRow.modelData.provider + ")" : "")
                            color: Theme.foreground
                            font.bold: true
                            font.pixelSize: Theme.type.log.size
                            elide: Text.ElideRight
                          }
                          Label {
                            text: modelRow.cachePct + "% cache"
                            color: Theme.secondary
                            font.bold: true
                            font.pixelSize: Theme.type.header.size
                          }
                          Label {
                            text: Usage.money(Number(modelRow.modelData.spend_usd) || 0)
                            color: Theme.primary
                            font.bold: true
                            font.pixelSize: Theme.type.meta.size
                          }
                        }

                        RowLayout {
                          Layout.fillWidth: true
                          spacing: Theme.space.gap
                          Rectangle {
                            Layout.fillWidth: true
                            Layout.minimumWidth: Theme.size.mark
                            height: Theme.size.progress
                            radius: Theme.radius.tag
                            color: Theme.elevated
                            Rectangle {
                              width: parent.width * modelRow.ratio
                              height: parent.height
                              radius: Theme.radius.tag
                              color: Theme.secondary
                            }
                          }
                          Label {
                            Layout.minimumWidth: 0
                            Layout.maximumWidth: widgetCard.width * 0.65
                            elide: Text.ElideRight
                            text: (modelRow.modelData.calls || 0) + " calls · " + Usage.tokens(modelRow.modelData.tokens || 0) + " tok"
                            color: Theme.dim
                            font.pixelSize: Theme.type.header.size
                          }
                        }
                      }
                    }
                  }

                  // WIDGET 4: DAILY ACTIVITY (bar chart with hover details)
                  ColumnLayout {
                    visible: widgetCard.modelData.id === "daily_activity"
                    Layout.fillWidth: true
                    spacing: Theme.space.gap

                    // Hover / active day readout strip
                    Rectangle {
                      visible: dashboard.inspectedDailyPoint !== null
                      Layout.fillWidth: true
                      clip: true
                      implicitHeight: dailyReadout.implicitHeight + Theme.space.tight * 2
                      radius: Theme.radius.ctrl
                      color: Theme.rail

                      Rectangle {
                        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                        height: 1
                        color: Theme.rim
                      }

                      Flow {
                        id: dailyReadout
                        anchors {
                          left: parent.left
                          right: parent.right
                          verticalCenter: parent.verticalCenter
                          leftMargin: Theme.space.gap
                          rightMargin: Theme.space.gap
                        }
                        spacing: Theme.space.gap

                        Label {
                          text: dashboard.inspectedDailyPoint ? String(dashboard.inspectedDailyPoint.date || "") : ""
                          color: Theme.foreground
                          font.bold: true
                          font.pixelSize: Theme.type.meta.size
                        }
                        Label {
                          text: dashboard.inspectedDailyPoint ? (String(dashboard.inspectedDailyPoint.runs || 0) + " runs") : ""
                          color: Theme.secondary
                          font.pixelSize: Theme.type.meta.size
                        }
                        Label {
                          text: dashboard.inspectedDailyPoint ? (String(dashboard.inspectedDailyPoint.works || 0) + " works") : ""
                          color: Theme.dim
                          font.pixelSize: Theme.type.meta.size
                        }
                        Label {
                          text: dashboard.inspectedDailyPoint ? Usage.money(Number(dashboard.inspectedDailyPoint.spend_usd) || 0) : ""
                          color: Theme.primary
                          font.bold: true
                          font.pixelSize: Theme.type.meta.size
                        }
                      }
                    }

                    Label {
                      visible: dashboard.visibleDailyPoints.length === 0
                      Layout.fillWidth: true
                      text: "No daily activity data available."
                      color: Theme.dim
                      font.pixelSize: Theme.type.log.size
                    }

                    // Interactive bar chart
                    RowLayout {
                      visible: dashboard.visibleDailyPoints.length > 0
                      Layout.fillWidth: true
                      implicitHeight: Theme.size.cardTall
                      spacing: Theme.space.line

                      Repeater {
                        model: dashboard.visibleDailyPoints
                        delegate: Item {
                          id: barSlot
                          required property var modelData
                          required property int index
                          readonly property real metricVal: dashboard.dailyMetric === "spend"
                            ? (Number(modelData.spend_usd) || 0)
                            : dashboard.dailyMetric === "runs"
                              ? (Number(modelData.runs) || 0)
                              : (Number(modelData.works) || 0)
                          readonly property real frac: Math.min(1, metricVal / dashboard.maxDailyValue)
                          readonly property bool hovered: barMouse.containsMouse || dashboard.hoveredDailyIndex === index

                          Layout.fillWidth: true
                          Layout.fillHeight: true
                          Layout.minimumWidth: 0
                          clip: true

                          ColumnLayout {
                            anchors.fill: parent
                            spacing: Theme.space.line

                            Item {
                              Layout.fillWidth: true
                              Layout.fillHeight: true

                              Rectangle {
                                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                                height: Math.max(Theme.size.progress, parent.height * barSlot.frac)
                                radius: Theme.radius.tag
                                color: barSlot.hovered ? Theme.primary : Qt.alpha(Theme.primary, 0.55)
                                border.color: barSlot.hovered ? Theme.foreground : "transparent"

                                Behavior on height { NumberAnimation { duration: Theme.reducedMotion ? 0 : 180; easing.type: Easing.OutCubic } }
                                Behavior on color { ColorAnimation { duration: Theme.reducedMotion ? 0 : 120 } }
                              }
                            }

                            Label {
                              Layout.fillWidth: true
                              Layout.minimumWidth: 0
                              horizontalAlignment: Text.AlignHCenter
                              text: String(barSlot.modelData.date || "").slice(5)
                              color: barSlot.hovered ? Theme.foreground : Theme.faint
                              font.pixelSize: Theme.type.header.size
                              elide: Text.ElideRight
                            }
                          }

                          MouseArea {
                            id: barMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            onEntered: dashboard.hoveredDailyIndex = barSlot.index
                            onExited: if (dashboard.hoveredDailyIndex === barSlot.index) dashboard.hoveredDailyIndex = -1
                          }
                        }
                      }
                    }
                  }

                  // WIDGET 5: GIT VELOCITY & DELIVERABLES
                  ColumnLayout {
                    visible: widgetCard.modelData.id === "git_velocity"
                    Layout.fillWidth: true
                    spacing: Theme.space.gap

                    RowLayout {
                      Layout.fillWidth: true
                      spacing: Theme.space.gap

                      ColumnLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: Theme.space.row
                        Label { Layout.fillWidth: true; Layout.minimumWidth: 0; elide: Text.ElideRight; text: "COMMITS"; color: Theme.faint; font.pixelSize: Theme.type.header.size; font.letterSpacing: Theme.type.header.tracking }
                        Label { Layout.fillWidth: true; Layout.minimumWidth: 0; elide: Text.ElideRight; text: String(dashboard.totals.commits || 0); color: Theme.foreground; font.bold: true; font.pixelSize: Theme.type.input.size }
                      }
                      ColumnLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: Theme.space.row
                        Label { Layout.fillWidth: true; Layout.minimumWidth: 0; elide: Text.ElideRight; text: "LINES ADDED"; color: Theme.faint; font.pixelSize: Theme.type.header.size; font.letterSpacing: Theme.type.header.tracking }
                        Label { Layout.fillWidth: true; Layout.minimumWidth: 0; elide: Text.ElideRight; text: "+" + String(dashboard.totals.lines_added || 0); color: Theme.success; font.bold: true; font.pixelSize: Theme.type.input.size }
                      }
                      ColumnLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: Theme.space.row
                        Label { Layout.fillWidth: true; Layout.minimumWidth: 0; elide: Text.ElideRight; text: "LINES REMOVED"; color: Theme.faint; font.pixelSize: Theme.type.header.size; font.letterSpacing: Theme.type.header.tracking }
                        Label { Layout.fillWidth: true; Layout.minimumWidth: 0; elide: Text.ElideRight; text: "-" + String(dashboard.totals.lines_removed || 0); color: Theme.error; font.bold: true; font.pixelSize: Theme.type.input.size }
                      }
                    }

                    // LOC churn visual ratio bar
                    ColumnLayout {
                      Layout.fillWidth: true
                      spacing: Theme.space.row
                      readonly property real locTotal: Math.max(1, (dashboard.totals.lines_added || 0) + (dashboard.totals.lines_removed || 0))
                      readonly property real addFrac: (dashboard.totals.lines_added || 0) / locTotal

                      Label {
                        text: "CODE CHURN RATIO"
                        color: Theme.faint
                        font.pixelSize: Theme.type.header.size
                        font.letterSpacing: Theme.type.header.tracking
                      }
                      Rectangle {
                        Layout.fillWidth: true
                        height: Theme.size.progress
                        radius: Theme.radius.tag
                        color: (dashboard.totals.lines_removed || 0) > 0 ? Theme.error : Theme.elevated
                        Rectangle {
                          width: parent.width * parent.parent.addFrac
                          height: parent.height
                          radius: Theme.radius.tag
                          color: Theme.success
                        }
                      }
                    }

                    // Saved vs Temp artifacts split
                    ColumnLayout {
                      Layout.fillWidth: true
                      spacing: Theme.space.row
                      readonly property real artTotal: Math.max(1, (dashboard.totals.saved_artifacts || 0) + (dashboard.totals.temp_artifacts || 0))
                      readonly property real savedFrac: (dashboard.totals.saved_artifacts || 0) / artTotal

                      RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.space.tight
                        Label {
                          Layout.fillWidth: true
                          Layout.minimumWidth: 0
                          elide: Text.ElideRight
                          text: "DELIVERABLES RETENTION"
                          color: Theme.faint
                          font.pixelSize: Theme.type.header.size
                          font.letterSpacing: Theme.type.header.tracking
                        }
                        Label {
                          Layout.minimumWidth: 0
                          elide: Text.ElideRight
                          text: String(dashboard.totals.saved_artifacts || 0) + " SAVED"
                          color: Theme.success
                          font.bold: true
                          font.pixelSize: Theme.type.header.size
                        }
                        Label {
                          text: "·"
                          color: Theme.faint
                          font.pixelSize: Theme.type.header.size
                        }
                        Label {
                          Layout.minimumWidth: 0
                          elide: Text.ElideRight
                          text: String(dashboard.totals.temp_artifacts || 0) + " TEMP"
                          color: Theme.warning
                          font.bold: true
                          font.pixelSize: Theme.type.header.size
                        }
                      }
                      Rectangle {
                        Layout.fillWidth: true
                        height: Theme.size.progress
                        radius: Theme.radius.tag
                        color: (dashboard.totals.temp_artifacts || 0) > 0 ? Theme.warning : Theme.elevated
                        Rectangle {
                          width: parent.width * parent.parent.savedFrac
                          height: parent.height
                          radius: Theme.radius.tag
                          color: Theme.success
                        }
                      }
                    }
                  }

                  // WIDGET 6: PROJECT PROCESS RESOURCES (CPU / RAM with high memory warning)
                  ColumnLayout {
                    visible: widgetCard.modelData.id === "process_resources"
                    Layout.fillWidth: true
                    spacing: Theme.space.tight

                    Label {
                      visible: dashboard.resourceRows.length === 0
                      Layout.fillWidth: true
                      text: "No sandbox process resource metrics reported yet."
                      color: Theme.dim
                      font.pixelSize: Theme.type.log.size
                    }

                    Repeater {
                      model: dashboard.resourceRows
                      delegate: Rectangle {
                        id: resCard
                        required property var modelData
                        readonly property string severity: dashboard.memorySeverity(modelData)
                        readonly property bool highMem: severity !== "normal"
                        readonly property color tone: severity === "critical" ? Theme.error : severity === "warn" ? Theme.warning : Theme.secondary
                        readonly property real peakRatio: Math.min(1, (Number(modelData.peak_rss_bytes) || 0) / dashboard.maxResourceRss)
                        readonly property real liveRatio: Math.min(1, (Number(modelData.rss_bytes) || 0) / dashboard.maxResourceRss)

                        Layout.fillWidth: true
                        clip: true
                        implicitHeight: resCol.implicitHeight + Theme.space.gap * 2
                        radius: Theme.radius.ctrl
                        color: highMem ? Qt.alpha(tone, 0.08) : Theme.rail

                        Rectangle {
                          anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                          height: 1
                          color: resCard.highMem ? Qt.alpha(resCard.tone, 0.45) : Theme.rim
                        }

                        ColumnLayout {
                          id: resCol
                          anchors { fill: parent; margins: Theme.space.gap }
                          spacing: Theme.space.line

                          RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.space.tight

                            Icon {
                              visible: resCard.highMem
                              name: "warning"
                              size: Theme.type.body.size
                              color: resCard.tone
                            }
                            Label {
                              Layout.fillWidth: true
                              Layout.minimumWidth: 0
                              text: resCard.modelData.project_id || "project"
                              color: Theme.foreground
                              font.bold: true
                              font.pixelSize: Theme.type.log.size
                              elide: Text.ElideRight
                            }

                            Label {
                              visible: resCard.highMem
                              text: resCard.severity === "critical" ? "CRITICAL RAM" : "HIGH RAM"
                              color: resCard.tone
                              font.bold: true
                              font.pixelSize: Theme.type.header.size
                              font.letterSpacing: Theme.type.header.tracking
                            }

                            Label {
                              Layout.minimumWidth: 0
                              Layout.maximumWidth: resCard.width * 0.45
                              elide: Text.ElideRight
                              text: (resCard.modelData.active_processes || 0) + " proc · CPU " + dashboard.formatCpu(resCard.modelData.cpu_ms || 0)
                              color: Theme.dim
                              font.pixelSize: Theme.type.header.size
                            }
                          }

                          RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.space.gap

                            Rectangle {
                              Layout.fillWidth: true
                              Layout.minimumWidth: Theme.size.mark
                              height: Theme.size.progress
                              radius: Theme.radius.tag
                              color: Theme.elevated
                              // Peak RSS track
                              Rectangle {
                                width: parent.width * resCard.peakRatio
                                height: parent.height
                                radius: Theme.radius.tag
                                color: Qt.alpha(resCard.tone, 0.35)
                              }
                              // Live RSS fill
                              Rectangle {
                                width: parent.width * resCard.liveRatio
                                height: parent.height
                                radius: Theme.radius.tag
                                color: resCard.tone
                              }
                            }

                            Label {
                              Layout.minimumWidth: 0
                              Layout.maximumWidth: resCard.width * 0.7
                              elide: Text.ElideRight
                              text: "Live " + dashboard.formatBytes(resCard.modelData.rss_bytes || 0) + " / Peak " + dashboard.formatBytes(resCard.modelData.peak_rss_bytes || 0)
                              color: resCard.highMem ? resCard.tone : Theme.dim
                              font.bold: resCard.highMem
                              font.pixelSize: Theme.type.header.size
                            }
                          }
                        }
                      }
                    }
                  }
                }
              }
            }
          }

          // Empty grid state when user removed all widgets
          Rectangle {
            visible: dashboard.layoutWidgets.length === 0
            Layout.fillWidth: true
            implicitHeight: emptyGridCol.implicitHeight + Theme.space.page * 2
            radius: Theme.radius.card
            color: Theme.surface
            border.color: Theme.rim

            ColumnLayout {
              id: emptyGridCol
              anchors { fill: parent; margins: Theme.space.page }
              spacing: Theme.space.gap
              Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: "No widgets on your dashboard."
                color: Theme.foreground
                font.bold: true
                font.pixelSize: Theme.type.cardBody.size
              }
              Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: "Add widgets from the Add Widget Drawer or apply a preset above."
                color: Theme.dim
                font.pixelSize: Theme.type.log.size
                wrapMode: Text.Wrap
              }
              TraceButton {
                Layout.alignment: Qt.AlignHCenter
                dense: true
                role: "primary"
                text: "Restore Overview Preset"
                onClicked: dashboard.applyPreset("overview")
              }
            }
          }
        }
      }

      // RIGHT-SIDE ADD WIDGET DRAWER (visible in Configure Layout edit mode)
      Rectangle {
        visible: dashboard.editMode
        Layout.fillHeight: true
        width: 1
        color: Theme.rim
      }

      Rectangle {
        id: drawerPane
        visible: dashboard.editMode
        Layout.fillHeight: true
        Layout.preferredWidth: dashboard.singleColumn ? Math.min(260, dashboard.width * 0.48) : Math.min(300, Math.max(248, dashboard.width * 0.28))
        color: Theme.rail

        ColumnLayout {
          anchors { fill: parent; margins: Theme.space.inset }
          spacing: Theme.space.gap

          RowLayout {
            Layout.fillWidth: true
            spacing: Theme.space.tight
            Icon { name: "plus"; size: Theme.type.body.size; color: Theme.primary }
            Label {
              Layout.fillWidth: true
              text: "ADD WIDGET"
              color: Theme.foreground
              font.bold: true
              font.pixelSize: Theme.type.header.size
              font.letterSpacing: Theme.type.section.tracking
            }
            Label {
              text: dashboard.layoutWidgets.length + "/" + dashboard.widgetCatalog.length
              color: Theme.faint
              font.pixelSize: Theme.type.header.size
            }
          }

          Rectangle { Layout.fillWidth: true; height: 1; color: Theme.rim }

          ScrollPage {
            id: drawerScroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            Layout.preferredHeight: 0
            contentWidth: width
            flickableDirection: Flickable.VerticalFlick
            contentHeight: drawerCol.implicitHeight

            ColumnLayout {
              id: drawerCol
              width: drawerScroll.width
              spacing: Theme.space.gap

              Label {
                visible: dashboard.hiddenWidgets.length === 0
                Layout.fillWidth: true
                text: "All 6 built-in widgets are active. Click × on any card to stage it here."
                color: Theme.dim
                font.pixelSize: Theme.type.log.size
                wrapMode: Text.Wrap
              }

              Repeater {
                model: dashboard.hiddenWidgets
                delegate: Rectangle {
                  id: hiddenCard
                  required property var modelData
                  Layout.fillWidth: true
                  implicitHeight: hiddenCol.implicitHeight + Theme.space.inset * 2
                  radius: Theme.radius.card
                  color: Theme.surface
                  border.color: Theme.rim

                  ColumnLayout {
                    id: hiddenCol
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.space.inset }
                    spacing: Theme.space.tight

                    RowLayout {
                      Layout.fillWidth: true
                      spacing: Theme.space.tight
                      Icon { name: hiddenCard.modelData.icon; size: Theme.type.body.size; color: Theme.primary }
                      Label {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: hiddenCard.modelData.title
                        color: Theme.foreground
                        font.bold: true
                        font.pixelSize: Theme.type.body.size
                        elide: Text.ElideRight
                      }
                    }

                    Label {
                      Layout.fillWidth: true
                      text: hiddenCard.modelData.summary
                      color: Theme.dim
                      font.pixelSize: Theme.type.header.size
                      wrapMode: Text.Wrap
                    }

                    Flow {
                      Layout.fillWidth: true
                      spacing: Theme.space.tight
                      Chip {
                        tonal: true
                        icon: "plus"
                        text: "Add 1×1"
                        onClicked: dashboard.addWidget(hiddenCard.modelData.id, 1)
                      }
                      Chip {
                        tonal: true
                        icon: "plus"
                        text: "Add 2×1"
                        onClicked: dashboard.addWidget(hiddenCard.modelData.id, 2)
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
  }
}
