# The chat

`apps/chat/` is the unified Omunculus workspace app on the shared kit: your
projects and chats alongside cross-project Approvals, Artifacts Workbench,
Scheduled Jobs, Analytics, Conflict Resolver, and the 9-section Settings
workbench, with a global `Ctrl+K` Command Palette. The sidebar's project rows
are projects, never conversations: you pick a project and talk to it in one of
its chats. This page describes what the app does today; each screen in order of
use is in [the screens](screens.md#the-chat).

## Requirements and launch

It needs Quickshell, `curl` and a Wayland session, as the other apps do.
`apps/kit/run chat --config <server.toml>` (the packaged launcher is
`omunculus-chat`) opens it on the whole registry: it reads the projects the
server lists. With `--project <id>`, or when the server serves one project
only, it opens on that project's chat, as the other apps open on a project.

## The sidebar

From the top:

- the app's name, `+` (new project, opening the dialog that registers a
  project with the running server: its id and config path), and `<` (fold the
  sidebar to a compact strip, `Ctrl+B`);
- the workspace navigation sections: **Project Chat**, **Approvals** (carrying
  a live badge with the count of pending requests waiting on you across
  projects), **Artifacts**, **Scheduled Jobs**, and **Analytics**;
- `PINNED` above `PROJECTS` whenever any pinned project is registered (`central`
  starts pinned by default; any project row can be pinned or unpinned with its
  inline pin button, persisted in `$XDG_STATE_HOME/omunculus/chat-pinned.json`),
  with the project search box (`/` focuses it) sitting directly above both
  `PINNED` and `PROJECTS` so typing filters both lists together;
- `PROJECTS` with its count and the unpinned projects in attention groups;
- **Settings**, which opens the 9-section Settings workbench, beside the info
  button for the read-only PROJECT SETUP summary;
- who you are, and whether the server answers.

Palette colors and light/dark mode follow the active Omarchy theme
(`colors.toml` and `light.mode`), while corner rounding follows Hyprland's
`decoration:rounding` setting live (sharp `0` corners by default on Omarchy).

Notices from the app appear as toasts at the bottom right, and each can be
dismissed.

A project is in exactly one group, decided by the server's data
([the rule](clients.md), under the chat app's rules):

| Group | The project |
| --- | --- |
| NEEDS YOU | a request waits on you, a work broke with nobody to take it, or a conversation's last run ended in an error. The oldest wait is first |
| WORKING | a run is open and nothing is asked of you. The latest activity is first |
| QUIET | nothing runs. The latest activity is first |

A project whose conversations are still being read waits in READING, under
the three, with the line `reading…`, until its group is known. What was already read still counts: a
project that is known to need you is in NEEDS YOU while its other
conversations are read.

A row has the project's name, a line saying what is happening in it, and a mark
at its right. Only what waits for you has the accent:

| Row | Line | Mark |
| --- | --- | --- |
| a question waits | `seller asks you · 2 min` | accent dot |
| a review, a permission or a decision waits | `review: publish the menu` | accent dot |
| several wait | `2 wait for you · oldest 1 h` | accent dot |
| a work broke | `stuck at build · tester` | accent warning |
| a run ended in an error | `a run ended in an error` | accent warning |
| working | `2 works · designer, surgeon` | filled dot |
| quiet, delivered and not opened | `new: Report · done · 5 min` | ring, name in bold |
| quiet | `last: Report · done · Yesterday` | none |
| never said anything | `nothing said yet` | none |
| the server does not answer | `server not reachable` | dash, dimmed |

The project open is a filled row. Folded, the strip shows compact workspace
section icons, pinned project marks at the top above a hairline divider, each
remaining project as its first two letters with the same mark at a corner, and
the buttons to unfold, start a project, search (which unfolds the sidebar), and
open Settings.

What you looked at is kept by the server, not by the app: a read mark per
principal and conversation ([read marks](clients.md#read-marks)). Picking a
project marks every conversation of it read up to the latest event sequence
the registry has read, and keeps it marked while it stays open, so `new:`
clears there and the mark is the same in every window that reads it. A project
with no read mark yet is not new: the app does not treat what it met on the
first read as news. A project that did not answer is asked again every fifteen
seconds.

## The header and the chats

Picking a project opens its primary chat in the main area: the oldest of its
conversations. On desktop, the single-row header adapts to the active section:

- In **Project Chat**, it holds the project's name, the chat switcher and `+`
  to start another chat, the current status summary, the tonal view tabs
  (`CHAT`, `TREE`, `FILES`, `COST`, `JOBS`), the `EXCHANGES` toggle, the `CODEC`
  toggle (and a radio icon on a phone header), and the `Ctrl+K` Command Palette
  trigger. Active tabs use a plain tonal fill with no selection bars, keeping
  the accent reserved for what waits for you.
- In workspace sections (**Approvals Queue**, **Artifacts**, **Scheduled
  Jobs**, **Analytics**, **Settings**, **Conflict Resolver**), it shows the
  section's icon and title, an active-project chip that returns to that
  project's chat, and the `Ctrl+K` trigger.

Pressing `Ctrl+K` anywhere opens the **Command Palette**, a keyboard-driven
modal overlay for jumping to workspace sections, projects, pending approvals,
new chats, new projects, scheduled jobs, or starter prompts.

A project may have several chats. Opening the project always lands on the
primary one; the others are opt-in:

- once the project has more than one conversation, a dropdown in the header
  names the chat on screen (`chat 1`) and lists each as
  `chat 1 · Today 14:02`, the primary adding `primary · `, in creation order;
- the plus button starts a new chat: its first message makes it, and the
  window follows it as soon as the server returns its id; the registry
  listing only clears the made id;
- picking another project goes back to its primary chat; a made chat stays in
  the list and is picked explicitly.

The chats are the project's conversations, oldest first (`Chat.chats`). The
app has no per-chat title: the number is the chat's place in creation order
and the time is when it began.

## The thread

The thread is the chat on screen read as history, newest at the bottom, in a
column up to 600 px wide. A project with no chat yet opens on the **Onboarding**
view (`OnboardingView`): readiness checklist cards for the detected workspace,
server and peer nodes, and configured agents/models; four clickable starter
cards (`/delivery`, `/fix`, `Audit Codebase`, and `/job`); and a live composer
pinned at the bottom so writing your first message creates the chat immediately
and sends it to the project's default agent, or to the first agent you may talk
to. You are never asked whom to write to.

The composer supports `/workflow` and `/job` slash-command autocomplete,
`@agent` mention autocomplete, file attachments, draft preservation if a send
fails, and a **STOP** control while a run is actively streaming
(`Conversation.stopRun`), which posts to
`POST /v1/projects/{id}/runs/{run_id}/stop`.

In the chat:

- What you and the agent you talk to said are bubbles; the notes its team left
  are quoted cards apart from them. A day marker stands before the first line
  of each day, and the chat opens on a mark that says when it started. The
  thread is the kit's `ThreadView`. Web
  and `mailto:` links open in the desktop handler, while internal
  `omunculus://` links navigate directly inside the app.
- Each work the team took on is a line of the hierarchy under its words: the
  agent it was handed to, its state, and the works it handed down, at any
  depth. The chevron folds what it handed down; the arrow opens its own thread
  in place, with its agents' runs, their tool calls and their notes; tool
  calls show only inside a work. A work through a workflow shows the stages of
  its path. A light round, a work that goes through no workflow below the
  topic (the sidebar's and the panel's rule), is drawn lighter than a work
  item.
- A question or a review a work made is a card in the thread at its time. You
  answer it there; once answered it folds to one line with your answer. A
  pending `secret_input` request from `request_secret` opens the masked
  `SecretPromptDialog` modal (showing the `$<NAME>` and `ONE-SHOT · RAM ONLY` /
  TTL badges, a masked `TextInput.Password` entry, and an optional **PICK FROM
  OMAPASS** selector when `omapass` accounts are available), submitting the
  secret directly to `POST /v1/projects/{id}/requests/{request_id}/secret` or
  denying it so secrets never enter plaintext chat history.
- While an agent works, a live line at the end of the thread, over the
  composer, says who, from the agent you talk to down to the one at work, for
  how long, and what it does. It is absent while that agent's own words stream
  in the thread.

The thread follows the newest line while you stay at the bottom. Scroll up to
read and it stays where you put it; a pill counts the lines that arrive below
and takes you back to the end. Sending or answering takes you to the end. A
turn that streams taller than the thread is held by its top, so its first
words stay readable.

## Working on one work

Picking a work in the panel's tree or clicking a work's open control opens it
in the main Work Item View: a scope breadcrumb (`WHOLE CHAT` / project path /
`PARENT ↑`), the work's title and live state, its workflow `StagePath`, an
inline telemetry strip (`AGENT`, `WORKSPACE`, `RUNS`, `SUB-WORKS`), its goal
and clickable sub-works above the work's own scoped timeline and tool calls.
The composer carries the focus banner `"Iterating on: <work>"` with a control
that returns to the whole chat. A message written there goes to that work, so
a message to a done work iterates it: a done root reopens at its first stage,
and a done child reopens and parks its parent on it ([the cycle](cycle.md#work)).
Picking the same work again lets go.

A work of another conversation of the project is only looked at: the thread
says its lines are in the panel, and the composer sends to the chat on screen.

Switching chats or picking another project lets go of the focus. On a phone
the thread takes the window's width; under 420 px its gutter narrows, the
composer's buttons lose their words and "Show chat" reads "All".

## Exchanges between agents

Requests the project's agents make to each other are hidden by default. The
header's EXCHANGES chip shows them in the thread, where they were asked,
folded to one line until chosen. An exchange is read-only history: the card
says who decides and what was asked, and you answer it only when you are the
arbiter. With EXCHANGES off, a hidden exchange leaves no row behind, so keyboard navigation never lands on one.

## Codec view

The header's `CODEC` toggle (or **Open Codec View** in the Command Palette)
switches Project Chat between the scrolling thread and `CodecView`:

- **Stage**: pairs the two participants of the tuned channel in 4:5 portraits
  flanking a center transceiver box (channel mode, large frequency readout, and
  oscilloscope `EcgTrace`), using configured agent images from `AgentImages` or
  a tactical bust-silhouette fallback when none is set.
- **Conversation box**: shows one transmission at a time (speaker, timestamp,
  and body), with `<` / `>` controls (and `Left` / `Right` keys) to step
  through earlier messages in the channel. The composer starts hidden; pressing
  the pencil button or `T` opens it in place (`Esc` or sending closes it
  again). Pending requests addressed to you render their inline answer or
  approval controls directly inside the box. The microphone button beside the
  pencil is a visual placeholder for push-to-talk.
- **Parallel Works**: appears automatically whenever other works handed down in
  the active conversation exist, listing mini-Codec tiles (docked in a right
  rail on windows at least 920 px wide, or stacked under the conversation box
  on narrow windows). Clicking any tile tunes it onto the main stage.

## The panel

The panel shows the tab the header toggles opened, with the tab's name and a
close control above it (on a phone, the four tabs take the name's place).

- **TREE** is a file-path work explorer (`PanelTree`): a **By Branch** /
  **By Agent** view mode toggle, tonal filter pills (`ALL`, `NEEDS YOU`,
  `WORKING`, `DONE`), an inline `/ filter paths` search, and a **Batch Merge**
  action (`Batch Merge Ready`) that merges done worktree branches sequentially
  via `ConflictsClient.mergeBatch` and surfaces `! Conflict` buttons that jump
  directly to the Conflict Resolver. DONE shows the latest three, with SHOW ALL
  for the rest. Picking a work focuses it and shows a selected-work bar
  (`OPEN ↵` on phone, `CLEAR`); picking it again lets go. The fold of DONE and
  active filters stay in the state singleton while the project is open.
- **FILES** lists the versioned artifacts the project's agents made, `BY WORK`
  (showing version, retention tag, and format: `document`, `data`, `image`,
  `PDF`) or `BY NAME` (every immutable version in a table), across every
  conversation you may read, with a selected-artifact action strip (`OPEN ↗`).
- **COST** (`CostView`) provides a **By Work** / **By Agent** segmented
  toggle beside the total spend, the overall token tally, and an expandable
  **Model Cost Ledger** listing each model's calls, cache hit percentage,
  tokens, USD spend, and unpriced fallback notes. BY WORK shows the lineage
  tree with own/branch dollars, share bars and selected work calls; BY AGENT
  ranks agents by token usage with models and spend. It covers every
  conversation you may read and refreshes while the tab stays open.
- **JOBS** lists the project's jobs with their next fire, kept live by the
  kit's `JobsClient`: a job or fire event refreshes this list alone, never the
  works or summaries. A row opens its controls: PAUSE or RESUME, RUN NOW, EDIT
  and ARCHIVE. NEW JOB, or `/job` in a composer with the words after it as the
  message, opens the form that makes or changes one.

The job form takes the name, what it runs (an agent or a workflow), the
message, the schedule and its time zone, an optional condition tool and end,
and the delivery (none, or the owner's inbox); beside it the preview gives the
next three fires and the estimated cost of a fire, or says why there is none.
CREATE is the one filled action, SAVE when changing.

TREE, FILES and COST cover the works, files and cost of every readable
conversation of the project, not only the chat on screen. The panel draws the
kit's views (`TreeOutline`, `ArtifactsView`, `CostView`, `JobsTable`) and
rebuilds none of them.

## What the thread and the panel read

The state singleton holds one `Conversation`, the kit's model of a conversation
(`apps/kit/client/Conversation.qml`, [the kit](clients.md)), as `Omunculus.talk`:
the chat on screen, and the `app` of every kit view the thread and the panel
draw. It is opened once that chat is known and closed when you switch chats or
leave; it reads and writes on the picked project's own socket. If the history
cannot be read, it is closed and read again when you pick the project again or
the server answers again. What the thread shows comes from `talk`
(`talk.conversationId`, `talk.loaded`).

The chat is a conversation of the project, whoever may write in it: a project
you may not write in, or whose permissions are not read yet, shows its chats
read-only. You may send when the project's capabilities include
`conversation.create` and `conversation.send`; until they are read, or when
they cannot be (they are asked again), the singleton says why in
`readOnlyReason`. The first message of a project with no chat makes the
conversation, only once the project's conversations were read, so a chat
already there is never doubled. The chat never asks whom to talk to: the
message goes to the project's default agent, and with none to the first agent
of depth 0 the project's config lists (the one the project's workflows do not
reserve). With a work of the chat in focus (`Omunculus.sendWork`), a message
goes to that work; focus on a work of another conversation only looks at it,
and a message then goes to the chat.

The panel's tree is `Omunculus.tree`: the project's works by state, from the
works, runs and requests of every readable conversation of the project. The
chat's come from `talk`, which keeps them current; the others' from the open
project's stream, read by the kit's `Registry`. The kit's `Tree.projectByState`
lays them out, with each conversation's roots kept as its own rather than
nested under the open chat's front agent, and the kit's `TreeOutline` draws
one outline per group from `Omunculus.projectProgress`. COST reads the
project's `GET /usage` for every readable conversation; FILES reads its
artifacts; JOBS reads the project's jobs and follows their events.

The panel docks beside the chat on a wide window (1100 px and over). On a
medium one (700 to 1100 px) it lies over the right of the chat, under the
header, so the chat keeps its width.

## Workspace sections

Beside Project Chat, the sidebar switches the main canvas between dedicated
cross-project and project workbenches:

- **Approvals** (`ApprovalsView`): a master-detail cross-project queue of
  requests waiting on you. Filter chips narrow by `Pending`, `Approved`,
  `Denied`, or `All`. Master cards list each item on the left; the right pane
  puts **Approve** and **Deny** (with optional rationale) first, alongside a
  `BranchFlowStrip` and work change/conflict previews. Pending `secret_input`
  requests replace the standard rationale controls with a masked
  `TextInput.Password` input (with show/hide toggle, `$<NAME>` and RAM-only
  badges, **PROVIDE SECRET**, and **DENY**) posting directly to
  `POST /v1/projects/{id}/requests/{request_id}/secret` without entering chat
  history.
- **Artifacts Workbench** (`ArtifactsWorkbench`): aggregates versioned
  artifacts across all readable projects. The left master list provides text
  search, `All` / `Saved` / `Temp` retention chips, and a project filter. The
  right detail pane pairs an action-first header (**Open**, and a **Compare
  `v1 <-> v2`** toggle whenever an artifact has two or more versions) with
  either a side-by-side version diff view or a single-version preview, plus a
  provenance footer showing SHA-256, author agent, work, and retention policy.
- **Analytics** (`AnalyticsView`): a configurable cross-project dashboard
  backed by `AnalyticsClient` (`GET /v1/analytics` and
  `GET /v1/projects/{id}/resources`). Top controls select the window (`7d`,
  `30d`, `90d`), filter by node (**All nodes**, **local (this node)**, or any
  registered peer node — aggregating across all reachable nodes when **All
  nodes** is active and scoping the project list to the selected node), filter by
  project, refresh, or enter **Configure Layout** edit mode. A KPI strip
  summarizes spend, runs/works, commits/LOC, and saved/temp
  artifacts over a 1x1 / 2x1 widget grid with six built-in widgets: *Daily
  Activity*, *Top Agents*, *Top Projects*, *Top Models*, *Git Velocity &
  Deliverables*, and *Project Process Resources (CPU / RAM)* (with high-memory
  warning highlights at 512 MiB and critical highlights at 1 GiB). Edit mode
  supports reordering widgets Up/Down, toggling `1x1` / `2x1` span, removing
  widgets, adding widgets from a right-hand drawer, and switching between three
  layout presets (*Overview*, *FinOps & Models*, *Engineering & Resources*).
- **Conflict Resolver** (`ConflictResolverView`): opened from a conflicted
  work in TREE or Approvals and driven by `ConflictsClient`. Lists conflicting
  files with `! CONFLICT` badges on the left, shows a `BranchFlowStrip` and
  action toolbar (**Accept Current**, **Accept Incoming**, **Accept Both**,
  **Commit**, **Abort Merge**, and **Ask Agent to Rebase**) at top, and
  displays a hunk-by-hunk diff viewer (`<<<<<<< current` / `=======` /
  `>>>>>>> incoming`) on the right.
- **Settings** (`SettingsWorkbench`): a 9-section configuration workbench
  grouped into **Workspace** (**Projects**, **Agents**, **Workflows**),
  **Capabilities** (**Models**, **Tools, MCP & Skills**), and **Access &
  Runtime** (**Providers & Auth**, **Secrets**, **Nodes**, **Policy**) in a
  4-column layout (`Sections | Master List | Detail Editor | Inspector`,
  collapsing cleanly on narrow viewports) editing the project config directly
  via `/v1/projects/{id}/config`. **Providers & Auth** loads declarative
  templates from `priv/providers/*.toml` (overridable in
  `~/.config/omunculus/providers/*.toml`) alongside automatic live detection of
  local endpoints (**Ollama**, **LM Studio**, **vLLM**), each provider's base
  endpoint `url`, `none` keyless mode, `SecretPicker` for omapass/auth
  references, a `Custom` blank option, and live OAuth 2.0 Device Authorization
  initiation; **Secrets** manages `omapass://` vault entries, `$ENV` references,
  and named secret bindings; **Nodes** shows the active connected local node
  alongside registered additional same-host (`socket` or loopback HTTP) and remote
  HTTP nodes, with add, edit, delete, and connection test controls via
  `/v1/nodes`; **Models** inherits the selected provider's endpoint `url` with
  an optional per-model override, queries the provider's `/models` endpoint live (including
  for custom URLs), exposes `max_tokens` for `anthropic-messages`, and runs
  model probe tests; and **Policy** edits one selected subsection at a time
  (*Execution & Retries* and *Budget Guardrails* via `/v1/projects/{id}/config/policy`,
  with *Worktree Isolation* and *Artifact Store* `temp_ttl_days` displayed
  read-only from `omunculus.toml`).

## Internal deep links

Markdown prose in the thread links `omunculus://` addresses alongside web links
(as Markdown links, angle-bracket auto-links, or bare URLs). Activating an
`omunculus://` link routes inside the app via `DeepLink` and
`Omunculus.openDeepLink` instead of launching an external browser.

Any settings or top-level route accepts an optional `?project=<id>` query
parameter to switch to that registered project first (and filter Analytics when
opening `omunculus://analytics`).

| Route | Destination |
| --- | --- |
| `omunculus://projects/<id>` · `omunculus://projects/<id>/chat` | Switch to project `<id>` and open Project Chat |
| `omunculus://projects/<id>/settings[/<section>[/<sub-or-item>[/<item>]]]` | Switch to project `<id>` and open Settings at the given section, item, or `new` form |
| `omunculus://projects/<id>/approvals[/<request_id>]` | Switch to project `<id>` and open Approvals (highlighting `<request_id>` when given) |
| `omunculus://projects/<id>/artifacts` · `.../jobs` · `.../analytics` | Switch to project `<id>` and open Artifacts, Scheduled Jobs, or Analytics filtered to `<id>` |
| `omunculus://projects/<id>/works/<work_id>` | Switch to project `<id>` and open `<work_id>` in the Work Item View |
| `omunculus://projects/<id>/conflicts/<work_id>` | Open `<work_id>` in Conflict Resolver for project `<id>` |
| `omunculus://settings[/<section>[/<item-or-new>]]` | Open Settings for the active project (`projects`, `agents`, `workflows`, `models`, `tools`, `providers`, `secrets`, `nodes`, `policy`; aliases `mcp`, `skills`, `auth`) |
| `omunculus://settings/tools/<subFilter>[/<item-or-new>]` | Open Tools, MCP & Skills filtered to `tools`, `mcp`, `skills`, or `all`, selecting `<item>` or opening a `new` form (`secrets` redirects to top-level `secrets`) |
| `omunculus://chat` · `omunculus://approvals[/<request_id>]` · `omunculus://artifacts` · `omunculus://jobs` · `omunculus://analytics` | Top-level workspace section shortcuts for the active project (or `?project=<id>`) |
| `omunculus://works/<work_id>` · `omunculus://conflicts/<work_id>` | Open `<work_id>` in Work Item View or Conflict Resolver for the active project (or `?project=<id>`) |

## PROJECT SETUP

PROJECT SETUP, from the sidebar's info icon beside Settings or from MORE on a
phone, shows the project's setup as a compact read-only summary: the project's
id, who you are and whether the server answers, the socket, the default agent
when one is set, every agent with its depth, whether it is workflow-only and
its model, the workspaces with their roots, and the workflows. To edit project
configuration, use the **Settings** workbench in the sidebar.

## On a phone

Under 700 px wide the sidebar is the first screen. Picking a project opens a
single-row header (back control, project name with live state mark, and chat
switcher when there are several chats) above full-screen views switched from a
5-tab bottom dock (`CHAT`, `APPROVALS` with a live pending count badge,
`ARTIFACTS`, `TREE`, and `MORE`). `MORE` opens the mobile sheet with one-tap
access to `Analytics`, `Scheduled Jobs`, `Settings`, `Cost`, the `EXCHANGES`
toggle, `Command Palette`, `PROJECT SETUP`, and `+ NEW CHAT`. Opening a work
from `TREE` switches straight to its full-screen Work Item View.

## Keys

| Keys | What they do |
| --- | --- |
| Ctrl+K | open the Command Palette |
| Ctrl+B | fold or unfold the sidebar (not on a phone) |
| / | search the projects (on a phone, only while the sidebar is the screen) |
| Enter · Space | on a project's or nav section's row, open it |
| Tab | onto the thread's newest row |
| Up · Down | the previous or the next row of the thread |
| PgUp · PgDn | five rows up or down |
| Home | the first row |
| End | the end of the thread |
| T | open the composer in Codec view |
| Esc | close the composer in Codec view |
| Left · Right | step to older or newer transmissions in Codec view |

## Limits

- A work of another conversation, picked in TREE, is only marked there: its
  lines are not in the chat on screen, and a message goes to the chat.
- Exchanges are off by default and read-only history; you answer a request
  only when you are its arbiter.
- Picking a project marks every conversation of it read, not only the chat on
  screen.
- A new chat has no title of its own: the header numbers it by creation order
  and shows when it began.
- PROJECT SETUP is a compact read-only dialog; edit configuration in the
  Settings workbench.
- The chat has no keys dialog and no Quickshell IPC of its own.
- Push-to-talk in Codec view is a placeholder until voice transport lands.

## What it keeps

The app keeps no read state of its own in a file: the read marks are the
server's, per principal. What reaches the server is what you send, answer,
register through NEW PROJECT, and the read marks it sets. Ephemeral secrets
entered in `SecretPromptDialog` or Approvals are cleared from the input field
immediately on submit or close and sent directly to the server's in-memory
store, never written to disk or chat history. Agent images live in Quickshell's
cache, not in the project.
