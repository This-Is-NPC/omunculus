pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "kit/ui"
import "kit/views"

// OnboardingView is the Obsidian first-run screen for a project with no chat
// yet: readiness checklist cards (workspace, server/nodes, agents/models),
// four clickable starter workflow cards, and a live Composer pinned at the
// bottom so writing a message is always one keystroke away.
Item {
  id: root

  property bool phone: Omunculus.phone

  signal starterPicked(string prompt)
  signal dismissed()

  readonly property int columnWidth: 760
  readonly property real sideMargin: phone ? Theme.space.gap : Theme.space.page
  readonly property real outerInset: root.width > root.sideMargin * 2 ? Math.max(root.sideMargin, (root.width - root.columnWidth) / 2) : 0
  readonly property var setup: Omunculus.setup
  readonly property var workspaces: setup && Array.isArray(setup.workspaces) ? setup.workspaces : []
  readonly property var agents: setup && Array.isArray(setup.agents) ? setup.agents : []
  readonly property string defaultAgent: setup && setup.default_agent ? String(setup.default_agent) : (Omunculus.talk.startAgent || Omunculus.talk.agent || "")
  readonly property string workspaceLabel: {
    if (!setup)
      return "Reading project workspace..."
    if (workspaces.length > 0)
      return workspaces[0].name || workspaces[0].root || "Detected"
    if (setup.root && String(setup.root) !== "")
      return String(setup.root)
    return "No workspace configured"
  }
  readonly property bool workspaceReady: !!setup && (workspaces.length > 0 || (!!setup.root && String(setup.root) !== ""))
  readonly property int peerNodeCount: Array.isArray(Omunculus.registry.nodes) ? Omunculus.registry.nodes.length : 0
  readonly property string serverDetail: {
    if (!Omunculus.connected)
      return "Server unreachable"
    if (peerNodeCount > 0)
      return "Connected" + Theme.type.meta.separator + peerNodeCount + (peerNodeCount === 1 ? " peer node" : " peer nodes")
    return "Local server online"
  }
  readonly property int distinctModelsCount: {
    const seen = {}
    let count = 0
    for (let i = 0; i < agents.length; i++) {
      const m = agents[i] && agents[i].model ? String(agents[i].model) : ""
      if (m !== "" && !seen[m]) {
        seen[m] = true
        count += 1
      }
    }
    return count
  }
  readonly property string agentsDetail: {
    if (!setup)
      return "Loading team configuration..."
    if (agents.length === 0)
      return "No agents configured"
    const modelPart = distinctModelsCount > 0
      ? Theme.type.meta.separator + distinctModelsCount + (distinctModelsCount === 1 ? " model" : " models")
      : ""
    return agents.length + (agents.length === 1 ? " agent" : " agents") + modelPart
  }

  readonly property var starterCards: [
    {
      title: "/delivery",
      badge: "WORKFLOW",
      icon: "workflow",
      description: "Plan, implement, and verify a complete feature end to end.",
      prompt: "/delivery "
    },
    {
      title: "/fix",
      badge: "WORKFLOW",
      icon: "tools",
      description: "Investigate a bug, add a regression test, and ship a verified fix.",
      prompt: "/fix "
    },
    {
      title: "Audit Codebase",
      badge: "PROMPT",
      icon: "shield",
      description: "Review architecture, reliability, and security risks with a prioritized plan.",
      prompt: "Audit this codebase for architecture, reliability, and security risks and propose a prioritized action plan."
    },
    {
      title: "/job",
      badge: "SCHEDULE",
      icon: "clock",
      description: "Create a recurring scheduled job that runs automatically.",
      prompt: "/job"
    }
  ]

  function fillComposer(prompt) {
    onboardingComposer.text = String(prompt || "")
    onboardingComposer.forceActiveFocus()
  }

  anchors.fill: parent
  clip: true

  ColumnLayout {
    anchors {
      fill: parent
      leftMargin: root.outerInset
      rightMargin: root.outerInset
    }
    spacing: Theme.space.gap

    ScrollPage {
      id: scroll
      clip: true
      Layout.fillWidth: true
      Layout.fillHeight: true
      Layout.minimumHeight: 0
      Layout.preferredHeight: 0
      contentWidth: width
      flickableDirection: Flickable.VerticalFlick
      contentHeight: contentColumn.implicitHeight

      ColumnLayout {
        id: contentColumn
        x: 0
        y: 0
        width: scroll.width
        spacing: Theme.space.section

        // Top greeting + dismiss action
        RowLayout {
          Layout.fillWidth: true
          Layout.topMargin: Theme.space.page
          spacing: Theme.space.gap

          ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: Theme.space.line

            RowLayout {
              Layout.fillWidth: true
              spacing: Theme.space.tight
              Dot {
                size: Theme.size.dot
                tone: Omunculus.talk.toneOf(root.defaultAgent)
              }
              Label {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                elide: Text.ElideRight
                text: (root.defaultAgent || "CONCIERGE").toUpperCase() + Theme.type.meta.separator + "READY"
                color: Theme.faint
                font.bold: true
                font.pixelSize: Theme.type.header.size
                font.letterSpacing: Theme.type.section.tracking
              }
            }

            Label {
              Layout.fillWidth: true
              Layout.minimumWidth: 0
              text: "Welcome to " + Omunculus.project
              color: Theme.foreground
              font.bold: true
              font.pixelSize: Theme.type.cardBody.size
              elide: Text.ElideRight
            }

            Label {
              Layout.fillWidth: true
              Layout.minimumWidth: 0
              wrapMode: Text.WordWrap
              text: "Check environment readiness below, launch a starter workflow, or type directly into the composer."
              color: Theme.dim
              font.pixelSize: Theme.type.log.size
            }
          }

          Chip {
            Layout.alignment: Qt.AlignVCenter
            tonal: true
            text: "PLAIN CHAT"
            tip: "hide onboarding cards for this project"
            onClicked: root.dismissed()
          }
        }

        // Readiness checklist cards
        ColumnLayout {
          Layout.fillWidth: true
          spacing: Theme.space.tight

          Kicker {
            Layout.fillWidth: true
            text: "READINESS CHECKLIST"
          }

          GridLayout {
            Layout.fillWidth: true
            columns: root.phone || scroll.width < 560 ? 1 : 3
            columnSpacing: Theme.space.gap
            rowSpacing: Theme.space.gap

            // 1. Workspace detected
            Rectangle {
              Layout.fillWidth: true
              Layout.fillHeight: true
              Layout.minimumWidth: 0
              clip: true
              implicitHeight: Math.max(Theme.size.cardMin, wsCol.implicitHeight + Theme.space.inset * 2)
              radius: Theme.radius.card
              color: Theme.surface
              border.color: Theme.rim
              border.width: 1

              ColumnLayout {
                id: wsCol
                anchors {
                  left: parent.left
                  right: parent.right
                  top: parent.top
                  margins: Theme.space.inset
                }
                spacing: Theme.space.tight

                RowLayout {
                  Layout.fillWidth: true
                  spacing: Theme.space.tight
                  Icon {
                    name: root.workspaceReady ? "check" : "folder"
                    size: Theme.type.body.size
                    color: root.workspaceReady ? Theme.success : Theme.warning
                  }
                  Label {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    elide: Text.ElideRight
                    text: "WORKSPACE"
                    color: Theme.faint
                    font.bold: true
                    font.pixelSize: Theme.type.header.size
                    font.letterSpacing: Theme.type.header.tracking
                  }
                }

                Label {
                  Layout.fillWidth: true
                  Layout.minimumWidth: 0
                  text: root.workspaceReady ? "Workspace detected" : "Workspace pending"
                  color: Theme.foreground
                  font.bold: true
                  font.pixelSize: Theme.type.body.size
                  elide: Text.ElideRight
                }

                Label {
                  Layout.fillWidth: true
                  Layout.minimumWidth: 0
                  text: root.workspaceLabel
                  color: Theme.dim
                  font.pixelSize: Theme.type.log.size
                  elide: Text.ElideMiddle
                }
              }
            }

            // 2. Server & Nodes status
            Rectangle {
              Layout.fillWidth: true
              Layout.fillHeight: true
              Layout.minimumWidth: 0
              clip: true
              implicitHeight: Math.max(Theme.size.cardMin, srvCol.implicitHeight + Theme.space.inset * 2)
              radius: Theme.radius.card
              color: Theme.surface
              border.color: Theme.rim
              border.width: 1

              ColumnLayout {
                id: srvCol
                anchors {
                  left: parent.left
                  right: parent.right
                  top: parent.top
                  margins: Theme.space.inset
                }
                spacing: Theme.space.tight

                RowLayout {
                  Layout.fillWidth: true
                  spacing: Theme.space.tight
                  Icon {
                    name: "server"
                    size: Theme.type.body.size
                    color: Omunculus.connected ? Theme.success : Theme.error
                  }
                  Label {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    elide: Text.ElideRight
                    text: "SERVER & NODES"
                    color: Theme.faint
                    font.bold: true
                    font.pixelSize: Theme.type.header.size
                    font.letterSpacing: Theme.type.header.tracking
                  }
                }

                Label {
                  Layout.fillWidth: true
                  Layout.minimumWidth: 0
                  text: Omunculus.connected ? "Connected" : "Offline"
                  color: Theme.foreground
                  font.bold: true
                  font.pixelSize: Theme.type.body.size
                  elide: Text.ElideRight
                }

                Label {
                  Layout.fillWidth: true
                  Layout.minimumWidth: 0
                  text: root.serverDetail
                  color: Theme.dim
                  font.pixelSize: Theme.type.log.size
                  elide: Text.ElideRight
                }
              }
            }

            // 3. Configured agents & models
            Rectangle {
              Layout.fillWidth: true
              Layout.fillHeight: true
              Layout.minimumWidth: 0
              clip: true
              implicitHeight: Math.max(Theme.size.cardMin, agCol.implicitHeight + Theme.space.inset * 2)
              radius: Theme.radius.card
              color: Theme.surface
              border.color: Theme.rim
              border.width: 1

              ColumnLayout {
                id: agCol
                anchors {
                  left: parent.left
                  right: parent.right
                  top: parent.top
                  margins: Theme.space.inset
                }
                spacing: Theme.space.tight

                RowLayout {
                  Layout.fillWidth: true
                  spacing: Theme.space.tight
                  Icon {
                    name: "cpu"
                    size: Theme.type.body.size
                    color: root.agents.length > 0 ? Theme.primary : Theme.warning
                  }
                  Label {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    elide: Text.ElideRight
                    text: "AGENTS & MODELS"
                    color: Theme.faint
                    font.bold: true
                    font.pixelSize: Theme.type.header.size
                    font.letterSpacing: Theme.type.header.tracking
                  }
                }

                Label {
                  Layout.fillWidth: true
                  Layout.minimumWidth: 0
                  text: root.defaultAgent !== "" ? "Default: " + root.defaultAgent : "Team setup"
                  color: Theme.foreground
                  font.bold: true
                  font.pixelSize: Theme.type.body.size
                  elide: Text.ElideRight
                }

                Label {
                  Layout.fillWidth: true
                  Layout.minimumWidth: 0
                  text: root.agentsDetail
                  color: Theme.dim
                  font.pixelSize: Theme.type.log.size
                  elide: Text.ElideRight
                }
              }
            }
          }
        }

        // 4 Starter workflow cards
        ColumnLayout {
          Layout.fillWidth: true
          Layout.bottomMargin: Theme.space.page
          spacing: Theme.space.tight

          Kicker {
            Layout.fillWidth: true
            text: "STARTER WORKFLOWS"
          }

          GridLayout {
            Layout.fillWidth: true
            columns: root.phone || scroll.width < 520 ? 1 : 2
            columnSpacing: Theme.space.gap
            rowSpacing: Theme.space.gap

            Repeater {
              model: root.starterCards
              delegate: Rectangle {
                id: card
                required property var modelData
                readonly property bool hovered: cardArea.containsMouse

                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumWidth: 0
                clip: true
                implicitHeight: Math.max(Theme.size.cardMin, cardBody.implicitHeight + Theme.space.inset * 2)
                radius: Theme.radius.card
                color: hovered ? Theme.elevated : Theme.surface
                border.color: hovered ? Theme.rimStrong : Theme.rim
                border.width: 1
                activeFocusOnTab: true
                Keys.onReturnPressed: root.starterPicked(card.modelData.prompt)
                Keys.onSpacePressed: root.starterPicked(card.modelData.prompt)

                Behavior on color { ColorAnimation { duration: Theme.reducedMotion ? 0 : 100 } }
                Behavior on border.color { ColorAnimation { duration: Theme.reducedMotion ? 0 : 100 } }

                ColumnLayout {
                  id: cardBody
                  anchors {
                    left: parent.left
                    right: parent.right
                    top: parent.top
                    margins: Theme.space.inset
                  }
                  spacing: Theme.space.tight

                  RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space.tight

                    Icon {
                      name: card.modelData.icon
                      size: Theme.type.input.chevron
                      color: card.hovered ? Theme.primary : Theme.secondary
                    }

                    Label {
                      Layout.fillWidth: true
                      Layout.minimumWidth: 0
                      text: card.modelData.title
                      color: Theme.foreground
                      font.bold: true
                      font.pixelSize: Theme.type.cardBody.size
                      elide: Text.ElideRight
                    }

                    Rectangle {
                      implicitWidth: badgeText.implicitWidth + Theme.space.gap
                      implicitHeight: Theme.size.mark
                      radius: Theme.radius.tag
                      color: Theme.canvas
                      border.color: Theme.rim
                      border.width: 1

                      Label {
                        id: badgeText
                        anchors.centerIn: parent
                        text: card.modelData.badge
                        color: Theme.faint
                        font.pixelSize: Theme.type.header.size
                        font.letterSpacing: Theme.type.header.tracking
                      }
                    }
                  }

                  Label {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    wrapMode: Text.WordWrap
                    text: card.modelData.description
                    color: Theme.dim
                    font.pixelSize: Theme.type.log.size
                  }
                }

                FocusRing {}

                MouseArea {
                  id: cardArea
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.starterPicked(card.modelData.prompt)
                }
              }
            }
          }
        }
      }
    }

    // Pinned bottom Composer so the user can always start chatting immediately.
    Rectangle {
      Layout.fillWidth: true
      Layout.preferredHeight: 1
      Layout.minimumHeight: 1
      height: 1
      color: Theme.rim
    }

    ColumnLayout {
      id: composerBox
      Layout.fillWidth: true
      Layout.preferredHeight: implicitHeight
      Layout.minimumHeight: implicitHeight
      Layout.bottomMargin: Theme.space.inset
      spacing: Theme.space.line

      Label {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        visible: !Omunculus.canWrite
        wrapMode: Text.WordWrap
        text: Omunculus.readOnlyReason
        color: Theme.dim
        font.pixelSize: Theme.type.log.size
      }

      Composer {
        id: onboardingComposer
        objectName: "onboardingComposer"
        Layout.fillWidth: true
        Layout.preferredHeight: implicitHeight
        Layout.minimumHeight: implicitHeight
        app: Omunculus.talk
        starting: true
        enabled: Omunculus.canWrite
        onJobWanted: message => Omunculus.openJobForm(message)
      }

      Label {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        visible: Omunculus.canWrite
        wrapMode: Text.WordWrap
        text: "Starts the primary chat" + Theme.type.meta.separator + "type /job to schedule work"
        color: Theme.faint
        font.pixelSize: Theme.type.log.size
      }
    }
  }
}
