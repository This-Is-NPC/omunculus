import QtQuick
import "kit/views"

// TimelineView is the console's chat: ThreadView, the kit's chat of a
// conversation, on the console's conversation (`Omunculus.talk`). The console
// opens a work as a scope of its own (`scope`, `openWork`), and draws a
// request between agents as a TeamRow, which a scope may decide.
ThreadView {
  id: view

  app: Omunculus.talk
  me: Omunculus.me
  startedAt: Omunculus.conversation ? Omunculus.conversation.created_at : ""
  // In the chat it is history; a scope may decide it.
  exchange: Component { TeamRow { decidable: !view.dialogue } }

  // Reset delegates, scroll state, and folds when switching project or conversation.
  Connections {
    target: Omunculus
    function onProjectChanged() { view.forget() }
  }
  Connections {
    target: Omunculus.talk
    function onConversationIdChanged() { view.forget() }
    function onReplayed() { view.refresh() }
  }
}
