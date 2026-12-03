import QtQuick
import QtQuick.Layouts
import "kit/ui"
import "kit/views"

// PanelTree is the TREE tab: the project's works as NEEDS YOU, WORKING and
// DONE, each entry a TreeOutline of its agents; the latest few of DONE show,
// the rest behind "show all". The fold lives in the state singleton, so
// closing and reopening the panel keeps it as the person left it. A work
// picked is the shared focus; picked again it lets go.
ScrollPage {
  id: page
  objectName: "panelTree"

  // How many of DONE show until "show all".
  readonly property int latest: 3
  property bool all: Omunculus.doneAll
  readonly property var groups: [
    { key: "needs-you", title: "NEEDS YOU", tone: Theme.primary },
    { key: "working", title: "WORKING", tone: Theme.dim },
    { key: "done", title: "DONE", tone: Theme.dim }
  ]
  readonly property bool empty: groups.every(group => Omunculus.tree[group.key].length === 0)

  contentWidth: width
  // At least the page's height, so the empty text has room to centre in.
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
    width: page.width - Theme.space.inset * 2
    spacing: Theme.space.tight

    Repeater {
      model: page.groups
      delegate: ColumnLayout {
        id: group
        required property var modelData
        readonly property var entries: Omunculus.tree[modelData.key]
        readonly property bool folded: modelData.key === "done" && !page.all && entries.length > page.latest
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
          visible: group.modelData.key === "done" && group.entries.length > page.latest
          text: page.all ? "SHOW FEWER" : "SHOW ALL " + group.entries.length
          tip: page.all ? "show only the latest" : "show every finished work"
          onClicked: Omunculus.doneAll = !Omunculus.doneAll
        }
      }
    }
  }
}
