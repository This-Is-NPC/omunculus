import QtQuick
import QtQuick.Controls.Basic as C

// ModalDialog is the frame every dialog shares: centred in the window
// wherever it is declared, at most `maxWidth` wide and short of the window's
// edges by 24 px (8 on a window under 480 px), over a dimmed window,
// fading and settling in. Its top edge stays where it opened while it grows or
// shrinks, unless it would leave the window. It takes the keyboard — Esc
// closes it — and gives it back to what had it.
C.Popup {
  id: modal
  property int maxWidth: Theme.size.modalWidth
  property color edge: Theme.rimStrong

  // Where the top edge opened, or -1 before it opens.
  property real openedTop: -1

  parent: C.Overlay.overlay
  x: Math.round((parent.width - width) / 2)
  y: Math.round(Math.max(24, Math.min(openedTop < 0 ? (parent.height - height) / 2 : openedTop, parent.height - height - 24)))
  width: Math.min(parent.width - (parent.width < 480 ? 16 : 48), maxWidth)
  onAboutToShow: openedTop = -1
  onOpened: openedTop = y
  // A hint under a pointer that did not move must not come back: now, and once
  // the pointer's hover is delivered again.
  onClosed: { Theme.hintsDismissed(); quiet.restart() }
  Timer { id: quiet; interval: 250; onTriggered: Theme.hintsDismissed() }
  modal: true
  focus: true
  FocusKeeper { popup: modal }
  padding: 0
  background: Rectangle { radius: Theme.radius.panel; color: Theme.elevated; border.color: modal.edge }
  C.Overlay.modal: Rectangle { color: Qt.alpha(Theme.background, 0.75) }
  enter: Transition {
    NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Theme.reducedMotion ? 0 : 140 }
    NumberAnimation { property: "scale"; from: 0.97; to: 1; duration: Theme.reducedMotion ? 0 : 140; easing.type: Easing.OutCubic }
  }
  exit: Transition {
    NumberAnimation { property: "opacity"; to: 0; duration: Theme.reducedMotion ? 0 : 100 }
  }
}
