import QtQuick
import QtQuick.Layouts
import "kit/ui"

// Header is the Obsidian single-row top bar (`Theme.size.topbar`).
// In Project Chat: project title, optional chat switcher, new-chat plus,
// compact status text, tonal view tabs, EXCHANGES toggle, and Ctrl+K chip.
// In Workspace sections: section icon + title, active project pill, and Ctrl+K.
Rectangle {
  id: head
  objectName: "chatHeader"

  readonly property bool inChat: Omunculus.activeSection === "chat"
  readonly property var sectionMeta: ({
    chat: { title: Omunculus.project || "Project Chat", icon: "send" },
    approvals: { title: "Approvals Queue", icon: "approvals" },
    artifacts: { title: "Artifacts", icon: "artifacts" },
    jobs: { title: "Scheduled Jobs", icon: "jobs" },
    analytics: { title: "Analytics", icon: "analytics" },
    settings: { title: "Settings", icon: "settings" },
    conflicts: { title: "Conflict Resolver", icon: "conflict" }
  })
  readonly property var activeMeta: sectionMeta[Omunculus.activeSection] || sectionMeta.chat
  readonly property bool compactBar: head.width < 720
  readonly property bool compactPalette: head.width < 760
  readonly property bool compactExchanges: head.width < 680

  implicitHeight: Theme.size.topbar
  clip: true
  color: Theme.canvas

  RowLayout {
    anchors {
      fill: parent
      leftMargin: Omunculus.phone ? Theme.space.gap : (head.compactBar ? Theme.space.inset : Theme.space.page)
      rightMargin: Omunculus.phone ? Theme.space.gap : (head.compactBar ? Theme.space.inset : Theme.space.page)
    }
    spacing: head.compactBar ? Theme.space.tight : Theme.space.gap

    IconButton {
      visible: Omunculus.phone
      name: "chevron-left"
      quiet: true
      tip: head.inChat ? "back to the projects" : "back to chat"
      onClicked: Omunculus.leave()
    }

    RowLayout {
      Layout.fillWidth: true
      Layout.minimumWidth: 0
      spacing: Theme.space.tight

      Icon {
        visible: !head.inChat
        name: head.activeMeta.icon
        size: Theme.type.input.chevron
        color: Theme.primary
      }

      Label {
        text: head.inChat ? Omunculus.project : head.activeMeta.title
        font.bold: true
        font.pixelSize: Theme.type.cardBody.size
        elide: Text.ElideRight
        Layout.fillWidth: Omunculus.phone
        Layout.minimumWidth: 0
        Layout.maximumWidth: Omunculus.phone ? head.width : head.width * 0.28
      }

      ProjectMark {
        visible: head.inChat && Omunculus.phone && Omunculus.current !== null && Omunculus.current.mark !== ""
        Layout.preferredWidth: Theme.size.mark
        Layout.preferredHeight: Theme.size.mark
        kind: Omunculus.current ? Omunculus.current.mark : ""
      }

      Label {
        visible: head.inChat && !Omunculus.phone && Omunculus.chats.length > 1
        text: "/"
        color: Theme.faint
        font.pixelSize: Theme.type.body.size
      }

      Dropdown {
        visible: head.inChat && Omunculus.chats.length > 1
        compact: true
        options: Omunculus.chats.map(each => each.id)
        current: Omunculus.conversationId
        label: Omunculus.chatLabel
        describe: id => Omunculus.chatName(id)
        onPicked: id => Omunculus.switchChat(id)
      }

      IconButton {
        visible: head.inChat && !Omunculus.phone
        name: "plus"
        quiet: true
        tip: "start another chat in this project"
        reason: !Omunculus.chatKnown ? "reading the project's chats"
          : !Omunculus.canWrite ? Omunculus.readOnlyReason : ""
        onClicked: Omunculus.startChat()
      }

      Chip {
        visible: !head.inChat && !Omunculus.phone && Omunculus.project !== ""
        tonal: true
        icon: "folder"
        text: Omunculus.project
        maximumWidth: Math.min(180, head.width * 0.25)
        Layout.maximumWidth: Math.min(180, head.width * 0.25)
        tip: "return to " + Omunculus.project + " chat"
        onClicked: Omunculus.navigate("chat")
      }

      Label {
        visible: head.inChat && !Omunculus.phone && Omunculus.current !== null && Omunculus.current.line !== ""
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        text: Theme.type.meta.separator + (Omunculus.current ? Omunculus.current.line : "")
        color: Omunculus.current && Omunculus.current.group === "needs-you" ? Theme.primary : Theme.dim
        font.pixelSize: Theme.type.log.size
        elide: Text.ElideRight
      }

      Item {
        visible: !Omunculus.phone && (!head.inChat || Omunculus.current === null || Omunculus.current.line === "")
        Layout.fillWidth: true
      }

      IconButton {
        visible: head.inChat && Omunculus.phone && Omunculus.project !== ""
        name: "radio"
        quiet: true
        highlighted: Omunculus.codecMode
        tip: "show the conversation as the Codec"
        onClicked: Omunculus.toggleCodec()
      }

      IconButton {
        visible: head.inChat && Omunculus.phone
        name: "info"
        quiet: true
        tip: "project setup, read-only"
        onClicked: Omunculus.openSettings()
      }
    }

    RowLayout {
      visible: !Omunculus.phone
      spacing: head.compactBar ? Theme.space.tight : Theme.space.gap

      PanelTabs {
        visible: head.inChat && Omunculus.project !== ""
      }

      Rectangle {
        visible: head.inChat && Omunculus.project !== ""
        Layout.preferredWidth: 1
        Layout.preferredHeight: Theme.size.mark
        color: Theme.rim
      }

      Chip {
        visible: head.inChat && Omunculus.project !== "" && !head.compactExchanges && !Omunculus.codecMode
        tonal: true
        text: "EXCHANGES"
        swatch: Omunculus.showExchanges ? Theme.primary : Theme.faint
        checked: Omunculus.showExchanges
        alert: Omunculus.showExchanges
        tip: "show the requests the project's agents make to each other"
        onClicked: Omunculus.showExchanges = !Omunculus.showExchanges
      }

      Chip {
        objectName: "codecToggle"
        visible: head.inChat && Omunculus.project !== ""
        tonal: true
        text: "CODEC"
        swatch: Omunculus.codecMode ? Theme.primary : Theme.faint
        checked: Omunculus.codecMode
        alert: Omunculus.codecMode
        tip: "show the conversation as the Codec"
        onClicked: Omunculus.toggleCodec()
      }

      // Ctrl+K quick-jump hint chip (zero magnifying glass).
      Rectangle {
        id: paletteChip
        implicitWidth: paletteRow.implicitWidth + Theme.space.inset
        implicitHeight: Theme.size.chip
        radius: Theme.radius.ctrl
        color: paletteArea.containsMouse ? Theme.elevated : Theme.surface
        border.color: paletteArea.containsMouse ? Theme.rimStrong : Theme.rim
        border.width: 1
        activeFocusOnTab: true
        Keys.onReturnPressed: Omunculus.requestPalette()
        Keys.onSpacePressed: Omunculus.requestPalette()

        Behavior on color { ColorAnimation { duration: Theme.reducedMotion ? 0 : 100 } }

        Row {
          id: paletteRow
          anchors.centerIn: parent
          spacing: Theme.space.tight

          Label {
            anchors.verticalCenter: parent.verticalCenter
            text: "Ctrl+K"
            color: paletteArea.containsMouse ? Theme.foreground : Theme.dim
            font.pixelSize: Theme.type.header.size
            font.bold: true
          }
        }

        FocusRing {}

        MouseArea {
          id: paletteArea
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: Omunculus.requestPalette()
        }

        Hint {
          active: paletteArea.containsMouse
          text: "open command palette  ctrl+k"
        }
      }
    }
  }
}
