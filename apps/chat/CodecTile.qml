import QtQuick
import QtQuick.Layouts
import "kit/ui"

// CodecTile is a channel that runs beside the one tuned: its two ends small
// with a signal between them, who they are and the work's name under. A
// channel that waits on you has the warning hairline. Pressing it tunes it.
Rectangle {
  id: tile

  required property var app
  required property var images
  // A channel as Codec.channels gives it, and its tone.
  required property var channel
  required property color tone
  property var me: null

  signal tuned()

  readonly property bool hovered: pointer.containsMouse

  implicitHeight: Theme.size.codecTileHeight
  radius: Theme.radius.card
  color: Theme.surface
  border.width: 1
  border.color: channel.needsYou ? Theme.warning : hovered ? Theme.rimStrong : Theme.rim
  activeFocusOnTab: true
  Accessible.role: Accessible.Button
  Accessible.name: channel.pairLabel + ", " + channel.slug
  Keys.onReturnPressed: tile.tuned()
  Keys.onSpacePressed: tile.tuned()

  ColumnLayout {
    anchors { fill: parent; margins: Theme.space.gap }
    spacing: Theme.space.tight

    RowLayout {
      Layout.fillWidth: true
      Layout.fillHeight: true
      spacing: Theme.space.gap

      CodecFace {
        Layout.alignment: Qt.AlignVCenter
        app: tile.app
        images: tile.images
        me: tile.me
        who: tile.channel.left
        side: Theme.size.codecMiniPortrait
        active: tile.channel.activeSide === "left"
        ring: tile.tone
        named: false
      }
      Rectangle {
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignVCenter
        Layout.preferredHeight: Theme.size.codecMiniWave
        radius: Theme.radius.ctrl
        color: Theme.background
        border.width: 1
        border.color: Theme.rim
        clip: true
        EcgTrace {
          anchors { fill: parent; margins: 1 }
          active: tile.channel.live
          tone: tile.tone
          backdrop: Theme.background
        }
      }
      CodecFace {
        Layout.alignment: Qt.AlignVCenter
        app: tile.app
        images: tile.images
        me: tile.me
        who: tile.channel.right
        side: Theme.size.codecMiniPortrait
        active: tile.channel.activeSide === "right"
        ring: tile.tone
        named: false
      }
    }

    RowLayout {
      Layout.fillWidth: true
      spacing: Theme.space.gap
      Label {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        elide: Text.ElideRight
        text: tile.channel.pairLabel
        color: tile.channel.needsYou ? Theme.warning : Theme.foreground
        font.pixelSize: Theme.type.log.size
      }
      Label {
        text: tile.channel.slug
        color: Theme.faint
        font.pixelSize: Theme.type.header.size
      }
    }
  }

  MouseArea {
    id: pointer
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    onClicked: tile.tuned()
  }

  FocusRing {}
}
