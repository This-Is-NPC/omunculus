import QtQuick
import QtQuick.Layouts

// BranchFlowStrip renders a branch transition `[git-branch source] → [target]`
// with optional trailing metadata (`rightText`) or a status pill (`badgeText`,
// `badgeTone`), in regular or `compact` density.
Rectangle {
  id: strip

  property string source: ""
  property string target: ""
  property string rightText: ""
  property string badgeText: ""
  property color badgeTone: Theme.primary
  property bool compact: false
  property string icon: "git-branch"
  property color accent: Theme.primary

  readonly property int horizontalInset: compact ? Theme.space.gap : Theme.space.inset
  readonly property int pillHeight: compact ? Theme.size.mark + Theme.space.line : Theme.size.chip

  implicitWidth: content.implicitWidth + horizontalInset * 2
  implicitHeight: compact ? Theme.size.controlDense : Theme.size.strip
  radius: compact ? Theme.radius.tag : Theme.radius.ctrl
  color: Theme.surface
  border.color: Theme.rim
  border.width: 1

  Accessible.role: Accessible.StaticText
  Accessible.name: [source, target ? "to " + target : "", badgeText, rightText].filter(Boolean).join(" ")

  RowLayout {
    id: content
    anchors {
      fill: parent
      leftMargin: strip.horizontalInset
      rightMargin: strip.horizontalInset
    }
    spacing: strip.compact ? Theme.space.tight : Theme.space.gap

    // Source branch pill.
    Rectangle {
      visible: strip.source.length > 0
      Layout.maximumWidth: strip.target.length > 0 ? Math.max(Theme.size.cardMin, strip.width * 0.42) : Math.max(Theme.size.cardMin, strip.width * 0.65)
      implicitWidth: sourceRow.implicitWidth + Theme.space.gap
      implicitHeight: strip.pillHeight
      radius: Theme.radius.tag
      color: Theme.canvas
      border.color: Theme.rim
      border.width: 1

      RowLayout {
        id: sourceRow
        anchors {
          fill: parent
          leftMargin: Theme.space.tight
          rightMargin: Theme.space.tight
        }
        spacing: Theme.space.line

        Icon {
          name: strip.icon
          size: strip.compact ? 11 : 12
          color: strip.accent
        }

        Label {
          Layout.fillWidth: true
          text: strip.source
          color: Theme.foreground
          font.pixelSize: strip.compact ? Theme.type.log.size : Theme.type.body.size
          elide: Text.ElideMiddle
        }
      }
    }

    // Directional flow arrow.
    Label {
      visible: strip.source.length > 0 && strip.target.length > 0
      text: "→"
      color: Theme.dim
      font.pixelSize: strip.compact ? Theme.type.log.size : Theme.type.body.size
    }

    // Target branch pill.
    Rectangle {
      visible: strip.target.length > 0
      Layout.maximumWidth: Math.max(Theme.size.cardMin, strip.width * 0.38)
      implicitWidth: targetLabel.implicitWidth + Theme.space.gap
      implicitHeight: strip.pillHeight
      radius: Theme.radius.tag
      color: Theme.canvas
      border.color: Theme.rim
      border.width: 1

      Label {
        id: targetLabel
        anchors {
          left: parent.left
          right: parent.right
          leftMargin: Theme.space.tight
          rightMargin: Theme.space.tight
          verticalCenter: parent.verticalCenter
        }
        text: strip.target
        color: Theme.foreground
        font.pixelSize: strip.compact ? Theme.type.log.size : Theme.type.body.size
        elide: Text.ElideMiddle
      }
    }

    Item {
      Layout.fillWidth: true
      visible: strip.rightText.length > 0 || strip.badgeText.length > 0
    }

    Label {
      visible: strip.rightText.length > 0
      Layout.maximumWidth: Math.max(Theme.size.cardMin, strip.width * 0.35)
      text: strip.rightText
      color: Theme.dim
      font.pixelSize: Theme.type.log.size
      elide: Text.ElideRight
    }

    // Optional status badge pill.
    Rectangle {
      visible: strip.badgeText.length > 0
      implicitWidth: badgeLabel.implicitWidth + Theme.space.gap
      implicitHeight: strip.compact ? Theme.size.mark : Theme.size.mark + Theme.space.line
      radius: Theme.radius.tag
      color: Qt.alpha(strip.badgeTone, 0.14)
      border.color: Qt.alpha(strip.badgeTone, 0.45)
      border.width: 1

      Label {
        id: badgeLabel
        anchors.centerIn: parent
        text: strip.badgeText.toUpperCase()
        color: strip.badgeTone
        font.pixelSize: Theme.type.header.size
        font.letterSpacing: Theme.type.header.tracking
        font.bold: true
      }
    }
  }
}
