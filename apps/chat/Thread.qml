import QtQuick
import QtQuick.Layouts
import "kit/client/Tree.js" as Tree
import "kit/client/ThreadRows.js" as ThreadRows
import "kit/ui"
import "kit/views"

// Thread is the main area: the chat of the project picked, or — when a work
// of this chat is in focus — the dedicated Work Item View (WorkItemHeader +
// scoped execution timeline + in-place iteration composer).
Item {
  id: root

  // The widest the text of the thread runs.
  readonly property int column: 680
  readonly property var talk: Omunculus.talk
  readonly property real margin: Omunculus.phone ? Theme.space.gap : Theme.space.page
  // The project has no chat yet: one field starts it.
  readonly property bool starting: Omunculus.chatKnown && Omunculus.chat.create && talk.conversationId === ""
  readonly property bool open: talk.conversationId !== ""
  // The work in focus, whether the chat holds it (else it is only looked at,
  // in the panel), and what the bar calls it.
  readonly property string focused: Omunculus.focusId
  readonly property bool inChat: focused !== "" && talk.work(focused) !== null
  readonly property string focusTitle: inChat ? talk.titleOf(focused)
    : ThreadRows.titleIn(Omunculus.tree, focused) || "the work"
  // Whether the work in focus is in the tree's groups, as Tree.focus finds it.
  readonly property bool known: Tree.focus(Omunculus.tree, focused) !== null

  anchors.fill: parent

  // Another project, or another conversation: what the thread held goes.
  Connections {
    target: Omunculus
    function onProjectChanged() { list.forget() }
  }
  Connections {
    target: root.talk
    function onConversationIdChanged() { list.forget() }
  }

  Item {
    id: body
    anchors { top: parent.top; bottom: parent.bottom; horizontalCenter: parent.horizontalCenter }
    width: Math.min(root.width - 2 * root.margin, root.column)
    clip: true

    // The project has no chat: calm prompt and one field that starts it.
    ScrollPage {
      id: startScroll
      visible: root.starting
      anchors.fill: parent
      clip: true
      contentWidth: width
      flickableDirection: Flickable.VerticalFlick
      contentHeight: Math.max(height, startCol.implicitHeight + Theme.space.page * 2)

      ColumnLayout {
        id: startCol
        x: 0
        y: Math.max(Theme.space.page, (startScroll.height - startCol.implicitHeight) / 2)
        width: startScroll.width
        spacing: Theme.space.gap

        RowLayout {
          Layout.fillWidth: true
          spacing: Theme.space.tight
          Dot {
            size: Theme.space.tight
            tone: root.talk.toneOf(root.talk.startAgent || root.talk.agent)
          }
          Label {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            elide: Text.ElideRight
            text: (root.talk.startAgent || root.talk.agent || "CONCIERGE").toUpperCase() + Theme.type.meta.separator + "L0" + Theme.type.meta.separator + "READY"
            color: Theme.faint
            font.bold: true
            font.pixelSize: Theme.type.header.size
            font.letterSpacing: Theme.type.section.tracking
          }
        }
        Label {
          Layout.fillWidth: true
          Layout.minimumWidth: 0
          wrapMode: Text.WordWrap
          text: "What does " + Omunculus.project + " need?"
          font.pixelSize: Theme.type.cardBody.size
          font.bold: true
        }
        Label {
          Layout.fillWidth: true
          Layout.minimumWidth: 0
          visible: !Omunculus.canWrite
          wrapMode: Text.WordWrap
          text: Omunculus.readOnlyReason
          color: Theme.dim
          font.pixelSize: Theme.type.log.size
        }
        Composer {
          objectName: "startComposer"
          Layout.fillWidth: true
          app: root.talk
          starting: true
          enabled: Omunculus.canWrite
          onJobWanted: message => Omunculus.openJobForm(message)
        }
        Label {
          Layout.fillWidth: true
          Layout.minimumWidth: 0
          visible: Omunculus.canWrite
          wrapMode: Text.WordWrap
          text: "Starts the primary chat" + Theme.type.meta.separator + "type /job to schedule work"
          color: Theme.faint
          font.pixelSize: Theme.type.log.size
        }
      }
    }

    Label {
      visible: !root.starting && !root.open
      anchors.centerIn: parent
      width: parent.width
      horizontalAlignment: Text.AlignHCenter
      wrapMode: Text.WordWrap
      text: Omunculus.chatKnown ? "Opening the chat" : "Reading the project's chats"
      color: Theme.dim
      font.pixelSize: Theme.type.log.size
    }

    ColumnLayout {
      visible: root.open
      anchors.fill: parent
      spacing: Theme.space.gap

      // Dedicated Work Item View header when a work of this chat is in focus
      WorkItemHeader {
        Layout.fillWidth: true
        Layout.topMargin: Theme.space.gap
        visible: root.inChat
        talk: root.talk
        workId: root.inChat ? root.focused : ""
        onBackToChat: Omunculus.clearFocusWork()
        onPickWork: id => Omunculus.openWorkView(id)
      }

      // With a work in focus, the thread is that work's lines alone; the
      // composer under it names the work and leads back to the whole chat.
      ThreadView {
        id: list
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: 0
        Layout.preferredHeight: 0
        // A work of another conversation is only looked at: the chat holds none of its lines.
        visible: root.focused === "" || root.inChat
        app: root.talk
        me: Omunculus.me
        startedAt: Omunculus.chatStartedAt
        scope: root.inChat ? root.focused : ""
        lightRounds: true
        days: true
        inPlace: true
        exchange: exchangeRow
        showExchanges: Omunculus.showExchanges
        emptyText: root.talk.loaded ? "" : "Reading the conversation"
        onOpenWork: work => Omunculus.focusWork(work)
      }
      Label {
        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: !list.visible
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        wrapMode: Text.WordWrap
        text: !root.talk.loaded ? "" : root.known ? "This work is in another conversation of the project; its lines are in the panel." : "This work is not in the chat."
        color: Theme.dim
        font.pixelSize: Theme.type.log.size
      }

      Label {
        Layout.fillWidth: true
        visible: !Omunculus.canWrite
        wrapMode: Text.WordWrap
        text: Omunculus.readOnlyReason
        color: Theme.dim
        font.pixelSize: Theme.type.log.size
      }
      Composer {
        objectName: "chatComposer"
        Layout.fillWidth: true
        Layout.preferredHeight: implicitHeight
        Layout.minimumHeight: implicitHeight
        Layout.bottomMargin: Theme.space.gap
        app: root.talk
        work: Omunculus.sendWork
        focusTitle: root.focusTitle
        enabled: Omunculus.canWrite
        onFocusRestore: Omunculus.clearFocusWork()
        onJobWanted: message => Omunculus.openJobForm(message)
      }
    }
  }

  // An exchange between agents, where it was asked: the kit's request view,
  // drawn as history, folded to one line until chosen. The row's key and stamp
  // reach it through the cell the thread fills.
  Component {
    id: exchangeRow
    Item {
      id: exchangeCell
      property string key
      property string stamp
      implicitHeight: card.implicitHeight
      width: parent ? parent.width : 0
      RequestDecision {
        id: card
        width: exchangeCell.width
        app: root.talk
        key: exchangeCell.key
        stamp: exchangeCell.stamp
        collapsible: true
      }
    }
  }
}
