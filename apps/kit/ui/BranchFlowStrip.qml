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
  readonly property bool stacked: strip.width > 0 && strip.width < 480
  readonly property bool hasTrailing: strip.rightText.length > 0 || strip.badgeText.length > 0

  implicitWidth: contentCol.implicitWidth + horizontalInset * 2
  implicitHeight: contentCol.implicitHeight + Theme.space.gap * 2
  clip: true
  radius: compact ? Theme.radius.tag : Theme.radius.ctrl
  color: Theme.surface
  border.color: Theme.rim
  border.width: 1

  Accessible.role: Accessible.StaticText
  Accessible.name: [source, target ? "to " + target : "", badgeText, rightText].filter(Boolean).join(" ")

  ColumnLayout {
    id: contentCol
    anchors {
      left: parent.left
      right: parent.right
      verticalCenter: parent.verticalCenter
      leftMargin: strip.horizontalInset
      rightMargin: strip.horizontalInset
    }
    spacing: Theme.space.tight

    RowLayout {
      Layout.fillWidth: true
      spacing: strip.compact ? Theme.space.tight : Theme.space.gap

      // Source branch pill.
      Rectangle {
        visible: strip.source.length > 0
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        Layout.preferredWidth: sourceRow.implicitWidth + Theme.space.tight * 2
        Layout.maximumWidth: sourceRow.implicitWidth + Theme.space.tight * 2
        implicitWidth: sourceRow.implicitWidth + Theme.space.tight * 2
        implicitHeight: strip.pillHeight
        clip: true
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
            Layout.minimumWidth: 0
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
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        Layout.preferredWidth: targetLabel.implicitWidth + Theme.space.tight * 2
        Layout.maximumWidth: targetLabel.implicitWidth + Theme.space.tight * 2
        implicitWidth: targetLabel.implicitWidth + Theme.space.tight * 2
        implicitHeight: strip.pillHeight
        clip: true
        radius: Theme.radius.tag
        color: Theme.canvas
        border.color: Theme.rim
        border.width: 1

        RowLayout {
          anchors {
            fill: parent
            leftMargin: Theme.space.tight
            rightMargin: Theme.space.tight
          }
          spacing: 0

          Label {
            id: targetLabel
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: strip.target
            color: Theme.foreground
            font.pixelSize: strip.compact ? Theme.type.log.size : Theme.type.body.size
            elide: Text.ElideMiddle
          }
        }
      }

      Item {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        visible: !strip.stacked || !strip.hasTrailing
      }

      Label {
        visible: !strip.stacked && strip.rightText.length > 0
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        Layout.maximumWidth: Math.max(Theme.size.cardMin, strip.width * 0.35)
        horizontalAlignment: Text.AlignRight
        text: strip.rightText
        color: Theme.dim
        font.pixelSize: Theme.type.log.size
        elide: Text.ElideRight
      }

      // Optional status badge pill (single-row mode).
      Rectangle {
        visible: !strip.stacked && strip.badgeText.length > 0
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

    // Second row in narrow widths: trailing metadata and status badge.
    RowLayout {
      visible: strip.stacked && strip.hasTrailing
      Layout.fillWidth: true
      spacing: strip.compact ? Theme.space.tight : Theme.space.gap

      Label {
        visible: strip.rightText.length > 0
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        text: strip.rightText
        color: Theme.dim
        font.pixelSize: Theme.type.log.size
        elide: Text.ElideRight
      }

      Item {
        visible: strip.rightText.length === 0
        Layout.fillWidth: true
        Layout.minimumWidth: 0
      }

      Rectangle {
        visible: strip.badgeText.length > 0
        implicitWidth: stackedBadgeLabel.implicitWidth + Theme.space.gap
        implicitHeight: strip.compact ? Theme.size.mark : Theme.size.mark + Theme.space.line
        radius: Theme.radius.tag
        color: Qt.alpha(strip.badgeTone, 0.14)
        border.color: Qt.alpha(strip.badgeTone, 0.45)
        border.width: 1

        Label {
          id: stackedBadgeLabel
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
}
