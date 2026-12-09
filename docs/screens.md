# The screens

Every screen of the chat app, in the order you meet them, with the keys
each answers to. It opens on a project a running server serves
([how to run the server](how-to-run-the-server.md)); what it does
underneath is in [chat](chat.md).

## Pictures

There are no pictures, on any screen. A picture here has to come from a
mise task that drives the real apps against an isolated server seeded with
synthetic, versioned fixtures, named `NN-<what>.png` in `docs/img` in the
order this page walks the screens. There is no such task, for two reasons:

- The apps are Quickshell windows. They need a Wayland session, and no
  task here starts a compositor of its own to draw them apart from the
  desktop of the person running it.
- The screens worth a picture show works, requests, runs and costs. The
  model that needs no network, `fake`, hands no work down and asks
  nothing, so a project seeded through it would show empty pages; fixtures that put a conversation's works and requests in
  the store do not exist.

So each screen below says what it holds in words.

## The chat

`apps/kit/run chat --config <server.toml> [--project <id>]`. Without
`--project`, a registry of several projects opens on the sidebar; with it, or
with one project only, it opens on that project's chat. What it reads and
keeps is in [the chat](chat.md).

These keys work in the chat:

| Keys | What they do |
| --- | --- |
| Ctrl+K | open the Command Palette |
| Ctrl+B | fold or unfold the sidebar (not on a phone) |
| / | search the projects (on a phone, only while the sidebar is the screen) |
| Tab · Shift+Tab | move between controls |
| Enter · Space | on a project's or workspace section's row, open it; on a control, press it |
| Tab | onto the thread's newest row |
| Up · Down | the previous or the next row of the thread |
| PgUp · PgDn | five rows up or down |
| Home | the first row |
| End | the end of the thread |
| `/job`, then Enter, in the composer | open the form of a new job, with the words after it as its message; nothing is sent |
| `/` or `@`, in the composer | autocomplete configured `/workflow` commands or `@agent` mentions |

The chat has no keys dialog and no Quickshell IPC of its own.

### 20. The sidebar

The first screen. At the top, the app's name, NEW PROJECT (`+`, which registers
another project with the server: its id and the path of its config file) and
the button that folds the sidebar (`Ctrl+B`). Under them sit the workspace
navigation sections: **Project Chat**, **Approvals** (with a live badge of
pending requests waiting on you across projects), **Artifacts**, **Scheduled
Jobs**, and **Analytics**. Below those sit the project search box (`/` focuses
it, filtering both `PINNED` and `PROJECTS`), `PINNED` when any project is
pinned, and `PROJECTS` with projects in attention groups with a count each:
NEEDS YOU, WORKING and QUIET, and READING under them while a project's
conversations are still being read. At the bottom sit **Settings** (opening the
9-section Settings workbench) beside the read-only PROJECT SETUP info icon,
followed by who you are and whether the server answers.

A project is one row: its name, one line of what is happening in it, and a
mark at its right. Only what waits for you has the accent: a dot for a
question, a review, a permission or a decision, a warning for a work that
broke or a run that ended in an error. A project that did not answer is
dimmed, with "server not reachable". What you looked at is the server's
per-principal read mark: picking a project marks every conversation of it read
up to the latest event sequence the registry has read, so `new:` means a
summary newer than that mark, and a project with no mark yet is not new.

Folded, the sidebar is a strip: compact workspace section icons, each project
as its first two letters with the same mark, and the buttons to unfold, start a
project, search and open Settings. The marks and lines are in
[the chat](chat.md#the-sidebar).

| Keys | What they do |
| --- | --- |
| Ctrl+K | open the Command Palette |
| Ctrl+B | fold or unfold |
| / | search the projects |
| Tab · Enter · Space | reach a row and open it |

### 21. The header and a project's empty chat

Picking a project opens its primary chat. In Project Chat, the header has the
project's name, the line its sidebar row says, the chat on screen and the ways
to switch or start another, the EXCHANGES chip, the CODEC toggle
([Codec view](#35-codec-view)), the toggles CHAT, TREE, FILES,
COST and JOBS, and the `Ctrl+K` Command Palette button. In workspace sections
(Approvals, Artifacts, Scheduled Jobs, Analytics, Settings, Conflict Resolver),
the header shows the section icon and title, an active-project chip back to
chat, and the `Ctrl+K` button. A project with more than one conversation gets a
chat dropdown, naming the chat on screen (`chat 1`) and listing each as
`chat 1 · Today 14:02`, the primary adding `primary · `; the plus starts a new
chat, whose first message makes it. Opening the project again returns to the
primary chat. On a phone the header also has a back control.

A project with no chat yet opens on [Onboarding](#28-onboarding), pairing
readiness checks and starter cards with a live composer. Your first message
makes the chat and goes to the project's default agent, or to the first agent
you may talk to; you are never asked whom. When you may not write in the
project the field is off and the reason shows above it. While nothing is
picked, the main area says "Pick a project to talk to its team."

### 22. The thread

The chat on screen read as history, newest at the bottom, in a column up to
600 px wide (toggling `CODEC` switches to [Codec view](#35-codec-view)). What
you and the agent you talk to said are bubbles; the notes its team left are
quoted cards. Under the words, each work the team took on is
a line of the hierarchy: the agent it was handed to, its state and the works
it handed down. The chevron folds what it handed down; the arrow opens the
work's own thread in place, with its agents' runs, tool calls and notes. While
an agent works, a live line over the composer says who, for how long and what
it does.

The composer offers `/workflow` and `/job` autocomplete when typing `/`,
`@agent` autocomplete when typing `@`, file attachments, draft preservation if
sending fails, and a **STOP** control while a run streams to cancel the active
run on the server.

The thread follows the newest line while you stay at the bottom. Scrolled up,
it stays where you put it, and a pill counts the lines that arrive below and
takes you back to the end.

Picking a work in TREE puts it in focus, open or done. The thread then shows
that work's branch alone, and the composer carries the one banner "Iterating
on: <work>" with a "Show chat" control that shows the whole chat again; the
thread does not repeat the line. A message written there goes to that work, so
a message to a done work iterates it. A work of another conversation is only
looked at: the thread says its lines are in the panel, and the composer sends
to the chat on screen.

Requests the agents make to each other are hidden until the header's
EXCHANGES chip is on. On, each is a folded card where it was asked, saying who
decides and what was asked; it is read-only history unless you are its
arbiter. Off, a hidden exchange leaves no row behind.

### 23. A question in the thread

A question or a review a work made is a card in the thread at its time, and
its project's row is in NEEDS YOU on the sidebar. You answer it on the card;
once answered, it folds to one line with your answer. Sending or answering
takes you to the end of the thread.

### 24. The panel

The toggles TREE, FILES, COST and JOBS of the header open the right panel on
that tab, and close it when pressed again. A wide window (1100 px and over)
docks it beside the thread; a medium one (700 to 1100 px) lays it over the
thread's right.

- TREE: the project's works in **By Branch** (NEEDS YOU, WORKING and DONE,
  each with its count; DONE shows the latest three, with SHOW ALL) or
  **By Agent** mode, with filter pills, path search, **Batch Merge Ready** to
  merge finished worktree branches sequentially, and `! Conflict` links into
  the Conflict Resolver. The fold of DONE is kept when the panel closes and
  opens again. Picking a work narrows the thread to it, open or done; picking
  it again lets go.
- FILES: the documents the project's agents made in every readable
  conversation, by work or by name, with retention badges (`saved` / `temp`),
  opened with a preview in the conversation it is of.
- COST: a **By Work** / **By Agent** toggle beside the total spend, an
  expandable **Model Cost Ledger** (model, calls, cache %, tokens, USD spend,
  and unpriced notes), and per-work or per-agent breakdowns across every
  readable conversation; it reads the usage again while the tab stays open.
- JOBS: the project's jobs and their next fire, kept live. A row opens PAUSE
  or RESUME, RUN NOW, EDIT and ARCHIVE; NEW JOB opens the job form.

### 25. The job form

From NEW JOB, from a job's EDIT, or from `/job` in a composer: name, what it
runs (an agent or a workflow), the message, the schedule and its time zone, an
optional condition tool and end, and the delivery (none, or the owner's
inbox). Beside the fields, the preview gives the next three fires and the
estimated cost of a fire, or why there is none. CREATE is the one filled
action, SAVE when changing a job.

### 26. PROJECT SETUP

From the info button beside Settings in the sidebar, or from MORE on a phone,
the project's setup as a compact read-only summary: the project's id, who you
are and whether the server answers, the socket, the default agent, every agent
with its depth, whether it is workflow-only and its model, the workspaces with
their roots, and the workflows. To edit the project, open the
[Settings workbench](#33-settings-workbench). CLOSE,
Esc or a press outside closes the dialog.

### 27. The phone layout

Under 700 px wide the sidebar is the first screen. Picking a project shows a
single-row header (back control, project name and state mark, and chat dropdown
when there is more than one chat) above full-screen views navigated from a
5-tab bottom dock (`CHAT`, `APPROVALS` with a live pending count badge,
`ARTIFACTS`, `TREE`, and `MORE`). `MORE` opens the mobile sheet for
`Analytics`, `Scheduled Jobs`, `Settings`, `Cost`, the `EXCHANGES` toggle,
`Command Palette`, `PROJECT SETUP`, and `+ NEW CHAT`.

### 28. Onboarding

Shown automatically for a project with no conversation yet. Displays three
readiness checklist cards (workspace detection, server and peer nodes, and
configured agents and models), four clickable starter cards (`/delivery`,
`/fix`, `Audit Codebase`, and `/job`), and a live composer at the bottom so
sending a message starts the primary chat right away.

### 29. Approvals

Cross-project master-detail Approvals Queue opened from the sidebar or phone
dock. Filter chips narrow items by `Pending`, `Approved`, `Denied`, or `All`.
The left list shows compact cards per request; the right pane puts **Approve**
and **Deny** (with optional rationale input) first, followed by a
`BranchFlowStrip` and work change/conflict previews.

### 30. Artifacts Workbench

Cross-project artifact browser and version comparator. The left master list
filters by text query, retention (`All`, `Saved`, `Temp`), and project. The
right detail area holds an action header (**Open** and a **Compare `v1 <-> v2`**
toggle when two or more versions exist), a side-by-side diff pane or single
version preview, and a provenance footer (SHA-256, author agent, work id, and
retention policy).

### 31. Analytics

Configurable cross-project dashboard. The top bar switches the window (`7d`,
`30d`, `90d`), filters by node (`All nodes`, `local (this node)`, or any
registered peer node) and project (scoped to the chosen node), refreshes data,
or toggles **Configure Layout** edit mode. A KPI strip summarizes USD spend,
runs/works, commits/LOC,
and saved/temp artifacts above a `1x1`/`2x1` grid of six built-in widgets:
*Daily Activity*, *Top Agents*, *Top Projects*, *Top Models*, *Git Velocity &
Deliverables*, and *Project Process Resources (CPU / RAM)* (highlighting high
sandbox memory usage at 512 MiB warning and 1 GiB critical thresholds). Edit
mode reorders, resizes, removes, or adds widgets from a drawer and applies
three quick presets (*Overview*, *FinOps & Models*, *Engineering & Resources*).

### 32. Conflict Resolver

Opened for a conflicted worktree branch from TREE or Approvals. The left list
shows changed files with `! CONFLICT` badges; the top bar renders a
`BranchFlowStrip` and action buttons (**Accept Current**, **Accept Incoming**,
**Accept Both**, **Commit**, **Abort Merge**, **Ask Agent to Rebase**); the
right pane displays each conflict hunk (`<<<<<<< current` / `=======` /
`>>>>>>> incoming`).

### 33. Settings Workbench

Unified 9-section configuration editor grouped into **Workspace** (**Projects**,
**Agents**, **Workflows**), **Capabilities** (**Models**, **Tools, MCP &
Skills**), and **Access & Runtime** (**Providers & Auth**, **Secrets**,
**Nodes**, **Policy**) in a 4-column layout (`Sections | Master List | Detail
Editor | Inspector`, collapsing cleanly on medium and phone widths):
**Providers & Auth** loads provider templates from `priv/providers/*.toml`
(and `~/.config/omunculus/providers/*.toml`) with live local-endpoint detection
and a `Custom` option alongside `SecretPicker` and live OAuth 2.0 Device
Authorization initiation, **Secrets** manages `omapass://` and `$ENV` secret
bindings, **Nodes** displays the active connected node alongside additional
same-host (`socket` / loopback HTTP) and remote nodes with add/edit/delete
controls and live connection testing, **Models** discovers available model IDs live from the provider's `/models` endpoint (`max_tokens`
included when `anthropic-messages`) and supports probe testing, and **Policy**
shows the active subsection at a time
(*Execution & Retries* and *Budget Guardrails* editable, *Worktree Isolation*
and *Artifact Store* `temp_ttl_days` read-only from `omunculus.toml`). Edits
write back atomically via `/v1/projects/{id}/config` with optimistic revision
checks.

### 34. Command Palette

Global modal overlay opened with `Ctrl+K` (or from the header button and mobile
MORE sheet). Searches and filters across workspace sections, projects, pending
approvals, scheduled jobs, new chat/project actions, and starter prompts.

| Keys | What they do |
| --- | --- |
| Ctrl+K | open the Command Palette |
| ↑ · ↓ | move through matches |
| Enter | invoke the selected item |
| Esc | close |

### 35. Codec view

Toggled from `CODEC` in the desktop header (or the radio icon on a phone header)
or via the Command Palette. Shows the tuned conversation or work channel as two
4:5 portraits (configured agent images or a tactical silhouette fallback)
flanking a centered transceiver box (frequency readout and live `EcgTrace`),
above a single-transmission dialogue box with `<` / `>` and `Left` / `Right`
controls to step through earlier messages. The composer stays hidden until opened
via the pencil button or `T` (`Esc` closes it); pending requests addressed to
you render their inline answer or approval buttons directly inside the box.
Handed-down works running in parallel appear as clickable mini-Codec tiles when
any exist (docked in a right rail on windows 920 px and wider, or stacked below
on narrower screens).
