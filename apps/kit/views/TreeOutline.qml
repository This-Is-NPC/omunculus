pragma ComponentBehavior: Bound
import QtQuick
import "../client/Tree.js" as Tree
import "../ui/Breakpoints.js" as Breakpoints
import "../ui"

// TreeOutline is the works as indented lineage rows (WorkLines), the chart's
// tree in the grammar of the chat: you and the agent that talks with you at
// L0, depth lifelines, a chevron to fold what a work handed down, parallel
// works as lanes. A row chosen emits chosen(work). It draws `app.progress`, the
// conversation's works; given a `progress` of its own (a project's merged, from
// Conversation.derive) it draws that, and given `roots`, a list of work ids
// (the entries of a `Tree.byState` group), only those works and what they
// handed down, with no "you" and front-agent rows above them.
ListView {
  id: outline

  // What it reads from the app: progress, and what WorkLines reads.
  required property var app

  // What it draws: the app's own progress unless one is given, and, when
  // `roots` is set, only those works.
  property var progress: outline.app.progress
  property var roots: null

  // The work picked.
  property string picked: ""
  // Works and folds opened (true) or closed (false) by hand.
  property var folds: ({})
  signal chosen(string work)
  signal opened(string work)

  readonly property real unit: Breakpoints.tight(width) ? Theme.size.mark : Theme.size.gutter
  clip: true
  boundsBehavior: Flickable.StopAtBounds
  model: Tree.stream({ progress: outline.roots ? Tree.within(outline.progress, outline.roots) : outline.progress, opened: folds, lead: !outline.roots })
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
