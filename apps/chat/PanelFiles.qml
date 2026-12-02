import QtQuick
import "kit/views"

// PanelFiles is the FILES tab: the project's artifacts across every readable
// conversation, by work or by name; a file opens in the conversation it is of.
ArtifactsView {
  app: Omunculus.talk
  scope: "project"
  progress: Omunculus.projectProgress
  // Set once `app` is, so the view reads the files then.
  Component.onCompleted: shown = true
  onLeave: Omunculus.closePanel()
}
