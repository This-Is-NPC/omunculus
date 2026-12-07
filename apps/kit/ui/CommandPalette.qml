pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic as C
import QtQuick.Layouts

// CommandPalette is a keyboard-driven modal overlay for searching and invoking
// commands, navigation targets, or quick actions. Items take the shape
// `{id, group, title, subtitle, badge, shortcut, icon}`.
C.Popup {
  id: palette

  property var items: []
  property string query: ""
  property string activeGroup: ""
  property string placeholder: "Type a command..."
  property string emptyText: "No matching commands"
  property int currentIndex: 0

  signal picked(var item)

  readonly property real hostWidth: parent ? parent.width : Theme.size.paletteWidth
  readonly property real hostHeight: parent ? parent.height : Theme.size.paletteHeight

  // Unique non-empty group labels in order of first appearance.
  readonly property var groups: {
    const seen = {}
    const list = []
    const source = Array.isArray(items) ? items : []
    for (let i = 0; i < source.length; i++) {
      const entry = source[i]
      if (!entry || !entry.group)
        continue
      const name = String(entry.group).trim()
      if (name.length > 0 && !seen[name]) {
        seen[name] = true
        list.push(name)
      }
    }
    return list
  }

  // Client-side filtered and ranked items matching `activeGroup` and `query`.
  readonly property var filteredItems: {
    const source = Array.isArray(items) ? items : []
    const needle = String(query || "").trim().toLowerCase()
    const tokens = needle.length > 0 ? needle.split(/\s+/).filter(Boolean) : []
    const matched = []

    for (let i = 0; i < source.length; i++) {
      const item = source[i]
      if (!item)
        continue
      const group = String(item.group || "").trim()
      if (activeGroup.length > 0 && group !== activeGroup)
        continue

      const title = String(item.title || "").toLowerCase()
      const haystack = [
        title,
        String(item.subtitle || "").toLowerCase(),
        group.toLowerCase(),
        String(item.badge || "").toLowerCase(),
        String(item.id || "").toLowerCase(),
        String(item.shortcut || "").toLowerCase()
      ].join(" ")

      let ok = true
      for (let t = 0; t < tokens.length; t++) {
        if (haystack.indexOf(tokens[t]) < 0) {
          ok = false
          break
        }
      }
      if (!ok)
        continue

      const rank = needle.length === 0 ? 0 : (title.startsWith(needle) ? 0 : (title.indexOf(needle) >= 0 ? 1 : 2))
      matched.push({ item: item, rank: rank, order: i })
    }

    if (needle.length > 0)
      matched.sort((a, b) => a.rank !== b.rank ? a.rank - b.rank : a.order - b.order)

    return matched.map(entry => entry.item)
  }

  function reset() {
    query = ""
    activeGroup = ""
    currentIndex = 0
  }

  function move(delta) {
    const count = filteredItems.length
    if (count === 0) {
      currentIndex = 0
      return
    }
    let next = currentIndex + delta
    if (delta === 1 || delta === -1)
      next = (next % count + count) % count
    else
      next = Math.max(0, Math.min(count - 1, next))
    currentIndex = next
    resultsList.positionViewAtIndex(currentIndex, ListView.Contain)
  }

  function cycleGroup(delta) {
    if (groups.length <= 1)
      return
    const tabs = [""].concat(groups)
    const at = Math.max(0, tabs.indexOf(activeGroup))
    activeGroup = tabs[(at + delta + tabs.length) % tabs.length]
  }

  function pickAt(index) {
    if (index < 0 || index >= filteredItems.length)
      return
    const chosen = filteredItems[index]
    palette.close()
    palette.picked(chosen)
  }

  function pickCurrent() {
    pickAt(currentIndex)
  }

  onQueryChanged: {
    if (searchInput.text !== query)
      searchInput.text = query
    currentIndex = 0
  }

  onActiveGroupChanged: currentIndex = 0

  onFilteredItemsChanged: {
    if (filteredItems.length === 0)
      currentIndex = 0
    else if (currentIndex >= filteredItems.length)
      currentIndex = filteredItems.length - 1
  }

  parent: C.Overlay.overlay
  x: Math.round((hostWidth - width) / 2)
  y: Math.round(Math.max(Theme.space.page, Math.min((hostHeight - height) / 3, hostHeight - height - Theme.space.page)))
  width: Math.min(Math.max(0, hostWidth - Theme.space.page * 2), Theme.size.paletteWidth)
  height: Math.min(Math.max(0, hostHeight - Theme.space.page * 2), Theme.size.paletteHeight)
  modal: true
  focus: true
  padding: 0
  closePolicy: C.Popup.CloseOnEscape | C.Popup.CloseOnPressOutside

  FocusKeeper { popup: palette }

  onAboutToShow: {
    currentIndex = 0
    if (activeGroup.length > 0 && groups.indexOf(activeGroup) < 0)
      activeGroup = ""
    if (searchInput.text !== query)
      searchInput.text = query
  }

  onOpened: {
    searchInput.forceActiveFocus()
    searchInput.selectAll()
  }

  onClosed: {
    Theme.hintsDismissed()
    quiet.restart()
    reset()
  }

  Timer {
    id: quiet
    interval: 250
    onTriggered: Theme.hintsDismissed()
  }

  background: Rectangle {
    color: Theme.elevated
    border.color: Theme.rimStrong
    border.width: 1
    radius: Theme.radius.panel
  }

  C.Overlay.modal: Rectangle {
    color: Qt.alpha(Theme.canvas, 0.72)
  }

  enter: Transition {
    NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Theme.reducedMotion ? 0 : 120 }
    NumberAnimation { property: "scale"; from: 0.98; to: 1; duration: Theme.reducedMotion ? 0 : 120; easing.type: Easing.OutCubic }
  }

  exit: Transition {
    NumberAnimation { property: "opacity"; to: 0; duration: Theme.reducedMotion ? 0 : 90 }
  }

  contentItem: Item {
    id: body
    clip: true

    Keys.onPressed: event => {
      if (event.key === Qt.Key_Down)
        palette.move(1)
      else if (event.key === Qt.Key_Up)
        palette.move(-1)
      else if (event.key === Qt.Key_PageDown)
        palette.move(6)
      else if (event.key === Qt.Key_PageUp)
        palette.move(-6)
      else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
        palette.pickCurrent()
      else if (event.key === Qt.Key_Escape)
        palette.close()
      else if (event.key === Qt.Key_Tab)
        palette.cycleGroup(1)
      else if (event.key === Qt.Key_Backtab)
        palette.cycleGroup(-1)
      else
        return
      event.accepted = true
    }

    ColumnLayout {
      anchors.fill: parent
      spacing: 0

      // Top command prompt bar.
      Item {
        Layout.fillWidth: true
        implicitHeight: Theme.size.topbar

        RowLayout {
          anchors {
            fill: parent
            leftMargin: Theme.space.inset
            rightMargin: Theme.space.inset
          }
          spacing: Theme.space.gap

          Icon {
            name: "step"
            size: 14
            color: Theme.primary
          }

          C.TextField {
            id: searchInput
            Layout.fillWidth: true
            Layout.fillHeight: true
            placeholderText: palette.placeholder
            font.family: Theme.fontFamily
            font.pixelSize: Theme.type.input.size
            color: Theme.foreground
            placeholderTextColor: Theme.placeholder
            selectionColor: Theme.primary
            selectedTextColor: Theme.badgeForeground
            verticalAlignment: Text.AlignVCenter
            padding: 0
            background: Item {}
            Component.onCompleted: text = palette.query
            onTextEdited: palette.query = text

            Keys.priority: Keys.BeforeItem
            Keys.onPressed: event => {
              Typing.mark()
              if (event.key === Qt.Key_Down)
                palette.move(1)
              else if (event.key === Qt.Key_Up)
                palette.move(-1)
              else if (event.key === Qt.Key_PageDown)
                palette.move(6)
              else if (event.key === Qt.Key_PageUp)
                palette.move(-6)
              else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                palette.pickCurrent()
              else if (event.key === Qt.Key_Escape)
                palette.close()
              else if (event.key === Qt.Key_Tab)
                palette.cycleGroup(1)
              else if (event.key === Qt.Key_Backtab)
                palette.cycleGroup(-1)
              else
                return
              event.accepted = true
            }
          }

          IconButton {
            visible: palette.query.length > 0
            name: "close"
            size: 11
            tip: "Clear query"
            onClicked: {
              palette.query = ""
              searchInput.forceActiveFocus()
            }
          }

          Rectangle {
            implicitWidth: escLabel.implicitWidth + Theme.space.gap
            implicitHeight: Theme.size.mark + Theme.space.line
            radius: Theme.radius.tag
            color: Theme.surface
            border.color: Theme.rim
            border.width: 1

            Label {
              id: escLabel
              anchors.centerIn: parent
              text: "ESC"
              color: Theme.dim
              font.pixelSize: Theme.type.header.size
              font.letterSpacing: Theme.type.header.tracking
            }

            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: palette.close()
            }
          }
        }
      }

      Rectangle {
        Layout.fillWidth: true
        height: 1
        color: Theme.rim
      }

      // Group filter tabs (shown when multiple groups exist).
      Item {
        visible: palette.groups.length > 1
        Layout.fillWidth: true
        implicitHeight: Theme.size.strip

        Flickable {
          anchors {
            fill: parent
            leftMargin: Theme.space.inset
            rightMargin: Theme.space.inset
          }
          clip: true
          contentWidth: groupRow.implicitWidth
          contentHeight: height
          boundsBehavior: Flickable.StopAtBounds

          Row {
            id: groupRow
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.space.tight

            Chip {
              tonal: true
              text: "ALL"
              checked: palette.activeGroup === ""
              onClicked: {
                palette.activeGroup = ""
                searchInput.forceActiveFocus()
              }
            }

            Repeater {
              model: palette.groups
              delegate: Chip {
                required property string modelData
                tonal: true
                text: modelData.toUpperCase()
                checked: palette.activeGroup === modelData
                onClicked: {
                  palette.activeGroup = modelData
                  searchInput.forceActiveFocus()
                }
              }
            }
          }
        }
      }

      Rectangle {
        visible: palette.groups.length > 1
        Layout.fillWidth: true
        height: 1
        color: Theme.rim
      }

      // Filtered results list.
      Item {
        Layout.fillWidth: true
        Layout.fillHeight: true

        ListView {
          id: resultsList
          anchors {
            fill: parent
            margins: Theme.space.tight
          }
          clip: true
          spacing: Theme.space.row
          boundsBehavior: Flickable.StopAtBounds
          model: palette.filteredItems

          delegate: Rectangle {
            id: row
            required property var modelData
            required property int index

            readonly property bool selected: index === palette.currentIndex
            readonly property bool hovered: rowMouse.containsMouse
            readonly property string itemTitle: String(modelData.title || "")
            readonly property string itemSubtitle: String(modelData.subtitle || "")
            readonly property string itemGroup: String(modelData.group || "")
            readonly property string itemBadge: String(modelData.badge || "")
            readonly property string itemShortcut: String(modelData.shortcut || "")
            readonly property string itemIcon: String(modelData.icon || "")

            width: resultsList.width
            height: itemSubtitle.length > 0 ? Theme.size.row : Theme.size.control
            clip: true
            radius: Theme.radius.ctrl
            color: selected ? Theme.active : (hovered ? Theme.surface : "transparent")
            border.color: selected ? Theme.rimStrong : "transparent"
            border.width: 1

            Behavior on color { ColorAnimation { duration: Theme.reducedMotion ? 0 : 90 } }

            // Left accent indicator bar for the active selection.
            Rectangle {
              visible: row.selected
              anchors {
                left: parent.left
                top: parent.top
                bottom: parent.bottom
                topMargin: Theme.space.tight
                bottomMargin: Theme.space.tight
              }
              width: 2
              radius: 1
              color: Theme.primary
            }

            RowLayout {
              anchors {
                fill: parent
                leftMargin: Theme.space.inset
                rightMargin: Theme.space.inset
              }
              spacing: Theme.space.gap

              Icon {
                visible: row.itemIcon.length > 0
                name: row.itemIcon
                size: 14
                color: row.selected ? Theme.primary : Theme.dim
              }

              ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: Theme.space.row

                Label {
                  Layout.fillWidth: true
                  Layout.minimumWidth: 0
                  text: row.itemTitle
                  color: row.selected ? Theme.foreground : Theme.foreground
                  font.pixelSize: Theme.type.body.size
                  font.bold: row.selected
                  elide: Text.ElideRight
                }

                Label {
                  visible: row.itemSubtitle.length > 0
                  Layout.fillWidth: true
                  Layout.minimumWidth: 0
                  text: row.itemSubtitle
                  color: Theme.dim
                  font.pixelSize: Theme.type.log.size
                  elide: Text.ElideRight
                }
              }

              Label {
                visible: palette.activeGroup === "" && row.itemGroup.length > 0 && palette.width >= 440
                text: row.itemGroup.toUpperCase()
                color: Theme.faint
                font.pixelSize: Theme.type.header.size
                font.letterSpacing: Theme.type.header.tracking
              }

              Rectangle {
                visible: row.itemBadge.length > 0
                implicitWidth: badgeText.implicitWidth + Theme.space.gap
                implicitHeight: Theme.size.mark + Theme.space.row
                radius: Theme.radius.tag
                color: Theme.surface
                border.color: Theme.rim
                border.width: 1

                Label {
                  id: badgeText
                  anchors.centerIn: parent
                  text: row.itemBadge.toUpperCase()
                  color: Theme.dim
                  font.pixelSize: Theme.type.header.size
                  font.letterSpacing: Theme.type.header.tracking
                }
              }

              Rectangle {
                visible: row.itemShortcut.length > 0
                implicitWidth: shortcutText.implicitWidth + Theme.space.gap
                implicitHeight: Theme.size.mark + Theme.space.row
                radius: Theme.radius.tag
                color: Theme.canvas
                border.color: Theme.rim
                border.width: 1

                Label {
                  id: shortcutText
                  anchors.centerIn: parent
                  text: row.itemShortcut
                  color: Theme.dim
                  font.pixelSize: Theme.type.header.size
                  font.letterSpacing: Theme.type.header.tracking
                }
              }
            }

            MouseArea {
              id: rowMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onEntered: palette.currentIndex = row.index
              onClicked: palette.pickAt(row.index)
            }
          }
        }

        Label {
          visible: palette.filteredItems.length === 0
          anchors {
            left: parent.left
            right: parent.right
            verticalCenter: parent.verticalCenter
            leftMargin: Theme.space.inset
            rightMargin: Theme.space.inset
          }
          horizontalAlignment: Text.AlignHCenter
          wrapMode: Text.WordWrap
          text: palette.emptyText
          color: Theme.dim
          font.pixelSize: Theme.type.body.size
        }
      }

      Rectangle {
        Layout.fillWidth: true
        height: 1
        color: Theme.rim
      }

      // Footer legend bar.
      Item {
        Layout.fillWidth: true
        implicitHeight: Theme.size.controlDense

        RowLayout {
          anchors {
            fill: parent
            leftMargin: Theme.space.inset
            rightMargin: Theme.space.inset
          }
          spacing: Theme.space.gap

          Label {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            elide: Text.ElideRight
            text: palette.groups.length > 1
              ? "↑↓ MOVE  ·  ↵ SELECT  ·  TAB GROUP  ·  ESC CLOSE"
              : "↑↓ MOVE  ·  ↵ SELECT  ·  ESC CLOSE"
            color: Theme.faint
            font.pixelSize: Theme.type.header.size
            font.letterSpacing: Theme.type.header.tracking
          }

          Label {
            text: palette.filteredItems.length + " / " + (Array.isArray(palette.items) ? palette.items.length : 0)
            color: Theme.dim
            font.pixelSize: Theme.type.header.size
            font.letterSpacing: Theme.type.header.tracking
          }
        }
      }
    }
  }
}
