pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts

// SecretPromptDialog collects an ephemeral secret value (or omapass account
// reference) for a pending `secret_input` request. Pure UI component: never
// imports client modules, clears any typed secret on submit or close, and
// caps its height to the window overlay with internal scrolling.
Item {
  id: root
  width: 0
  height: 0

  property bool open: false
  property string projectId: ""
  property string requestId: ""
  property string secretName: ""
  property string secretLabel: ""
  property string reason: ""
  property bool oneShot: true
  property int ttlSeconds: 300
  property var omapassAccounts: []
  property bool sending: false
  property string errorText: ""

  signal submitted(string value, string omapassAccount)
  signal denied()
  signal dismissed()

  property bool showValue: false
  property string mode: "manual"
  property string selectedAccount: ""

  readonly property bool hasOmapass: Array.isArray(omapassAccounts) && omapassAccounts.length > 0
  readonly property var omapassOptions: hasOmapass
    ? omapassAccounts.map(acc => String(acc && acc.account ? acc.account : "")).filter(a => a !== "")
    : []
  readonly property string activeMode: hasOmapass ? mode : "manual"
  readonly property bool valid: activeMode === "omapass"
    ? selectedAccount !== ""
    : secretInput.text.length > 0
  readonly property string ttlLabel: ttlSeconds > 0
    ? (ttlSeconds >= 60 ? Math.round(ttlSeconds / 60) + "m TTL" : ttlSeconds + "s TTL")
    : ""
  readonly property string badgeText: (oneShot ? "ONE-SHOT · RAM ONLY" : "EPHEMERAL · RAM ONLY")
    + (ttlLabel !== "" ? " · " + ttlLabel : "")

  function clearSecret() {
    secretInput.text = ""
    showValue = false
  }

  function submitCurrent() {
    if (!valid || sending)
      return
    if (activeMode === "omapass") {
      submitted("", selectedAccount)
      return
    }
    const value = secretInput.text
    clearSecret()
    submitted(value, "")
  }

  onOpenChanged: {
    if (open) {
      clearSecret()
      mode = "manual"
      if (omapassOptions.length > 0 && omapassOptions.indexOf(selectedAccount) < 0)
        selectedAccount = omapassOptions[0]
      modal.open()
    } else {
      clearSecret()
      if (modal.opened || modal.visible)
        modal.close()
    }
  }

  onOmapassAccountsChanged: {
    if (omapassOptions.length > 0 && omapassOptions.indexOf(selectedAccount) < 0)
      selectedAccount = omapassOptions[0]
    else if (omapassOptions.length === 0)
      selectedAccount = ""
  }

  ModalDialog {
    id: modal
    maxWidth: Theme.size.modalWidth
    edge: Theme.primary

    onOpened: {
      if (root.activeMode === "manual")
        secretInput.forceActiveFocus()
    }

    onClosed: {
      root.clearSecret()
      if (root.open) {
        root.open = false
        root.dismissed()
      }
    }

    contentItem: Item {
      id: frame
      implicitWidth: modal.width
      implicitHeight: Math.min(
        form.implicitHeight + Theme.space.page * 2,
        (modal.parent ? modal.parent.height : Theme.size.paletteHeight) - Theme.size.control
      )

      ScrollPage {
        id: bodyScroll
        anchors {
          fill: parent
          margins: Theme.space.page
        }
        contentWidth: width
        contentHeight: form.implicitHeight

        ColumnLayout {
          id: form
          width: bodyScroll.width
          spacing: Theme.space.block

          // Header: key icon, secret label/name, and RAM-only badge
          RowLayout {
            Layout.fillWidth: true
            spacing: Theme.space.gap

            Rectangle {
              Layout.alignment: Qt.AlignTop
              implicitWidth: Theme.size.avatarMd
              implicitHeight: Theme.size.avatarMd
              radius: Theme.radius.ctrl
              color: Qt.alpha(Theme.primary, 0.12)
              border.color: Qt.alpha(Theme.primary, 0.45)
              border.width: 1

              Icon {
                anchors.centerIn: parent
                name: "key"
                size: Theme.type.cardBody.size
                color: Theme.primary
              }
            }

            ColumnLayout {
              Layout.fillWidth: true
              Layout.minimumWidth: 0
              spacing: Theme.space.line

              Label {
                Layout.fillWidth: true
                text: root.secretLabel !== "" ? root.secretLabel : (root.secretName !== "" ? root.secretName : "Secret input required")
                color: Theme.foreground
                font.bold: true
                font.pixelSize: Theme.type.cardBody.size
                elide: Text.ElideRight
              }

              Flow {
                Layout.fillWidth: true
                spacing: Theme.space.tight

                Rectangle {
                  implicitWidth: badgeLabel.implicitWidth + Theme.space.inset
                  implicitHeight: Theme.size.mark + Theme.space.line
                  radius: Theme.radius.tag
                  color: Qt.alpha(Theme.primary, 0.14)
                  border.color: Qt.alpha(Theme.primary, 0.45)
                  border.width: 1

                  Label {
                    id: badgeLabel
                    anchors.centerIn: parent
                    text: root.badgeText
                    color: Theme.primary
                    font.bold: true
                    font.pixelSize: Theme.type.header.size
                    font.letterSpacing: Theme.type.header.tracking
                  }
                }

                Rectangle {
                  visible: root.secretName !== ""
                  implicitWidth: envLabel.implicitWidth + Theme.space.inset
                  implicitHeight: Theme.size.mark + Theme.space.line
                  radius: Theme.radius.tag
                  color: Theme.surface
                  border.color: Theme.rimStrong
                  border.width: 1

                  Label {
                    id: envLabel
                    anchors.centerIn: parent
                    text: "$" + root.secretName
                    color: Theme.foreground
                    font.bold: true
                    font.pixelSize: Theme.type.header.size
                    font.letterSpacing: Theme.type.header.tracking
                  }
                }

                Label {
                  visible: root.projectId !== ""
                  text: root.projectId
                  color: Theme.dim
                  font.pixelSize: Theme.type.log.size
                }
              }
            }
          }

          Rectangle { Layout.fillWidth: true; height: 1; color: Theme.rim }

          // Reason explaining why the agent requested this secret
          Label {
            visible: root.reason !== ""
            Layout.fillWidth: true
            text: root.reason
            color: Theme.foreground
            font.pixelSize: Theme.type.body.size
            wrapMode: Text.WordWrap
          }

          // Input mode selector when omapass accounts are available
          Flow {
            visible: root.hasOmapass
            Layout.fillWidth: true
            spacing: Theme.space.tight

            Chip {
              text: "ENTER ONCE"
              icon: "key"
              checked: root.activeMode === "manual"
              enabled: !root.sending
              onClicked: {
                root.mode = "manual"
                Qt.callLater(() => secretInput.forceActiveFocus())
              }
            }

            Chip {
              text: "PICK FROM OMAPASS"
              icon: "shield"
              checked: root.activeMode === "omapass"
              enabled: !root.sending
              onClicked: {
                root.mode = "omapass"
                root.clearSecret()
              }
            }
          }

          // Masked input mode
          ColumnLayout {
            visible: root.activeMode === "manual"
            Layout.fillWidth: true
            spacing: Theme.space.tight

            Caption {
              text: root.secretName !== "" ? ("SECRET FOR $" + root.secretName.toUpperCase()) : "SECRET VALUE"
            }

            InputFrame {
              Layout.fillWidth: true
              implicitHeight: Theme.size.control
              focused: secretInput.activeFocus
              invalid: root.errorText !== ""

              RowLayout {
                anchors {
                  fill: parent
                  leftMargin: Theme.space.inset
                  rightMargin: Theme.space.tight
                }
                spacing: Theme.space.tight

                TextInput {
                  id: secretInput
                  Layout.fillWidth: true
                  Layout.alignment: Qt.AlignVCenter
                  clip: true
                  enabled: !root.sending
                  echoMode: root.showValue ? TextInput.Normal : TextInput.Password
                  font.family: Theme.fontFamily
                  font.pixelSize: Theme.type.input.size
                  color: Theme.foreground
                  selectionColor: Theme.primary
                  selectedTextColor: Theme.badgeForeground
                  selectByMouse: true
                  Keys.onPressed: Typing.mark()
                  onAccepted: root.submitCurrent()

                  Label {
                    anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                    visible: secretInput.text.length === 0
                    text: "Enter secret value..."
                    color: Theme.placeholder
                    font.pixelSize: Theme.type.body.size
                  }
                }

                IconButton {
                  Layout.alignment: Qt.AlignVCenter
                  quiet: true
                  name: root.showValue ? "close" : "spark"
                  highlighted: root.showValue
                  tip: root.showValue ? "Hide secret value" : "Show secret value"
                  enabled: !root.sending
                  onClicked: root.showValue = !root.showValue
                }
              }
            }
          }

          // Omapass account selector mode
          ColumnLayout {
            visible: root.activeMode === "omapass"
            Layout.fillWidth: true
            spacing: Theme.space.tight

            Caption { text: "OMAPASS ACCOUNT" }

            Dropdown {
              Layout.fillWidth: true
              options: root.omapassOptions
              current: root.selectedAccount
              describe: account => {
                const hit = (root.omapassAccounts || []).find(acc => acc && acc.account === account)
                return hit && hit.folder ? (hit.folder + " / " + account) : account
              }
              reason: root.sending ? "Sending secret..." : ""
              onPicked: account => root.selectedAccount = account
            }

            Label {
              Layout.fillWidth: true
              text: "Resolved server-side outside the sandbox"
              color: Theme.dim
              font.pixelSize: Theme.type.log.size
              wrapMode: Text.WordWrap
            }
          }

          // Security guarantee caption
          Rectangle {
            Layout.fillWidth: true
            implicitHeight: securityRow.implicitHeight + Theme.space.gap * 2
            radius: Theme.radius.ctrl
            color: Theme.surface
            border.color: Theme.rim
            border.width: 1

            RowLayout {
              id: securityRow
              anchors {
                left: parent.left
                right: parent.right
                top: parent.top
                margins: Theme.space.gap
              }
              spacing: Theme.space.gap

              Icon {
                Layout.alignment: Qt.AlignTop
                name: "shield"
                size: Theme.type.cardBody.size
                color: Theme.success
              }

              Label {
                Layout.fillWidth: true
                text: "Held in memory only · never saved to SQLite, logs, or shown to the model. Injected as $" + (root.secretName || "SECRET") + "."
                color: Theme.dim
                font.pixelSize: Theme.type.log.size
                wrapMode: Text.WordWrap
              }
            }
          }

          FieldError {
            Layout.fillWidth: true
            text: root.errorText
          }

          RowLayout {
            Layout.fillWidth: true
            spacing: Theme.space.gap

            TraceButton {
              role: "guarded"
              dense: true
              icon: "close"
              text: "DENY"
              enabled: !root.sending
              onClicked: {
                root.clearSecret()
                root.denied()
              }
            }
            Item { Layout.fillWidth: true }
            TraceButton {
              role: "action"
              dense: true
              text: "CANCEL"
              onClicked: {
                root.clearSecret()
                modal.close()
              }
            }
            TraceButton {
              role: "primary"
              dense: true
              filled: root.valid && !root.sending
              icon: "key"
              text: root.sending ? "SENDING..." : "PROVIDE SECRET"
              sending: root.sending
              enabled: root.valid && !root.sending
              onClicked: root.submitCurrent()
            }
          }
        }
      }
    }
  }
}
