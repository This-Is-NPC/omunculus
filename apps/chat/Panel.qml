import QtQuick
import QtQuick.Layouts
import "kit/ui"

// Panel is the right area: what the tab picked shows about the project. The
// shell loads it, sized to the frame under the panel's title and its close
// button, while the panel is open (`Omunculus.panelOpen`), at the side of the
// thread, over its right on a medium window or, on a phone, in a bottom sheet.
// It is created each time the panel opens and destroyed when it closes, so
// what it must keep (a fold, a scroll) cannot live in this file: it goes in the
// state singleton. This file is the panel's alone; it may read, from the state
// singleton Omunculus (Omunculus.qml), and nothing else of it:
//   panelTab      the open tab, "tree", "files", "cost" or "jobs"; set it with
//                 Omunculus.togglePanel(tab), which closes the panel when the
//                 tab is the open one, or Omunculus.closePanel()
//   project       the project's id, and `place` its {id, socket}
//   conversationId the project's chat conversation, "" for none; `chat` is
//                 {conversation, create}
//   focusId       the work in focus, "" for none; set it with
//                 Omunculus.focusWork(id), which lets go when it already is
//   registry      the kit's Registry: `boardWorks[project]`, `boardConversations`
//   me, client    who the person is, and the project client
//   phone, size   the breakpoint flags: `phone` under 700 px, `size` "wide",
//                 "medium" or "narrow"
//   projectWorks  the works of every conversation of the project, the chat's
//                 from `talk` and the others' from the registry; plain data
//   tree          the project's works by state, as Tree.byState gives them,
//                 {"needs-you", working, done}, kept current; it is built
//                 from `projectWorks` with the chat's runs and requests only
//   projectProgress where those works are (Conversation.derive), the progress
//                 a TreeOutline draws: one outline per group, `app:
//                 Omunculus.talk`, `progress: Omunculus.projectProgress`,
//                 `roots: group.map(entry => entry.work)`
//                 The project's other conversations have no runs or requests
//                 here: their works' depth comes from the parent chain and
//                 what they ask of the person is not seen in the tree.
//                 COST, FILES and the artifacts cover the chat's conversation
//                 only. What the panel shows reads `talk.conversationId` and
//                 `talk.loaded`, not the singleton's `conversationId`.
//                 Opening JOBS, the panel calls `talk.jobs.load()`.
//   talk          the chat's conversation, the kit's Conversation
//                 (kit/client/Conversation.qml): the one `app` of every kit
//                 view drawn here (`app: Omunculus.talk`). The singleton opens
//                 it on the project's chat and closes it when the project
//                 changes or the person leaves; this file never opens,
//                 closes or clears it.
// From `talk` the panel reads: conversationId, `progress` (where the chat's
// works are, null until derived), `works`, `work(id)`, `runs`, `requests`,
// `spend` (what the chat used and cost, {agents, works, total}, read once
// it is open), `tokens(count)`, `toneOf(name)`,
// `workspaceOf(name)`, `jobs` (the kit's JobsClient: `items`, `loaded`,
// `load()`, `find(ref)`, `history(ref, done)`), `call(method, path, body,
// idempotent, done, failed)` and `base`, for what no member gives. It calls
// `openArtifact(name, version)` and `copy(text)`, and the kit's views it draws
// (TreeOutline, ArtifactsView, CostView, JobsTable) call the rest.
// TREE is PanelTree, FILES PanelFiles, COST PanelCost and JOBS PanelJobs: each
// the kit's view over `talk`, only the open tab loaded.
Item {
  anchors.fill: parent

  // Whether the project has conversations besides the chat, whose files and
  // cost the tab does not cover.
  readonly property bool others: (Omunculus.registry.boardConversations[Omunculus.project] || []).length > 1

  ColumnLayout {
    anchors.fill: parent
    spacing: Theme.space.tight

    Label {
      visible: parent.parent.others && ["files", "cost"].includes(Omunculus.panelTab)
      Layout.fillWidth: true
      Layout.margins: Theme.space.inset
      Layout.bottomMargin: 0
      wrapMode: Text.WordWrap
      text: "Covers the chat's conversation only."
      color: Theme.dim
      font.pixelSize: Theme.type.meta.size
    }
    Loader {
      Layout.fillWidth: true
      Layout.fillHeight: true
      Layout.margins: Omunculus.panelTab === "tree" ? 0 : Theme.space.inset
      source: ({ tree: "PanelTree.qml", files: "PanelFiles.qml", cost: "PanelCost.qml", jobs: "PanelJobs.qml" })[Omunculus.panelTab] || ""
    }
  }
}
