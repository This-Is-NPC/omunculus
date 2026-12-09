pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "kit/client/Progress.js" as Progress
import "kit/client/Tree.js" as Tree
import "kit/ui"

// WorkItemHeader turns the scoped Thread into a dedicated Work Item View when
// a work is focused: scope breadcrumb (← CHAT / PATH), title + live state mark,
// inline workflow StagePath, compact telemetry strip, collapsible GOAL and
// clickable sub-works navigation.
ColumnLayout {
  id: header
  objectName: "workItemHeader"

  required property var talk
  required property string workId
  signal backToChat()
  signal pickWork(string id)

  readonly property var work: workId !== "" ? talk.work(workId) : null
  readonly property var node: {
    if (!workId || !talk.progress)
      return null
    return talk.progress.flat.find(each => each.work === workId) || null
  }
  readonly property var look: node ? Tree.stateOf(node) : ({ state: work ? work.state : "", text: work ? String(work.state || "").toUpperCase() : "" })
  readonly property string agent: work ? talk.agentOf(work) : (node ? node.agent : "")
  readonly property var parentWork: work && work.parent_id ? talk.work(work.parent_id) : null
  readonly property var subWorks: workId !== "" ? talk.works.filter(each => each.parent_id === workId) : []
  readonly property var workRuns: workId !== "" ? talk.runs.filter(each => each.work_id === workId) : []
  readonly property var stages: node && node.steps ? node.steps : []
  readonly property var workspace: work && work.workspace ? talk.workspaceOf(work.workspace) : ({ name: "", root: "" })
  readonly property string pathText: {
    const parts = [Omunculus.project, Omunculus.chatLabel]
    if (parentWork)
      parts.push(talk.agentOf(parentWork))
    if (agent)
      parts.push(agent)
    return parts.filter(p => p !== "").join(" / ")
  }

  property bool goalExpanded: false

  visible: work !== null
  spacing: Theme.space.gap

  // Scope breadcrumb strip
  RowLayout {
    Layout.fillWidth: true
    spacing: Theme.space.tight

    Chip {
      tonal: true
      icon: "chevron-left"
      text: Omunculus.phone ? "CHAT" : "WHOLE CHAT"
      tip: "return to the whole conversation"
      onClicked: header.backToChat()
    }

    Label {
      visible: !Omunculus.phone
      text: header.pathText
      color: Theme.dim
      font.pixelSize: Theme.type.log.size
      elide: Text.ElideMiddle
      Layout.fillWidth: true
      Layout.minimumWidth: 0
    }

    Item {
      visible: Omunculus.phone
      Layout.fillWidth: true
    }

    Chip {
      visible: header.parentWork !== null
      tonal: true
      text: "PARENT ↑"
      tip: header.parentWork ? header.parentWork.title : ""
      onClicked: if (header.parentWork) header.pickWork(header.parentWork.id)
    }
  }

  // Title + StateMark
  RowLayout {
    Layout.fillWidth: true
    spacing: Theme.space.gap

    Label {
      Layout.fillWidth: true
      Layout.minimumWidth: 0
      text: header.work ? header.work.title : ""
      color: Theme.foreground
      font.bold: true
      font.pixelSize: Theme.type.cardBody.size
      wrapMode: Text.Wrap
    }

    StateMark {
      visible: header.look.state !== ""
      state: header.look.state
      text: header.look.text
    }
  }

  // Inline StagePath when the work runs through a workflow
  StagePath {
    Layout.fillWidth: true
    visible: header.stages.length > 0
    stages: header.stages
    size: Theme.type.header.size
  }

  // Hairline telemetry strip: AGENT · WORKSPACE · RUNS · SUB-WORKS
  Rectangle { Layout.fillWidth: true; height: 1; color: Theme.rim }
  Flow {
    Layout.fillWidth: true
    spacing: Theme.space.gap

    Row {
      spacing: Theme.space.line
      Label { anchors.verticalCenter: parent.verticalCenter; text: "AGENT"; color: Theme.faint; font.pixelSize: Theme.type.header.size; font.letterSpacing: Theme.type.header.tracking }
      Label { anchors.verticalCenter: parent.verticalCenter; text: header.agent || "—"; color: header.talk.toneOf(header.agent); font.bold: true; font.pixelSize: Theme.type.log.size }
    }
    Row {
      visible: header.workspace.root !== ""
      spacing: Theme.space.line
      Label { anchors.verticalCenter: parent.verticalCenter; text: "WORKSPACE"; color: Theme.faint; font.pixelSize: Theme.type.header.size; font.letterSpacing: Theme.type.header.tracking }
      Label { anchors.verticalCenter: parent.verticalCenter; text: header.workspace.name || header.workspace.root; color: Theme.dim; font.pixelSize: Theme.type.log.size }
    }
    Row {
      spacing: Theme.space.line
      Label { anchors.verticalCenter: parent.verticalCenter; text: "RUNS"; color: Theme.faint; font.pixelSize: Theme.type.header.size; font.letterSpacing: Theme.type.header.tracking }
      Label { anchors.verticalCenter: parent.verticalCenter; text: String(header.workRuns.length); color: Theme.foreground; font.pixelSize: Theme.type.log.size }
    }
    Row {
      visible: header.subWorks.length > 0
      spacing: Theme.space.line
      Label { anchors.verticalCenter: parent.verticalCenter; text: "SUB-WORKS"; color: Theme.faint; font.pixelSize: Theme.type.header.size; font.letterSpacing: Theme.type.header.tracking }
      Label { anchors.verticalCenter: parent.verticalCenter; text: String(header.subWorks.length); color: Theme.foreground; font.pixelSize: Theme.type.log.size }
    }
  }

  // Goal (collapsible when long; click to expand/collapse)
  ColumnLayout {
    visible: header.work !== null && String(header.work.goal || "").trim() !== ""
    Layout.fillWidth: true
    spacing: Theme.space.line

    Label {
      id: goalLabel
      Layout.fillWidth: true
      text: header.work ? String(header.work.goal || "").trim() : ""
      color: Theme.dim
      font.pixelSize: Theme.type.log.size
      wrapMode: Text.Wrap
      maximumLineCount: header.goalExpanded ? 20 : 2
      elide: Text.ElideRight

      MouseArea {
        anchors.fill: parent
        enabled: goalLabel.truncated || header.goalExpanded
        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: header.goalExpanded = !header.goalExpanded
      }
    }
  }

  // Quick clickable sub-works strip
  Flow {
    visible: header.subWorks.length > 0
    Layout.fillWidth: true
    spacing: Theme.space.tight
    Repeater {
      model: header.subWorks
      delegate: Chip {
        required property var modelData
        tonal: true
        swatch: header.talk.toneOf(header.talk.agentOf(modelData))
        text: header.talk.agentOf(modelData) + " / " + modelData.title
        tip: String(modelData.state || "")
        onClicked: header.pickWork(modelData.id)
      }
    }
  }

  Rectangle { Layout.fillWidth: true; height: 1; color: Theme.rim }
}
