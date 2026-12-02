pragma ComponentBehavior: Bound
import QtQuick
import "../client/Requests.js" as Requests
import "../client/ThreadRows.js" as ThreadRows
import "../client/Time.js" as Time
import "../ui/Breakpoints.js" as Breakpoints
import "../ui"

// ThreadRow is one row of a conversation's chat, the delegate of ThreadView's
// list: the `kind` row of Tree.stream (found by `key` in `rowMap`) drawn with
// the kit's views: a work, a fold or a fork (WorkLines), the stages of a work,
// a request (RequestDecision on a connector, answered in place; `exchange`
// draws one between agents, none by default), or something said (SpeechTurn,
// AgentTurn, TeamNote), each with the lifeline of its level. A new row, one
// that is not part of what the conversation held when it opened (`fresh`),
// slides in from its speaker's side, a level or a request rises from below.
// A row that draws nothing, an empty turn, has no height.
// Signals: toggled(key, open) a work or a fold to open or close, chosen(work)
// and opened(work) as WorkLines says them, logged(work) the log of a turn.
Item {
  id: entry

  // What it reads from the app: what its views read.
  required property var app
  required property string key
  required property string kind
  required property bool fresh

  // The rows as Tree.stream gave them, by key, and the count of changes to any
  // thread, which makes a said entry read its record again.
  property var rowMap: ({})
  property int changes: 0
  // The work the list is kept to, "" for the whole conversation.
  property string scope: ""
  // Each work's kind by id (ThreadRows.kinds); the rounds in it are drawn
  // lighter, `lightOpacity`. None draws every work alike.
  property var kinds: ({})
  readonly property real lightOpacity: 0.7
  // The key of the note shown whole as the conversation's result, or "".
  property string resultKey: ""
  // Whether the keyboard is on the row.
  property bool selected: false
  // How a request between agents is drawn: a Component of an Item with `key`
  // (the request's id) and `stamp`, which it is given; none leaves it out.
  property Component exchange: null
  // Whether exchanges between agents are shown; default off in the chat.
  property bool showExchanges: exchange !== null

  // The column of a level, narrower on a phone, and where the first one
  // starts: the room the connector of a request crosses.
  readonly property real unit: Breakpoints.tight(width) ? Theme.size.mark : Theme.size.gutter
  readonly property real origin: Breakpoints.tight(width) ? unit : unit * 2

  signal toggled(string key, bool open)
  signal chosen(string work)
  signal opened(string work)
  signal logged(string work)

  // The row as Tree.stream gave it, kept as it was while the list builds the
  // rows again, and for a said entry its record in the thread it is in, read
  // again whenever any thread changes; a blank one when it is gone.
  property var row: null
  readonly property var record: row && row.kind === "entry" && changes >= 0 ? app.thread(row.thread).get(row.index) || blank : blank
  readonly property var blank: ({ key: "", who: "", text: "", mine: false, note: false, stamp: "", work: "", streaming: false, partial: "", steps: "[]", files: "[]", subject: "", pending: false })
  function adopt() {
    const next = rowMap[key]
    if (next)
      row = next
  }
  Component.onCompleted: adopt()
  onRowMapChanged: adopt()
  readonly property bool streaming: !!record && record.streaming
  readonly property bool mine: !!record && record.mine

  // Said words are set apart by a margin above each one, so one that draws
  // nothing leaves no gap; the levels of the hierarchy keep their lines whole.
  readonly property int gap: kind === "entry" && row && row.depth === 0 ? Theme.space.line : 0
  readonly property alias content: slot.item
  readonly property bool drawn: slot.status === Loader.Ready && slot.item.implicitHeight > 0
  readonly property bool rises: kind !== "entry"

  width: ListView.view ? ListView.view.width : 0
  // Not tied to the content's `visible`, which follows the page that holds
  // the thread: hidden, every row would measure 0 and the view fall to its top.
  height: drawn ? slot.height + gap : 0
  clip: !drawn

  Loader {
    id: slot
    y: entry.gap
    width: entry.width
    opacity: entry.row && ThreadRows.rounds(entry.row, entry.kinds) ? entry.lightOpacity : 1
    sourceComponent: !entry.row ? null : ({
      day: day, work: lines, fold: lines, fork: lines, stages: stages, ask: ask, team: (entry.showExchanges && entry.exchange) ? ask : null, entry: entryRow
    })[entry.kind] || null

    FocusRing { shown: entry.selected; anchors.margins: 0 }
  }

  transform: Translate { id: shift }
  ListView.onAdd: if (entry.fresh) arrive.start()
  ParallelAnimation {
    id: arrive
    NumberAnimation { target: entry; property: "opacity"; from: 0; to: 1; duration: 260; easing.type: Easing.OutCubic }
    NumberAnimation {
      target: shift
      property: entry.rises ? "y" : "x"
      from: entry.rises ? 16 : entry.mine ? 28 : -28
      to: 0
      duration: 300
      easing.type: Easing.OutCubic
    }
  }

  // A day marker.
  Component {
    id: day
    Kicker {
      width: entry.width
      text: entry.row.label
    }
  }

  // A work, finished works gathered in one line, or works that ran at once:
  // the lineage rows of the tree.
  Component {
    id: lines
    WorkLines {
      app: entry.app
      row: entry.row
      width: entry.width
      unit: entry.unit
      origin: entry.origin
      scope: entry.scope
      onToggled: (key, open) => entry.toggled(key, open)
      onChosen: work => entry.chosen(work)
      onOpened: work => entry.opened(work)
    }
  }

  // A work's workflow, as a path.
  Component {
    id: stages
    Item {
      width: entry.width
      implicitHeight: path.implicitHeight + Theme.space.tight * 2
      Lifeline {
        depth: entry.row.depth
        rails: entry.row.rails
        line: entry.row.through ? "through" : "none"
        unit: entry.unit
        origin: entry.origin
      }
      StagePath {
        id: path
        x: entry.origin + (entry.row.depth + 1) * entry.unit
        y: Theme.space.tight
        width: parent.width - x - Theme.space.cell
        stages: entry.row.stages
      }
    }
  }

  // A request one of the works made, attached to it: the card that answers it
  // while it waits and, once settled, keeps your answer; between agents, the
  // exchange as a line. The connector takes the accent while the request waits.
  Component {
    id: ask
    Attached {
      readonly property var request: entry.app.requests.find(item => item.id === entry.row.id) || null
      width: entry.width
      depth: entry.row.depth
      rails: entry.row.rails
      through: entry.row.through
      unit: entry.unit
      origin: entry.origin
      level: entry.row.level
      tone: entry.row.kind === "ask" && request && Requests.pending(request) ? Theme.warning : Theme.dim
      // The keyboard goes to the card's first field.
      function focusFirst() {
        if (inner.item && inner.item.focusFirst)
          inner.item.focusFirst()
      }
      Loader {
        id: inner
        width: parent ? parent.width : 0
        sourceComponent: entry.row.kind === "ask" ? card : entry.exchange
        // An exchange is given the request's `key` and its `stamp`.
        onLoaded: if (entry.row.kind !== "ask") {
          item.key = entry.row.id
          item.stamp = request ? Time.clock(request.created_at, Date.now()) : ""
        }
      }
      Component {
        id: card
        RequestDecision {
          app: entry.app
          key: entry.row.id
          stamp: request ? Time.clock(request.created_at, Date.now()) : ""
          collapsible: true
        }
      }
    }
  }

  // Something said: yours, an agent's, a note, a run with its steps.
  Component {
    id: entryRow
    Item {
      readonly property real inset: entry.row.depth > 0 ? entry.origin + (entry.row.depth + 1) * entry.unit : 0
      readonly property alias content: words.item
      width: entry.width
      implicitHeight: words.item ? words.item.implicitHeight : 0
      Lifeline {
        visible: entry.row.depth > 0
        depth: entry.row.depth
        rails: entry.row.rails
        line: entry.row.through ? "through" : "none"
        unit: entry.unit
        origin: entry.origin
      }
      Loader {
        id: words
        x: parent.inset
        width: parent.width - x
        sourceComponent: ({ speech: speech, turn: turn, note: teamNote })[entry.row.role] || null
      }
    }
  }

  Component {
    id: speech
    SpeechTurn {
      app: entry.app
      width: parent ? parent.width : 0
      who: entry.record.who
      text: entry.record.text
      mine: entry.record.mine
      pending: entry.record.pending
      note: entry.record.note
      stamp: entry.record.stamp
      files: entry.record.files
      subject: entry.record.subject
      continued: entry.row.continued
    }
  }

  Component {
    id: teamNote
    TeamNote {
      app: entry.app
      width: parent ? parent.width : 0
      who: entry.record.who
      text: entry.record.text
      stamp: entry.record.stamp
      unfolded: entry.resultKey !== "" && entry.row.key === entry.resultKey
      result: unfolded
    }
  }

  Component {
    id: turn
    AgentTurn {
      app: entry.app
      width: parent ? parent.width : 0
      run: entry.record.key
      who: entry.record.who
      text: entry.record.text
      partial: entry.record.partial
      streaming: entry.record.streaming
      // The chat's own turns say words only: the steps of a run show inside a
      // work, opened or kept to.
      steps: entry.row.thread !== "" ? entry.record.steps : "[]"
      files: entry.record.files
      stamp: entry.record.stamp
      continued: entry.row.continued
      work: entry.record.work
      selected: entry.selected
      onLogged: work => entry.logged(work)
    }
  }
}
