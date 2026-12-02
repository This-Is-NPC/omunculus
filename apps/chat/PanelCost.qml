import QtQuick
import "kit/views"

// PanelCost is the COST tab: what the project used and cost across every
// readable conversation, by work and by agent.
CostView {
  app: Omunculus.talk
  scope: "project"
  spend: Omunculus.projectSpend
  progress: Omunculus.projectProgress
  onLeave: Omunculus.closePanel()
}
