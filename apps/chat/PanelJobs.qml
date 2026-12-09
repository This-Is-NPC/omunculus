pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "kit/client/Jobs.js" as Jobs
import "kit/ui"
import "kit/views"

// PanelJobs is the JOBS tab: the project's jobs, kept live by the kit's
// JobsClient (a job or fire event refreshes this list alone, never the works
// or summaries), each row opening its manage controls, and the form to make or
// change one. A composer's `jobWanted` opens the form over the window, seeded
// with the words after `/job`.
Item {
  id: panel
  objectName: "jobsPanel"

  // The job the manage controls act on, by name; "" for none.
  property string manageRef: ""
  property bool editing: false
  property bool sending: false
  property string failure: ""
  property var draft: Jobs.blank()
  readonly property bool formOpen: form.visible

  readonly property var jobs: Omunculus.talk.jobs
  readonly property var managed: manageRef !== "" ? jobs.find(manageRef) : null
  readonly property string problem: Jobs.problem(draft, !editing)
  readonly property var targets: draft.kind === "agent"
    ? Omunculus.talk.talkable.map(each => each.name)
    : Omunculus.talk.setup ? Omunculus.talk.setup.workflows.map(each => each.name) : []

  function openForm(message) {
    const conversation = Omunculus.talk.conversationId
    draft = Jobs.blank({
      mode: conversation !== "" ? "fixed" : "new",
      conversation: conversation,
      target: Omunculus.talk.agent || Omunculus.talk.lastAgent || Omunculus.talk.startAgent || "",
      message: message || ""
    })
    editing = false
    sending = false
    failure = ""
    if (form.visible)
      messageArea.text = draft.message
    else
      form.open()
  }

  function editJob(job) {
    draft = Jobs.fromJob(job)
    editing = true
    sending = false
    failure = ""
    if (form.visible)
      messageArea.text = draft.message
    else
      form.open()
  }

  function set(key, value) {
    const next = Object.assign({}, draft)
    next[key] = value
    draft = next
  }

  function submit() {
    if (problem !== "" || sending)
      return
    sending = true
    failure = ""
    const fail = reason => { sending = false; failure = reason }
    // The server's job channels are api and console only, so a job made here
    // keeps the kit's console origin; edit and act do the same.
    if (editing)
      jobs.act(draft.name, "edit", Jobs.body(draft, true), () => { sending = false; form.close() }, fail)
    else
      jobs.create(Jobs.body(draft, false), () => { sending = false; form.close() }, fail)
  }

  function actJob(action) {
    if (manageRef === "")
      return
    failure = ""
    jobs.act(manageRef, action, {}, () => { if (action === "archive") manageRef = "" }, reason => failure = reason)
  }

  // A composer asked for the form: take it once, whether this tab was already
  // open or is being opened now.
  function takeRequest() {
    if (!Omunculus.jobFormPending)
      return
    Omunculus.jobFormPending = false
    openForm(Omunculus.jobFormMessage)
  }
  Connections {
    target: Omunculus
    function onJobFormTickChanged() { panel.takeRequest() }
  }
  Component.onCompleted: {
    jobs.load()
    takeRequest()
  }

  ColumnLayout {
    anchors.fill: parent
    spacing: Theme.space.gap

    // Obsidian header strip
    Rectangle {
      Layout.fillWidth: true
      implicitHeight: headerRow.implicitHeight + Theme.space.gap * 2
      radius: Theme.radius.panel
      color: Theme.surface
      border.color: Theme.rim
      border.width: 1

      RowLayout {
        id: headerRow
        anchors { fill: parent; leftMargin: Theme.space.inset; rightMargin: Theme.space.inset; topMargin: Theme.space.gap; bottomMargin: Theme.space.gap }
        spacing: Theme.space.gap

        Icon { name: "jobs"; size: Theme.type.body.size; color: Theme.primary }
        Label {
          Layout.fillWidth: true
          Layout.minimumWidth: 0
          text: !jobs.loaded ? "JOBS" : jobs.items.length === 1 ? "1 SCHEDULED JOB" : jobs.items.length + " SCHEDULED JOBS"
          color: Theme.foreground
          font.bold: true
          font.pixelSize: Theme.type.meta.size
          font.letterSpacing: Theme.type.meta.tracking
          elide: Text.ElideRight
        }
        Chip {
          visible: Omunculus.canWrite
          tonal: true
          icon: "plus"
          text: "NEW JOB"
          tip: "make a job that sends on a schedule"
          onClicked: panel.openForm("")
        }
      }
    }

    JobsTable {
      Layout.fillWidth: true
      Layout.fillHeight: true
      jobs: panel.jobs.items
      active: true
      loading: !panel.jobs.loaded
      emptyText: panel.jobs.loaded ? "no job yet" : "reading the jobs"
      emptyAction: panel.jobs.loaded && Omunculus.canWrite ? "NEW JOB" : ""
      emptyIcon: "plus"
      onEmptyActed: panel.openForm("")
      onOpened: job => panel.manageRef = panel.manageRef === job.name ? "" : job.name
    }

    // The selected job's actions, in an Obsidian surface card.
    Rectangle {
      visible: panel.managed !== null
      Layout.fillWidth: true
      implicitHeight: manage.implicitHeight + Theme.space.inset * 2
      radius: Theme.radius.card
      color: Theme.surface
      border.color: Theme.rimStrong
      border.width: 1

      ColumnLayout {
        id: manage
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.space.inset }
        spacing: Theme.space.tight

        RowLayout {
          Layout.fillWidth: true
          spacing: Theme.space.gap
          Label {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: panel.managed ? panel.managed.name : ""
            color: Theme.foreground
            font.pixelSize: Theme.type.body.size
            font.bold: true
            elide: Text.ElideRight
          }
          Rectangle {
            id: jobStateBadge
            visible: panel.managed !== null
            readonly property color stateTone: panel.managed && panel.managed.state === "active" ? Theme.success
              : panel.managed && panel.managed.state === "paused" ? Theme.warning
              : Theme.dim
            implicitWidth: jobStateLbl.implicitWidth + Theme.space.gap
            implicitHeight: Theme.size.mark + Theme.space.row
            radius: Theme.radius.tag
            color: Qt.alpha(jobStateBadge.stateTone, 0.14)
            border.color: Qt.alpha(jobStateBadge.stateTone, 0.45)
            border.width: 1
            Label {
              id: jobStateLbl
              anchors.centerIn: parent
              text: panel.managed ? String(panel.managed.state || "").toUpperCase() : ""
              color: jobStateBadge.stateTone
              font.pixelSize: Theme.type.header.size
              font.letterSpacing: Theme.type.header.tracking
              font.bold: true
            }
          }
        }
        Label {
          Layout.fillWidth: true
          text: panel.managed ? Jobs.when(panel.managed.schedule) : ""
          color: Theme.dim
          font.pixelSize: Theme.type.log.size
          wrapMode: Text.WordWrap
        }
        Flow {
          Layout.fillWidth: true
          spacing: Theme.space.tight

          Chip {
            visible: panel.managed !== null && panel.managed.state === "active"
            text: "PAUSE"
            tip: "pause this job"
            onClicked: panel.actJob("pause")
          }
          Chip {
            visible: panel.managed !== null && panel.managed.state === "paused"
            text: "RESUME"
            tip: "resume this job"
            onClicked: panel.actJob("resume")
          }
          Chip {
            visible: panel.managed !== null && panel.managed.state !== "archived"
            icon: "play"
            text: "RUN NOW"
            tip: "fire this job now"
            onClicked: panel.actJob("run")
          }
          Chip {
            visible: panel.managed !== null
            icon: "edit"
            text: "EDIT"
            tip: "change this job"
            onClicked: panel.editJob(panel.managed)
          }
          Chip {
            visible: panel.managed !== null && panel.managed.state !== "archived"
            accent: Theme.error
            text: "ARCHIVE"
            tip: "archive this job"
            onClicked: panel.actJob("archive")
          }
        }
        FieldError { Layout.fillWidth: true; text: panel.failure }
      }
    }
  }

  // The job form: name, what it runs and sends, when, and where the replies go.
  ModalDialog {
    id: form
    height: parent && parent.height > Theme.size.control ? Math.min(implicitHeight, parent.height - Theme.size.control) : implicitHeight

    contentItem: DialogPanel {
      dialogOpen: form.visible
      implicitHeight: formLayout.implicitHeight + Theme.space.page * 3
      index: "jobs"
      title: panel.editing ? "change job" : "new job"
      active: true

      ColumnLayout {
        id: formLayout
        anchors.fill: parent
        spacing: Theme.space.block

        ScrollPage {
          id: formScroll
          Layout.fillWidth: true
          Layout.fillHeight: true
          Layout.minimumHeight: 0
          Layout.preferredHeight: formFields.implicitHeight
          contentWidth: width
          contentHeight: formFields.implicitHeight
          flickableDirection: Flickable.VerticalFlick

          ColumnLayout {
            id: formFields
            width: formScroll.width
            spacing: Theme.space.block

            Field {
              Layout.fillWidth: true
              label: "name"
              value: panel.draft.name
              placeholder: "morning-news"
              enabled: !panel.editing
              opacity: enabled ? 1 : 0.35
              onEdited: text => panel.set("name", text)
            }

            ColumnLayout {
              Layout.fillWidth: true
              spacing: Theme.space.tight
              Caption { text: "RUNS" }
              Flow {
                Layout.fillWidth: true
                spacing: Theme.space.tight
                Chip {
                  text: "AN AGENT"
                  checked: panel.draft.kind === "agent"
                  onClicked: {
                    panel.set("kind", "agent")
                    panel.set("target", "")
                  }
                }
                Chip {
                  text: "A WORKFLOW"
                  checked: panel.draft.kind === "workflow"
                  onClicked: {
                    panel.set("kind", "workflow")
                    panel.set("target", "")
                  }
                }
                Dropdown {
                  options: panel.targets
                  current: panel.draft.target
                  label: panel.draft.target === "" ? "CHOOSE…" : panel.draft.target.toUpperCase()
                  onPicked: option => panel.set("target", option)
                }
              }
            }

            TextArea {
              id: messageArea
              Layout.fillWidth: true
              label: "message"
              placeholderText: "what it sends each time"
              maxLines: 4
              onTextChanged: panel.set("message", text)
            }

            GridLayout {
              Layout.fillWidth: true
              columns: 1
              rowSpacing: Theme.space.block

              Field {
                Layout.fillWidth: true
                label: "schedule"
                value: panel.draft.schedule
                placeholder: "daily at 07:00, every 2h or 0 9 * * 1"
                onEdited: text => panel.set("schedule", text)
              }
              Field {
                Layout.fillWidth: true
                label: "time zone"
                value: panel.draft.timezone
                placeholder: "Europe/Paris"
                onEdited: text => panel.set("timezone", text)
              }
            }

            Field {
              Layout.fillWidth: true
              label: "condition tool (optional)"
              value: panel.draft.condition
              placeholder: "a tool that must pass before each fire"
              onEdited: text => panel.set("condition", text)
            }

            Field {
              Layout.fillWidth: true
              label: "ends (optional)"
              value: panel.draft.end
              placeholder: "2026-12-31 or 2026-12-31 18:00, your time"
              onEdited: text => panel.set("end", text)
            }

            ColumnLayout {
              Layout.fillWidth: true
              spacing: Theme.space.tight
              Caption { text: "DELIVERY" }
              Flow {
                Layout.fillWidth: true
                spacing: Theme.space.tight
                Chip {
                  text: "NONE"
                  checked: panel.draft.delivery === ""
                  onClicked: panel.set("delivery", "")
                }
                Chip {
                  text: "OWNER'S INBOX"
                  icon: "send"
                  tip: "each reply arrives in the owner's mailbox as a message from the job"
                  checked: panel.draft.delivery === "owner_inbox"
                  onClicked: panel.set("delivery", "owner_inbox")
                }
              }
            }

            JobPreview {
              Layout.fillWidth: true
              app: Omunculus.talk
              fields: Jobs.formFields(panel.draft)
            }
          }
        }

        FieldError { Layout.fillWidth: true; text: panel.failure }
        Label {
          Layout.fillWidth: true
          visible: panel.problem !== "" && panel.failure === ""
          text: panel.problem
          color: Theme.dim
          font.pixelSize: Theme.type.meta.size
          wrapMode: Text.Wrap
        }

        DialogFooter {
          primaryText: panel.editing ? "SAVE" : "CREATE"
          primaryIcon: panel.editing ? "check" : "plus"
          primaryEnabled: panel.problem === "" && !panel.sending
          primaryDim: panel.problem !== ""
          onCancelled: form.close()
          onAccepted: panel.submit()
        }
      }
    }

    onOpened: messageArea.text = panel.draft.message

    onClosed: {
      panel.sending = false
      panel.failure = ""
    }
  }
}
