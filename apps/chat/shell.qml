import QtQuick
import Quickshell
import "kit/ui"

ShellRoot {
  // omunculus-chat: the person's projects, and one chat with each. The
  // sidebar lists the projects by what they need (NEEDS YOU, WORKING, QUIET);
  // the main area is the chat of the one picked, under a header with the
  // toggles of the right panel, which shows that project's works, files, cost
  // and jobs. On a phone the sidebar is the first screen, picking a project
  // shows its chat with a back control, and the panel is a bottom sheet. The
  // window's content is Main.qml.
  FloatingWindow {
    id: window

    title: "omunculus · chat"
    implicitWidth: 1240
    implicitHeight: implicitWidth * 5 / 8
    minimumSize: Qt.size(360, 420)
    color: Theme.background

    onClosed: Qt.quit()

    // The state sizes its layout by the window's width.
    Binding { target: Omunculus; property: "width"; value: window.width }

    Main { anchors.fill: parent }
  }
}
