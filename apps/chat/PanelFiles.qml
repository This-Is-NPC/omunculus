import QtQuick
import "kit/views"

// PanelFiles is the FILES tab: the chat's artifacts, by work or by name, each
// file opened with its preview by the kit's view.
ArtifactsView {
  app: Omunculus.talk
  // Set once `app` is, so the view reads the files then.
  Component.onCompleted: shown = true
  onLeave: Omunculus.closePanel()
}
