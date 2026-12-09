import QtQuick
import QtQuick.Layouts
import "Breakpoints.js" as Breakpoints

// Dropdown picks one option: a raised select box showing the current option on
// the left and a dedicated chevron compartment on the right, opening a list
// below as wide as its longest option. `compact` keeps a tight strip height
// for chrome toolbars; form dropdowns use `Theme.size.formControl`.
Item {
  id: dropdown

  property var options: []
  property string current
  property var describe: option => option
  property var section: option => ""
  property bool emphasized: false
  property bool dim: false
  property bool invalid: false
  property bool compact: false
  // Why it cannot be picked now; empty while it can.
  property string reason
  // What the button shows; the current option's description when empty.
  property string label
  readonly property bool off: !enabled || reason !== ""
  readonly property bool hovered: pointer.containsMouse && !off

  signal picked(string option)
  signal opening()

  // Opens the list, as a click on the button does.
  function open() { if (!off) list.open() }

  readonly property real chevronRoom: compact ? Theme.size.chip : Theme.size.formControl

  implicitWidth: Math.min(
    Breakpoints.room(parent),
    Math.max(compact ? Theme.size.control * 2 : Theme.size.cardTall, Math.ceil(labelMetrics.advanceWidth) + Theme.space.inset * 2 + chevronRoom + 1)
  )
  implicitHeight: compact ? Theme.size.chip : Theme.size.formControl
  activeFocusOnTab: !off
  Accessible.role: Accessible.ComboBox
  Accessible.name: dropdown.label || dropdown.describe(dropdown.current)
  Accessible.onPressAction: open()

  Keys.onReturnPressed: open()
  Keys.onSpacePressed: open()
  Keys.onDownPressed: open()

  Rectangle {
    id: button
    anchors.fill: parent
    clip: true
    radius: Theme.radius.ctrl
    color: list.opened || dropdown.hovered ? Theme.active : Theme.elevated
    border.width: list.opened ? 2 : 1
    border.color: dropdown.invalid ? Theme.error
      : list.opened || dropdown.emphasized ? Theme.primary
      : dropdown.hovered ? Theme.foreground
      : Theme.rimStrong
    opacity: dropdown.off ? 0.35 : 1

    Behavior on color { ColorAnimation { duration: Theme.reducedMotion ? 0 : 120 } }
    Behavior on border.color { ColorAnimation { duration: Theme.reducedMotion ? 0 : 120 } }

    RowLayout {
      anchors.fill: parent
      spacing: 0

      Label {
        id: labelItem
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        Layout.leftMargin: dropdown.compact ? Theme.space.gap : Theme.space.inset
        Layout.rightMargin: Theme.space.gap
        Layout.alignment: Qt.AlignVCenter
        text: dropdown.label || dropdown.describe(dropdown.current)
        color: dropdown.dim ? Theme.dim : Theme.foreground
        font.pixelSize: dropdown.compact ? Theme.type.log.size : Theme.type.body.size
        elide: Text.ElideRight
      }

      Rectangle {
        Layout.fillHeight: true
        width: 1
        color: Theme.rim
      }

      Item {
        Layout.preferredWidth: dropdown.chevronRoom
        Layout.fillHeight: true

        Icon {
          anchors.centerIn: parent
          name: "chevron-down"
          size: Theme.type.log.size
          color: list.opened || dropdown.hovered ? Theme.primary : Theme.dim
          rotation: list.opened ? 180 : 0
          Behavior on rotation { NumberAnimation { duration: Theme.reducedMotion ? 0 : 160; easing.type: Easing.OutCubic } }
        }
      }
    }

    MouseArea {
      id: pointer
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: dropdown.off ? Qt.ArrowCursor : Qt.PointingHandCursor
      onClicked: if (!dropdown.off) list.opened ? list.close() : list.open()
    }

    FocusRing { shown: dropdown.activeFocus }

    Hint {
      active: pointer.containsMouse && dropdown.reason !== ""
      text: dropdown.reason
    }
  }

  TextMetrics {
    id: labelMetrics
    font: labelItem.font
    text: labelItem.text
  }

  MenuPopup {
    id: list
    minimumWidth: dropdown.width
    // The options, each after its group's title where the group changes.
    readonly property var rows: dropdown.options.reduce((rows, option, index) => {
      const title = dropdown.section(option)
      if (title !== "" && (index === 0 || dropdown.section(dropdown.options[index - 1]) !== title))
        rows.push({ heading: title })
      rows.push({ option: option, text: dropdown.describe(option), chosen: option === dropdown.current })
      return rows
    }, [])
    entries: rows
    onAboutToShow: dropdown.opening()
    onPicked: index => {
      const option = list.rows[index].option
      if (option !== dropdown.current)
        dropdown.picked(option)
    }
  }
}
