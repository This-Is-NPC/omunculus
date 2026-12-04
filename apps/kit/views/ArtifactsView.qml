pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../client/Artifacts.js" as Artifacts
import "../client/Time.js" as Time
import "../client/Tree.js" as Tree

import "../ui/Breakpoints.js" as Breakpoints
import "../ui"

// ArtifactsView lists the documents the conversation's agents made, BY WORK
// or BY NAME. By work, each work that made one is a lineage row, as in the
// tree, and its files hang under it with their size and when they were
// written; the agent that talks with the person holds those made outside any
// work. By name, a section per artifact, headed by its title and what it is,
// a row per version under it, oldest first, with its size, by whom and when it
// was written; the media type is in a row's tooltip. Enter, or a click, opens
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

  property var items: []
  property bool loading: false
  // "work" or "name".
  property string by: "work"
  // The currently selected artifact version for quick inspection/open.
  property var pickedEntry: null

  readonly property bool projectWide: scope === "project"
  readonly property var sourceProgress: progress !== null ? progress : app.progress

  // The versions of every artifact, each with the artifact it is of.
  readonly property var versions: [].concat(...items.map(artifact => artifact.versions.map(version => ({
    id: artifact.name + "@" + version.version, name: artifact.name,
    group: Artifacts.heading(artifact), version: version
  }))))

  // The works that made a file, as the tree shows them, with their files.
  readonly property var works: {
    const flat = view.sourceProgress ? view.sourceProgress.flat : []
    const opened = {}
    for (const node of flat)
      opened[node.work] = true
    return Artifacts.byWork(Tree.rows(view.sourceProgress, opened, Artifacts.kept(flat, view.versions)), view.versions)
  }

  function open(item) {
    if (item.kind === "work")
      return
    pickedEntry = item
    if (view.projectWide && view.app.openArtifactIn)
      view.app.openArtifactIn(item.version ? item.version.conversation_id : "", item.name, item.version)
    else
      view.app.openArtifact(item.name, item.version)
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
        items = data.items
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
      items = data.items
      loading = false
    }, () => { loading = false })
  }

  // A size as a person reads it.
  function size(bytes) {
    return bytes < 1024 ? bytes + " B" : bytes < 1048576 ? (bytes / 1024).toFixed(1) + " KB" : (bytes / 1048576).toFixed(1) + " MB"
  }

  onShownChanged: if (shown) load()
  Component.onCompleted: if (shown) load()
  Connections {
    target: view.app
    function onConversationIdChanged() {
      if (view.projectWide)
        return
      view.items = []
      if (view.shown)
        view.load()
    }
    function onProjectChanged() {
      if (!view.projectWide)
        return
      view.items = []
      if (view.shown)
        view.load()
    }
  }

  Keys.onEscapePressed: leave()
  onActiveFocusChanged: if (activeFocus) { if (by === "work") { if (list.visible) list.forceActiveFocus() } else table.focusRows() }

  ColumnLayout {
    anchors.fill: parent
    spacing: Theme.space.block

    RowLayout {
      Layout.fillWidth: true
      spacing: Theme.space.tight
      Chip { tonal: true; text: "BY WORK"; checked: view.by === "work"; tip: "each work with the files it made"; onClicked: view.by = "work" }
      Chip { tonal: true; text: "BY NAME"; checked: view.by === "name"; tip: "each file with its versions"; onClicked: view.by = "name" }
      Item { Layout.fillWidth: true }
      Label {
        visible: view.items.length > 0
        text: view.items.length + (view.items.length === 1 ? " artifact" : " artifacts") + Theme.type.meta.separator + view.versions.length + "v"
        color: Theme.faint
        font.pixelSize: Theme.type.header.size
        font.letterSpacing: Theme.type.header.tracking
        elide: Text.ElideRight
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

        width: list.width
        height: work ? lineage.implicitHeight : (list.stacked ? stack.implicitHeight : Theme.size.rule) + Theme.space.row

        Rectangle {
          anchors { fill: parent; leftMargin: Theme.space.tight; rightMargin: Theme.space.tight }
          visible: !item.work && ((ListView.isCurrentItem && list.activeFocus) || (view.pickedEntry && view.pickedEntry.key === item.modelData.key))
          radius: Theme.space.row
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
        // Wide: one line of columns.
        Item {
          visible: !item.work && !list.stacked
          anchors.fill: parent
          readonly property real start: (item.row ? item.row.depth + 2 : 0) * list.unit
          Label {
            x: parent.start
            width: item.room * 0.56 - parent.start
            anchors.verticalCenter: parent.verticalCenter
            text: (item.modelData.name || "") + (item.modelData.version ? Theme.type.meta.separator + "v" + item.modelData.version.version + " · " + Artifacts.format(item.modelData.version.media_type) : "")
            color: Theme.foreground
            font.pixelSize: Theme.type.body.size
            elide: Text.ElideRight
          }
          Label {
            x: Theme.space.cell + item.room * 0.56
            anchors.verticalCenter: parent.verticalCenter
            text: item.modelData.version ? view.size(item.modelData.version.bytes) : ""
            color: Theme.dim
            font.pixelSize: Theme.type.meta.size
          }
          Label {
            x: Theme.space.cell + item.room * 0.78
            anchors.verticalCenter: parent.verticalCenter
            text: item.modelData.version ? Time.clock(item.modelData.version.at, Date.now()) : ""
            color: Theme.dim
            font.pixelSize: Theme.type.meta.size
          }
        }
        // Narrow: the name, then its size and time.
        ColumnLayout {
          id: stack
          visible: !item.work && list.stacked
          x: (item.row ? item.row.depth + 2 : 0) * list.unit
          y: Theme.space.tight
          width: item.width - x - Theme.space.cell
          spacing: Theme.space.row
          Label {
            Layout.fillWidth: true
            text: item.modelData.name || ""
            color: Theme.foreground
            font.pixelSize: Theme.type.body.size
            elide: Text.ElideRight
          }
          Label {
            Layout.fillWidth: true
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
      columns: [{ title: "Version", weight: 0.15 }, { title: "Size", weight: 0.2 }, { title: "By", weight: 0.25 }, { title: "Written", weight: 0.4 }]
      cells: entry => ["v" + entry.version.version, view.size(entry.version.bytes), entry.version.by || "", Time.clock(entry.version.at, Date.now())]
      tip: entry => entry.version.media_type || ""
      stacked: [[0], [1, 2, 3]]
      emptyText: view.projectWide ? "No document was made in this project." : "No document was made in this conversation."
      onOpened: entry => {
        view.pickedEntry = { key: entry.id, name: entry.name, version: entry.version }
        if (view.projectWide && view.app.openArtifactIn)
          view.app.openArtifactIn(entry.version.conversation_id, entry.name, entry.version)
        else
          view.app.openArtifact(entry.name, entry.version)
      }
      onBackRequested: view.leave()
    }

    // Selected artifact quick-action bar (version, media type, author, OPEN ↗)
    Rectangle {
      visible: view.pickedEntry !== null && view.pickedEntry.version !== undefined
      Layout.fillWidth: true
      implicitHeight: pickedStrip.implicitHeight + Theme.space.gap * 2
      radius: Theme.space.row
      color: Theme.highlight

      RowLayout {
        id: pickedStrip
        anchors { fill: parent; leftMargin: Theme.space.inset; rightMargin: Theme.space.inset; topMargin: Theme.space.gap; bottomMargin: Theme.space.gap }
        spacing: Theme.space.gap

        ColumnLayout {
          Layout.fillWidth: true
          Layout.minimumWidth: 0
          spacing: Theme.space.row
          Label {
            Layout.fillWidth: true
            text: view.pickedEntry ? (view.pickedEntry.name + Theme.type.meta.separator + "v" + view.pickedEntry.version.version) : ""
            color: Theme.foreground
            font.bold: true
            font.pixelSize: Theme.type.body.size
            elide: Text.ElideRight
          }
          Label {
            Layout.fillWidth: true
            text: view.pickedEntry && view.pickedEntry.version
              ? [view.pickedEntry.version.media_type || Artifacts.format(view.pickedEntry.version.media_type), view.size(view.pickedEntry.version.bytes), view.pickedEntry.version.by || ""].filter(p => p !== "").join(Theme.type.meta.separator)
              : ""
            color: Theme.dim
            font.pixelSize: Theme.type.header.size
            elide: Text.ElideRight
          }
        }

        TraceButton {
          dense: true
          role: "action"
          text: "OPEN ↗"
          tip: "open this artifact version"
          onClicked: if (view.pickedEntry) view.open(view.pickedEntry)
        }
      }
    }
  }
}
