pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic as C
import QtQuick.Layouts

// SecretPicker displays a secret reference URI (`omapass://...` or `$ENV`)
// alongside a `BOUND` / `MISSING` status pill and opens a filterable popup
// list of `entries` (strings or `{uri, label, source, bound}` objects).
Item {
  id: picker

  property string uri: ""
  property var entries: []
  property bool bound: {
    if (uri.length === 0)
      return false
    const hit = normalizedEntries.find(entry => entry.uri === uri)
    return hit && hit.bound !== undefined ? !!hit.bound : true
  }
  property string placeholder: "Select secret (omapass:// or $ENV)"
  property string emptyText: "No secrets available"
  property string reason: ""
  property bool compact: false

  readonly property bool off: !enabled || reason !== ""
  readonly property bool hovered: triggerMouse.containsMouse && !off
  readonly property string statusText: bound ? "BOUND" : "MISSING"
  readonly property color statusTone: bound ? Theme.success : Theme.warning
  readonly property string scheme: uri.startsWith("omapass://") ? "omapass" : (uri.startsWith("$") ? "env" : "")

  signal selected(string uri)
  signal opening()

  // Normalizes string or object entries into `{uri, label, source, bound}`.
  readonly property var normalizedEntries: {
    const raw = Array.isArray(entries) ? entries : []
    const out = []
    for (let i = 0; i < raw.length; i++) {
      const item = raw[i]
      if (typeof item === "string") {
        const ref = item.trim()
        if (ref.length === 0)
          continue
        out.push({
          uri: ref,
          label: "",
          source: ref.startsWith("omapass://") ? "OMAPASS" : (ref.startsWith("$") ? "ENV" : ""),
          bound: undefined
        })
      } else if (item && (item.uri || item.value)) {
        const ref = String(item.uri || item.value).trim()
        if (ref.length === 0)
          continue
        const inferredSource = ref.startsWith("omapass://") ? "OMAPASS" : (ref.startsWith("$") ? "ENV" : "")
        out.push({
          uri: ref,
          label: String(item.label || ""),
          source: String(item.source || inferredSource).toUpperCase(),
          bound: item.bound === undefined ? undefined : !!item.bound
        })
      }
    }
    return out
  }

  function open() {
    if (!off)
      popup.open()
  }

  function close() {
    popup.close()
  }

  readonly property real chevronRoom: compact ? Theme.size.chip : Theme.size.formControl

  implicitWidth: Theme.size.modalWidth / 2
  implicitHeight: compact ? Theme.size.controlDense : Theme.size.formControl
  activeFocusOnTab: !off

  Keys.onReturnPressed: open()
  Keys.onSpacePressed: open()
  Keys.onDownPressed: open()

  Rectangle {
    id: trigger
    anchors.fill: parent
    clip: true
    radius: Theme.radius.ctrl
    color: popup.opened || picker.hovered ? Theme.active : Theme.elevated
    border.color: popup.opened ? Theme.primary : (picker.hovered ? Theme.foreground : Theme.rimStrong)
    border.width: popup.opened ? 2 : 1
    opacity: picker.off ? 0.45 : 1

    Behavior on color { ColorAnimation { duration: Theme.reducedMotion ? 0 : 120 } }
    Behavior on border.color { ColorAnimation { duration: Theme.reducedMotion ? 0 : 120 } }

    RowLayout {
      anchors.fill: parent
      spacing: 0

      RowLayout {
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.leftMargin: picker.compact ? Theme.space.gap : Theme.space.inset
        Layout.rightMargin: Theme.space.gap
        spacing: Theme.space.gap

        Icon {
          name: "key"
          size: picker.compact ? Theme.type.log.size : Theme.type.input.chevron
          color: picker.bound ? Theme.primary : Theme.dim
        }

        Label {
          Layout.fillWidth: true
          Layout.minimumWidth: 0
          text: picker.uri.length > 0 ? picker.uri : picker.placeholder
          color: picker.uri.length > 0 ? Theme.foreground : Theme.placeholder
          font.pixelSize: picker.compact ? Theme.type.log.size : Theme.type.body.size
          elide: Text.ElideMiddle
        }

        Rectangle {
          implicitWidth: pillLabel.implicitWidth + Theme.space.gap
          implicitHeight: Theme.size.mark + Theme.space.line
          radius: Theme.radius.tag
          color: Qt.alpha(picker.statusTone, 0.14)
          border.color: Qt.alpha(picker.statusTone, 0.45)
          border.width: 1

          Label {
            id: pillLabel
            anchors.centerIn: parent
            text: picker.statusText
            color: picker.statusTone
            font.pixelSize: Theme.type.header.size
            font.letterSpacing: Theme.type.header.tracking
            font.bold: true
          }
        }
      }

      Rectangle {
        Layout.fillHeight: true
        width: 1
        color: Theme.rim
      }

      Item {
        Layout.preferredWidth: picker.chevronRoom
        Layout.fillHeight: true

        Icon {
          anchors.centerIn: parent
          name: "chevron-down"
          size: Theme.type.log.size
          color: picker.hovered || popup.opened ? Theme.primary : Theme.dim
          rotation: popup.opened ? 180 : 0
          Behavior on rotation { NumberAnimation { duration: Theme.reducedMotion ? 0 : 140; easing.type: Easing.OutCubic } }
        }
      }
    }

    MouseArea {
      id: triggerMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: picker.off ? Qt.ArrowCursor : Qt.PointingHandCursor
      onClicked: {
        if (picker.off)
          return
        if (popup.opened)
          popup.close()
        else
          popup.open()
      }
    }

    FocusRing { shown: picker.activeFocus }

    Hint {
      active: triggerMouse.containsMouse && picker.reason.length > 0
      text: picker.reason
    }
  }

  PopupFrame {
    id: popup

    property string filterText: ""
    property int currentIndex: 0

    readonly property bool searchable: picker.normalizedEntries.length > 5
    readonly property var filteredEntries: {
      const list = picker.normalizedEntries
      const needle = filterText.trim().toLowerCase()
      if (needle.length === 0)
        return list
      return list.filter(entry =>
        entry.uri.toLowerCase().indexOf(needle) >= 0 ||
        entry.label.toLowerCase().indexOf(needle) >= 0 ||
        entry.source.toLowerCase().indexOf(needle) >= 0
      )
    }

    function move(delta) {
      const count = filteredEntries.length
      if (count === 0) {
        currentIndex = 0
        return
      }
      currentIndex = (currentIndex + delta + count) % count
      entryList.positionViewAtIndex(currentIndex, ListView.Contain)
    }

    function pickAt(index) {
      if (index < 0 || index >= filteredEntries.length)
        return
      const chosen = filteredEntries[index].uri
      popup.close()
      picker.selected(chosen)
    }

    readonly property real maxPopupWidth: picker.Window.window
      ? Math.max(0, picker.Window.window.width - Theme.space.inset * 2)
      : Theme.size.modalWidth

    y: picker.height + Theme.space.line
    width: Math.min(Math.max(picker.width, Theme.size.modalWidth / 2), maxPopupWidth)
    padding: Theme.space.line
    margins: Theme.space.tight

    background: Rectangle {
      color: Theme.elevated
      border.color: Theme.rimStrong
      border.width: 1
      radius: Theme.radius.panel
    }

    onAboutToShow: {
      picker.opening()
      filterText = ""
      if (filterInput.text !== "")
        filterInput.text = ""
      const idx = picker.normalizedEntries.findIndex(entry => entry.uri === picker.uri)
      currentIndex = idx >= 0 ? idx : 0
    }

    onOpened: {
      if (searchable)
        filterInput.forceActiveFocus()
      else
        popupBody.forceActiveFocus()
    }

    onFilteredEntriesChanged: {
      if (filteredEntries.length === 0)
        currentIndex = 0
      else if (currentIndex >= filteredEntries.length)
        currentIndex = filteredEntries.length - 1
    }

    contentItem: ColumnLayout {
      id: popupBody
      spacing: Theme.space.line
      focus: true

      Keys.onPressed: event => {
        if (event.key === Qt.Key_Down)
          popup.move(1)
        else if (event.key === Qt.Key_Up)
          popup.move(-1)
        else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
          popup.pickAt(popup.currentIndex)
        else if (event.key === Qt.Key_Escape)
          popup.close()
        else
          return
        event.accepted = true
      }

      // Compact inline filter for longer secret lists.
      Rectangle {
        visible: popup.searchable
        Layout.fillWidth: true
        implicitHeight: Theme.size.controlDense
        radius: Theme.radius.ctrl
        color: Theme.surface
        border.color: filterInput.activeFocus ? Theme.primary : Theme.rim
        border.width: 1

        RowLayout {
          anchors {
            fill: parent
            leftMargin: Theme.space.gap
            rightMargin: Theme.space.gap
          }
          spacing: Theme.space.tight

          Icon {
            name: "step"
            size: 11
            color: Theme.dim
          }

          C.TextField {
            id: filterInput
            Layout.fillWidth: true
            Layout.fillHeight: true
            placeholderText: "Filter secrets..."
            font.family: Theme.fontFamily
            font.pixelSize: Theme.type.log.size
            color: Theme.foreground
            placeholderTextColor: Theme.placeholder
            selectionColor: Theme.primary
            selectedTextColor: Theme.badgeForeground
            verticalAlignment: Text.AlignVCenter
            padding: 0
            background: Item {}
            onTextEdited: popup.filterText = text

            Keys.priority: Keys.BeforeItem
            Keys.onPressed: event => {
              Typing.mark()
              if (event.key === Qt.Key_Down)
                popup.move(1)
              else if (event.key === Qt.Key_Up)
                popup.move(-1)
              else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                popup.pickAt(popup.currentIndex)
              else if (event.key === Qt.Key_Escape)
                popup.close()
              else
                return
              event.accepted = true
            }
          }
        }
      }

      ListView {
        id: entryList
        visible: popup.filteredEntries.length > 0
        Layout.fillWidth: true
        implicitHeight: Math.min(contentHeight, Theme.size.cardTall * 2)
        clip: true
        spacing: Theme.space.row
        boundsBehavior: Flickable.StopAtBounds
        model: popup.filteredEntries

        delegate: Rectangle {
          id: entryRow
          required property var modelData
          required property int index

          readonly property bool chosen: modelData.uri === picker.uri
          readonly property bool highlighted: index === popup.currentIndex || rowArea.containsMouse

          width: entryList.width
          height: modelData.label.length > 0 ? Theme.size.control : Theme.size.controlDense
          clip: true
          radius: Theme.radius.ctrl
          color: chosen ? Qt.alpha(Theme.primary, 0.12) : (highlighted ? Theme.active : "transparent")
          border.color: index === popup.currentIndex ? Theme.rimStrong : "transparent"
          border.width: 1

          RowLayout {
            anchors {
              fill: parent
              leftMargin: Theme.space.gap
              rightMargin: Theme.space.gap
            }
            spacing: Theme.space.tight

            Icon {
              name: entryRow.chosen ? "check" : "key"
              size: 12
              color: entryRow.chosen ? Theme.primary : Theme.dim
            }

            ColumnLayout {
              Layout.fillWidth: true
              Layout.minimumWidth: 0
              spacing: 0

              Label {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: entryRow.modelData.uri
                color: entryRow.chosen ? Theme.primary : Theme.foreground
                font.pixelSize: Theme.type.log.size
                font.bold: entryRow.chosen
                elide: Text.ElideMiddle
              }

              Label {
                visible: entryRow.modelData.label.length > 0
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: entryRow.modelData.label
                color: Theme.dim
                font.pixelSize: Theme.type.header.size
                elide: Text.ElideRight
              }
            }

            Label {
              visible: entryRow.modelData.source.length > 0
              text: entryRow.modelData.source
              color: Theme.faint
              font.pixelSize: Theme.type.header.size
              font.letterSpacing: Theme.type.header.tracking
            }

            Rectangle {
              visible: entryRow.modelData.bound !== undefined
              implicitWidth: rowPillLabel.implicitWidth + Theme.space.tight
              implicitHeight: Theme.size.mark
              radius: Theme.radius.tag
              color: Qt.alpha(entryRow.modelData.bound ? Theme.success : Theme.warning, 0.14)
              border.color: Qt.alpha(entryRow.modelData.bound ? Theme.success : Theme.warning, 0.45)
              border.width: 1

              Label {
                id: rowPillLabel
                anchors.centerIn: parent
                text: entryRow.modelData.bound ? "BOUND" : "MISSING"
                color: entryRow.modelData.bound ? Theme.success : Theme.warning
                font.pixelSize: Theme.type.header.size
                font.letterSpacing: Theme.type.header.tracking
              }
            }
          }

          MouseArea {
            id: rowArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onEntered: popup.currentIndex = entryRow.index
            onClicked: popup.pickAt(entryRow.index)
          }
        }
      }

      Item {
        visible: popup.filteredEntries.length === 0
        Layout.fillWidth: true
        implicitHeight: Theme.size.control

        Label {
          anchors {
            left: parent.left
            right: parent.right
            verticalCenter: parent.verticalCenter
            leftMargin: Theme.space.gap
            rightMargin: Theme.space.gap
          }
          horizontalAlignment: Text.AlignHCenter
          wrapMode: Text.WordWrap
          text: picker.emptyText
          color: Theme.dim
          font.pixelSize: Theme.type.log.size
        }
      }
    }
  }
}
