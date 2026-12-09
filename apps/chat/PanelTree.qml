pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "kit/client"
import "kit/client/ThreadRows.js" as ThreadRows
import "kit/ui"
import "kit/views"

// PanelTree is the File-Path TREE explorer: the project's works grouped as
// NEEDS YOU, WORKING and DONE (By Branch) or grouped By Agent, with tonal
// filter pills, inline path search, Batch Merge Ready, and quick ! Conflict
// resolution actions. DONE folds past its latest few in Omunculus.doneAll so
// closing and reopening the panel keeps it as the person left it.
Item {
  id: page
  objectName: "panelTree"

  // How many of DONE show until "show all".
  readonly property int latest: 3
  property bool all: Omunculus.doneAll
  // "branch" or "agent".
  property string viewMode: "branch"
  property bool mergingBatch: false
  property string batchNotice: ""
  property string batchError: ""
  property var batchConflicts: []

  readonly property var conflictsApi: Omunculus.conflictsClient || fallbackConflicts
  readonly property var groups: [
    { key: "needs-you", title: "NEEDS YOU", tone: Theme.primary },
    { key: "working", title: "WORKING", tone: Theme.secondary },
    { key: "done", title: "DONE", tone: Theme.dim }
  ]
  readonly property int totalCount:
    Omunculus.tree["needs-you"].length + Omunculus.tree.working.length + Omunculus.tree.done.length
  readonly property bool empty: totalCount === 0
  readonly property var pickedWork: Omunculus.focusId !== "" ? Omunculus.talk.work(Omunculus.focusId) : null
  readonly property string pickedTitle: pickedWork
    ? (Omunculus.talk.agentOf(pickedWork) + " / " + pickedWork.title)
    : (Omunculus.focusId !== "" ? ThreadRows.titleIn(Omunculus.tree, Omunculus.focusId) : "")
  readonly property string pickedBranch: pickedWork
    ? (pickedWork.branch || ("work/" + String(pickedWork.id || "").slice(0, 8)))
    : (Omunculus.focusId !== "" ? ("work/" + Omunculus.focusId.slice(0, 8)) : "")

  // Work IDs ready for batch merge (done works across the project).
  readonly property var mergeReadyIds: {
    const works = Array.isArray(Omunculus.projectWorks) ? Omunculus.projectWorks : []
    return works.filter(w => w && w.id && w.state === "done").map(w => w.id)
  }

  // Entries grouped by agent when viewMode === "agent".
  readonly property var agentGroups: {
    const byAgent = {}
    const order = []
    for (const grp of groups) {
      const list = filteredEntries(grp.key)
      for (const entry of list) {
        const name = String(entry.agent || "unassigned")
        if (!byAgent[name]) {
          byAgent[name] = []
          order.push(name)
        }
        byAgent[name].push(entry)
      }
    }
    order.sort((a, b) => a.localeCompare(b))
    return order.map(name => ({ agent: name, entries: byAgent[name] }))
  }

  function matchesQuery(entry, q) {
    if (!q)
      return true
    const needle = q.toLowerCase()
    const hay = ((entry.agent || "") + " " + (entry.title || "") + " " + (entry.stage || "")).toLowerCase()
    if (hay.indexOf(needle) >= 0)
      return true
    return (entry.kids || []).some(kid => matchesQuery(kid, q))
  }

  function filteredEntries(key) {
    if (Omunculus.treeFilter !== "all" && Omunculus.treeFilter !== key)
      return []
    const list = Omunculus.tree[key] || []
    const q = Omunculus.treeQuery.trim()
    return q === "" ? list : list.filter(entry => matchesQuery(entry, q))
  }

  function openConflictView(workId) {
    if (!workId)
      return
    if (typeof Omunculus.openConflicts === "function")
      Omunculus.openConflicts(workId)
    else if (typeof Omunculus.navigate === "function")
      Omunculus.navigate("conflicts")
  }

  function runBatchMerge() {
    if (mergingBatch || mergeReadyIds.length === 0 || !Omunculus.project || !Omunculus.socket)
      return
    mergingBatch = true
    batchNotice = ""
    batchError = ""
    batchConflicts = []
    conflictsApi.mergeBatch(Omunculus.socket, Omunculus.project, mergeReadyIds, { stop_on_conflict: false }, (ok, res) => {
      mergingBatch = false
      if (!ok) {
        batchError = String(res || "Batch merge failed")
        return
      }
      const merged = res && Array.isArray(res.merged) ? res.merged.length : 0
      const conflicts = res && Array.isArray(res.conflicts) ? res.conflicts : []
      const errors = res && Array.isArray(res.errors) ? res.errors : []
      batchConflicts = conflicts
      const parts = []
      if (merged > 0) parts.push(merged + " merged")
      if (conflicts.length > 0) parts.push(conflicts.length + (conflicts.length === 1 ? " conflict" : " conflicts"))
      if (errors.length > 0) parts.push(errors.length + (errors.length === 1 ? " error" : " errors"))
      batchNotice = parts.length > 0 ? ("Batch merge: " + parts.join(" · ")) : "Nothing to merge."
    })
  }

  ConflictsClient {
    id: fallbackConflicts
    http: Omunculus.client.http
  }

  ColumnLayout {
    anchors.fill: parent
    spacing: 0

    // View mode toggle (By Branch / By Agent) + Batch Merge Ready + filters
    ColumnLayout {
      visible: !page.empty
      Layout.fillWidth: true
      Layout.leftMargin: Theme.space.inset
      Layout.rightMargin: Theme.space.inset
      Layout.topMargin: Theme.space.gap
      Layout.bottomMargin: Theme.space.gap
      spacing: Theme.space.tight

      Flow {
        Layout.fillWidth: true
        spacing: Theme.space.line

        Chip {
          tonal: true
          icon: "git-branch"
          text: "BY BRANCH"
          checked: page.viewMode === "branch"
          tip: "group works by workflow branch state"
          onClicked: page.viewMode = "branch"
        }
        Chip {
          tonal: true
          icon: "users"
          text: "BY AGENT"
          checked: page.viewMode === "agent"
          tip: "group works by assigned agent"
          onClicked: page.viewMode = "agent"
        }
        Chip {
          visible: Omunculus.canWrite
          icon: "git-branch"
          text: page.mergingBatch ? "MERGING…" : ("BATCH MERGE" + (page.mergeReadyIds.length > 0 ? " " + page.mergeReadyIds.length : ""))
          accent: Theme.success
          reason: page.mergeReadyIds.length === 0 ? "no done works ready to merge" : ""
          tip: "merge all ready worktree branches into main"
          onClicked: page.runBatchMerge()
        }
      }

      Flow {
        Layout.fillWidth: true
        spacing: Theme.space.line

        Chip {
          tonal: true
          text: "ALL " + page.totalCount
          checked: Omunculus.treeFilter === "all"
          onClicked: Omunculus.treeFilter = "all"
        }
        Chip {
          visible: Omunculus.tree["needs-you"].length > 0
          tonal: true
          alert: Omunculus.treeFilter !== "needs-you"
          text: "NEEDS YOU " + Omunculus.tree["needs-you"].length
          checked: Omunculus.treeFilter === "needs-you"
          onClicked: Omunculus.treeFilter = "needs-you"
        }
        Chip {
          visible: Omunculus.tree.working.length > 0
          tonal: true
          text: "WORKING " + Omunculus.tree.working.length
          checked: Omunculus.treeFilter === "working"
          onClicked: Omunculus.treeFilter = "working"
        }
        Chip {
          visible: Omunculus.tree.done.length > 0
          tonal: true
          text: "DONE " + Omunculus.tree.done.length
          checked: Omunculus.treeFilter === "done"
          onClicked: Omunculus.treeFilter = "done"
        }
      }

      FilterBox {
        Layout.fillWidth: true
        dense: true
        placeholderText: "/  filter paths"
        onApplied: value => Omunculus.treeQuery = value.trim()
      }

      // Batch merge result & quick ! Conflict jump strip
      Rectangle {
        visible: page.batchError !== "" || page.batchNotice !== ""
        Layout.fillWidth: true
        implicitHeight: batchCol.implicitHeight + Theme.space.gap * 2
        radius: Theme.radius.ctrl
        color: page.batchError !== "" ? Qt.alpha(Theme.error, 0.12) : Theme.surface
        border.color: page.batchError !== "" ? Qt.alpha(Theme.error, 0.45) : Theme.rim
        border.width: 1

        ColumnLayout {
          id: batchCol
          anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.space.gap }
          spacing: Theme.space.tight

          RowLayout {
            Layout.fillWidth: true
            spacing: Theme.space.tight
            Label {
              Layout.fillWidth: true
              text: page.batchError !== "" ? page.batchError : page.batchNotice
              color: page.batchError !== "" ? Theme.error : Theme.foreground
              font.pixelSize: Theme.type.log.size
              wrapMode: Text.WordWrap
            }
            IconButton {
              name: "close"
              quiet: true
              onClicked: { page.batchError = ""; page.batchNotice = ""; page.batchConflicts = [] }
            }
          }

          Flow {
            visible: page.batchConflicts.length > 0
            Layout.fillWidth: true
            spacing: Theme.space.tight
            Repeater {
              model: page.batchConflicts
              delegate: Chip {
                required property var modelData
                icon: "conflict"
                accent: Theme.warning
                alert: true
                text: "! CONFLICT" + Theme.type.meta.separator + String(modelData.work_id || "").slice(0, 8)
                tip: "open merge conflict resolver"
                onClicked: page.openConflictView(modelData.work_id)
              }
            }
          }
        }
      }
    }
    Rectangle { visible: !page.empty; Layout.fillWidth: true; height: 1; color: Theme.rim }

    ScrollPage {
      id: scroller
      Layout.fillWidth: true
      Layout.fillHeight: true
      contentWidth: width
      contentHeight: Math.max(column.implicitHeight + Theme.space.page, height)
      flickableDirection: Flickable.VerticalFlick

      Label {
        visible: page.empty
        anchors { fill: parent; margins: Theme.space.page }
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        wrapMode: Text.WordWrap
        text: "No work yet in this project."
        color: Theme.dim
        font.pixelSize: Theme.type.log.size
      }

      ColumnLayout {
        id: column
        x: Theme.space.inset
        y: Theme.space.gap
        width: scroller.width - Theme.space.inset * 2
        spacing: Theme.space.tight

        // BY BRANCH mode (default — keeps TreeOutline roots & DONE fold intact)
        Repeater {
          model: page.viewMode === "branch" ? page.groups : []
          delegate: ColumnLayout {
            id: group
            required property var modelData
            readonly property var entries: page.filteredEntries(modelData.key)
            readonly property bool folded: modelData.key === "done" && !page.all && Omunculus.treeQuery === "" && entries.length > page.latest
            readonly property var shown: folded ? entries.slice(-page.latest) : entries

            visible: entries.length > 0
            Layout.fillWidth: true
            spacing: Theme.space.tight

            Kicker {
              Layout.fillWidth: true
              text: group.modelData.title + Theme.type.meta.separator + group.entries.length
              tone: group.modelData.tone
            }
            TreeOutline {
              Layout.fillWidth: true
              Layout.preferredHeight: contentHeight
              interactive: false
              app: Omunculus.talk
              progress: Omunculus.projectProgress
              roots: group.shown.map(entry => entry.work)
              picked: Omunculus.focusId
              onChosen: work => Omunculus.focusWork(work)
              onOpened: work => Omunculus.focusWork(work)
            }
            Chip {
              visible: group.modelData.key === "done" && Omunculus.treeQuery === "" && group.entries.length > page.latest
              tonal: true
              text: page.all ? "SHOW FEWER" : "SHOW ALL " + group.entries.length
              tip: page.all ? "show only the latest" : "show every finished work"
              onClicked: Omunculus.doneAll = !Omunculus.doneAll
            }
          }
        }

        // BY AGENT mode
        Repeater {
          model: page.viewMode === "agent" ? page.agentGroups : []
          delegate: ColumnLayout {
            id: agentGrp
            required property var modelData
            Layout.fillWidth: true
            spacing: Theme.space.tight

            Kicker {
              Layout.fillWidth: true
              text: agentGrp.modelData.agent + Theme.type.meta.separator + agentGrp.modelData.entries.length
              tone: Omunculus.talk.toneOf(agentGrp.modelData.agent)
            }
            TreeOutline {
              Layout.fillWidth: true
              Layout.preferredHeight: contentHeight
              interactive: false
              app: Omunculus.talk
              progress: Omunculus.projectProgress
              roots: agentGrp.modelData.entries.map(entry => entry.work)
              picked: Omunculus.focusId
              onChosen: work => Omunculus.focusWork(work)
              onOpened: work => Omunculus.focusWork(work)
            }
          }
        }
      }
    }

    // Selected Work action bar (BranchFlowStrip + ! Conflict + OPEN ↵ + CLEAR)
    Rectangle {
      visible: Omunculus.focusId !== ""
      Layout.fillWidth: true
      height: 1
      color: Theme.rim
    }
    Rectangle {
      visible: Omunculus.focusId !== ""
      Layout.fillWidth: true
      implicitHeight: pickedCol.implicitHeight + Theme.space.gap * 2
      clip: true
      color: Theme.surface

      ColumnLayout {
        id: pickedCol
        anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: Theme.space.inset; rightMargin: Theme.space.inset; topMargin: Theme.space.gap }
        spacing: Theme.space.tight

        BranchFlowStrip {
          visible: page.pickedBranch !== ""
          Layout.fillWidth: true
          compact: true
          source: page.pickedBranch
          target: "main"
          badgeText: page.pickedWork ? String(page.pickedWork.state || "") : ""
          badgeTone: page.pickedWork && page.pickedWork.state === "done" ? Theme.success : Theme.primary
        }

        ColumnLayout {
          Layout.fillWidth: true
          Layout.minimumWidth: 0
          spacing: Theme.space.row
          Label {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: page.pickedTitle || "Selected work"
            color: Theme.foreground
            font.bold: true
            font.pixelSize: Theme.type.body.size
            elide: Text.ElideRight
          }
          Label {
            visible: page.pickedBranch === ""
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: page.pickedWork ? String(page.pickedWork.state || "").toUpperCase() : "another conversation"
            color: Theme.dim
            font.pixelSize: Theme.type.header.size
            font.letterSpacing: Theme.type.header.tracking
            elide: Text.ElideRight
          }
        }

        Flow {
          Layout.fillWidth: true
          spacing: Theme.space.tight

          Chip {
            icon: "conflict"
            accent: Theme.warning
            alert: true
            text: "! CONFLICT"
            tip: "inspect or resolve worktree merge conflicts"
            onClicked: page.openConflictView(Omunculus.focusId)
          }
          TraceButton {
            visible: Omunculus.phone && page.pickedWork !== null
            dense: true
            role: "action"
            text: "OPEN ↵"
            tip: "open this work item view"
            onClicked: Omunculus.openWorkView(Omunculus.focusId)
          }
          Chip {
            tonal: true
            text: "CLEAR"
            tip: "show whole chat"
            onClicked: Omunculus.clearFocusWork()
          }
        }
      }
    }
  }
}
