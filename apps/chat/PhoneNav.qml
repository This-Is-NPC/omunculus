pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "kit/client/Requests.js" as Requests
import "kit/ui"

// PhoneNav is the thumb-friendly Obsidian bottom dock on phones (< 700 px):
// CHAT, APPROVALS (with live pending badge), ARTIFACTS, TREE, and MORE.
Rectangle {
  id: nav
  objectName: "phoneNav"

  readonly property var items: [
    { key: "", label: "CHAT", icon: "quote" },
    { key: "approvals", label: "APPROVALS", icon: "approvals" },
    { key: "files", label: "ARTIFACTS", icon: "artifacts" },
    { key: "tree", label: "TREE", icon: "git-branch" },
    { key: "more", label: "MORE", icon: "more" }
  ]

  readonly property string currentSection: Omunculus.activeSection || "chat"

  // Pending approvals waiting on the user across the project (falling back to talk.pending).
  readonly property int pendingApprovals: {
    const reqs = Array.isArray(Omunculus.projectRequests) ? Omunculus.projectRequests : []
    const waiting = reqs.filter(r => Requests.pending(r) && Requests.forYou(r, Omunculus.me)).length
    return Math.max(waiting, Omunculus.talk ? (Omunculus.talk.pending || 0) : 0)
  }

  function isActive(key) {
    if (key === "more")
      return Omunculus.panelTab === "more"
        || Omunculus.panelTab === "cost"
        || Omunculus.panelTab === "jobs"
        || currentSection === "analytics"
        || currentSection === "settings"
        || currentSection === "jobs"
        || currentSection === "conflicts"
    if (key === "approvals")
      return Omunculus.panelTab === "" && currentSection === "approvals"
    if (key === "files")
      return Omunculus.panelTab === "files" || (Omunculus.panelTab === "" && currentSection === "artifacts")
    if (key === "tree")
      return Omunculus.panelTab === "tree"
    return Omunculus.panelTab === "" && currentSection === "chat"
  }

  function dotTone(key) {
    if (key === "tree" && Omunculus.tree.working.length > 0)
      return Theme.secondary
    if (key === "" && Omunculus.current && Omunculus.current.group === "needs-you")
      return Theme.primary
    return "transparent"
  }

  function activate(key) {
    if (key === "") {
      if (typeof Omunculus.navigate === "function")
        Omunculus.navigate("chat")
      Omunculus.openPanel("")
    } else if (key === "approvals") {
      if (typeof Omunculus.navigate === "function") {
        Omunculus.navigate("approvals")
        Omunculus.closePanel()
      } else {
        Omunculus.closePanel()
      }
    } else if (key === "files") {
      if (typeof Omunculus.navigate === "function") {
        Omunculus.navigate("artifacts")
        Omunculus.closePanel()
      } else {
        Omunculus.openPanel("files")
      }
    } else if (key === "tree") {
      if (typeof Omunculus.navigate === "function")
        Omunculus.navigate("chat")
      Omunculus.openPanel("tree")
    } else {
      Omunculus.openPanel(key)
    }
  }

  implicitHeight: Theme.size.dock
  clip: true
  color: Theme.rail

  Rectangle {
    anchors { left: parent.left; right: parent.right; top: parent.top }
    height: 1
    color: Theme.rim
  }

  RowLayout {
    anchors {
      fill: parent
      topMargin: Theme.space.tight
      bottomMargin: Theme.space.tight
      leftMargin: Theme.space.tight
      rightMargin: Theme.space.tight
    }
    spacing: Theme.space.row

    Repeater {
      model: nav.items
      delegate: Item {
        id: tab
        required property var modelData
        readonly property bool active: nav.isActive(modelData.key)
        readonly property color badge: nav.dotTone(modelData.key)
        readonly property bool showApprovalsCount: modelData.key === "approvals" && nav.pendingApprovals > 0

        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumWidth: 0

        Rectangle {
          anchors {
            fill: parent
            topMargin: Theme.space.row
            bottomMargin: Theme.space.row
            leftMargin: Theme.space.row
            rightMargin: Theme.space.row
          }
          radius: Theme.radius.ctrl
          color: tab.active ? Theme.active : (area.containsMouse ? Theme.surface : "transparent")
          border.color: tab.active ? Theme.rim : "transparent"
          border.width: 1
          Behavior on color { ColorAnimation { duration: Theme.reducedMotion ? 0 : 120 } }
        }

        ColumnLayout {
          anchors {
            left: parent.left
            right: parent.right
            verticalCenter: parent.verticalCenter
            leftMargin: Theme.space.line
            rightMargin: Theme.space.line
          }
          spacing: Theme.space.line

          Item {
            Layout.alignment: Qt.AlignHCenter
            implicitWidth: Theme.size.avatarSm
            implicitHeight: Theme.size.mark

            Icon {
              anchors.centerIn: parent
              name: tab.modelData.icon
              size: Theme.type.cardBody.size
              color: tab.active ? Theme.primary : (tab.showApprovalsCount ? Theme.primary : Theme.dim)
            }

            // Live numeric pending badge on Approvals
            Rectangle {
              visible: tab.showApprovalsCount
              anchors { top: parent.top; right: parent.right; topMargin: -Theme.space.line; rightMargin: -Theme.space.gap }
              implicitWidth: Math.max(Theme.size.mark, countLbl.implicitWidth + Theme.space.tight)
              implicitHeight: Theme.size.mark
              radius: Theme.radius.tag
              color: Theme.primary

              Label {
                id: countLbl
                anchors.centerIn: parent
                text: nav.pendingApprovals > 99 ? "99+" : String(nav.pendingApprovals)
                color: Theme.badgeForeground
                font.bold: true
                font.pixelSize: Theme.type.stamp.size
              }
            }

            // Activity dot for Tree / Chat
            Dot {
              visible: !tab.showApprovalsCount && tab.badge.a > 0 && !tab.active
              anchors { top: parent.top; right: parent.right }
              size: Theme.size.dot
              tone: tab.badge
            }
          }

          Label {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            horizontalAlignment: Text.AlignHCenter
            text: tab.modelData.label
            color: tab.active ? Theme.foreground : Theme.dim
            font.bold: tab.active
            font.pixelSize: Theme.type.header.size
            font.letterSpacing: nav.width < 420 ? 0.5 : Theme.type.header.tracking
            elide: Text.ElideRight
          }
        }

        MouseArea {
          id: area
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: nav.activate(tab.modelData.key)
        }
      }
    }
  }
}
