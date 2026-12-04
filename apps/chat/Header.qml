import QtQuick
import QtQuick.Layouts
import "kit/ui"

// Header is the main area's single-row top bar.
// On desktop: project name, optional chat switcher, new-chat plus, compact
// status text, tonal view tabs (CHAT · TREE · FILES · COST · JOBS) and the
// EXCHANGES toggle.
// On a phone: clean single-row header with back chevron, project name + live
// mark, chat dropdown (when >1 chat) and read-only project setup info button;
// view navigation lives in the thumb-friendly PhoneNav bottom bar.
RowLayout {
  id: head

  spacing: Theme.space.gap

  IconButton {
    visible: Omunculus.phone
    name: "chevron-left"
    quiet: true
    tip: "back to the projects"
    onClicked: Omunculus.leave()
  }

  RowLayout {
    Layout.fillWidth: true
    Layout.minimumWidth: 0
    spacing: Theme.space.tight

    Label {
      text: Omunculus.project
      font.bold: true
      font.pixelSize: Theme.type.cardBody.size
      elide: Text.ElideRight
      Layout.maximumWidth: Omunculus.phone ? head.width * 0.48 : head.width * 0.28
    }

    ProjectMark {
      visible: Omunculus.phone && Omunculus.current !== null && Omunculus.current.mark !== ""
      Layout.preferredWidth: Theme.size.mark
      Layout.preferredHeight: Theme.size.mark
      kind: Omunculus.current ? Omunculus.current.mark : ""
    }

    Label {
      visible: !Omunculus.phone && Omunculus.chats.length > 1
      text: "/"
      color: Theme.faint
      font.pixelSize: Theme.type.body.size
    }

    Dropdown {
      visible: Omunculus.chats.length > 1
      options: Omunculus.chats.map(each => each.id)
      current: Omunculus.conversationId
      label: Omunculus.chatLabel
      describe: id => Omunculus.chatName(id)
      onPicked: id => Omunculus.switchChat(id)
    }

    IconButton {
      visible: !Omunculus.phone
      name: "plus"
      quiet: true
      tip: "start another chat in this project"
      reason: !Omunculus.chatKnown ? "reading the project's chats"
        : !Omunculus.canWrite ? Omunculus.readOnlyReason : ""
      onClicked: Omunculus.startChat()
    }

    Label {
      visible: !Omunculus.phone && Omunculus.current !== null && Omunculus.current.line !== ""
      Layout.fillWidth: true
      Layout.minimumWidth: 0
      text: Theme.type.meta.separator + (Omunculus.current ? Omunculus.current.line : "")
      color: Omunculus.current && Omunculus.current.group === "needs-you" ? Theme.primary : Theme.dim
      font.pixelSize: Theme.type.log.size
      elide: Text.ElideRight
    }

    Item {
      visible: Omunculus.phone || Omunculus.current === null || Omunculus.current.line === ""
      Layout.fillWidth: true
    }

    IconButton {
      visible: Omunculus.phone
      name: "info"
      quiet: true
      tip: "project setup, read-only"
      onClicked: Omunculus.openSettings()
    }
  }

  RowLayout {
    visible: !Omunculus.phone
    spacing: Theme.space.gap

    PanelTabs {}

    Rectangle {
      Layout.preferredWidth: 1
      Layout.preferredHeight: Theme.size.mark
      color: Theme.line
    }

    Chip {
      tonal: true
      text: "EXCHANGES"
      swatch: Omunculus.showExchanges ? Theme.primary : Theme.faint
      checked: Omunculus.showExchanges
      alert: Omunculus.showExchanges
      tip: "show the requests the project's agents make to each other"
      onClicked: Omunculus.showExchanges = !Omunculus.showExchanges
    }
  }
}
