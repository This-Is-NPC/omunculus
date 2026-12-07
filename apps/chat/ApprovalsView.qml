pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "kit/client/Requests.js" as Requests
import "kit/client/Time.js" as Time
import "kit/ui"

// ApprovalsView is the Obsidian master-detail cross-project Approvals Queue:
// filter chips (Pending, Approved, Denied, All), 64px master cards on the
// left, and an action-first detail pane on the right with Approve / Deny
// controls, optional deny rationale input, BranchFlowStrip, and work changes
// / diff preview.
Item {
  id: root

  property bool phone: Omunculus.phone
  readonly property bool compactLayout: phone || width < 760
  property string activeFilter: "pending"
  property string selectedId: ""
  property bool submitting: false
  property string submitError: ""
  property bool showSecretValue: false
  // Request id -> { status: "approved"|"denied", rationale, at } for immediate optimistic feedback.
  property var localDecisions: ({})
  // "projectId:workId" -> { loading, error, data } for work diff/conflict previews.
  property var workPreviews: ({})

  function statusOf(entry) {
    if (!entry)
      return "pending"
    const local = localDecisions[entry.id]
    if (local && local.status)
      return local.status
    if (entry.pending)
      return "pending"
    const req = entry.request || {}
    const rawStatus = String(req.status || "").toLowerCase()
    const replyOption = req.reply && req.reply.option ? String(req.reply.option) : ""
    const replyBody = req.reply && req.reply.body ? String(req.reply.body) : ""
    if (rawStatus === "denied" || rawStatus === "rejected" || rawStatus === "cancelled"
        || (replyOption !== "" && Requests.negative(replyOption))
        || /\b(deny|denied|reject|rejected)\b/i.test(replyBody))
      return "denied"
    return "approved"
  }

  readonly property var allItems: {
    const src = Omunculus.approvalRequests || []
    return src.map(entry => Object.assign({}, entry, { resolvedStatus: statusOf(entry) }))
  }

  readonly property var counts: {
    let pending = 0
    let approved = 0
    let denied = 0
    for (let i = 0; i < allItems.length; i++) {
      const st = allItems[i].resolvedStatus
      if (st === "pending")
        pending += 1
      else if (st === "denied")
        denied += 1
      else
        approved += 1
    }
    return { pending: pending, approved: approved, denied: denied, all: allItems.length }
  }

  readonly property var filteredItems: {
    if (activeFilter === "all")
      return allItems
    return allItems.filter(entry => entry.resolvedStatus === activeFilter)
  }

  readonly property var selectedItem: {
    if (selectedId !== "") {
      const found = filteredItems.find(entry => entry.id === selectedId)
      if (found)
        return found
      const anyFound = allItems.find(entry => entry.id === selectedId)
      if (anyFound && activeFilter === "all")
        return anyFound
    }
    if (!compactLayout && filteredItems.length > 0)
      return filteredItems[0]
    return null
  }

  readonly property var selectedSecret: selectedItem && selectedItem.request
    ? Requests.secretInput(selectedItem.request)
    : null
  readonly property bool isSecretSelected: selectedSecret !== null

  readonly property string previewKey: selectedItem && selectedItem.request && selectedItem.request.work_id
    ? selectedItem.projectId + ":" + selectedItem.request.work_id
    : ""
  readonly property var activePreview: previewKey !== "" ? (workPreviews[previewKey] || null) : null

  readonly property var filterOptions: [
    { key: "pending", label: "Pending" },
    { key: "approved", label: "Approved" },
    { key: "denied", label: "Denied" },
    { key: "all", label: "All" }
  ]

  function chooseOptionFor(entry, isDeny) {
    const req = entry && entry.request ? entry.request : {}
    const choiceList = Requests.choices(req)
    if (choiceList.length === 0)
      return { option: "", path: [] }
    const first = choiceList[0]
    const opts = first.options || []
    if (isDeny) {
      if (opts.indexOf("deny") >= 0)
        return { option: "deny", path: first.path }
      const neg = opts.find(opt => Requests.negative(opt))
      return { option: neg || "", path: first.path }
    }
    if (opts.indexOf("grant") >= 0)
      return { option: "grant", path: first.path }
    if (opts.indexOf("approve") >= 0)
      return { option: "approve", path: first.path }
    const pos = Requests.once(opts, Requests.grants(first))
    return { option: pos.length > 0 ? pos[0] : "", path: first.path }
  }

  function submitDecision(entry, isDeny, explicitOption, explicitPath) {
    if (!entry || submitting)
      return
    const req = entry.request || {}
    const convId = req.conversation_id || ""
    if (convId === "" || entry.socket === "") {
      submitError = "Cannot resolve request without conversation context"
      return
    }
    const picked = explicitOption !== undefined
      ? { option: explicitOption, path: explicitPath || [] }
      : chooseOptionFor(entry, isDeny)
    const noteText = rationaleInput.text.trim()
    const bodyText = noteText !== "" ? noteText : (isDeny ? "Denied" : "Approved")
    const payload = Requests.answer(picked.option, bodyText, picked.path)
    const path = "/v1/projects/" + encodeURIComponent(entry.projectId)
      + "/conversations/" + encodeURIComponent(convId)
      + "/requests/" + encodeURIComponent(entry.id) + "/reply"

    submitting = true
    submitError = ""
    Omunculus.registry.http.call(entry.socket, "POST", path, payload, true, () => {
      submitting = false
      rationaleInput.text = ""
      localDecisions = Object.assign({}, localDecisions, {
        [entry.id]: { status: isDeny ? "denied" : "approved", rationale: bodyText, at: new Date().toISOString() }
      })
      Omunculus.registry.loadProjectRequests({ id: entry.projectId, socket: entry.socket })
      if (entry.projectId === Omunculus.project && Omunculus.talk.loaded)
        Omunculus.talk.refresh()
      Omunculus.client.tell((isDeny ? "Denied request in " : "Approved request in ") + entry.projectId, false)
    }, reason => {
      submitting = false
      submitError = String(reason || "Failed to send decision")
    })
  }

  function submitSecret(entry) {
    if (!entry || submitting || !secretValueInput || secretValueInput.text.length === 0)
      return
    const endpoint = entry.socket || Omunculus.socket || Omunculus.client.socket
    if (!endpoint || endpoint === "") {
      submitError = "Cannot deliver secret without server endpoint"
      return
    }
    const secret = secretValueInput.text
    secretValueInput.text = ""
    showSecretValue = false
    submitting = true
    submitError = ""
    Omunculus.client.http.provideSecret(endpoint, entry.projectId, entry.id, { value: secret }, () => {
      submitting = false
      localDecisions = Object.assign({}, localDecisions, {
        [entry.id]: { status: "approved", rationale: "", at: new Date().toISOString() }
      })
      Omunculus.registry.loadProjectRequests({ id: entry.projectId, socket: endpoint })
      if (entry.projectId === Omunculus.project && Omunculus.talk.loaded)
        Omunculus.talk.refresh()
      Omunculus.client.tell("Provided ephemeral secret in " + entry.projectId, false)
    }, reason => {
      submitting = false
      submitError = String(reason || "Failed to deliver secret")
    })
  }

  function fetchWorkPreview(entry) {
    if (!entry || !entry.request || !entry.request.work_id || entry.socket === "")
      return
    const workId = String(entry.request.work_id)
    const key = entry.projectId + ":" + workId
    if (workPreviews[key] && (workPreviews[key].loading || workPreviews[key].data))
      return
    workPreviews = Object.assign({}, workPreviews, { [key]: { loading: true, error: "", data: null } })
    const path = "/v1/projects/" + encodeURIComponent(entry.projectId) + "/works/" + encodeURIComponent(workId) + "/conflicts"
    Omunculus.registry.http.call(entry.socket, "GET", path, null, false, data => {
      workPreviews = Object.assign({}, workPreviews, { [key]: { loading: false, error: "", data: data } })
    }, reason => {
      workPreviews = Object.assign({}, workPreviews, { [key]: { loading: false, error: String(reason || ""), data: null } })
    })
  }

  function consumePendingTarget() {
    if (Omunculus.pendingApprovalId !== "") {
      selectedId = Omunculus.pendingApprovalId
      activeFilter = "pending"
      Omunculus.pendingApprovalId = ""
    }
  }

  Component.onCompleted: {
    consumePendingTarget()
    if (selectedItem)
      fetchWorkPreview(selectedItem)
  }

  onSelectedItemChanged: {
    submitError = ""
    showSecretValue = false
    if (secretValueInput)
      secretValueInput.text = ""
    if (selectedItem)
      fetchWorkPreview(selectedItem)
  }

  Connections {
    target: Omunculus
    function onPendingApprovalIdChanged() { root.consumePendingTarget() }
  }

  anchors.fill: parent

  RowLayout {
    anchors.fill: parent
    spacing: 0

    // Master list pane (left on desktop; full screen in compact layout when nothing selected)
    Rectangle {
      id: masterPane
      visible: !root.compactLayout || root.selectedId === ""
      Layout.fillHeight: true
      Layout.fillWidth: root.compactLayout
      Layout.preferredWidth: 356
      color: Theme.rail

      ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // Filter chips strip
        Item {
          Layout.fillWidth: true
          implicitHeight: Theme.size.topbar

          Flickable {
            anchors {
              fill: parent
              leftMargin: Theme.space.inset
              rightMargin: Theme.space.inset
            }
            clip: true
            contentWidth: filterRow.implicitWidth
            contentHeight: height
            boundsBehavior: Flickable.StopAtBounds

            Row {
              id: filterRow
              anchors.verticalCenter: parent.verticalCenter
              spacing: Theme.space.tight

              Repeater {
                model: root.filterOptions
                delegate: Chip {
                  required property var modelData
                  readonly property int count: root.counts[modelData.key] || 0
                  tonal: true
                  text: modelData.label.toUpperCase() + (count > 0 ? " " + count : "")
                  checked: root.activeFilter === modelData.key
                  alert: modelData.key === "pending" && count > 0
                  onClicked: root.activeFilter = modelData.key
                }
              }
            }
          }
        }

        Rectangle { Layout.fillWidth: true; height: 1; color: Theme.rim }

        // Master 64px request cards
        ListView {
          id: queueList
          Layout.fillWidth: true
          Layout.fillHeight: true
          anchors.margins: 0
          clip: true
          spacing: Theme.space.tight
          topMargin: Theme.space.gap
          bottomMargin: Theme.space.gap
          leftMargin: Theme.space.gap
          rightMargin: Theme.space.gap
          boundsBehavior: Flickable.StopAtBounds
          model: root.filteredItems

          delegate: Rectangle {
            id: card
            required property var modelData
            readonly property bool selected: root.selectedItem !== null && root.selectedItem.id === modelData.id
            readonly property bool hovered: cardMouse.containsMouse
            readonly property string st: modelData.resolvedStatus || "pending"
            readonly property color tone: st === "pending" ? Theme.primary : (st === "denied" ? Theme.error : Theme.success)

            width: queueList.width - Theme.space.gap * 2
            height: Theme.size.masterCard
            radius: Theme.radius.card
            color: selected ? Theme.active : hovered ? Theme.elevated : Theme.surface
            border.color: selected ? Theme.rimStrong : Theme.rim
            border.width: 1
            clip: true
            activeFocusOnTab: true
            Keys.onReturnPressed: root.selectedId = card.modelData.id
            Keys.onSpacePressed: root.selectedId = card.modelData.id

            Behavior on color { ColorAnimation { duration: Theme.reducedMotion ? 0 : 100 } }

            RowLayout {
              anchors {
                fill: parent
                leftMargin: Theme.space.inset
                rightMargin: Theme.space.inset
                topMargin: Theme.space.tight
                bottomMargin: Theme.space.tight
              }
              spacing: Theme.space.gap

              Icon {
                name: card.modelData.shapeIcon || "approvals"
                size: 14
                color: card.tone
              }

              ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: Theme.space.row

                RowLayout {
                  Layout.fillWidth: true
                  spacing: Theme.space.tight

                  Label {
                    Layout.maximumWidth: Math.max(80, card.width * 0.42)
                    text: card.modelData.projectId
                    color: Theme.foreground
                    font.bold: true
                    font.pixelSize: Theme.type.header.size
                    font.letterSpacing: Theme.type.header.tracking
                    elide: Text.ElideRight
                  }

                  Label {
                    text: card.modelData.shapeText
                    color: card.tone
                    font.bold: true
                    font.pixelSize: Theme.type.header.size
                    font.letterSpacing: Theme.type.header.tracking
                  }

                  Item { Layout.fillWidth: true }

                  Label {
                    visible: card.modelData.createdAt !== ""
                    text: Time.clock(card.modelData.createdAt, Omunculus.now)
                    color: Theme.faint
                    font.pixelSize: Theme.type.stamp.size
                  }
                }

                Label {
                  Layout.fillWidth: true
                  text: card.modelData.reason || "Approval request"
                  color: Theme.foreground
                  font.pixelSize: Theme.type.body.size
                  elide: Text.ElideRight
                }

                Label {
                  Layout.fillWidth: true
                  text: "from " + card.modelData.requester + (card.modelData.work && card.modelData.work.title ? Theme.type.meta.separator + card.modelData.work.title : "")
                  color: Theme.dim
                  font.pixelSize: Theme.type.log.size
                  elide: Text.ElideRight
                }
              }
            }

            FocusRing {}

            MouseArea {
              id: cardMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.selectedId = card.modelData.id
            }
          }

          Label {
            anchors.centerIn: parent
            width: parent.width - Theme.space.page * 2
            visible: root.filteredItems.length === 0
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: root.activeFilter === "pending"
              ? "All caught up — no pending approvals."
              : "No " + root.activeFilter + " requests."
            color: Theme.dim
            font.pixelSize: Theme.type.body.size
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

    // Detail pane (right on desktop; full screen in compact layout when an item is selected)
    Item {
      id: detailPane
      visible: !root.compactLayout || root.selectedId !== ""
      Layout.fillWidth: true
      Layout.fillHeight: true

      ColumnLayout {
        visible: root.selectedItem !== null
        anchors.fill: parent
        spacing: 0

        // Action-first top bar
        Rectangle {
          Layout.fillWidth: true
          implicitHeight: Math.max(Theme.size.topbar, actionFlow.implicitHeight + Theme.space.gap * 2)
          color: Theme.surface
          clip: true

          Flow {
            id: actionFlow
            anchors {
              left: parent.left
              right: parent.right
              verticalCenter: parent.verticalCenter
              leftMargin: Theme.space.inset
              rightMargin: Theme.space.inset
            }
            spacing: Theme.space.gap

            Chip {
              visible: root.compactLayout
              tonal: true
              icon: "chevron-left"
              text: "QUEUE"
              onClicked: root.selectedId = ""
            }

            // Primary Approve / Deny actions for pending requests (hide Approve for secret requests)
            Chip {
              visible: root.selectedItem !== null && root.selectedItem.resolvedStatus === "pending" && !root.isSecretSelected
              icon: "check"
              text: root.submitting ? "SENDING..." : "APPROVE"
              accent: Theme.success
              checked: true
              enabled: !root.submitting
              onClicked: root.submitDecision(root.selectedItem, false)
            }

            Chip {
              visible: root.selectedItem !== null && root.selectedItem.resolvedStatus === "pending"
              icon: "close"
              text: "DENY"
              accent: Theme.error
              enabled: !root.submitting
              onClicked: root.submitDecision(root.selectedItem, true)
            }

            // Resolved status indicator
            Rectangle {
              visible: root.selectedItem !== null && root.selectedItem.resolvedStatus !== "pending"
              implicitWidth: resolvedLabel.implicitWidth + Theme.space.inset
              implicitHeight: Theme.size.chip
              radius: Theme.radius.tag
              color: Qt.alpha(root.selectedItem && root.selectedItem.resolvedStatus === "denied" ? Theme.error : Theme.success, 0.14)
              border.color: Qt.alpha(root.selectedItem && root.selectedItem.resolvedStatus === "denied" ? Theme.error : Theme.success, 0.45)
              border.width: 1

              Label {
                id: resolvedLabel
                anchors.centerIn: parent
                text: root.selectedItem ? root.selectedItem.resolvedStatus.toUpperCase() : ""
                color: root.selectedItem && root.selectedItem.resolvedStatus === "denied" ? Theme.error : Theme.success
                font.bold: true
                font.pixelSize: Theme.type.header.size
                font.letterSpacing: Theme.type.header.tracking
              }
            }

            Chip {
              visible: root.selectedItem !== null && root.selectedItem.request && !!root.selectedItem.request.work_id
              tonal: true
              icon: "conflict"
              text: "CONFLICTS"
              tip: "inspect merge conflicts for this work"
              onClicked: {
                if (root.selectedItem && root.selectedItem.request && root.selectedItem.request.work_id)
                  Omunculus.openConflicts(root.selectedItem.request.work_id, root.selectedItem.projectId)
              }
            }

            Chip {
              visible: root.selectedItem !== null
              tonal: true
              icon: "open"
              text: "OPEN CHAT"
              onClicked: {
                if (!root.selectedItem)
                  return
                const pid = root.selectedItem.projectId
                const wid = root.selectedItem.request && root.selectedItem.request.work_id ? root.selectedItem.request.work_id : ""
                Omunculus.pick(pid)
                if (wid !== "")
                  Qt.callLater(() => Omunculus.focusWork(wid))
              }
            }
          }
        }

        Rectangle { Layout.fillWidth: true; height: 1; color: Theme.rim }

        ScrollPage {
          id: detailScroll
          Layout.fillWidth: true
          Layout.fillHeight: true
          Layout.minimumHeight: 0
          contentWidth: width
          contentHeight: detailContent.implicitHeight + Theme.space.page * 2

          ColumnLayout {
            id: detailContent
            x: Theme.space.page
            y: Theme.space.page
            width: Math.max(0, detailScroll.width - Theme.space.page * 2)
            spacing: Theme.space.block

            // BranchFlowStrip
            BranchFlowStrip {
              Layout.fillWidth: true
              readonly property var previewData: root.activePreview && root.activePreview.data ? root.activePreview.data : null
              source: previewData && previewData.branch ? String(previewData.branch)
                : (root.selectedItem && root.selectedItem.work && root.selectedItem.work.stage
                  ? root.selectedItem.requester + "/" + root.selectedItem.work.stage
                  : (root.selectedItem ? root.selectedItem.requester : ""))
              target: previewData && previewData.base ? String(previewData.base).slice(0, 8)
                : (root.selectedItem ? root.selectedItem.projectId : "")
              badgeText: root.selectedItem ? root.selectedItem.resolvedStatus.toUpperCase() : ""
              badgeTone: !root.selectedItem ? Theme.dim
                : root.selectedItem.resolvedStatus === "pending" ? Theme.primary
                : root.selectedItem.resolvedStatus === "denied" ? Theme.error
                : Theme.success
              rightText: root.selectedItem && root.selectedItem.work && root.selectedItem.work.title
                ? String(root.selectedItem.work.title)
                : (root.selectedItem ? root.selectedItem.projectId : "")
            }

            // Ephemeral secret input card (replaces plain-text composer so secrets never enter chat history)
            Rectangle {
              visible: root.selectedItem !== null && root.isSecretSelected
              Layout.fillWidth: true
              implicitHeight: secretCardCol.implicitHeight + Theme.space.inset * 2
              radius: Theme.radius.card
              color: Theme.surface
              border.color: Qt.alpha(Theme.primary, 0.45)
              border.width: 1

              ColumnLayout {
                id: secretCardCol
                anchors {
                  fill: parent
                  margins: Theme.space.inset
                }
                spacing: Theme.space.gap

                Flow {
                  Layout.fillWidth: true
                  spacing: Theme.space.tight

                  Rectangle {
                    implicitWidth: ephemBadgeLbl.implicitWidth + Theme.space.inset
                    implicitHeight: Theme.size.mark + Theme.space.line
                    radius: Theme.radius.tag
                    color: Qt.alpha(Theme.primary, 0.14)
                    border.color: Qt.alpha(Theme.primary, 0.45)
                    border.width: 1

                    Row {
                      id: ephemBadgeLbl
                      anchors.centerIn: parent
                      spacing: Theme.space.line

                      Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        name: "key"
                        size: Theme.type.log.size
                        color: Theme.primary
                      }

                      Label {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "EPHEMERAL SECRET"
                        color: Theme.primary
                        font.bold: true
                        font.pixelSize: Theme.type.header.size
                        font.letterSpacing: Theme.type.header.tracking
                      }
                    }
                  }

                  Rectangle {
                    visible: root.selectedSecret !== null && String(root.selectedSecret.name || "") !== ""
                    implicitWidth: envPillLbl.implicitWidth + Theme.space.inset
                    implicitHeight: Theme.size.mark + Theme.space.line
                    radius: Theme.radius.tag
                    color: Theme.canvas
                    border.color: Theme.rimStrong
                    border.width: 1

                    Label {
                      id: envPillLbl
                      anchors.centerIn: parent
                      text: root.selectedSecret ? ("$" + String(root.selectedSecret.name || "")) : ""
                      color: Theme.foreground
                      font.bold: true
                      font.pixelSize: Theme.type.header.size
                      font.letterSpacing: Theme.type.header.tracking
                    }
                  }
                }

                Label {
                  Layout.fillWidth: true
                  wrapMode: Text.WordWrap
                  text: "In-memory only · never persisted or shown to the model."
                  color: Theme.dim
                  font.pixelSize: Theme.type.log.size
                }

                ColumnLayout {
                  visible: root.selectedItem !== null && root.selectedItem.resolvedStatus === "pending"
                  Layout.fillWidth: true
                  spacing: Theme.space.tight

                  InputFrame {
                    Layout.fillWidth: true
                    implicitHeight: Theme.size.control
                    focused: secretValueInput.activeFocus
                    invalid: root.submitError !== ""

                    RowLayout {
                      anchors {
                        fill: parent
                        leftMargin: Theme.space.inset
                        rightMargin: Theme.space.tight
                      }
                      spacing: Theme.space.tight

                      TextInput {
                        id: secretValueInput
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignVCenter
                        clip: true
                        enabled: !root.submitting
                        echoMode: root.showSecretValue ? TextInput.Normal : TextInput.Password
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.type.input.size
                        color: Theme.foreground
                        selectionColor: Theme.primary
                        selectedTextColor: Theme.badgeForeground
                        selectByMouse: true
                        Keys.onPressed: Typing.mark()
                        onAccepted: root.submitSecret(root.selectedItem)

                        Label {
                          anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                          visible: secretValueInput.text.length === 0
                          text: "Enter ephemeral secret value..."
                          color: Theme.placeholder
                          font.pixelSize: Theme.type.body.size
                        }
                      }

                      IconButton {
                        Layout.alignment: Qt.AlignVCenter
                        quiet: true
                        name: root.showSecretValue ? "close" : "spark"
                        highlighted: root.showSecretValue
                        tip: root.showSecretValue ? "Hide secret value" : "Show secret value"
                        enabled: !root.submitting
                        onClicked: root.showSecretValue = !root.showSecretValue
                      }
                    }
                  }

                  Label {
                    visible: root.submitError !== ""
                    Layout.fillWidth: true
                    text: root.submitError
                    color: Theme.error
                    font.pixelSize: Theme.type.log.size
                    wrapMode: Text.WordWrap
                  }

                  Flow {
                    Layout.fillWidth: true
                    spacing: Theme.space.gap

                    TraceButton {
                      role: "primary"
                      dense: true
                      icon: "key"
                      text: "PROVIDE SECRET"
                      sending: root.submitting
                      enabled: secretValueInput.text.length > 0 && !root.submitting
                      onClicked: root.submitSecret(root.selectedItem)
                    }

                    TraceButton {
                      role: "guarded"
                      dense: true
                      icon: "close"
                      text: "DENY"
                      enabled: !root.submitting
                      onClicked: root.submitDecision(root.selectedItem, true)
                    }
                  }
                }
              }
            }

            // Optional rationale input for Approve / Deny (hidden for secret_input requests)
            ColumnLayout {
              visible: root.selectedItem !== null && root.selectedItem.resolvedStatus === "pending" && !root.isSecretSelected
              Layout.fillWidth: true
              spacing: Theme.space.tight

              Kicker {
                Layout.fillWidth: true
                text: "OPTIONAL RATIONALE OR DENY NOTE"
              }

              TextBox {
                id: rationaleInput
                Layout.fillWidth: true
                placeholderText: "Add optional rationale (sent with Deny or Approve)..."
                enabled: !root.submitting
              }

              Label {
                visible: root.submitError !== ""
                Layout.fillWidth: true
                text: root.submitError
                color: Theme.error
                font.pixelSize: Theme.type.log.size
                wrapMode: Text.WordWrap
              }
            }

            // Request details card
            Rectangle {
              Layout.fillWidth: true
              implicitHeight: reqCol.implicitHeight + Theme.space.inset * 2
              radius: Theme.radius.card
              color: Theme.surface
              border.color: Theme.rim
              border.width: 1

              ColumnLayout {
                id: reqCol
                anchors {
                  fill: parent
                  margins: Theme.space.inset
                }
                spacing: Theme.space.gap

                RowLayout {
                  Layout.fillWidth: true
                  spacing: Theme.space.tight

                  Icon {
                    name: root.selectedItem ? (root.selectedItem.shapeIcon || "approvals") : "approvals"
                    size: 14
                    color: Theme.primary
                  }

                  Label {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: root.selectedItem
                      ? root.selectedItem.shapeText + Theme.type.meta.separator + root.selectedItem.projectId + Theme.type.meta.separator + "from " + root.selectedItem.requester
                      : ""
                    color: Theme.dim
                    font.bold: true
                    font.pixelSize: Theme.type.header.size
                    font.letterSpacing: Theme.type.header.tracking
                    elide: Text.ElideRight
                  }
                }

                Label {
                  Layout.fillWidth: true
                  wrapMode: Text.WordWrap
                  text: root.selectedItem ? (root.selectedItem.reason || "No description provided.") : ""
                  color: Theme.foreground
                  font.pixelSize: Theme.type.cardBody.size
                }

                // Held interception details if present
                Rectangle {
                  visible: root.selectedItem !== null && root.selectedItem.request && !!root.selectedItem.request.interception
                  Layout.fillWidth: true
                  implicitHeight: heldCol.implicitHeight + Theme.space.inset * 2
                  radius: Theme.radius.ctrl
                  color: Theme.canvas
                  border.color: Theme.rim
                  border.width: 1

                  ColumnLayout {
                    id: heldCol
                    anchors {
                      fill: parent
                      margins: Theme.space.inset
                    }
                    spacing: Theme.space.line

                    Label {
                      text: "HELD ACTION"
                      color: Theme.warning
                      font.bold: true
                      font.pixelSize: Theme.type.header.size
                      font.letterSpacing: Theme.type.header.tracking
                    }

                    Label {
                      Layout.fillWidth: true
                      wrapMode: Text.WordWrap
                      text: root.selectedItem && root.selectedItem.request && root.selectedItem.request.interception
                        ? String(root.selectedItem.request.interception.summary || "")
                        : ""
                      color: Theme.foreground
                      font.pixelSize: Theme.type.body.size
                    }
                  }
                }

                // Additional explicit options when a decision offers multiple choices
                Flow {
                  readonly property var extraChoices: root.selectedItem && root.selectedItem.resolvedStatus === "pending" && !root.isSecretSelected
                    ? Requests.choices(root.selectedItem.request || {})
                    : []
                  visible: extraChoices.length > 0 && extraChoices[0].options.length > 2
                  Layout.fillWidth: true
                  spacing: Theme.space.tight

                  Repeater {
                    model: parent.extraChoices.length > 0 ? parent.extraChoices[0].options : []
                    delegate: Chip {
                      required property string modelData
                      tonal: true
                      text: Requests.optionLabel(modelData, {})
                      accent: Requests.negative(modelData) ? Theme.error : Theme.primary
                      enabled: !root.submitting
                      onClicked: {
                        const firstChoice = root.selectedItem ? Requests.choices(root.selectedItem.request || {})[0] : null
                        root.submitDecision(root.selectedItem, Requests.negative(modelData), modelData, firstChoice ? firstChoice.path : [])
                      }
                    }
                  }
                }
              }
            }

            // Work Changes / Diff Preview card
            Rectangle {
              visible: root.selectedItem !== null && root.selectedItem.request && !!root.selectedItem.request.work_id
              Layout.fillWidth: true
              implicitHeight: diffCol.implicitHeight + Theme.space.inset * 2
              radius: Theme.radius.card
              color: Theme.surface
              border.color: Theme.rim
              border.width: 1

              ColumnLayout {
                id: diffCol
                anchors {
                  fill: parent
                  margins: Theme.space.inset
                }
                spacing: Theme.space.gap

                RowLayout {
                  Layout.fillWidth: true
                  spacing: Theme.space.tight

                  Icon {
                    name: "compare"
                    size: 14
                    color: Theme.secondary
                  }

                  Label {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: "WORK CHANGES & DIFF PREVIEW"
                    color: Theme.faint
                    font.bold: true
                    font.pixelSize: Theme.type.header.size
                    font.letterSpacing: Theme.type.header.tracking
                    elide: Text.ElideRight
                  }

                  Chip {
                    visible: root.activePreview && root.activePreview.data && root.activePreview.data.conflicted
                    tonal: true
                    icon: "conflict"
                    text: "RESOLVE CONFLICTS"
                    accent: Theme.error
                    alert: true
                    onClicked: {
                      if (root.selectedItem && root.selectedItem.request && root.selectedItem.request.work_id)
                        Omunculus.openConflicts(root.selectedItem.request.work_id, root.selectedItem.projectId)
                    }
                  }
                }

                Label {
                  visible: root.selectedItem && root.selectedItem.work && !!root.selectedItem.work.goal
                  Layout.fillWidth: true
                  wrapMode: Text.WordWrap
                  text: root.selectedItem && root.selectedItem.work ? String(root.selectedItem.work.goal || "") : ""
                  color: Theme.dim
                  font.pixelSize: Theme.type.log.size
                }

                Label {
                  visible: root.activePreview && root.activePreview.loading
                  Layout.fillWidth: true
                  wrapMode: Text.WordWrap
                  text: "Inspecting worktree branch changes..."
                  color: Theme.dim
                  font.pixelSize: Theme.type.log.size
                }

                Label {
                  visible: root.activePreview && !root.activePreview.loading && root.activePreview.data && !root.activePreview.data.conflicted
                  Layout.fillWidth: true
                  wrapMode: Text.WordWrap
                  text: "Branch merges cleanly with zero conflicts."
                  color: Theme.success
                  font.pixelSize: Theme.type.log.size
                }

                Label {
                  visible: root.activePreview && !root.activePreview.loading && !root.activePreview.data
                  Layout.fillWidth: true
                  wrapMode: Text.WordWrap
                  text: "No worktree branch diff available for this work item."
                  color: Theme.faint
                  font.pixelSize: Theme.type.log.size
                }

                // Conflicted files & hunk preview
                Repeater {
                  model: root.activePreview && root.activePreview.data && Array.isArray(root.activePreview.data.files)
                    ? root.activePreview.data.files
                    : []
                  delegate: Rectangle {
                    id: filePreview
                    required property var modelData
                    readonly property var firstHunk: Array.isArray(modelData.hunks) && modelData.hunks.length > 0 ? modelData.hunks[0] : null

                    Layout.fillWidth: true
                    implicitHeight: filePreviewCol.implicitHeight + Theme.space.gap * 2
                    radius: Theme.radius.ctrl
                    color: Theme.canvas
                    border.color: Theme.rim
                    border.width: 1

                    ColumnLayout {
                      id: filePreviewCol
                      anchors {
                        fill: parent
                        margins: Theme.space.gap
                      }
                      spacing: Theme.space.line

                      RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.space.tight

                        Label {
                          Layout.fillWidth: true
                          Layout.minimumWidth: 0
                          text: filePreview.modelData.path || ""
                          color: Theme.foreground
                          font.bold: true
                          font.pixelSize: Theme.type.body.size
                          elide: Text.ElideMiddle
                        }

                        Label {
                          text: "! CONFLICT"
                          color: Theme.error
                          font.bold: true
                          font.pixelSize: Theme.type.header.size
                          font.letterSpacing: Theme.type.header.tracking
                        }
                      }

                      Label {
                        visible: filePreview.firstHunk !== null
                        Layout.fillWidth: true
                        wrapMode: Text.WrapAnywhere
                        maximumLineCount: 8
                        elide: Text.ElideRight
                        text: filePreview.firstHunk
                          ? ("<<<<<<< current\n" + String(filePreview.firstHunk.current || "")
                            + "\n=======\n" + String(filePreview.firstHunk.incoming || "")
                            + "\n>>>>>>> incoming")
                          : ""
                        color: Theme.dim
                        font.pixelSize: Theme.type.log.size
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }

      // Empty detail state
      ColumnLayout {
        visible: root.selectedItem === null
        anchors.centerIn: parent
        width: Math.min(parent.width - Theme.space.page * 2, 420)
        spacing: Theme.space.gap

        Icon {
          Layout.alignment: Qt.AlignHCenter
          name: "approvals"
          size: 20
          color: Theme.faint
        }

        Label {
          Layout.fillWidth: true
          horizontalAlignment: Text.AlignHCenter
          wrapMode: Text.WordWrap
          text: root.counts.pending === 0 ? "No pending approvals" : "Select a request from the queue"
          color: Theme.foreground
          font.bold: true
          font.pixelSize: Theme.type.cardBody.size
        }

        Label {
          Layout.fillWidth: true
          horizontalAlignment: Text.AlignHCenter
          wrapMode: Text.WordWrap
          text: "Human reviews, tool permissions, and decisions from all projects appear here."
          color: Theme.dim
          font.pixelSize: Theme.type.log.size
        }

        Chip {
          visible: root.activeFilter !== "all" && root.counts.all > 0
          Layout.alignment: Qt.AlignHCenter
          tonal: true
          text: "VIEW ALL (" + root.counts.all + ")"
          onClicked: root.activeFilter = "all"
        }
      }
    }
  }
}
