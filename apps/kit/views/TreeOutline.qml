pragma ComponentBehavior: Bound
import QtQuick
import "../client/Tree.js" as Tree
import "../ui/Breakpoints.js" as Breakpoints
import "../ui"

// TreeOutline is the works as indented lineage rows (WorkLines), the chart's
// tree in the grammar of the chat: you and the agent that talks with you at
// L0, depth lifelines, a chevron to fold what a work handed down, parallel
// works as lanes. A row chosen emits chosen(work).
ListView {
  id: outline

  // What it reads from the app: progress, and what WorkLines reads.
  required property var app

  // The work picked.
  property string picked: ""
  // Works and folds opened (true) or closed (false) by hand.
  property var folds: ({})
  signal chosen(string work)
  signal opened(string work)

  readonly property real unit: Breakpoints.tight(width) ? Theme.size.mark : Theme.size.gutter
  clip: true
  boundsBehavior: Flickable.StopAtBounds
  model: Tree.stream({ progress: outline.app.progress, opened: folds, lead: true })
    .filter(row => ["you", "front", "work", "fold", "fork"].includes(row.kind))
  Accessible.role: Accessible.Tree
  Accessible.name: "the works"

  delegate: WorkLines {
    required property var modelData
    app: outline.app
    row: modelData
    width: outline.width
    unit: outline.unit
    origin: outline.unit
    picked: outline.picked
    onToggled: (key, open) => {
      const next = Object.assign({}, outline.folds)
      next[key] = open
      outline.folds = next
    }
    onChosen: work => outline.chosen(work)
    onOpened: work => outline.opened(work)
  }
}
