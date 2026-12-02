import QtQuick
import QtQuick.Layouts
import "kit/ui"

// Header is the main area's top, the shell's: the project's name, one line of
// what is happening in it (in the accent while it needs you), the chat on
// screen and the ways to switch or start another (a dropdown once the project
// has more than one writable chat, a plus for a new one), a way back to the
// projects on a phone, the read-only project setup (on a phone, whose sidebar
// is the first screen) and the toggles that open the right panel on its tabs,
// each closing it again when its tab is the one open. EXCHANGES turns the
// thread's internal agent requests on and off.
GridLayout {
  id: head

  columns: Omunculus.phone ? 1 : 2
  columnSpacing: Theme.space.gap
  rowSpacing: Theme.space.tight

  RowLayout {
    Layout.fillWidth: true
    spacing: Theme.space.tight

    IconButton {
      visible: Omunculus.phone
      name: "chevron-left"
      tip: "back to the projects"
      onClicked: Omunculus.leave()
    }
    ColumnLayout {
      Layout.fillWidth: true
      Layout.minimumWidth: 0
      spacing: Theme.space.row
      Label {
        Layout.fillWidth: true
        text: Omunculus.project
        font.bold: true
        font.pixelSize: Theme.type.body.size
        elide: Text.ElideRight
      }
      Label {
        Layout.fillWidth: true
        text: Omunculus.current ? Omunculus.current.line : ""
        color: Omunculus.current && Omunculus.current.group === "needs-you" ? Theme.primary : Theme.dim
        font.pixelSize: Theme.type.log.size
        elide: Text.ElideRight
      }
    }
    // The chats of the project, once it has more than one: the primary shows
    // when the project opens, the others only when picked.
    Dropdown {
      visible: Omunculus.chats.length > 1
      options: Omunculus.chats.map(each => each.id)
      current: Omunculus.conversationId
      label: Omunculus.chatLabel
      describe: id => Omunculus.chatName(id)
      onPicked: id => Omunculus.switchChat(id)
    }
    IconButton {
      name: "plus"
      tip: "start another chat in this project"
      reason: !Omunculus.chatKnown ? "reading the project's chats"
        : !Omunculus.canWrite ? Omunculus.readOnlyReason : ""
      onClicked: Omunculus.startChat()
    }
    IconButton {
      visible: Omunculus.phone
      name: "info"
      tip: "project setup, read-only"
      onClicked: Omunculus.openSettings()
    }
  }

  RowLayout {
    spacing: Theme.space.tight
    Chip {
      text: "EXCHANGES"
      checked: Omunculus.showExchanges
      accent: Theme.foreground
      tip: "show the requests the project's agents make to each other"
      onClicked: Omunculus.showExchanges = !Omunculus.showExchanges
    }
    PanelTabs {}
  }
}
