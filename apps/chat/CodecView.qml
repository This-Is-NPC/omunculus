pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "kit/client"
import "kit/client/Codec.js" as Codec
import "kit/client/Pending.js" as Pending
import "kit/client/Requests.js" as Requests
import "kit/ui"
import "kit/views"

// CodecView is the chat as a tactical Codec call: two 4:5 portraits flanking a
// centered frequency/signal unit above a single-transmission dialogue box.
// Messages step interactively (older/newer), the composer opens only when asked
// (pencil or T), pending requests answer in place, and handed-down works open a
// Parallel Works rail at the right whenever any exist.
Item {
  id: root
  objectName: "codecView"

  readonly property var talk: Omunculus.talk
  // The widest the Codec stage runs, and whether the rail docks beside it.
  readonly property int maxColumn: 1040
  readonly property bool wideRail: !Omunculus.phone && width >= 920
  readonly property real margin: Omunculus.phone ? Theme.space.gap : Theme.space.page

  // The lines of a thread, as plain objects, for Codec.channels.
  function entriesOf(key) {
    const model = talk.thread(key)
    const rows = []
    for (let at = 0; at < model.count; at++)
      rows.push(model.get(at))
    return rows
  }

  // The channel tuned and those beside it, updated reactively whenever the
  // conversation changes (the counts say a thread did; the tick moves the clocks).
  readonly property var view: {
    const revision = talk.appended + talk.edited
    const works = talk.works
    const runs = talk.runs
    const requests = talk.requests
    const me = talk.me
    const rootAgent = talk.agent || talk.lastAgent || talk.startAgent
    const parentOf = talk.parentOf
    const noted = talk.noted
    const now = talk.tick * 1000
    const tuned = Omunculus.codecChannelId
    const lanes = {}
    for (const work of works)
      lanes[work.id] = talk.laneOf(work)
    return Codec.select(Codec.channels({
      works: works, runs: runs, requests: requests, me: me,
      rootAgent: rootAgent, parentOf: parentOf,
      entriesOf: entriesOf, lanes: lanes, noted: noted, now: now, revision: revision
    }), tuned)
  }
  readonly property var current: view.current
  readonly property string currentId: current ? current.id : ""
  readonly property var parallel: view.parallel
  readonly property bool showRail: root.wideRail && root.parallel.length > 0

  // Interactive transmission stepping inside the dialogue box (0 = latest/live).
  property int historyBack: 0
  readonly property var messages: current && current.messages ? current.messages : []
  readonly property int totalMessages: messages.length
  readonly property int clampedBack: Math.min(historyBack, Math.max(0, totalMessages - 1))
  readonly property bool viewingHistory: clampedBack > 0
  readonly property var shownMessage: viewingHistory ? messages[totalMessages - 1 - clampedBack] : null
  readonly property string shownSpeaker: viewingHistory && shownMessage
    ? Codec.displayName(shownMessage.speaker || (current ? current.right : ""))
    : (current ? current.speaker : "")
  readonly property string shownText: viewingHistory && shownMessage
    ? shownMessage.text
    : (current ? current.text : "")
  readonly property string shownStamp: viewingHistory && shownMessage
    ? shownMessage.stamp
    : (current ? current.stamp : "")

  // The tone of a channel: the warning while it waits on you, the direct one
  // in the signal's colour, a work's in its agent's.
  function channelTone(channel) {
    if (!channel) return Theme.secondary
    if (channel.needsYou) return Theme.warning
    if (channel.kind === "direct") return Theme.secondary
    return channel.right === "you" ? Theme.primary : talk.toneOf(channel.right)
  }

  // What waits on you in the channel tuned: its request, what it is, and the
  // options it gives. A decision gathered from below has none of its own: it
  // is answered in the approvals.
  readonly property var asked: current ? current.request : null
  readonly property string askedKind: asked ? Requests.shape(asked) : ""
  readonly property var own: asked ? Requests.choices(asked).find(choice => choice.path.length === 0) || null : null
  readonly property var parts: own ? Pending.actions(own.options, Requests.grants(own)) : { once: [], primary: "", denies: [], always: [] }

  function labelOf(option) {
    if (!asked) return ""
    const job = talk.work(asked.work_id || "")
    const place = talk.workspaceOf(job ? job.workspace || "" : "")
    return Requests.optionLabel(option, { who: Requests.label(asked.requester), stage: job && job.stage ? job.stage : "", folder: place.name || "" })
  }
  function decide(option) { talk.reply(asked.id, option, "", []) }

  // Whether the box is open for writing; it is not until you ask.
  property bool writing: false
  readonly property bool answering: writing && asked !== null && askedKind === "needs-you"
  onCurrentIdChanged: {
    writing = false
    historyBack = 0
  }

  Connections {
    target: root.talk
    function onActed() { root.historyBack = 0 }
  }

  function startWriting() {
    writing = true
    Qt.callLater(focusInput)
  }
  function focusInput() {
    if (answering)
      answerBox.forceActiveFocus()
    else
      codecComposer.focusEntry(false)
  }
  // Words wanted in the box (a command of the palette): it opens and takes them.
  function fillComposer(prompt) {
    startWriting()
    Qt.callLater(() => {
      if (!answering)
        codecComposer.text = prompt
    })
  }
  function answer() {
    const words = answerBox.text.trim()
    if (words === "" || !asked)
      return
    talk.reply(asked.id, "", words, [])
    answerBox.clear()
    writing = false
    historyBack = 0
  }

  AgentImages {
    id: portraits
    http: Omunculus.client.http
    socket: Omunculus.socket
    base: Omunculus.project !== "" ? "/v1/projects/" + Omunculus.project : ""
    agents: Omunculus.setup && Omunculus.setup.agents
      ? Omunculus.setup.agents
      : (root.talk.setup && root.talk.setup.agents ? root.talk.setup.agents : [])
  }

  anchors.fill: parent
  clip: true

  RowLayout {
    anchors.fill: parent
    spacing: 0

    ScrollPage {
      id: scroll
      Layout.fillWidth: true
      Layout.fillHeight: true
      Layout.minimumWidth: 0
      clip: true
      contentWidth: width
      flickableDirection: Flickable.VerticalFlick
      contentHeight: Math.max(height, stage.implicitHeight + root.margin + root.margin)

      ColumnLayout {
        id: stage
        x: (scroll.width - width) / 2
        y: Math.max(root.margin, Math.round((scroll.height - implicitHeight) / 2))
        width: Math.min(scroll.width - 2 * root.margin, root.maxColumn)
        spacing: Theme.space.section

        // The two ends of the channel, and the transceiver between.
        RowLayout {
          id: trio
          objectName: "codecTrio"
          Layout.fillWidth: true
          spacing: root.wideRail ? Theme.space.section : Theme.space.gap
          readonly property real portraitWidth: root.wideRail
            ? Math.round(Math.min(Theme.size.codecPortrait, Math.max(Theme.size.codecPortraitSm, stage.width * 0.22)))
            : Math.round(Math.min(Theme.size.codecPortraitSm, Math.max(Theme.size.codecMiniPortrait * 1.8, (stage.width - 2 * Theme.space.gap) * 0.28)))
          readonly property real portraitHeight: Math.round(portraitWidth * 1.25)

          CodecFace {
            Layout.alignment: Qt.AlignTop
            app: root.talk
            images: portraits
            me: Omunculus.me
            who: root.current ? root.current.left : "you"
            portraitWidth: trio.portraitWidth
            portraitHeight: trio.portraitHeight
            active: !!root.current && root.current.activeSide === "left"
            ring: root.channelTone(root.current)
          }

          Rectangle {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.alignment: Qt.AlignTop
            readonly property real panelHeight: Math.round(trio.portraitHeight * 0.78)
            Layout.preferredHeight: panelHeight
            Layout.topMargin: Math.round((trio.portraitHeight - panelHeight) / 2)
            radius: Theme.radius.panel
            color: Theme.rail
            border.width: 1
            border.color: Theme.rim
            clip: true

            ColumnLayout {
              anchors { fill: parent; margins: Theme.space.inset }
              spacing: Theme.space.gap

              RowLayout {
                Layout.fillWidth: true
                spacing: Theme.space.gap
                Label {
                  text: root.current && root.current.kind === "work" ? "WORK RELAY" : "PTT  DIRECT"
                  color: Theme.faint
                  font.bold: true
                  font.pixelSize: Theme.type.header.size
                  font.letterSpacing: Theme.type.section.tracking
                }
                Item { Layout.fillWidth: true }
                Label {
                  text: root.current && root.current.needsYou ? "● NEEDS YOU"
                    : (root.current && root.current.live ? "● LIVE" : "STANDBY")
                  color: root.current && (root.current.needsYou || root.current.live)
                    ? root.channelTone(root.current) : Theme.faint
                  font.bold: true
                  font.pixelSize: Theme.type.header.size
                  font.letterSpacing: Theme.type.meta.tracking
                }
              }

              Label {
                Layout.alignment: Qt.AlignHCenter
                text: root.current ? root.current.frequency : ""
                color: root.channelTone(root.current)
                font.bold: true
                font.pixelSize: Theme.type.codecFreq.size
                font.letterSpacing: Theme.type.codecFreq.tracking
              }

              Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: 0
                radius: Theme.radius.ctrl
                color: Theme.background
                border.width: 1
                border.color: Theme.rim
                clip: true

                EcgTrace {
                  anchors { fill: parent; margins: 1 }
                  active: !!root.current && root.current.live
                  tone: root.channelTone(root.current)
                  backdrop: Theme.background
                }
              }
            }
          }

          CodecFace {
            Layout.alignment: Qt.AlignTop
            app: root.talk
            images: portraits
            me: Omunculus.me
            who: root.current ? root.current.right : ""
            portraitWidth: trio.portraitWidth
            portraitHeight: trio.portraitHeight
            active: !!root.current && root.current.activeSide === "right"
            ring: root.channelTone(root.current)
          }
        }

        // The single-transmission dialogue box, with interactive history stepping
        // and hidden-by-default reply controls.
        Rectangle {
          id: box
          objectName: "codecBox"
          Layout.fillWidth: true
          implicitHeight: boxContent.implicitHeight + Theme.space.inset + Theme.space.inset
          radius: Theme.radius.panel
          color: Theme.surface
          border.width: 1
          border.color: root.current && root.current.needsYou && !root.viewingHistory ? Theme.warning : Theme.rim

          ColumnLayout {
            id: boxContent
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.space.inset }
            spacing: Theme.space.gap

            RowLayout {
              Layout.fillWidth: true
              spacing: Theme.space.tight
              Label {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                elide: Text.ElideRight
                text: root.shownSpeaker.toUpperCase()
                color: root.channelTone(root.current)
                font.bold: true
                font.pixelSize: Theme.type.name.size
                font.letterSpacing: Theme.type.name.tracking
              }
              RowLayout {
                visible: root.totalMessages > 1
                spacing: Theme.space.tight
                IconButton {
                  objectName: "codecPrevMsg"
                  name: "chevron-left"
                  quiet: true
                  implicitWidth: Theme.size.chip
                  implicitHeight: Theme.size.chip
                  size: Theme.type.header.size
                  reason: root.clampedBack < root.totalMessages - 1 ? "" : "oldest transmission"
                  tip: "older transmission  ←"
                  onClicked: if (root.clampedBack < root.totalMessages - 1) root.historyBack = root.clampedBack + 1
                }
                Label {
                  objectName: "codecMsgCounter"
                  text: (root.totalMessages - root.clampedBack) + " / " + root.totalMessages
                  color: root.viewingHistory ? root.channelTone(root.current) : Theme.dim
                  font.pixelSize: Theme.type.stamp.size
                  font.letterSpacing: Theme.type.stamp.tracking
                }
                IconButton {
                  objectName: "codecNextMsg"
                  name: "chevron-right"
                  quiet: true
                  implicitWidth: Theme.size.chip
                  implicitHeight: Theme.size.chip
                  size: Theme.type.header.size
                  reason: root.clampedBack > 0 ? "" : "latest transmission"
                  tip: "newer transmission  →"
                  onClicked: if (root.clampedBack > 0) root.historyBack = root.clampedBack - 1
                }
              }
              Label {
                text: root.shownStamp
                color: Theme.faint
                font.pixelSize: Theme.type.stamp.size
                font.letterSpacing: Theme.type.stamp.tracking
              }
            }

            Flickable {
              id: words
              Layout.fillWidth: true
              Layout.preferredHeight: Math.min(Theme.size.codecMessageMax, Math.max(Theme.size.codecMessageMin, spoken.implicitHeight))
              contentWidth: width
              contentHeight: spoken.implicitHeight
              clip: true
              boundsBehavior: Flickable.StopAtBounds
              flickableDirection: Flickable.VerticalFlick

              ColumnLayout {
                id: spoken
                width: words.width
                spacing: Theme.space.gap
                Prose {
                  Layout.fillWidth: true
                  visible: root.shownText !== ""
                  source: root.talk.inline(root.shownText)
                  color: Theme.foreground
                  font.pixelSize: Theme.type.codecText.size
                  lineHeight: Theme.type.codecText.lineHeight
                  wrapMode: Text.Wrap
                }
                Label {
                  Layout.fillWidth: true
                  visible: root.shownText === ""
                  text: root.current ? "Ready on " + root.current.frequency + ". Press T to write." : ""
                  color: Theme.dim
                  font.pixelSize: Theme.type.codecText.size
                  wrapMode: Text.Wrap
                }
              }
            }

            Rectangle {
              Layout.fillWidth: true
              implicitHeight: 1
              color: Theme.rim
            }

            // Where you answer: the composer once asked for, the answer to a
            // question, the options of a decision, or only the way to write.
            RowLayout {
              Layout.fillWidth: true
              spacing: Theme.space.gap

              ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.alignment: root.writing ? Qt.AlignBottom : Qt.AlignVCenter
                spacing: Theme.space.tight

                Composer {
                  id: codecComposer
                  objectName: "codecComposer"
                  Layout.fillWidth: true
                  visible: root.writing && !root.answering
                  app: root.talk
                  work: root.currentId
                  starting: Omunculus.fresh || (Omunculus.chatKnown && Omunculus.chat.create && root.talk.conversationId === "")
                  workflows: root.talk.setup ? root.talk.setup.workflows || [] : []
                  agents: root.talk.setup ? root.talk.setup.agents || [] : []
                  enabled: Omunculus.canWrite
                  onJobWanted: message => Omunculus.openJobForm(message)
                  onStopRequested: root.talk.stopRun()
                  onSubmitted: {
                    root.writing = false
                    root.historyBack = 0
                  }
                }

                RowLayout {
                  Layout.fillWidth: true
                  visible: root.answering
                  spacing: Theme.space.gap
                  TextBox {
                    id: answerBox
                    objectName: "codecAnswer"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    placeholderText: "type your answer"
                    onAccepted: root.answer()
                  }
                  TraceButton {
                    dense: true
                    role: "progress"
                    filled: answerBox.text.trim() !== ""
                    icon: "enter"
                    text: "ANSWER"
                    reason: answerBox.text.trim() === "" ? "type your answer first" : ""
                    onClicked: root.answer()
                  }
                }

                Flow {
                  Layout.fillWidth: true
                  visible: !root.writing && root.asked !== null
                  spacing: Theme.space.tight
                  Repeater {
                    model: root.asked && root.own ? root.parts.once : []
                    delegate: TraceButton {
                      required property string modelData
                      dense: true
                      role: "progress"
                      filled: modelData === root.parts.primary
                      icon: modelData === "grant" || modelData === "approve" ? "check" : "diamond"
                      text: root.labelOf(modelData)
                      onClicked: root.decide(modelData)
                    }
                  }
                  TraceButton {
                    visible: root.askedKind === "needs-you"
                    dense: true
                    role: "progress"
                    filled: true
                    icon: "enter"
                    text: "ANSWER"
                    onClicked: root.startWriting()
                  }
                  TraceButton {
                    visible: root.asked !== null && root.own === null && root.askedKind !== "needs-you"
                    dense: true
                    role: "progress"
                    icon: "approvals"
                    text: "OPEN IN APPROVALS"
                    onClicked: {
                      Omunculus.pendingApprovalId = root.asked.id
                      Omunculus.navigate("approvals")
                    }
                  }
                  Repeater {
                    model: root.asked && root.own ? root.parts.denies : []
                    delegate: TraceButton {
                      required property string modelData
                      dense: true
                      role: "guarded"
                      icon: "close"
                      text: root.labelOf(modelData)
                      onClicked: root.decide(modelData)
                    }
                  }
                  AlwaysMenu {
                    options: root.asked && root.own ? root.parts.always : []
                    labels: options.map(option => root.labelOf(option))
                    onChosen: option => root.decide(option)
                  }
                }

                Label {
                  Layout.fillWidth: true
                  visible: !root.writing && root.asked === null
                  text: root.totalMessages > 1
                    ? "T to write" + Theme.type.meta.separator + "← → older messages"
                    : "T to write"
                  color: Theme.faint
                  font.pixelSize: Theme.type.log.size
                  elide: Text.ElideRight
                }
              }

              IconButton {
                objectName: "codecWriteButton"
                Layout.alignment: Qt.AlignBottom
                name: "pencil"
                size: Theme.type.input.chevron
                implicitWidth: Theme.size.control
                implicitHeight: Theme.size.control
                highlighted: root.writing
                tip: root.writing ? "close the box" : "write (T)"
                reason: Omunculus.canWrite ? "" : Omunculus.readOnlyReason
                onClicked: {
                  if (root.writing)
                    root.writing = false
                  else
                    root.startWriting()
                }
              }
              IconButton {
                objectName: "codecMicButton"
                Layout.alignment: Qt.AlignBottom
                name: "mic"
                size: Theme.type.input.chevron
                implicitWidth: Theme.size.control
                implicitHeight: Theme.size.control
                tip: "push-to-talk"
                onClicked: Omunculus.client.tell("push-to-talk comes with voice", false)
              }
            }
          }
        }

        // Narrow, the works beside the channel come under it.
        ColumnLayout {
          Layout.fillWidth: true
          visible: !root.wideRail && root.parallel.length > 0
          spacing: Theme.space.tight
          Label {
            text: "PARALLEL WORKS" + Theme.type.meta.separator + root.parallel.length
            color: Theme.faint
            font.bold: true
            font.pixelSize: Theme.type.header.size
            font.letterSpacing: Theme.type.section.tracking
          }
          Repeater {
            model: !root.wideRail ? root.parallel : []
            delegate: CodecTile {
              required property var modelData
              Layout.fillWidth: true
              app: root.talk
              images: portraits
              me: Omunculus.me
              channel: modelData
              tone: root.channelTone(modelData)
              onTuned: Omunculus.tuneCodec(modelData.id)
            }
          }
        }
      }
    }

    Rectangle {
      visible: root.showRail
      Layout.fillHeight: true
      implicitWidth: 1
      color: Theme.rim
    }

    // The works that run beside the channel tuned, shown only when any exist.
    Rectangle {
      objectName: "codecRail"
      visible: root.showRail
      Layout.fillHeight: true
      Layout.preferredWidth: Theme.size.codecRail
      color: Theme.rail

      ColumnLayout {
        anchors { fill: parent; margins: Theme.space.page }
        spacing: Theme.space.gap

        RowLayout {
          objectName: "codecRailHeader"
          Layout.fillWidth: true
          Layout.alignment: Qt.AlignTop
          Label {
            Layout.fillWidth: true
            text: "PARALLEL WORKS"
            color: Theme.faint
            font.bold: true
            font.pixelSize: Theme.type.header.size
            font.letterSpacing: Theme.type.section.tracking
          }
          Label {
            text: root.parallel.length
            color: Theme.dim
            font.pixelSize: Theme.type.header.size
          }
        }
        Rectangle {
          Layout.fillWidth: true
          implicitHeight: 1
          color: Theme.rim
        }
        ScrollPage {
          Layout.fillWidth: true
          Layout.fillHeight: true
          Layout.minimumHeight: 0
          clip: true
          contentWidth: width
          flickableDirection: Flickable.VerticalFlick
          contentHeight: tiles.implicitHeight

          ColumnLayout {
            id: tiles
            width: parent.width
            spacing: Theme.space.gap
            Repeater {
              model: root.showRail ? root.parallel : []
              delegate: CodecTile {
                required property var modelData
                Layout.fillWidth: true
                app: root.talk
                images: portraits
                me: Omunculus.me
                channel: modelData
                tone: root.channelTone(modelData)
                onTuned: Omunculus.tuneCodec(modelData.id)
              }
            }
          }
        }
      }
    }
  }

  Shortcut {
    sequence: "T"
    enabled: root.visible && !root.writing && Typing.idle && Omunculus.canWrite
    onActivated: root.startWriting()
  }
  Shortcut {
    sequence: "Escape"
    enabled: root.visible && root.writing
    onActivated: root.writing = false
  }
  Shortcut {
    sequence: "Left"
    enabled: root.visible && !root.writing && Typing.idle && root.clampedBack < root.totalMessages - 1
    onActivated: root.historyBack = root.clampedBack + 1
  }
  Shortcut {
    sequence: "Right"
    enabled: root.visible && !root.writing && Typing.idle && root.clampedBack > 0
    onActivated: root.historyBack = root.clampedBack - 1
  }
}
