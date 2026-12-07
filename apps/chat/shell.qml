import QtQuick
import Quickshell
import "kit/ui"

ShellRoot {
  // omunculus: unified Obsidian workspace shell — project chat, cross-project
  // approvals queue, artifacts workbench, scheduled jobs, analytics, settings
  // and merge conflict resolution. The window's content is Main.qml.
  FloatingWindow {
    id: window

    title: Omunculus.project !== "" ? "omunculus · " + Omunculus.project : "omunculus"
    implicitWidth: 1240
    implicitHeight: implicitWidth * 5 / 8
    minimumSize: Qt.size(360, 420)
    color: Theme.canvas

    onClosed: Qt.quit()

    // The state sizes its layout by the window's width.
    Binding { target: Omunculus; property: "width"; value: window.width }

    Main { anchors.fill: parent }
  }
}
