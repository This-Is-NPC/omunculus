import QtQuick
import "kit/views"

// PanelCost is the COST tab: what the chat used and cost, by work and by agent.
CostView {
  app: Omunculus.talk
  onLeave: Omunculus.closePanel()
}
