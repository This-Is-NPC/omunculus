import QtQuick
import QtQuick.Layouts
import "kit/ui"

// Account is who the person is and whether the server answers: their initial
// in a ring, and, unless `compact`, their name, the state of the connection
// and a mark that is filled while it holds.
RowLayout {
  id: account

  property bool compact: false
  readonly property string name: Omunculus.me ? String(Omunculus.me.subject) : ""

  spacing: Theme.space.gap

  Rectangle {
    Layout.preferredWidth: Theme.size.controlDense
    Layout.preferredHeight: Theme.size.controlDense
    radius: Theme.size.controlDense / 2
    color: "transparent"
    border.width: 1
    border.color: Omunculus.connected ? Theme.dim : Theme.rim
    Label {
      anchors.centerIn: parent
      text: account.name.charAt(0).toLowerCase()
      color: Theme.foreground
      font.bold: true
      font.pixelSize: Theme.type.log.size
    }
  }
  ColumnLayout {
    visible: !account.compact
    Layout.fillWidth: true
    Layout.minimumWidth: 0
    spacing: Theme.space.row
    Label {
      Layout.fillWidth: true
      text: account.name
      font.bold: true
      font.pixelSize: Theme.type.body.size
      elide: Text.ElideRight
    }
    Label {
      Layout.fillWidth: true
      text: Omunculus.connected ? "connected" : "server not reachable"
      color: Theme.dim
      font.pixelSize: Theme.type.meta.size
      elide: Text.ElideRight
    }
  }
  Dot {
    visible: !account.compact
    filled: Omunculus.connected
    size: Theme.size.dot
    tone: Omunculus.connected ? Theme.success : (Omunculus.client && Omunculus.client.unreachable ? Theme.error : Theme.dim)
  }
}
