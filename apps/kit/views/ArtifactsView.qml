pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../client/Artifacts.js" as Artifacts
import "../client/Time.js" as Time
import "../client/Tree.js" as Tree

import "../ui/Breakpoints.js" as Breakpoints
import "../ui"

// ArtifactsView lists the documents the conversation's agents made, BY WORK
// or BY NAME, with SAVED/TEMP retention badges and an action-first top bar
// (OPEN, COMPARE) over the list. By work, each work that made one is a lineage
// row, as in the tree, and its files hang under it with their retention badge,
// size and timestamp; the agent that talks with the person holds those made
// outside any work. By name, a section per artifact, headed by its title and
// what it is, a row per version under it, oldest first. Enter, or a click, opens
// the file or version. It reads them each time it comes on screen. Esc leaves.
FocusScope {
  id: view

  // What it reads from the app: base, call(), conversationId, openArtifact(), progress, toneOf().
  required property var app

  // Whether the page is on screen.
  property bool shown: false
  // "conversation" shows one conversation's artifacts; "project" shows every
  // readable conversation's artifacts of the project.
  property string scope: "conversation"
  // The progress tree to group by in project scope; the conversation's by default.
  property var progress: null
  signal leave()
  signal compareRequested(string name, var artifact)

  property var items: []
  property bool loading: false
  // "work" or "name".
  property string by: "work"
  // The currently selected artifact version for quick inspection/open.
  property var pickedEntry: null
  // Whether the inline version compare summary is open under the action header.
  property bool comparing: false

  readonly property bool projectWide: scope === "project"
  readonly property var sourceProgress: progress !== null ? progress : app.progress

  function artifactOf(name) {
    return items.find(artifact => artifact.name === name) || null
  }

  // Effective retention policy ("saved" or "temp"), defaulting missing values to "saved".
  function retentionOf(entry) {
    if (!entry)
      return "saved"
    if (entry.version && (entry.version.retention === "temp" || entry.version.retention === "saved"))
      return entry.version.retention
    if (entry.retention === "temp" || entry.retention === "saved")
      return entry.retention
    const owner = entry.name ? artifactOf(entry.name) : null
    if (owner && (owner.retention === "temp" || owner.retention === "saved"))
      return owner.retention
    return "saved"
  }

  function retentionColor(retention) {
    return retention === "temp" ? Theme.warning : Theme.success
  }

  // The versions of every artifact, each with the artifact it is of.
  readonly property var versions: [].concat(...items.map(artifact => (artifact.versions || []).map(version => ({
    id: artifact.name + "@" + version.version,
    name: artifact.name,
    retention: version.retention || artifact.retention || "saved",
    group: Artifacts.heading(artifact),
    version: version
  }))))

  // Active selection for the top action-first strip (explicitly picked or newest available).
  readonly property var activeEntry: {
    if (pickedEntry !== null && pickedEntry.version !== undefined)
      return pickedEntry
    if (versions.length > 0) {
      const latest = versions[versions.length - 1]
      return { key: latest.id, name: latest.name, retention: latest.retention, version: latest.version }
    }
    return null
  }
  readonly property var activeArtifact: activeEntry ? artifactOf(activeEntry.name) : null
  readonly property var activeVersions: activeArtifact && activeArtifact.versions ? activeArtifact.versions : []
  readonly property bool canCompare: activeVersions.length >= 2
  readonly property var comparePair: {
    if (!canCompare)
      return null
    const sorted = activeVersions.slice().sort((a, b) => (a.version || 0) - (b.version || 0))
    return { older: sorted[sorted.length - 2], newer: sorted[sorted.length - 1] }
  }

  // The works that made a file, as the tree shows them, with their files.
  readonly property var works: {
    const flat = view.sourceProgress ? view.sourceProgress.flat : []
    const opened = {}
    for (const node of flat)
      opened[node.work] = true
    return Artifacts.byWork(Tree.rows(view.sourceProgress, opened, Artifacts.kept(flat, view.versions)), view.versions)
  }

  function open(item) {
    if (!item || item.kind === "work")
      return
    pickedEntry = item
    if (view.projectWide && view.app.openArtifactIn)
      view.app.openArtifactIn(item.version ? item.version.conversation_id : "", item.name, item.version)
    else
      view.app.openArtifact(item.name, item.version)
  }

  function triggerCompare() {
    if (!canCompare || !activeEntry || !activeArtifact)
      return
    comparing = !comparing
    compareRequested(activeEntry.name, activeArtifact)
  }

  function load() {
    if (projectWide) {
      const on = view.app.project
      if (on === "")
        return
      loading = true
      view.app.call("GET", view.app.base + "/artifacts", null, false, data => {
        if (on !== view.app.project)
          return
        items = data.items || []
        loading = false
      }, () => { loading = false })
      return
    }
    const on = view.app.conversationId
    if (on === "")
      return
    loading = true
    view.app.call("GET", view.app.base + "/conversations/" + on + "/artifacts", null, false, data => {
      if (on !== view.app.conversationId)
        return
      items = data.items || []
      loading = false
    }, () => { loading = false })
  }

  // A size as a person reads it.
  function size(bytes) {
    const n = typeof bytes === "number" ? bytes : 0
    return n < 1024 ? n + " B" : n < 1048576 ? (n / 1024).toFixed(1) + " KB" : (n / 1048576).toFixed(1) + " MB"
  }

  function byteDelta(olderBytes, newerBytes) {
    const diff = (newerBytes || 0) - (olderBytes || 0)
    if (diff === 0)
      return "same size"
    const sign = diff > 0 ? "+" : "-"
    return sign + size(Math.abs(diff))
  }

  onCanCompareChanged: if (!canCompare) comparing = false
  onShownChanged: if (shown) load()
  Component.onCompleted: if (shown) load()
  Connections {
    target: view.app
    function onConversationIdChanged() {
      if (view.projectWide)
        return
      view.items = []
      view.pickedEntry = null
      view.comparing = false
      if (view.shown)
        view.load()
    }
    function onProjectChanged() {
      if (!view.projectWide)
        return
      view.items = []
      view.pickedEntry = null
      view.comparing = false
      if (view.shown)
        view.load()
    }
  }

  Keys.onEscapePressed: leave()
  onActiveFocusChanged: if (activeFocus) { if (by === "work") { if (list.visible) list.forceActiveFocus() } else table.focusRows() }

  ColumnLayout {
    anchors.fill: parent
    spacing: Theme.space.block

    // Mode tabs and count readout.
    RowLayout {
      Layout.fillWidth: true
      spacing: Theme.space.tight
      Chip { tonal: true; text: "BY WORK"; checked: view.by === "work"; tip: "each work with the files it made"; onClicked: view.by = "work" }
      Chip { tonal: true; text: "BY NAME"; checked: view.by === "name"; tip: "each file with its versions"; onClicked: view.by = "name" }
      Label {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        horizontalAlignment: Text.AlignRight
        text: view.items.length > 0
          ? (view.items.length + (view.items.length === 1 ? " artifact" : " artifacts") + Theme.type.meta.separator + view.versions.length + "v")
          : ""
        color: Theme.faint
        font.pixelSize: Theme.type.header.size
        font.letterSpacing: Theme.type.header.tracking
        elide: Text.ElideRight
      }
    }

    // Action-first top detail/header strip (OPEN, COMPARE) with retention badge.
    Rectangle {
      visible: view.activeEntry !== null && view.activeEntry.version !== undefined
      Layout.fillWidth: true
      implicitHeight: headerStrip.implicitHeight + Theme.space.gap * 2
      clip: true
      radius: Theme.radius.card
      color: Theme.surface
      border.color: Theme.rim

      ColumnLayout {
        id: headerStrip
        anchors { fill: parent; leftMargin: Theme.space.inset; rightMargin: Theme.space.inset; topMargin: Theme.space.gap; bottomMargin: Theme.space.gap }
        spacing: Theme.space.tight

        GridLayout {
          Layout.fillWidth: true
          columns: view.width < 460 ? 1 : 2
          columnSpacing: Theme.space.gap
          rowSpacing: Theme.space.tight

          ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: Theme.space.row

            RowLayout {
              Layout.fillWidth: true
              spacing: Theme.space.tight

              Label {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: view.activeEntry ? (view.activeEntry.name + Theme.type.meta.separator + "v" + view.activeEntry.version.version) : ""
                color: Theme.foreground
                font.bold: true
                font.pixelSize: Theme.type.body.size
                elide: Text.ElideRight
              }

              Rectangle {
                readonly property string policy: view.retentionOf(view.activeEntry)
                readonly property color badgeTone: view.retentionColor(policy)
                implicitWidth: badgeText.implicitWidth + Theme.space.gap
                implicitHeight: badgeText.implicitHeight + Theme.space.line
                radius: Theme.radius.tag
                color: Qt.alpha(badgeTone, 0.14)
                border.color: Qt.alpha(badgeTone, 0.45)

                Label {
                  id: badgeText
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
              text: view.activeEntry && view.activeEntry.version
                ? [view.activeEntry.version.media_type || Artifacts.format(view.activeEntry.version.media_type), view.size(view.activeEntry.version.bytes), view.activeEntry.version.by || ""].filter(p => p !== "").join(Theme.type.meta.separator)
                : ""
              color: Theme.dim
              font.pixelSize: Theme.type.header.size
              elide: Text.ElideRight
            }
          }

          Flow {
            Layout.fillWidth: view.width < 460
            Layout.alignment: view.width < 460 ? Qt.AlignLeft : Qt.AlignVCenter
            spacing: Theme.space.tight

            TraceButton {
              dense: true
              role: "primary"
              icon: "open"
              text: "OPEN"
              tip: "open this artifact version"
              onClicked: if (view.activeEntry) view.open(view.activeEntry)
            }

            TraceButton {
              dense: true
              role: "action"
              icon: "compare"
              text: view.comparing ? "CLOSE" : "COMPARE"
              armed: view.comparing
              reason: view.canCompare ? "" : "needs 2 or more versions to compare"
              tip: view.comparePair ? ("compare v" + view.comparePair.older.version + " and v" + view.comparePair.newer.version) : "compare versions"
              onClicked: view.triggerCompare()
            }
          }
        }

        // Inline version comparison summary when COMPARE is toggled on.
        Rectangle {
          visible: view.comparing && view.comparePair !== null
          Layout.fillWidth: true
          implicitHeight: compareBody.implicitHeight + Theme.space.gap * 2
          radius: Theme.radius.ctrl
          color: Theme.elevated
          border.color: Theme.rim

          ColumnLayout {
            id: compareBody
            anchors { fill: parent; margins: Theme.space.gap }
            spacing: Theme.space.tight

            RowLayout {
              Layout.fillWidth: true
              spacing: Theme.space.tight
              Label {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: view.comparePair
                  ? ("DIFF SUMMARY" + Theme.type.meta.separator + "v" + view.comparePair.older.version + " ↔ v" + view.comparePair.newer.version)
                  : ""
                color: Theme.primary
                font.bold: true
                font.pixelSize: Theme.type.header.size
                font.letterSpacing: Theme.type.header.tracking
                elide: Text.ElideRight
              }
              Label {
                text: view.comparePair ? view.byteDelta(view.comparePair.older.bytes, view.comparePair.newer.bytes) : ""
                color: Theme.dim
                font.pixelSize: Theme.type.header.size
              }
            }

            GridLayout {
              Layout.fillWidth: true
              columns: view.width < 460 ? 1 : 2
              columnSpacing: Theme.space.gap
              rowSpacing: Theme.space.gap

              Repeater {
                model: view.comparePair ? [view.comparePair.older, view.comparePair.newer] : []
                delegate: Rectangle {
                  id: sideCard
                  required property var modelData
                  readonly property string sidePolicy: modelData.retention === "temp" ? "temp" : "saved"
                  Layout.fillWidth: true
                  Layout.minimumWidth: 0
                  implicitHeight: sideCol.implicitHeight + Theme.space.gap * 2
                  clip: true
                  radius: Theme.radius.ctrl
                  color: Theme.surface
                  border.color: Theme.line

                  ColumnLayout {
                    id: sideCol
                    anchors { fill: parent; margins: Theme.space.gap }
                    spacing: Theme.space.row

                    RowLayout {
                      Layout.fillWidth: true
                      spacing: Theme.space.tight
                      Label {
                        text: "v" + sideCard.modelData.version
                        color: Theme.foreground
                        font.bold: true
                        font.pixelSize: Theme.type.meta.size
                      }
                      Label {
                        text: sideCard.sidePolicy.toUpperCase()
                        color: view.retentionColor(sideCard.sidePolicy)
                        font.bold: true
                        font.pixelSize: Theme.type.header.size
                      }
                      Item { Layout.fillWidth: true }
                      Chip {
                        tonal: true
                        text: "OPEN"
                        tip: "open v" + sideCard.modelData.version
                        onClicked: if (view.activeEntry) view.open({ key: view.activeEntry.name + "@" + sideCard.modelData.version, name: view.activeEntry.name, version: sideCard.modelData })
                      }
                    }

                    Label {
                      Layout.fillWidth: true
                      Layout.minimumWidth: 0
                      text: [view.size(sideCard.modelData.bytes), sideCard.modelData.by || "unknown", Time.clock(sideCard.modelData.at, Date.now())].join(Theme.type.meta.separator)
                      color: Theme.dim
                      font.pixelSize: Theme.type.header.size
                      elide: Text.ElideRight
                    }

                    Label {
                      Layout.fillWidth: true
                      Layout.minimumWidth: 0
                      visible: String(sideCard.modelData.sha256 || "") !== ""
                      text: "sha256 " + String(sideCard.modelData.sha256 || "").slice(0, 12)
                      color: Theme.faint
                      font.pixelSize: Theme.type.header.size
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

    ListView {
      id: list
      visible: view.by === "work" && view.works.length > 0
      Layout.fillWidth: true
      Layout.fillHeight: true
      clip: true
      model: view.works
      keyNavigationEnabled: true
      activeFocusOnTab: true
      readonly property bool stacked: width < 560
      readonly property real unit: Breakpoints.tight(width) ? Theme.size.mark : Theme.size.gutter
      Keys.onEscapePressed: view.leave()
      Keys.onReturnPressed: if (currentIndex >= 0) view.open(view.works[currentIndex])
      onActiveFocusChanged: if (activeFocus && currentIndex < 0 && count > 0) currentIndex = 0

      delegate: Item {
        id: item
        required property var modelData
        required property int index
        readonly property bool work: modelData.kind === "work"
        readonly property var row: modelData.row
        readonly property bool front: !!row && row.kind === "front"
        readonly property var node: row && row.kind === "work" ? row.node : null
        readonly property var look: front ? Tree.frontState(row.front) : node ? Tree.stateOf(node) : null
        readonly property real room: width - Theme.space.cell * 2
        readonly property string policy: work ? "" : view.retentionOf(modelData)
        readonly property color policyTone: view.retentionColor(policy)

        width: list.width
        height: work ? lineage.implicitHeight : (list.stacked ? stack.implicitHeight + Theme.space.tight * 2 : Theme.size.rule + Theme.space.row)

        Rectangle {
          anchors { fill: parent; leftMargin: Theme.space.tight; rightMargin: Theme.space.tight }
          visible: !item.work && ((ListView.isCurrentItem && list.activeFocus) || (view.pickedEntry && view.pickedEntry.key === item.modelData.key))
          radius: Theme.radius.ctrl
          color: Theme.highlight
        }
        LineageRow {
          id: lineage
          visible: item.work
          width: parent.width
          depth: item.row ? item.row.depth : 0
          rails: item.row ? item.row.rails : []
          last: item.row ? item.row.last : false
          stem: item.work && (item.modelData.files > 0 || item.row.stem)
          unit: list.unit
          linked: false
          agent: item.front ? item.row.front.agent : item.node ? item.node.agent : ""
          tone: view.app.toneOf(agent)
          title: item.front ? item.row.front.doing : item.node ? item.node.title : ""
          meta: item.work ? item.modelData.files + (item.modelData.files === 1 ? " file" : " files") : ""
          state: item.look ? item.look.state : ""
          stateText: item.look ? item.look.text : ""
        }
        Lifeline {
          visible: !item.work && item.modelData.kind === "file"
          depth: item.row ? item.row.depth + 1 : 0
          rails: item.row && item.row.depth > 0 ? item.row.rails.concat([!item.row.last]) : []
          line: "elbow"
          last: !!item.modelData.last
          unit: list.unit
          origin: 0
          markY: item.height / 2
        }
        MouseArea {
          anchors.fill: parent
          visible: !item.work
          onClicked: { list.currentIndex = item.index; list.forceActiveFocus(); view.open(item.modelData) }
        }
        // Wide: one line of columns with retention pill.
        Item {
          visible: !item.work && !list.stacked
          anchors.fill: parent
          readonly property real start: (item.row ? item.row.depth + 2 : 0) * list.unit
          Label {
            x: parent.start
            width: Math.max(0, item.room * 0.48 - parent.start)
            anchors.verticalCenter: parent.verticalCenter
            text: (item.modelData.name || "") + (item.modelData.version ? Theme.type.meta.separator + "v" + item.modelData.version.version + " · " + Artifacts.format(item.modelData.version.media_type) : "")
            color: Theme.foreground
            font.pixelSize: Theme.type.body.size
            elide: Text.ElideRight
          }
          Rectangle {
            x: Theme.space.cell + item.room * 0.48
            anchors.verticalCenter: parent.verticalCenter
            implicitWidth: wideBadge.implicitWidth + Theme.space.gap
            implicitHeight: wideBadge.implicitHeight + Theme.space.row
            radius: Theme.radius.tag
            color: Qt.alpha(item.policyTone, 0.14)
            border.color: Qt.alpha(item.policyTone, 0.45)
            Label {
              id: wideBadge
              anchors.centerIn: parent
              text: item.policy.toUpperCase()
              color: item.policyTone
              font.bold: true
              font.pixelSize: Theme.type.header.size
              font.letterSpacing: Theme.type.header.tracking
            }
          }
          Label {
            x: Theme.space.cell + item.room * 0.64
            anchors.verticalCenter: parent.verticalCenter
            text: item.modelData.version ? view.size(item.modelData.version.bytes) : ""
            color: Theme.dim
            font.pixelSize: Theme.type.meta.size
          }
          Label {
            x: Theme.space.cell + item.room * 0.80
            anchors.verticalCenter: parent.verticalCenter
            text: item.modelData.version ? Time.clock(item.modelData.version.at, Date.now()) : ""
            color: Theme.dim
            font.pixelSize: Theme.type.meta.size
          }
        }
        // Narrow: name + retention pill, then version, format, size and time.
        ColumnLayout {
          id: stack
          visible: !item.work && list.stacked
          x: (item.row ? item.row.depth + 2 : 0) * list.unit
          y: Theme.space.tight
          width: item.width - x - Theme.space.cell
          spacing: Theme.space.row
          RowLayout {
            Layout.fillWidth: true
            spacing: Theme.space.tight
            Label {
              Layout.fillWidth: true
              Layout.minimumWidth: 0
              text: item.modelData.name || ""
              color: Theme.foreground
              font.pixelSize: Theme.type.body.size
              elide: Text.ElideRight
            }
            Rectangle {
              implicitWidth: narrowBadge.implicitWidth + Theme.space.tight
              implicitHeight: narrowBadge.implicitHeight + Theme.space.row
              radius: Theme.radius.tag
              color: Qt.alpha(item.policyTone, 0.14)
              border.color: Qt.alpha(item.policyTone, 0.45)
              Label {
                id: narrowBadge
                anchors.centerIn: parent
                text: item.policy.toUpperCase()
                color: item.policyTone
                font.bold: true
                font.pixelSize: Theme.type.header.size
                font.letterSpacing: Theme.type.header.tracking
              }
            }
          }
          Label {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: item.modelData.version
              ? ["v" + item.modelData.version.version, Artifacts.format(item.modelData.version.media_type), view.size(item.modelData.version.bytes), Time.clock(item.modelData.version.at, Date.now())].join(Theme.type.meta.separator)
              : ""
            color: Theme.dim
            font.pixelSize: Theme.type.meta.size
            elide: Text.ElideRight
          }
        }
      }
    }

    Label {
      visible: view.by === "work" && view.works.length === 0
      Layout.fillWidth: true
      Layout.fillHeight: true
      verticalAlignment: Text.AlignTop
      wrapMode: Text.WordWrap
      text: view.projectWide ? "No document was made in this project." : "No document was made in this conversation."
      color: Theme.dim
      font.pixelSize: Theme.type.body.size
    }

    DataTable {
      id: table
      visible: view.by === "name"
      Layout.fillWidth: true
      Layout.fillHeight: true
      active: view.activeFocus
      rows: view.versions
      section: "group"
      loading: view.loading && view.items.length === 0
      columns: [
        { title: "Version", weight: 0.14 },
        { title: "Retention", weight: 0.14 },
        { title: "Size", weight: 0.17 },
        { title: "By", weight: 0.23 },
        { title: "Written", weight: 0.32 }
      ]
      cells: entry => [
        "v" + entry.version.version,
        String(entry.retention || "saved").toUpperCase(),
        view.size(entry.version.bytes),
        entry.version.by || "",
        Time.clock(entry.version.at, Date.now())
      ]
      tone: (entry, column) => column === 1 ? view.retentionColor(entry.retention) : ""
      tip: entry => entry.version.media_type || ""
      stacked: [[0, 1], [2, 3, 4]]
      emptyText: view.projectWide ? "No document was made in this project." : "No document was made in this conversation."
      onOpened: entry => {
        view.pickedEntry = { key: entry.id, name: entry.name, retention: entry.retention, version: entry.version }
        if (view.projectWide && view.app.openArtifactIn)
          view.app.openArtifactIn(entry.version.conversation_id, entry.name, entry.version)
        else
          view.app.openArtifact(entry.name, entry.version)
      }
      onBackRequested: view.leave()
    }
  }
}
