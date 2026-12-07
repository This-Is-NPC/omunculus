pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "kit/ui"

// ConflictResolverView consumes `Omunculus.conflictsClient.conflictData` to
// present changed files with `! CONFLICT` badges on the left, a top
// BranchFlowStrip and action-first toolbar (Accept Current, Accept Incoming,
// Accept Both, Commit, Abort Merge, Ask Agent to Rebase), and a hunk-by-hunk
// viewer (`<<<<<<< current` / `=======` / `>>>>>>> incoming`) on the right.
Item {
  id: root

  property bool phone: Omunculus.phone
  readonly property bool compactLayout: phone || width < 760
  property int selectedFileIndex: 0
  // path -> "current" | "incoming" | "both"
  property var fileResolutions: ({})
  property string statusBanner: ""

  readonly property var report: Omunculus.conflictsClient.conflictData
  readonly property bool busy: Omunculus.conflictsClient.busy
  readonly property string errorText: Omunculus.conflictsClient.error
  readonly property var files: report && Array.isArray(report.files) ? report.files : []
  readonly property bool hasConflicts: !!report && !!report.conflicted && files.length > 0
  readonly property var activeFile: files.length > 0 && selectedFileIndex >= 0 && selectedFileIndex < files.length
    ? files[selectedFileIndex]
    : (files.length > 0 ? files[0] : null)
  readonly property string activePath: activeFile ? String(activeFile.path || "") : ""
  readonly property string activeStrategy: activePath !== "" ? (fileResolutions[activePath] || "") : ""
  readonly property int resolvedCount: {
    let count = 0
    for (let i = 0; i < files.length; i++) {
      const p = String(files[i].path || "")
      if (fileResolutions[p])
        count += 1
    }
    return count
  }
  readonly property bool allResolved: hasConflicts && resolvedCount === files.length
  readonly property string activeEndpoint: Omunculus.socket !== "" ? Omunculus.socket : Omunculus.client.socket
  readonly property string activeWorkId: report && report.work_id ? String(report.work_id) : Omunculus.conflictWorkId

  function chooseStrategy(strategy) {
    if (activePath === "")
      return
    fileResolutions = Object.assign({}, fileResolutions, { [activePath]: strategy })
    statusBanner = ""
  }

  function applyStrategyAndAdvance(strategy) {
    chooseStrategy(strategy)
    for (let i = 0; i < files.length; i++) {
      const idx = (selectedFileIndex + 1 + i) % files.length
      const p = String(files[idx].path || "")
      if (!fileResolutions[p]) {
        selectedFileIndex = idx
        return
      }
    }
  }

  function commitResolutions() {
    if (!allResolved || busy || activeWorkId === "" || Omunculus.project === "")
      return
    statusBanner = ""
    Omunculus.conflictsClient.resolve(activeEndpoint, Omunculus.project, activeWorkId, fileResolutions, (ok, result) => {
      if (ok) {
        Omunculus.client.tell("Merge conflicts resolved" + (result && result.commit ? " · " + String(result.commit).slice(0, 8) : ""), false)
        statusBanner = "Conflicts resolved and merge committed."
      }
    })
  }

  function abortMerge() {
    if (busy || activeWorkId === "" || Omunculus.project === "")
      return
    statusBanner = ""
    Omunculus.conflictsClient.resolve(activeEndpoint, Omunculus.project, activeWorkId, "abort", ok => {
      if (ok) {
        Omunculus.client.tell("Merge aborted cleanly", false)
        statusBanner = "Merge aborted — working tree left clean."
      }
    })
  }

  function askAgentToRebase() {
    if (Omunculus.project === "")
      return
    const branch = report && report.branch ? String(report.branch) : activeWorkId
    const paths = files.map(f => String(f.path || "")).filter(Boolean)
    const prompt = "Please rebase branch " + branch + " onto the latest base and resolve the merge conflicts"
      + (paths.length > 0 ? " in: " + paths.join(", ") : ".")
    Omunculus.navigate("chat")
    if (activeWorkId !== "" && Omunculus.talk.work(activeWorkId))
      Omunculus.focusWork(activeWorkId)
    if (Omunculus.canWrite && Omunculus.chatKnown) {
      Omunculus.talk.send(prompt, Omunculus.sendWork, [])
      Omunculus.client.tell("Asked agent to rebase " + branch, false)
    } else {
      Omunculus.client.tell("Switched to chat — project is read-only", true)
    }
  }

  function reinspect() {
    if (activeEndpoint !== "" && Omunculus.project !== "" && activeWorkId !== "")
      Omunculus.conflictsClient.inspect(activeEndpoint, Omunculus.project, activeWorkId)
  }

  onReportChanged: {
    fileResolutions = {}
    selectedFileIndex = 0
  }

  anchors.fill: parent

  // Loading / Clean / Empty states when no active conflicts are loaded
  ColumnLayout {
    visible: !root.hasConflicts
    anchors.centerIn: parent
    width: Math.min(parent.width - Theme.space.page * 2, 520)
    spacing: Theme.space.gap

    Icon {
      Layout.alignment: Qt.AlignHCenter
      name: root.busy ? "spinner" : (root.errorText !== "" ? "warning" : "check")
      size: 20
      color: root.errorText !== "" ? Theme.error : (root.busy ? Theme.primary : Theme.success)
    }

    Label {
      Layout.fillWidth: true
      horizontalAlignment: Text.AlignHCenter
      text: root.busy ? "Inspecting merge conflicts..."
        : root.errorText !== "" ? "Conflict inspection failed"
        : root.statusBanner !== "" ? root.statusBanner
        : (root.report && !root.report.conflicted) ? "No merge conflicts detected"
        : "No merge conflict selected"
      color: Theme.foreground
      font.bold: true
      font.pixelSize: Theme.type.cardBody.size
      wrapMode: Text.WordWrap
    }

    Label {
      Layout.fillWidth: true
      horizontalAlignment: Text.AlignHCenter
      wrapMode: Text.WordWrap
      text: root.errorText !== "" ? root.errorText
        : (root.report && !root.report.conflicted)
          ? "Branch " + String(root.report.branch || "") + " merges cleanly onto base " + String(root.report.base || "").slice(0, 8) + "."
          : "Open Conflict Resolver from a worktree conflict notice or from the Approvals Queue."
      color: root.errorText !== "" ? Theme.error : Theme.dim
      font.pixelSize: Theme.type.log.size
    }

    Flow {
      Layout.alignment: Qt.AlignHCenter
      Layout.maximumWidth: parent.width
      Layout.topMargin: Theme.space.tight
      spacing: Theme.space.gap

      Chip {
        visible: root.activeWorkId !== "" && !root.busy
        icon: "compare"
        text: "RE-INSPECT"
        onClicked: root.reinspect()
      }

      Chip {
        tonal: true
        icon: "chevron-left"
        text: "BACK TO CHAT"
        onClicked: Omunculus.navigate("chat")
      }
    }
  }

  // Active conflict resolution workspace
  RowLayout {
    visible: root.hasConflicts
    anchors.fill: parent
    spacing: 0

    // Left changed files list with `! CONFLICT` badges
    Rectangle {
      id: filesPane
      visible: !root.compactLayout
      Layout.fillHeight: true
      Layout.preferredWidth: 280
      color: Theme.rail

      ColumnLayout {
        anchors.fill: parent
        spacing: 0

        Item {
          Layout.fillWidth: true
          implicitHeight: Theme.size.topbar

          RowLayout {
            anchors {
              fill: parent
              leftMargin: Theme.space.inset
              rightMargin: Theme.space.inset
            }
            spacing: Theme.space.tight

            Label {
              Layout.fillWidth: true
              Layout.minimumWidth: 0
              text: "CHANGED FILES"
              color: Theme.faint
              font.bold: true
              font.pixelSize: Theme.type.section.size
              font.letterSpacing: Theme.type.section.tracking
              elide: Text.ElideRight
            }

            Label {
              text: root.resolvedCount + " / " + root.files.length
              color: root.allResolved ? Theme.success : Theme.primary
              font.bold: true
              font.pixelSize: Theme.type.header.size
            }
          }
        }

        Rectangle { Layout.fillWidth: true; height: 1; color: Theme.rim }

        ListView {
          id: filesList
          Layout.fillWidth: true
          Layout.fillHeight: true
          clip: true
          spacing: Theme.space.tight
          topMargin: Theme.space.gap
          bottomMargin: Theme.space.gap
          leftMargin: Theme.space.gap
          rightMargin: Theme.space.gap
          boundsBehavior: Flickable.StopAtBounds
          model: root.files

          delegate: Rectangle {
            id: fileRow
            required property var modelData
            required property int index
            readonly property string pathText: String(modelData.path || "")
            readonly property string chosen: root.fileResolutions[pathText] || ""
            readonly property bool selected: index === root.selectedFileIndex
            readonly property bool hovered: fileMouse.containsMouse
            readonly property int hunkCount: Array.isArray(modelData.hunks) ? modelData.hunks.length : 0

            width: filesList.width - Theme.space.gap * 2
            height: Theme.size.row
            radius: Theme.radius.ctrl
            color: selected ? Theme.active : hovered ? Theme.elevated : Theme.surface
            border.color: selected ? Theme.rimStrong : Theme.rim
            border.width: 1
            clip: true
            activeFocusOnTab: true
            Keys.onReturnPressed: root.selectedFileIndex = fileRow.index
            Keys.onSpacePressed: root.selectedFileIndex = fileRow.index

            ColumnLayout {
              anchors {
                fill: parent
                leftMargin: Theme.space.gap
                rightMargin: Theme.space.gap
                topMargin: Theme.space.tight
                bottomMargin: Theme.space.tight
              }
              spacing: Theme.space.row

              RowLayout {
                Layout.fillWidth: true
                spacing: Theme.space.tight

                Icon {
                  name: "file"
                  size: 12
                  color: fileRow.chosen !== "" ? Theme.success : Theme.error
                }

                Label {
                  Layout.fillWidth: true
                  Layout.minimumWidth: 0
                  text: fileRow.pathText
                  color: Theme.foreground
                  font.bold: fileRow.selected
                  font.pixelSize: Theme.type.body.size
                  elide: Text.ElideMiddle
                }
              }

              RowLayout {
                Layout.fillWidth: true
                spacing: Theme.space.tight

                Label {
                  Layout.fillWidth: true
                  Layout.minimumWidth: 0
                  text: fileRow.hunkCount > 0
                    ? fileRow.hunkCount + (fileRow.hunkCount === 1 ? " hunk" : " hunks")
                    : "whole-file conflict"
                  color: Theme.dim
                  font.pixelSize: Theme.type.stamp.size
                  elide: Text.ElideRight
                }

                Rectangle {
                  implicitWidth: statusPill.implicitWidth + Theme.space.gap
                  implicitHeight: Theme.size.mark
                  radius: Theme.radius.tag
                  color: Qt.alpha(fileRow.chosen !== "" ? Theme.success : Theme.error, 0.14)
                  border.color: Qt.alpha(fileRow.chosen !== "" ? Theme.success : Theme.error, 0.45)
                  border.width: 1

                  Label {
                    id: statusPill
                    anchors.centerIn: parent
                    text: fileRow.chosen !== "" ? fileRow.chosen.toUpperCase() : "! CONFLICT"
                    color: fileRow.chosen !== "" ? Theme.success : Theme.error
                    font.bold: true
                    font.pixelSize: Theme.type.header.size
                    font.letterSpacing: Theme.type.header.tracking
                  }
                }
              }
            }

            FocusRing {}

            MouseArea {
              id: fileMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.selectedFileIndex = fileRow.index
            }
          }
        }
      }
    }

    Rectangle {
      visible: !root.compactLayout
      Layout.fillHeight: true
      width: 1
      color: Theme.rim
    }

    // Right branch flow, actions, and hunk-by-hunk viewer
    ColumnLayout {
      Layout.fillWidth: true
      Layout.fillHeight: true
      spacing: 0

      // Top BranchFlowStrip + phone file selector
      ColumnLayout {
        Layout.fillWidth: true
        Layout.margins: Theme.space.inset
        spacing: Theme.space.gap

        BranchFlowStrip {
          Layout.fillWidth: true
          source: root.report && root.report.branch ? String(root.report.branch) : root.activeWorkId
          target: root.report && root.report.base ? String(root.report.base).slice(0, 8) : "HEAD"
          badgeText: root.allResolved
            ? "READY TO COMMIT"
            : (root.files.length - root.resolvedCount) + " CONFLICT" + (root.files.length - root.resolvedCount === 1 ? "" : "S")
          badgeTone: root.allResolved ? Theme.success : Theme.error
          rightText: Omunculus.project
        }

        // Compact file switcher in compact layout
        Flickable {
          visible: root.compactLayout && root.files.length > 0
          Layout.fillWidth: true
          implicitHeight: Theme.size.strip
          clip: true
          contentWidth: phoneFilesRow.implicitWidth
          contentHeight: height
          boundsBehavior: Flickable.StopAtBounds

          Row {
            id: phoneFilesRow
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.space.tight

            Repeater {
              model: root.files
              delegate: Chip {
                required property var modelData
                required property int index
                readonly property string pathText: String(modelData.path || "")
                readonly property bool resolved: !!root.fileResolutions[pathText]
                tonal: true
                text: (resolved ? "✓ " : "! ") + pathText
                checked: index === root.selectedFileIndex
                alert: !resolved
                accent: resolved ? Theme.success : Theme.error
                onClicked: root.selectedFileIndex = index
              }
            }
          }
        }

        // Action-first buttons bar
        Flow {
          Layout.fillWidth: true
          spacing: Theme.space.tight

          Chip {
            icon: "check"
            text: "ACCEPT CURRENT"
            accent: Theme.secondary
            checked: root.activeStrategy === "current"
            enabled: !root.busy && root.activePath !== ""
            onClicked: root.applyStrategyAndAdvance("current")
          }

          Chip {
            icon: "check"
            text: "ACCEPT INCOMING"
            accent: Theme.warning
            checked: root.activeStrategy === "incoming"
            enabled: !root.busy && root.activePath !== ""
            onClicked: root.applyStrategyAndAdvance("incoming")
          }

          Chip {
            icon: "compare"
            text: "ACCEPT BOTH"
            accent: Theme.primary
            checked: root.activeStrategy === "both"
            enabled: !root.busy && root.activePath !== ""
            onClicked: root.applyStrategyAndAdvance("both")
          }

          Chip {
            icon: "check"
            text: root.busy ? "APPLYING..." : "COMMIT RESOLUTION"
            accent: Theme.success
            checked: root.allResolved
            reason: root.allResolved ? "" : "choose a resolution for every conflicted file first"
            enabled: !root.busy && root.allResolved
            onClicked: root.commitResolutions()
          }

          Chip {
            tonal: true
            icon: "close"
            text: "ABORT MERGE"
            accent: Theme.error
            alert: true
            enabled: !root.busy
            onClicked: root.abortMerge()
          }

          Chip {
            tonal: true
            icon: "git-branch"
            text: "ASK AGENT TO REBASE"
            enabled: !root.busy
            onClicked: root.askAgentToRebase()
          }
        }

        Label {
          visible: root.errorText !== ""
          Layout.fillWidth: true
          text: root.errorText
          color: Theme.error
          font.pixelSize: Theme.type.log.size
          wrapMode: Text.WordWrap
        }
      }

      Rectangle { Layout.fillWidth: true; height: 1; color: Theme.rim }

      // Hunk-by-hunk viewer
      ScrollPage {
        id: hunkScroll
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: 0
        contentWidth: width
        contentHeight: hunkColumn.implicitHeight + Theme.space.page * 2

        ColumnLayout {
          id: hunkColumn
          x: Theme.space.page
          y: Theme.space.inset
          width: Math.max(0, hunkScroll.width - Theme.space.page * 2)
          spacing: Theme.space.block

          RowLayout {
            Layout.fillWidth: true
            spacing: Theme.space.gap

            Label {
              Layout.fillWidth: true
              Layout.minimumWidth: 0
              text: root.activePath
              color: Theme.foreground
              font.bold: true
              font.pixelSize: Theme.type.cardBody.size
              elide: Text.ElideMiddle
            }

            Label {
              visible: root.activeStrategy !== ""
              text: "SELECTED: " + root.activeStrategy.toUpperCase()
              color: Theme.success
              font.bold: true
              font.pixelSize: Theme.type.header.size
              font.letterSpacing: Theme.type.header.tracking
            }
          }

          // Fallback card when a conflict has no inline text hunks
          Rectangle {
            visible: root.activeFile !== null && (!Array.isArray(root.activeFile.hunks) || root.activeFile.hunks.length === 0)
            Layout.fillWidth: true
            implicitHeight: noHunksLabel.implicitHeight + Theme.space.inset * 2
            radius: Theme.radius.card
            color: Theme.surface
            border.color: Theme.rim
            border.width: 1

            Label {
              id: noHunksLabel
              anchors {
                fill: parent
                margins: Theme.space.inset
              }
              wrapMode: Text.WordWrap
              text: "No inline conflict markers were extracted for this file (binary or add/delete conflict). Choose Accept Current, Accept Incoming, or Accept Both above."
              color: Theme.dim
              font.pixelSize: Theme.type.body.size
            }
          }

          // Hunk cards (`<<<<<<< current` / `=======` / `>>>>>>> incoming`)
          Repeater {
            model: root.activeFile && Array.isArray(root.activeFile.hunks) ? root.activeFile.hunks : []
            delegate: Rectangle {
              id: hunkCard
              required property var modelData
              required property int index
              readonly property bool keepCurrent: root.activeStrategy === "" || root.activeStrategy === "current" || root.activeStrategy === "both"
              readonly property bool keepIncoming: root.activeStrategy === "" || root.activeStrategy === "incoming" || root.activeStrategy === "both"

              Layout.fillWidth: true
              implicitHeight: hunkBody.implicitHeight + Theme.space.gap * 2
              radius: Theme.radius.card
              color: Theme.surface
              border.color: Theme.rim
              border.width: 1

              ColumnLayout {
                id: hunkBody
                anchors {
                  fill: parent
                  margins: Theme.space.gap
                }
                spacing: Theme.space.line

                RowLayout {
                  Layout.fillWidth: true
                  spacing: Theme.space.gap

                  Label {
                    Layout.fillWidth: true
                    text: "HUNK #" + ((hunkCard.modelData.index !== undefined ? Number(hunkCard.modelData.index) : hunkCard.index) + 1)
                    color: Theme.faint
                    font.bold: true
                    font.pixelSize: Theme.type.header.size
                    font.letterSpacing: Theme.type.header.tracking
                  }

                  Label {
                    visible: root.activeStrategy !== ""
                    text: root.activeStrategy === "both" ? "KEEPING BOTH" : ("KEEPING " + root.activeStrategy.toUpperCase())
                    color: Theme.success
                    font.bold: true
                    font.pixelSize: Theme.type.header.size
                    font.letterSpacing: Theme.type.header.tracking
                  }
                }

                // <<<<<<< current block
                Rectangle {
                  Layout.fillWidth: true
                  implicitHeight: currentCol.implicitHeight + Theme.space.gap * 2
                  radius: Theme.radius.ctrl
                  color: Qt.alpha(Theme.secondary, hunkCard.keepCurrent ? 0.12 : 0.04)
                  border.color: Qt.alpha(Theme.secondary, hunkCard.keepCurrent ? 0.45 : 0.18)
                  border.width: 1
                  opacity: hunkCard.keepCurrent ? 1 : 0.45

                  ColumnLayout {
                    id: currentCol
                    anchors {
                      fill: parent
                      margins: Theme.space.gap
                    }
                    spacing: Theme.space.line

                    Label {
                      Layout.fillWidth: true
                      text: "<<<<<<< current"
                      color: Theme.secondary
                      font.bold: true
                      font.pixelSize: Theme.type.header.size
                    }

                    Label {
                      Layout.fillWidth: true
                      wrapMode: Text.WrapAnywhere
                      text: String(hunkCard.modelData.current || "")
                      color: Theme.foreground
                      font.pixelSize: Theme.type.body.size
                    }
                  }
                }

                // ======= divider
                RowLayout {
                  Layout.fillWidth: true
                  spacing: Theme.space.tight

                  Rectangle { Layout.fillWidth: true; height: 1; color: Theme.rimStrong }
                  Label {
                    text: "======="
                    color: Theme.faint
                    font.bold: true
                    font.pixelSize: Theme.type.header.size
                  }
                  Rectangle { Layout.fillWidth: true; height: 1; color: Theme.rimStrong }
                }

                // >>>>>>> incoming block
                Rectangle {
                  Layout.fillWidth: true
                  implicitHeight: incomingCol.implicitHeight + Theme.space.gap * 2
                  radius: Theme.radius.ctrl
                  color: Qt.alpha(Theme.warning, hunkCard.keepIncoming ? 0.12 : 0.04)
                  border.color: Qt.alpha(Theme.warning, hunkCard.keepIncoming ? 0.45 : 0.18)
                  border.width: 1
                  opacity: hunkCard.keepIncoming ? 1 : 0.45

                  ColumnLayout {
                    id: incomingCol
                    anchors {
                      fill: parent
                      margins: Theme.space.gap
                    }
                    spacing: Theme.space.line

                    Label {
                      Layout.fillWidth: true
                      wrapMode: Text.WrapAnywhere
                      text: String(hunkCard.modelData.incoming || "")
                      color: Theme.foreground
                      font.pixelSize: Theme.type.body.size
                    }

                    Label {
                      Layout.fillWidth: true
                      text: ">>>>>>> incoming"
                      color: Theme.warning
                      font.bold: true
                      font.pixelSize: Theme.type.header.size
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
  }
}
