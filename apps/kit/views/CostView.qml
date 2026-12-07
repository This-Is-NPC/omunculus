pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts

import "../ui/Breakpoints.js" as Breakpoints
import "../client/Tree.js" as Tree
import "../client/Usage.js" as Usage
import "../ui"

// CostView is what the conversation or project has used and cost. At the top,
// a segmented toggle switches between By Work and By Agent beside the total
// spend; under it sit the overall token tally and the Model Cost Ledger
// (model name, cache %, tokens, USD cost, and missing-price fallback notes).
// BY WORK shows the lineage tree of works with own/branch dollars and share
// bars plus the selected work's calls; BY AGENT lists each agent, busiest
// first, with models, tokens and spend. Esc leaves.
FocusScope {
  id: view

  // What it reads from the app: progress, spend, tokens(), toneOf().
  required property var app

  // "conversation" shows one conversation's cost; "project" shows every
  // readable conversation's cost of the project.
  property string scope: "conversation"
  // The spend and progress to show; the conversation's by default.
  property var spend: null
  property var progress: null

  signal leave()

  // "work" or "agent".
  property string by: "work"
  // Whether the Model Cost Ledger card is expanded.
  property bool ledgerExpanded: true

  readonly property bool projectWide: scope === "project"
  readonly property var spendData: spend !== null ? spend : app.spend
  readonly property var sourceProgress: progress !== null ? progress : app.progress
  readonly property var all: view.spendData.total
  readonly property var agents: Object.keys(view.spendData.agents).sort((a, b) => {
    const used = name => view.spendData.agents[name].input + view.spendData.agents[name].output
    return used(b) - used(a) || a.localeCompare(b)
  }).map(name => Object.assign({ name: name }, view.spendData.agents[name]))
  readonly property var total: view.spendData.total
  // Whether any call has a price, so there are dollars to show.
  readonly property bool priced: view.total.usd > 0 || view.agents.some(entry => entry.usd !== null)
  readonly property var unpricedNotes: Usage.unpriced(view.total)

  // Per-model ledger aggregated across every work's calls, with unpriced fallback.
  readonly property var modelLedger: {
    const byModel = {}
    const workMap = (view.spendData && view.spendData.works) || {}
    for (const workEntry of Object.values(workMap)) {
      for (const call of (workEntry && workEntry.calls) || []) {
        const name = call.model || call.provider || "unknown"
        if (!byModel[name]) {
          byModel[name] = {
            model: name,
            provider: call.provider || "",
            calls: 0,
            input: 0,
            cached: 0,
            output: 0,
            usd: 0,
            priced: false,
            unpriced: false
          }
        }
        const row = byModel[name]
        const fresh = typeof call.fresh === "number" ? call.fresh : 0
        const cacheWrite = typeof call.cache_write === "number" ? call.cache_write : 0
        const cached = typeof call.cached === "number" ? call.cached : 0
        const out = typeof call.output === "number" ? call.output : 0
        row.calls += 1
        row.input += fresh + cacheWrite + cached
        row.cached += cached
        row.output += out
        if (typeof call.usd === "number") {
          row.usd += call.usd
          row.priced = true
        } else {
          row.unpriced = true
        }
      }
    }
    for (const name of (view.total && view.total.unpriced) || []) {
      if (!byModel[name]) {
        byModel[name] = {
          model: name,
          provider: "",
          calls: 0,
          input: 0,
          cached: 0,
          output: 0,
          usd: 0,
          priced: false,
          unpriced: true
        }
      } else {
        byModel[name].unpriced = true
      }
    }
    // Fallback when spendData carries agent/total models without per-work call detail.
    if (Object.keys(byModel).length === 0 && view.total && (view.total.models || []).length > 0) {
      const models = view.total.models
      for (const name of models) {
        const isOnly = models.length === 1
        byModel[name] = {
          model: name,
          provider: "",
          calls: isOnly ? (view.total.replies || 0) : 0,
          input: isOnly ? (view.total.input || 0) : 0,
          cached: isOnly ? (view.total.cached || 0) : 0,
          output: isOnly ? (view.total.output || 0) : 0,
          usd: isOnly ? (view.total.usd || 0) : 0,
          priced: isOnly && view.priced,
          unpriced: (view.total.unpriced || []).includes(name)
        }
      }
    }
    return Object.values(byModel).map(row => Object.assign({}, row, {
      tokens: row.input + row.output,
      cachePct: row.input > 0 ? Math.round((row.cached / row.input) * 100) : 0
    })).sort((a, b) => (b.priced ? b.usd : -1) - (a.priced ? a.usd : -1) || b.tokens - a.tokens || a.model.localeCompare(b.model))
  }

  // The models an entry's calls used, "-" while there are none.
  function modelsOf(entry) { return entry.models.length > 0 ? entry.models.join(", ") : "-" }
  // The works, every one open, with their dollars and shares.
  readonly property var works: {
    const opened = {}
    for (const node of view.sourceProgress ? view.sourceProgress.flat : [])
      opened[node.work] = true
    return Usage.byWork(Tree.rows(view.sourceProgress, opened, null), view.spendData)
  }

  // An entry's replies, tokens read and tokens written.
  function replies(tally) { return tally.replies + (tally.replies === 1 ? " reply" : " replies") }
  function read(tally) { return view.app.tokens(tally.input) + " read" + (tally.cached > 0 ? " (" + view.app.tokens(tally.cached) + " from cache)" : "") }
  function written(tally) { return view.app.tokens(tally.output) + " written" }
  // The three as one line.
  function used(tally) { return [replies(tally), read(tally), written(tally)].join(Theme.type.meta.separator) }
  // An entry's cost, "-" when none of its calls has a price.
  function spent(entry) { return entry.usd === null || entry.usd === undefined ? "-" : Usage.money(entry.usd) }
  // One call of a work: its model, with the provider's id when it differs, tokens and dollars.
  function callLine(call) {
    return [(call.model || "-") + (call.provider && call.provider !== call.model ? " (" + call.provider + ")" : ""), view.app.tokens(call.fresh + call.cache_write + call.cached) + " read", view.app.tokens(call.output) + " written", spent(call)].join(Theme.type.meta.separator)
  }

  Keys.onEscapePressed: leave()
  onActiveFocusChanged: if (activeFocus) { if (by === "work") workList.forceActiveFocus(); else table.focusRows() }

  ColumnLayout {
    anchors.fill: parent
    spacing: Theme.space.block

    // Top row: segmented By Work / By Agent toggle + total spend readout.
    Flow {
      Layout.fillWidth: true
      spacing: Theme.space.gap

      Rectangle {
        id: segmented
        implicitWidth: segmentRow.implicitWidth + Theme.space.row * 2
        implicitHeight: Theme.size.chip + Theme.space.row * 2
        radius: Theme.radius.ctrl
        color: Theme.surface
        border.color: Theme.rim

        Row {
          id: segmentRow
          anchors { fill: parent; margins: Theme.space.row }
          spacing: Theme.space.row

          Repeater {
            model: [
              { id: "work", label: "By Work", tip: "the works, each with what its branch cost" },
              { id: "agent", label: "By Agent", tip: "each agent, with its models and what it cost" }
            ]
            delegate: Rectangle {
              id: seg
              required property var modelData
              readonly property bool selected: view.by === modelData.id
              implicitWidth: segLabel.implicitWidth + Theme.space.inset * 2
              implicitHeight: Theme.size.chip
              radius: Theme.radius.tag
              color: selected ? Theme.active : segMouse.containsMouse ? Theme.elevated : "transparent"
              border.color: selected ? Qt.alpha(Theme.primary, 0.55) : "transparent"
              activeFocusOnTab: true
              Keys.onReturnPressed: view.by = modelData.id
              Keys.onSpacePressed: view.by = modelData.id

              Behavior on color { ColorAnimation { duration: 120 } }
              Behavior on border.color { ColorAnimation { duration: 120 } }

              Label {
                id: segLabel
                anchors.centerIn: parent
                text: seg.modelData.label
                color: seg.selected ? Theme.primary : segMouse.containsMouse ? Theme.foreground : Theme.dim
                font.bold: seg.selected
                font.pixelSize: Theme.type.meta.size
                font.letterSpacing: Theme.type.header.tracking
              }

              MouseArea {
                id: segMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: view.by = seg.modelData.id
              }

              FocusRing {}
              Hint { active: segMouse.containsMouse; text: seg.modelData.tip }
            }
          }
        }
      }

      Rectangle {
        visible: view.priced
        implicitWidth: totalLabel.implicitWidth + Theme.space.inset * 2
        implicitHeight: Theme.size.chip + Theme.space.row * 2
        radius: Theme.radius.ctrl
        color: Qt.alpha(Theme.primary, 0.10)
        border.color: Qt.alpha(Theme.primary, 0.35)

        Label {
          id: totalLabel
          anchors.centerIn: parent
          text: "TOTAL  " + Usage.money(view.total.usd)
          color: Theme.primary
          font.bold: true
          font.pixelSize: Theme.type.body.size
        }
      }
    }

    // In all; its figures wrap rather than cut on a narrow window.
    Label {
      Layout.fillWidth: true
      Layout.minimumWidth: 0
      text: ("in all" + Theme.type.meta.separator + view.used(view.all)).toUpperCase()
      color: Theme.dim
      font.pixelSize: Theme.type.meta.size
      font.letterSpacing: Theme.type.meta.tracking
      wrapMode: Text.Wrap
    }

    // Model Cost Ledger: model name, cache %, tokens, USD cost, and missing-price fallback.
    Rectangle {
      id: ledgerCard
      visible: view.modelLedger.length > 0 || view.unpricedNotes.length > 0
      Layout.fillWidth: true
      implicitHeight: ledgerBody.implicitHeight + Theme.space.gap * 2
      clip: true
      radius: Theme.radius.card
      color: Theme.surface
      border.color: Theme.rim

      readonly property bool compactLedger: width < 420

      ColumnLayout {
        id: ledgerBody
        anchors { fill: parent; leftMargin: Theme.space.inset; rightMargin: Theme.space.inset; topMargin: Theme.space.gap; bottomMargin: Theme.space.gap }
        spacing: Theme.space.tight

        RowLayout {
          Layout.fillWidth: true
          spacing: Theme.space.tight

          Label {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: "MODEL COST LEDGER"
            color: Theme.dim
            font.bold: true
            font.pixelSize: Theme.type.header.size
            font.letterSpacing: Theme.type.section.tracking
            elide: Text.ElideRight
          }

          Label {
            text: view.modelLedger.length + (view.modelLedger.length === 1 ? " model" : " models")
            color: Theme.faint
            font.pixelSize: Theme.type.header.size
          }

          Chip {
            tonal: true
            text: view.ledgerExpanded ? "HIDE" : "SHOW"
            tip: view.ledgerExpanded ? "collapse the model cost ledger" : "expand the model cost ledger"
            onClicked: view.ledgerExpanded = !view.ledgerExpanded
          }
        }

        // Column header on wider layouts.
        RowLayout {
          visible: view.ledgerExpanded && !ledgerCard.compactLedger && view.modelLedger.length > 0
          Layout.fillWidth: true
          spacing: Theme.space.gap

          Label { Layout.fillWidth: true; text: "MODEL"; color: Theme.faint; font.pixelSize: Theme.type.header.size; font.letterSpacing: Theme.type.header.tracking }
          Label { Layout.preferredWidth: 58; horizontalAlignment: Text.AlignRight; text: "CACHE"; color: Theme.faint; font.pixelSize: Theme.type.header.size; font.letterSpacing: Theme.type.header.tracking }
          Label { Layout.preferredWidth: 68; horizontalAlignment: Text.AlignRight; text: "TOKENS"; color: Theme.faint; font.pixelSize: Theme.type.header.size; font.letterSpacing: Theme.type.header.tracking }
          Label { Layout.preferredWidth: 84; horizontalAlignment: Text.AlignRight; text: "COST"; color: Theme.faint; font.pixelSize: Theme.type.header.size; font.letterSpacing: Theme.type.header.tracking }
        }

        Rectangle {
          visible: view.ledgerExpanded && view.modelLedger.length > 0
          Layout.fillWidth: true
          height: 1
          color: Theme.line
        }

        ScrollPage {
          visible: view.ledgerExpanded && view.modelLedger.length > 0
          Layout.fillWidth: true
          Layout.preferredHeight: Math.min(ledgerRows.implicitHeight, Theme.size.cardTall)
          contentWidth: width
          contentHeight: ledgerRows.implicitHeight
          flickableDirection: Flickable.VerticalFlick

          Column {
            id: ledgerRows
            width: parent.width
            spacing: Theme.space.line

            Repeater {
              model: view.modelLedger
              delegate: Item {
                id: mrow
                required property var modelData
                width: ledgerRows.width
                height: ledgerCard.compactLedger ? compactModelCol.implicitHeight + Theme.space.line : Theme.size.rule

                // Wide single-line ledger row.
                RowLayout {
                  visible: !ledgerCard.compactLedger
                  anchors.fill: parent
                  spacing: Theme.space.gap

                  Label {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: mrow.modelData.model + (mrow.modelData.provider && mrow.modelData.provider !== mrow.modelData.model ? " (" + mrow.modelData.provider + ")" : "")
                    color: Theme.foreground
                    font.pixelSize: Theme.type.log.size
                    elide: Text.ElideRight
                  }

                  Label {
                    Layout.preferredWidth: 58
                    horizontalAlignment: Text.AlignRight
                    text: mrow.modelData.cachePct + "%"
                    color: mrow.modelData.cachePct > 0 ? Theme.secondary : Theme.faint
                    font.pixelSize: Theme.type.meta.size
                  }

                  Label {
                    Layout.preferredWidth: 68
                    horizontalAlignment: Text.AlignRight
                    text: view.app.tokens(mrow.modelData.tokens)
                    color: Theme.dim
                    font.pixelSize: Theme.type.meta.size
                  }

                  Label {
                    Layout.preferredWidth: 84
                    horizontalAlignment: Text.AlignRight
                    text: mrow.modelData.priced ? Usage.money(mrow.modelData.usd) : "no price"
                    color: mrow.modelData.priced ? Theme.primary : Theme.warning
                    font.bold: mrow.modelData.priced
                    font.pixelSize: Theme.type.meta.size
                    elide: Text.ElideRight
                  }
                }

                // Compact stacked row for narrow panels.
                ColumnLayout {
                  id: compactModelCol
                  visible: ledgerCard.compactLedger
                  anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter }
                  spacing: Theme.space.row

                  RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space.tight
                    Label {
                      Layout.fillWidth: true
                      Layout.minimumWidth: 0
                      text: mrow.modelData.model
                      color: Theme.foreground
                      font.bold: true
                      font.pixelSize: Theme.type.log.size
                      elide: Text.ElideRight
                    }
                    Label {
                      text: mrow.modelData.priced ? Usage.money(mrow.modelData.usd) : "no price"
                      color: mrow.modelData.priced ? Theme.primary : Theme.warning
                      font.bold: mrow.modelData.priced
                      font.pixelSize: Theme.type.meta.size
                    }
                  }

                  Label {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: ["cache " + mrow.modelData.cachePct + "%", view.app.tokens(mrow.modelData.tokens) + " tok", mrow.modelData.calls > 0 ? mrow.modelData.calls + (mrow.modelData.calls === 1 ? " call" : " calls") : ""].filter(s => s !== "").join(Theme.type.meta.separator)
                    color: Theme.dim
                    font.pixelSize: Theme.type.header.size
                    elide: Text.ElideRight
                  }
                }
              }
            }
          }
        }

        // Missing-price fallback note.
        Rectangle {
          visible: view.ledgerExpanded && view.unpricedNotes.length > 0
          Layout.fillWidth: true
          implicitHeight: unpricedCol.implicitHeight + Theme.space.tight * 2
          radius: Theme.radius.tag
          color: Qt.alpha(Theme.warning, 0.08)
          border.color: Qt.alpha(Theme.warning, 0.35)

          ColumnLayout {
            id: unpricedCol
            anchors { fill: parent; margins: Theme.space.tight }
            spacing: Theme.space.row

            Repeater {
              model: view.unpricedNotes
              delegate: RowLayout {
                required property string modelData
                Layout.fillWidth: true
                spacing: Theme.space.tight
                Icon { name: "warning"; size: Theme.type.log.size; color: Theme.warning }
                Label {
                  Layout.fillWidth: true
                  text: modelData + " (USD omitted)"
                  color: Theme.warning
                  font.pixelSize: Theme.type.header.size
                  wrapMode: Text.Wrap
                }
              }
            }
          }
        }
      }
    }

    // By work.
    ColumnLayout {
      visible: view.by === "work"
      Layout.fillWidth: true
      Layout.fillHeight: true
      spacing: Theme.space.tight

      // The column titles, over rows wide enough for columns.
      Item {
        id: titles
        visible: !workList.stacked
        Layout.fillWidth: true
        implicitHeight: Theme.size.rule
        readonly property real room: width - Theme.space.cell * 2
        Repeater {
          model: [["WORK", 0], ["MODEL", 0.26], ["OWN", 0.46], ["WITH THE WORKS BELOW", 0.66], ["SHARE OF COST", 0.86]]
          delegate: Label {
            required property var modelData
            x: Theme.space.cell + titles.room * modelData[1]
            anchors.verticalCenter: parent.verticalCenter
            text: modelData[0]
            color: Theme.dim
            font.pixelSize: Theme.type.header.size
            font.letterSpacing: Theme.type.header.tracking
          }
        }
      }

      ListView {
        id: workList
        Layout.fillWidth: true
        Layout.fillHeight: true
        clip: true
        model: view.works
        keyNavigationEnabled: true
        activeFocusOnTab: true
        readonly property bool stacked: width < 1000
        readonly property real unit: Breakpoints.tight(width) ? Theme.size.mark : Theme.size.gutter
        Keys.onEscapePressed: view.leave()
        onActiveFocusChanged: if (activeFocus && currentIndex < 0 && count > 0) currentIndex = 0

        delegate: Item {
          id: work
          required property var modelData
          required property int index
          readonly property var row: modelData.row
          readonly property real room: width - Theme.space.cell * 2
          readonly property real indent: (row.depth + 1) * workList.unit
          readonly property string share: Math.round(modelData.share * 100) + "%"
          readonly property color tone: view.app.toneOf(modelData.agent)

          width: workList.width
          height: workList.stacked ? stack.implicitHeight + Theme.space.tight * 2 : Theme.size.rule + Theme.space.row

          Rectangle {
            anchors.fill: parent
            visible: ListView.isCurrentItem && workList.activeFocus
            color: Theme.highlight
          }
          Lifeline {
            depth: work.row.depth
            rails: work.row.rails
            line: work.row.depth > 0 ? "elbow" : "none"
            last: work.row.last
            stem: work.row.stem
            unit: workList.unit
            origin: Theme.space.cell
            markY: work.height / 2
            marked: true
            markTone: work.tone
          }

          // Wide: one line of columns.
          Item {
            visible: !workList.stacked
            anchors.fill: parent
            AgentName {
              x: Theme.space.cell + work.indent
              anchors.verticalCenter: parent.verticalCenter
              dot: false
              name: work.modelData.agent
              tone: work.tone
              limit: work.room * 0.26 - work.indent
            }
            Label {
              x: Theme.space.cell + work.room * 0.26
              width: work.room * 0.2 - Theme.space.gap
              anchors.verticalCenter: parent.verticalCenter
              text: view.modelsOf(work.modelData.own)
              color: Theme.dim
              font.pixelSize: Theme.type.meta.size
              elide: Text.ElideRight
            }
            Label {
              x: Theme.space.cell + work.room * 0.46
              width: work.room * 0.2 - Theme.space.gap
              anchors.verticalCenter: parent.verticalCenter
              text: view.spent(work.modelData.own)
              color: Theme.foreground
              font.pixelSize: Theme.type.meta.size
              elide: Text.ElideRight
            }
            Label {
              x: Theme.space.cell + work.room * 0.66
              width: work.room * 0.2 - Theme.space.gap
              anchors.verticalCenter: parent.verticalCenter
              text: view.spent(work.modelData.branch)
              color: Theme.foreground
              font.pixelSize: Theme.type.meta.size
              elide: Text.ElideRight
            }
            Rectangle {
              x: Theme.space.cell + work.room * 0.86
              width: work.room * 0.14 - Theme.space.cell * 3
              anchors.verticalCenter: parent.verticalCenter
              height: Theme.space.tight
              color: Theme.line
              Rectangle { width: parent.width * work.modelData.share; height: parent.height; color: Theme.primary }
            }
            Label {
              x: Theme.space.cell + work.room - Theme.space.cell * 2.5
              anchors.verticalCenter: parent.verticalCenter
              text: work.share
              color: Theme.dim
              font.pixelSize: Theme.type.meta.size
            }
          }

          // Narrow: the name and share, then lines of their own.
          ColumnLayout {
            id: stack
            visible: workList.stacked
            x: Theme.space.cell + work.indent
            y: Theme.space.tight
            width: work.width - x - Theme.space.cell
            spacing: Theme.space.row
            RowLayout {
              Layout.fillWidth: true
              spacing: Theme.space.gap
              AgentName {
                dot: false
                name: work.modelData.agent
                tone: work.tone
                limit: stack.width * 0.6
              }
              Label {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: view.modelsOf(work.modelData.own)
                color: Theme.dim
                font.pixelSize: Theme.type.meta.size
                elide: Text.ElideRight
              }
              Label {
                text: work.share
                color: Theme.dim
                font.pixelSize: Theme.type.meta.size
              }
            }
            Label {
              Layout.fillWidth: true
              text: "own" + Theme.type.meta.separator + view.spent(work.modelData.own)
              color: Theme.foreground
              font.pixelSize: Theme.type.meta.size
              wrapMode: Text.Wrap
            }
            Label {
              Layout.fillWidth: true
              text: "with the works below" + Theme.type.meta.separator + view.spent(work.modelData.branch)
              color: Theme.foreground
              font.pixelSize: Theme.type.meta.size
              wrapMode: Text.Wrap
            }
            Rectangle {
              Layout.fillWidth: true
              height: Theme.space.tight
              color: Theme.line
              Rectangle { width: parent.width * work.modelData.share; height: parent.height; color: Theme.primary }
            }
          }
        }

        Label {
          anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.space.page }
          visible: workList.count === 0
          horizontalAlignment: Text.AlignHCenter
          text: "Nothing used yet."
          color: Theme.dim
          font.pixelSize: Theme.type.tab.size
        }
      }

      // The calls of the work picked, each with the model it used.
      ListView {
        id: callList
        readonly property var picked: workList.currentIndex >= 0 && workList.currentIndex < view.works.length ? view.works[workList.currentIndex] : null
        visible: count > 0
        Layout.fillWidth: true
        Layout.preferredHeight: Math.min(contentHeight, Theme.size.rule * 6)
        clip: true
        model: picked ? picked.calls : []
        delegate: Label {
          required property var modelData
          width: callList.width
          text: view.callLine(modelData)
          color: Theme.dim
          font.pixelSize: Theme.type.meta.size
          elide: Text.ElideRight
        }
      }
    }

    // By agent.
    DataTable {
      id: table
      visible: view.by === "agent"
      Layout.fillWidth: true
      Layout.fillHeight: true
      active: view.activeFocus
      rows: view.agents
      idOf: entry => entry.name
      columns: [{ title: "Agent", weight: 0.16 }, { title: "Model", weight: 0.2 }, { title: "Replies", weight: 0.1 }, { title: "Read", weight: 0.26 }, { title: "Written", weight: 0.12 }, { title: "Cost", weight: 0.16 }]
      cells: entry => [entry.name, view.modelsOf(entry), view.replies(entry), view.read(entry), view.written(entry), view.spent(entry)]
      tone: (entry, column) => column === 0 ? view.app.toneOf(entry.name) : column === 1 ? Theme.dim : column === 5 && view.spent(entry) === "-" ? Theme.dim : ""
      stacked: [[0], [1], [2, 3], [4]]
      status: 5
      emptyText: "Nothing used yet."
      onBackRequested: view.leave()
    }
  }
}
