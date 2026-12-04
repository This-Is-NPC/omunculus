pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "kit/client/ThreadRows.js" as ThreadRows
import "kit/ui"
import "kit/views"

// PanelTree is the File-Path TREE explorer: the project's works grouped as
// NEEDS YOU, WORKING and DONE with tonal filter pills (ALL / NEEDS YOU /
// WORKING / DONE), inline path search, crisp agent/title tree rows, and a
// compact Selected Work action strip to open the dedicated Work Item View.
// DONE folds past its latest few in Omunculus.doneAll so closing and reopening
// the panel keeps it as the person left it.
Item {
  id: page
  objectName: "panelTree"

  // How many of DONE show until "show all".
  readonly property int latest: 3
  property bool all: Omunculus.doneAll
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

  ColumnLayout {
    anchors.fill: parent
    spacing: 0

    // Tonal filter pills + inline path search (ZERO horizontal selection bars!)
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
    }
    Rectangle { visible: !page.empty; Layout.fillWidth: true; height: 1; color: Theme.line }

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

        Repeater {
          model: page.groups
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
      }
    }

    // Selected Work action bar (especially helpful on phone to jump right into Work Item View!)
    Rectangle {
      visible: Omunculus.focusId !== ""
      Layout.fillWidth: true
      height: 1
      color: Theme.line
    }
    Rectangle {
      visible: Omunculus.focusId !== ""
      Layout.fillWidth: true
      implicitHeight: pickedRow.implicitHeight + Theme.space.gap * 2
      color: Theme.highlight

      RowLayout {
        id: pickedRow
        anchors { fill: parent; leftMargin: Theme.space.inset; rightMargin: Theme.space.inset; topMargin: Theme.space.gap; bottomMargin: Theme.space.gap }
        spacing: Theme.space.gap

        ColumnLayout {
          Layout.fillWidth: true
          Layout.minimumWidth: 0
          spacing: Theme.space.row
          Label {
            Layout.fillWidth: true
            text: page.pickedTitle || "Selected work"
            color: Theme.foreground
            font.bold: true
            font.pixelSize: Theme.type.body.size
            elide: Text.ElideRight
          }
          Label {
            Layout.fillWidth: true
            text: page.pickedWork ? String(page.pickedWork.state || "").toUpperCase() : "another conversation"
            color: Theme.dim
            font.pixelSize: Theme.type.header.size
            font.letterSpacing: Theme.type.header.tracking
            elide: Text.ElideRight
          }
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
