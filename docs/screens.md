# The screens

Every screen of the four apps, in the order you meet them, with the keys
each answers to. The apps open on a project a running server serves
([how to run the server](how-to-run-the-server.md)); what each app does
underneath is in [console](console.md), [chat](chat.md),
[mailbox](mailbox.md) and [studio](studio.md).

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

## The console

`apps/kit/run console --config <server.toml> [--project <id>]`, where
`<server.toml>` and `<id>` are placeholders for the server registry and a
project id of it. Without `--project`, a registry of several projects opens
on the registry: the projects and the board.

These keys work on every screen of the console:

| Keys | What they do |
| --- | --- |
| Tab · Shift+Tab | move between controls |
| Enter · Space | press the control |
| 1 · 2 · … | the page of that number: the projects and the board, a project's conversations, the board and the jobs, or, in a conversation, its chat, tree, log, cost and artifacts; only while you navigate, not a second after typing |
| Ctrl+1 · Ctrl+2 · … | the same, from a field being written |
| Ctrl+Tab · Ctrl+Shift+Tab | the next or the previous page |
| Ctrl+P | the projects, also from a field being written |
| Esc · BACK | let go of what the page holds, then up one level — a conversation, its list, the start; the masthead's OMUNCULUS goes straight to the start |
| Alt + a key of the page | the key, from a field being written |
| ? · F1 | the keys dialog, which lists these tables |

Under 700 px there is no rail of pages: the bar's page switcher names the
page and lists the others, and the commands that do not fit are in its `⋯`
menu. In a conversation there is neither rail nor bar: tabs under its head
choose its pages, and the masthead's `⋯` and × open its rarer
actions and the conversations; its cost is the COST tab. The window is at least 360 by 480 px.

Typed text never runs a command: nothing that sends, answers, grants, denies,
escalates, reverts, deletes or cancels has a key of its own outside a field,
and a key pressed with no field to take it only says "Click a field to type".

The console answers Quickshell IPC too (`quickshell ipc --path apps/console
call omunculus <function>`): `start`, `page <name>`, `projects`,
`project <id>`, `conversations`,
`tree`, `log`, `board`, `jobs`, `job <name>`, `open <conversation id>`, `work <work id>`,
`newConversation`, `back` and `send <message>`.

### 1. The start

On a project, its name, "What now?" and five ways in as cards, two by two
(one column on a narrow window), each with
its number and one line of what is there, the first one filled: NEW
CONVERSATION, CONVERSATIONS (how many, how many need you, how many work),
BOARD, JOBS (how many, how many active) and PROJECTS. On the registry alone, two: PROJECTS (how many it holds)
and BOARD. Under them, in the warning tone, the projects
where conversations need you and how many, each a way into that project's
conversations with NEEDS YOU lit (a line says it is reading until every
project is). The ⓘ at the top right opens the
keys.

| Keys | What they do |
| --- | --- |
| 1 · 2 · 3 · 4 · 5 | the card of that number: a new conversation, the conversations, the board, the jobs, the projects (on the registry alone, 1 and 2) |
| Enter | the first card |

### 2. Projects

Every project of the server's registry, under a rule of its state (NEEDS
YOU, WORKING, FAILED, IDLE), two lines each: its id, OPEN beside the one the
window is on, and its state at the top right — NEEDS YOU, WORKING, ✕ FAILED,
IDLE, NOT REACHABLE or READING…; under it its conversations, how many need you and
how many agents work in and its last activity.
Under the search line, chips keep those needing you or working. NEW PROJECT
registers another with the server: its id and the path of its config file.
The masthead names the way to every page from here on; the project's name
in it opens this page, and `▲ 2 ELSEWHERE` on its right, while
conversations need you in other projects, opens it with those projects
picked out.

| Keys | What they do |
| --- | --- |
| ↑ · ↓ | choose |
| Enter | open it, at its conversations |
| / | search the ids |
| Esc | back |

### 3. A new conversation

The composer: "TO", a folded control, and the box. No agent is chosen for you:
with a default agent the control says "to Front desk if left empty" and the
server sends an unaddressed first message there. The start card's line says whom it goes to. Opening
TO lists the other agents of depth 0 (opt-in), each with its role, and under
FOR THE PROJECT ITSELF the agents that change how the project works, each
change only once you approve it; picking one replaces the recipient. Without
a default agent TO starts empty, the list is open and SEND waits for a pick.
The conversation is made by the first message, not by the pick, and keeps the
agent that message names.

| Keys | What they do |
| --- | --- |
| Enter · Space · ↓ on TO | open the list |
| ↑ · ↓ | move along the list |
| Enter | on a name, address the message to it |
| Esc | fold the list, then back |

### 4. Conversations

The project's conversations, those needing you first, the longest waiting
first, then the others under a rule of the day each began: its title and
its state at the top right, what waits on you ("7 QUESTIONS", "A
DECISION"); under it since when it waits, whom it is with and which agent
holds its work at which stage ("front-desk · project-manager is at design (2/4)"), when
it began and its tree in a few words ("14 works · 4 levels · 2 open"); then what the newest request asks. Under the
search line, chips filter by state, ALL listing every one; a row's `⋯`
opens it at its tree or its log.

| Keys | What they do |
| --- | --- |
| ↑ · ↓ | choose; ↑ on the first row, the search |
| Enter | open |
| Ctrl+N | new conversation |
| / | search |

### 5. Chat

The chat is the conversation as a lineage stream, read from the top down. What
you said is a filled bubble on the right; what an agent says is a bubble on the
left tinted with its colour, under its name and time, with the message's
subject, when it has one, as the bubble's bold first line. Under the words
come the works, one level of the hierarchy each, joined by lines that run from
a work down to the works it handed down: the agent's dot and name in its
colour, its title, an open arrow and its state as an icon and a word. A work
in a workflow shows its stages under its row, the ones done checked, the one
reached filled, those to come empty. Finished works fold into one line ("2
folded · homepage layout approved · 7 entries") that a chevron unfolds and, unfolded, folds again from the line that stays above
its works; works
that ran at once are a fork, "PARALLEL ×4 · 2 DONE · 2 WORKING", with a card
for each. A request addressed to you is a card under the work that made it,
joined by a dashed connector marked with its level ("L0"), which you answer in
place (see [the cards](#6-the-request-cards)) and fold from its heading; once
answered it stays there as history, with the word of what you did (ANSWERED,
CHOSE, GRANTED, DENIED) and your answer. What the agents asked one another is
one compact line, folded, that opens to the question and the answer. A note
an agent of the team left is an outlined card headed NOTE FROM SELLER. There
are no run rows or tool calls here: they are in a scope, the tree and the log.
While any agent of the team works, a live line at the end of the thread, at
every width, says who, down from the agent you write to, what it does in a
plain verb and for how long. The "N NEW" pill, when the thread runs past the
view, sits above the composer and never over a row. There is no status block
over the tabs: what waits on you is a card in the chat. The tabs are on one
line, without their digits on a narrow window. The composer is a line with a
clip that attaches files and SEND; it has no options of a request above it. A
conversation with no message yet, opened from the conversations, shows the TO
control of [a new conversation](#3-a-new-conversation) over the composer when
several agents of depth 0 may take it; once it is under way, the same line
says whom the message goes to, "TO" and the agent's dot and name, without a
list. In a work's scope it names the work's agent.

A work's open arrow shows the chat kept to that work's branch, a scope: a bar
names the agents from the front desk down to it, with its level, and WHOLE
CONVERSATION goes back; under each work of the branch are its runs with their
tool calls and the notes its agents left. OPEN IN TREE (Alt+O) shows it on the
tree page.

| Keys | What they do |
| --- | --- |
| Alt+R | go to the oldest card that waits on you |
| Alt+M | show the oldest note to you and mark it read |
| Ctrl+N | new conversation |
| Enter, in the composer | send |
| Shift+Enter, in the composer | break the line |
| `/job`, then Enter, in a composer | open the form of a new job, with the words after it as its message; nothing is sent |

### 6. The request cards

Everything whose arbiter you are, reviews included, is a card in the chat, at
the time it was asked; there is no separate list. A card is one of four kinds, each with
its icon and word: QUESTION, DECISION, PERMISSION or REVIEW; an agent's proposal of a job
is a DECISION worded JOB PROPOSAL (see 19). It says what it asks in a
sentence; for a permission, what it grants or, for a review with several
reviewers, its step; every text wraps inside it. Who asks, the way down from
the front desk, the work and what it unblocks are behind a small "details"
chip, closed. A button at the end of the heading collapses the card to one
line (kind, title, "0 of 3 answered", time) and expands it with what you typed
kept; only the newest card waiting on you starts expanded, the older ones and
the answered ones start collapsed. Its
actions are one group at its bottom: a box and ANSWER for a question; a button
per option for a decision, the recommended one (APPROVE or ACCEPT) filled and
the others outlined; GRANT · THIS WORK ONLY, filled, DENY and an ALWAYS… menu of
the wider scopes (for the agent, the stage, the folder or the project, saved
in the project settings) for a permission; APPROVE, filled, EDIT (which opens
the action's text to rewrite and SEND EDIT) and DENY for a review. A note, or the reason of a no, is
behind ADD A NOTE, and the card's "more" menu holds ESCALATE. Acting on a
card keeps it in place without buttons: the word of what you did, the question
and your answer.

| Keys | What they do |
| --- | --- |
| Enter | in an answer's words: send it, or escalate when escalating |

### 7. Tree

The stage path of the conversation's first work, as in the chat, and at its
right a CHART | OUTLINE toggle; the outline is the default on a narrow
window. The chart has a band per level, L0 for you and the agent that talks
with you, then one per level of works, a node per agent with its name and its
state in words, elbow connectors from each work to the works it handed down,
and a bracket under works that ran at once ("PARALLEL ×4 · 2 DONE · 2
WORKING"). The outline is the same tree as indented rows with depth
lifelines, as in the chat, headed by you and the agent that talks with you at
L0. A click on a node or a row picks its work. The
PICKED WORK panel under it says its agent, level, parent, title, state and,
while it waits, what for; OPEN THREAD (filled), LOG and COST open those
pages. The panel shows no cost figure.

| Keys | What they do |
| --- | --- |
| ↑ · ↓ | pick the work before or after |
| Enter | open its thread |
| Alt+R | answer what waits on you nearest the work picked |
| Esc | back |

### 8. Log

Every event of the conversation, a row each, which opens whole.

| Keys | What they do |
| --- | --- |
| / | filter the events |
| Esc | empty the filter, then back to the rows |

BY LEVEL, the first view, groups the rows under a header per level of the
hierarchy ("LEVEL 2 · seller, design-lead · 6 events"), each row's dot in the
column of its level; BY WORK puts them under the row of their work, on the
lifelines of the tree; BY TIME lists them oldest first, a rule naming each day
and each run.

Each row is one line: when, its kind, what the event says, who; under 560 px
two lines, the sentence under the rest. Chips, on one line that
scrolls sideways (wrapped onto lines on a narrow window), each with its count, keep
the events that need you or failed, a picker one agent's, and BEHIND THE
SCENES brings back the plumbing (run starts and ends, hooks), dimmed. The count, on one line, says how many rows a
filter keeps out, and "2 BEHIND THE SCENES HIDDEN" ("2 HIDDEN" on a narrow
window) when that is why. A failed event has the
warning icon in the error tone. Opened from a work of
the tree, it is kept to that work.

### 9. Cost

What the conversation used, with TOTAL, in dollars, at the top right and, under
the toggle, the model replies and tokens in all. BY WORK is the tree of the
works: each row has the model its agent runs on, the tokens it used, those of
everything below it, and a bar with its branch's share of all the tokens. A work
has tokens and no dollars: the server prices an agent, not a work. BY AGENT is a
row per agent with its model, replies, tokens and cost, in columns or, on a
narrow window, on lines of their own. The dollars are at the price each model
has in the project config; for a model with none a line says "no price set for
haiku in the project config". It has no keys of its own.

### 10. Board

The works of every project of the registry as a kanban, a column per state
under a rule of each; opened from a project, kept to its works, every
project's one chip away. A card has the agent (its dot and name), its level
and the work it hangs under ("level 2, under Sale"), the project and the stage,
its state as an icon and a word, how long since it changed and its conversation. Under 700 px it is one list, the works under a rule
of their state.

| Keys | What they do |
| --- | --- |
| ← · → · ↑ · ↓ | move between the works, across and down the columns |
| Enter · Space | open the work on its page |
| Alt+S · Alt+A · Alt+J | by state, a lane per agent, a lane per project |
| / | filter the works |
| Esc | empty the filter, then back to the works |

### 11. A work

One work read as an issue: where it is and its title on top, then a header
strip of its state with ANSWER and a tool to its team; its
description, goal, questions and notes, then its RUNS, CHANGES and PROMPT on
the left; its state, workflow, agent, parent, children and times on the
right.

| Keys | What they do |
| --- | --- |
| Alt+R | answer what it asked you |
| Alt+O | its conversation's tree, the work picked |
| Esc | back |

### 12. The keys dialog

`?` or F1 opens it on any screen: every key above, by where it works. The
arrows and PgUp/PgDn scroll it.

### 19. Jobs

Third in a project's rail (digit 3), after CONVERSATIONS and BOARD, and a card
on the start. Numbered 19 to keep the other numbers as they were.

The list shows each job as a row: name, schedule in words, state (icon and
word), next and last fire, success, cost, owner and origin; under 700 px the
row stacks into lines. The search line (`/`) and the chips ALL, ACTIVE,
PAUSED, PROPOSED, ENDED and ARCHIVED narrow it. The bar has BACK and NEW JOB,
filled. A row opens the job's page.

A job's page has its name, state and schedule, its figures (next and last
fire, fires, success, cost, calls, tokens, time) and three tabs: FIRES (state,
duration, calls, tokens and cost of each; one that opened a conversation opens
it), VERSIONS (who changed it, through which channel, what) and FIELDS. The bar
has BACK, EDIT (filled), PAUSE or RESUME, RUN NOW, DUPLICATE and ARCHIVE.

The form, from NEW JOB, EDIT or `/job` in a composer: name, conversation (a new
one for each fire, or a fixed one), an agent or a workflow, the message, the
schedule and its time zone, a condition tool, an end and the delivery; beside it
the preview with the next three fires and the estimated cost of a fire, or why
there is none. CREATE (SAVE when changing) is the one filled action.

| Keys | What they do |
| --- | --- |
| / | search the jobs |
| ↑ ↓ · Enter | move along the rows · open the job |
| Esc | back |

Nothing that changes a job has a key.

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
Jobs**, and **Analytics**. Below those, `PROJECTS` with its search (filtering
projects by name as you type) and the projects in attention groups with a count
each: NEEDS YOU, WORKING and QUIET, and READING under them while a project's
conversations are still being read. At the bottom sit **Settings** (opening the
8-section Settings workbench) beside the read-only PROJECT SETUP info icon,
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
to switch or start another, the EXCHANGES chip, the toggles CHAT, TREE, FILES,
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
600 px wide. What you and the agent you talk to said are bubbles; the notes
its team left are quoted cards. Under the words, each work the team took on is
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
[Settings workbench](#33-settings-workbench) or [the studio](studio.md). CLOSE,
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
`30d`, `90d`), filters by project, refreshes data, or toggles **Configure
Layout** edit mode. A KPI strip summarizes USD spend, runs/works, commits/LOC,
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

Unified 8-section configuration editor in a 4-column layout (`Sections | Master
List | Detail Editor | Inspector`, collapsing cleanly on medium and phone
widths): **Workflows**, **Tools, MCP & Skills**, **Providers & Auth** (with
`SecretPicker` and live OAuth 2.0 Device Authorization initiation), **Nodes**
(with live connection testing), **Projects**, **Models** (with probe testing),
**Agents**, and **Policy** (*Execution & Retries*, *Budget Guardrails*,
*Worktree Isolation*, and *Artifact Store* `temp_ttl_days`). Edits write back
atomically via `/v1/projects/{id}/config` with optimistic revision checks.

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

## The mailbox

`apps/kit/run mailbox --config <server.toml> [--project <id>]`. Its IPC
(`quickshell ipc --path apps/mailbox call mailbox <function>`):
`compose`, `open <key>`, `search <query>`, `fold folders|list` and `reply`.
How it maps a conversation to e-mail is in [the mailbox](mailbox.md).

### 13. The folders

COMPOSE (the filled action while the list is on screen) over the folders, each
with its icon, its name and its count in a box: Inbox (unread threads), Pending
(reviews), Sent, Drafts and Archive. The current one is outlined in the accent.
Beside them, the threads of the folder, newest first, each with its sender,
subject, snippet, label and time; unread ones in bold. An empty folder says
"Nothing here yet" and offers COMPOSE. Pending lists instead the reviews that
wait on you, newest first, each with the agent that acted and what it wants to
do, or the job it proposes. A command bar holds MARK ALL READ and the search. Each column ends in the
arrow that folds it: the folders to a rail of counts under a plus that
composes, the list to its count. At phone width the folders are pills above the
search and COMPOSE floats at the bottom right of the list.

| Keys | What they do |
| --- | --- |
| Ctrl+N | compose |
| / | search by subject, agent, project, message or file name |
| Esc | clear the search |
| Ctrl+B | fold the folders to a rail |
| Ctrl+L | fold the list to a rail with its count of e-mails |

### 14. A thread

One conversation with an agent of depth 0, stacked oldest first, the latest
message open, with its label in the head. Each open message offers REPLY,
FORWARD and, with several counterparts, REPLY ALL; each opens a
[composer](#15-the-composers) docked over the mailbox, so the thread stays
readable beside it.

A review opened from Pending is a card in the same pane, bordered in the
warning tone and marked REVIEW and WAITING FOR YOU: who acted, what it wants to
do and the text it holds. APPROVE is the filled action; EDIT opens a box with
the held text and sends your words in its place; DENY opens it for an optional
reason; DETAILS shows the arguments as lines and what each answer does.

A job's messages are threads of the Inbox too, one per job, from
`<job name> <no-reply · job>` with a JOB badge in the row, the head and each
message. Opening one marks it read on the server. An open message has VIEW JOB
HISTORY, which lists the job's events under it; REPLY writes a new message to
the job's agent with the job's message quoted, and never changes the job.

A job proposed by an agent is the same card, marked JOB PROPOSAL: the agent's
reason, the schedule in words, the next fires, the estimate per fire, then
APPROVE, EDIT (say what to change) and DENY; DETAILS lists the job's fields.

| Keys | What they do |
| --- | --- |
| Ctrl+R | reply to the latest message |
| Alt+Up · Alt+Down | the thread before or after |
| Esc | minimize the composer in focus; else close the thread |

### 15. The composers

A new message, a reply and a forward are each a composer, a window docked at
the bottom right of the mailbox, over its content, never in its layout. Several
stand side by side, the newest on the right; when there is no room the older
ones become tabs along the bottom edge.

A composer's bar holds its title (the subject, or "New message") and three
buttons: minimize (Esc), which folds it to a tab that keeps what is written and
which a click restores; expand, which shows it large and centred over a dim
backdrop; and close, which asks to save a draft or discard only when something
is written. Under the bar, a label column and one row per field: To (one agent,
as a chip, with autocomplete and the address book; a reply may hold several; it
is one row high and grows only when its chips wrap) and Subject (a single-line
field, empty on a new message and "Re: ..." on a reply, editable on both). Then
the body, which fills the window, MORE for the message a reply answers, and one
footer row: Attach, the files as chips, DISCARD and SEND, the filled action. The
three kinds have Attach. Ctrl+Enter sends.

Under 700 px the composers are the tabs of one strip, each with its title and
an x; the active one fills the screen, a plus at the strip's end starts another
message, and minimize returns to the mailbox with the strip docked at the bottom.
A sent message or reply shows a toast.

## The studio

`apps/kit/run studio --config <server.toml> [--project <id>]`. Its sections
are a rail down the left edge, in a fixed order:

| Keys | What they do |
| --- | --- |
| 1 … 8 · Ctrl+1 … Ctrl+8 | the section of that number |
| Ctrl+Tab · Ctrl+Shift+Tab | the next or the previous section |

### 16. Flow

The project as a flowchart: you, then a row per depth with its agents and
the workflows a work there may go through, each workspace a zone. The bar
adds an agent, a workflow, a model, a provider or a workspace.

| Keys | What they do |
| --- | --- |
| F | frame it all |
| 0 | its actual size |
| + · - | zoom in and out |
| Tab · Enter | reach an agent's box and pick it |
| Esc | let the agent go |

### 17. Secrets, models, agents, workflows, tools, skills, project

A table of the section's items. A click picks a row; a double click or
Enter opens it. The project section holds the policy, the access (with the
project's members, which it adds and removes), the usage of the model
replies, and the workspaces.

### 18. An item

One item on a screen of its kind, in three columns: its image and facts,
its description, and what is related to it, each related item opening in
its section.

| Keys | What they do |
| --- | --- |
| Ctrl+E | edit |
| Ctrl+S | save the edit |
