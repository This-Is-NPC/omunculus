# Clients

A client is any program that talks to the [server](server.md): a GUI, a TUI,
a web app, a script. The server's HTTP contract is the only thing a client
and the core share. It is versioned under `/v1` and described by the
OpenAPI document the server publishes at `/openapi.json`.

## The boundary

- A client reaches a project only through that contract: on the project's
  local socket, as the local user, or on the TCP listener with a signed JWT.
  It never opens the store, reads the TOML or calls code under `lib/` or
  `priv/`.
- The core never names a client. No endpoint, field or behaviour exists for
  one app; what a client needs is added to the contract for every client.
- `mise run validate:boundaries`, part of `mise run pre-commit`, refuses a
  tracked line of `apps/` that names `lib/`, `priv/`, `omunculus.toml` or
  the store, a line of `lib/` or `priv/` that names `apps/`, a line of
  `apps/kit/ui` that imports the client, an import under `apps/` whose path
  leaves its folder, a line of `apps/kit/ui` or `apps/kit/client` that
  imports the views, an import of `apps/kit/views` that leaves its folder but
  for the ui and the client, and any link under `apps/` but an app's `kit` link. Since
  Quickshell imports only from within the folder an app runs, an app reaches
  no other app and the kit reaches no app.
- Apps call each other only through Quickshell IPC
  (`quickshell ipc --path apps/<app> call …`), never by importing.
- A launcher may find a project's socket with `omunculus socket
  <server.toml> [<id>] [--any]`, which prints the id and the socket
  separated by a tab. The id may be left out while the registry holds one
  project; with `--any`, a registry of several prints an empty id and the
  socket of its first project by id. From there, `GET /v1/projects` lists
  every project of the registry with its socket.

## The setup, read through the config routes

A client reads a project's setup with `GET /v1/projects/{id}/config?whole=true`
and edits it item by item with `PUT` and `DELETE` on
`/v1/projects/{id}/config/{section}/{name}` ([the server](server.md)).
Other tools run over `POST /v1/call` on the project's local socket,
`{"name": <tool>, "args": {…}}`, with the arguments the
[command line](cli.md) lists. Two forms are printed whole for a client:

- the config route prints the setup as one JSON object: its `root`,
  `agents` (name, depth, model, `workflow_only`, the `granted`,
  `negotiable`, `human` and `deny` lists of its own layer, its text and
  the SHA-256 of its `image`, or null), `models` (name, `api`,
  `provider`, `model`, and nothing else of their tables), `workspaces`
  (name, root), the default `workspace` and `workflows` with their steps.
  For an editor it adds `document`: the `agents`, `models`, `workflows`,
  `workspaces`, `auth` providers and tool `secrets` by name and the
  `policy` and `access` tables, as the file writes them, but for a
  provider's literal `key`, which stays in the file; `literal_keys` names
  the providers that have one. It adds `revision`, the SHA-256 of the
  file's bytes, which a write takes back, and `names`, what a ceiling
  list may hold: the model tools, their groups and the sandbox resources.
- `overview` with `{"whole": true}` prints the project as it runs in each place a
  work can run. `places` holds each workspace, and the project root while
  no workspace is the default; a place has its `root`, whether it is the
  `default` and whether it lies `outside` the project, its own ceiling
  lists (`layer`), what it overlays (`changes`) and its `depths`. A depth
  has the `workflows` a work there may go through, each with its `name`,
  whether it is `required` there and its `stages` (name, `deny`, agent);
  whether the place `changed` them; and the `agents` a work goes to
  without a stage, an `idle` one being workflow-only. An agent has its
  `model` (name, id, api, `body`, whether the place `changed` it), the
  `key` of its provider (the provider and where its value comes from:
  `$VAR`, `omapass · <account>`, `command`, `stored login` or `in the
  file`, never the value), the names its layer lists, each with its
  `state` under the ceiling there (`have`, `askable`, `sealed`,
  `blocked`), a group's `members` and the `secrets` the config binds to
  it, the names its layer denies (`deny`) and, apart, its `skills`, each
  with its `description`, `state` and the tools its `allowed-tools` names
  (`uses`). Its `broken` lists, each with a `kind` (`tool` or `skill`), the
  `name` and the reason (`why`), what its layers name that the catalog
  lacks. The overview's own `broken` lists the `[secrets.<tool>]` bindings
  of a tool the catalog lacks. Neither checks tools while an `[[mcp.servers]]`
  entry exists, since a server's tools are known only by asking it; a model, a
  provider or an agent that is not declared never shows, since the config
  does not load. `unused_workflows` are those no place runs.

The config route loads the TOML in the harness's process; the sandbox hides
the file from external tools.

## Read marks

Read state is per principal and lives on the server, not in a client's state
directory. A client reads every mark it holds with
`GET /v1/projects/{id}/read-marks` (`{"items":[{conversation_id, issuer,
subject, read_sequence, read_event_id, updated_at}]}`), one with
`GET /v1/projects/{id}/conversations/{conversation}/read-mark`, and sets one
with `PUT` on that path and `{"read_sequence": n}`, optionally with
`read_event_id`. `read_sequence` is a non-negative event sequence of the
conversation; `read_event_id` is an optional event id.

A mark is only read or written on a conversation the principal may read; a
missing mark and a conversation outside that set answer `404`. The write is a
plain SQL upsert: it appends no event and publishes no `:events` frame, so a
client that writes a mark does not refresh the project's works or summaries
for it. The chat app marks every conversation of a project read up to the
latest event sequence the registry has read when the project is opened, and
keeps the mark locally before the write settles so the sidebar does not wait
for a reload.

## Project-wide reads

A client that shows a whole project reads its state without a conversation
id:

- `GET /works?state={state}`, `GET /artifacts`, `GET /runs` and `GET /requests`
  list the works, artifacts, runs and requests of every conversation the
  principal may read. A work names its `conversation_id`, and an artifact's
  version carries its own; a run names its `work_id` and `request_id`, and a
  request its `work_id` and `run_id`.
- `GET /usage` sums the model replies of every readable conversation per agent
  and per work. Without `?conversation=`, replies that belong to no
  conversation are included only for a principal whose project role grants
  `project.manage_config`; another principal sees the usage of the
  conversations they may read alone.
- `GET /stream` carries the events and partial replies of every conversation
  the principal may read. `job` and `job_fire` frames are authorized per event
  by `job.read` on the job's conversation, or at project scope when the job has
  none; the cursor is any event's, and each read decides again which
  conversations the principal may read.

The console keeps its conversation-scoped reads and its
conversation-scoped `CostView` and `ArtifactsView`; the chat reads the
project-wide routes above and sets those views to their `project` scope. The
routes and fields the console uses are unchanged, so both clients can read
the same project at once.

## The apps in this repository

`apps/` holds the clients that come with Omunculus, each a folder that
`apps/kit/run <app> --config <server.toml> [--project <id>]` opens on a
project, given as `OMUNCULUS_PROJECT` and its local socket as
`OMUNCULUS_SOCKET`. Without `--project`, a registry of one project opens on
it; of several, the console and the chat open on the registry, with an empty
`OMUNCULUS_PROJECT` and the socket of one of its projects, while the mailbox
and the studio ask for `--project`:

| App | Is |
| --- | --- |
| [`apps/console`](console.md) | the window on one project: its conversations, each as threads of its agents' runs with their tool calls and the works they handed down, the progress of its works, and the tree page, its agents as a tree of who handed work to whom with their works and requests; and a board of the works of every project of the registry, by state |
| [`apps/chat`](chat.md) | the unified workspace app: projects by what they need, chats with onboarding and streaming stop, cross-project Approvals, Artifacts Workbench with `v1 <-> v2` compare, Scheduled Jobs, configurable Analytics, Conflict Resolver, 8-section Settings workbench, and global `Ctrl+K` Command Palette |
| [`apps/mailbox`](mailbox.md) | an e-mail client over every project: a thread is a conversation with one agent of depth 0, and its requests to you are e-mails you reply to |
| [`apps/studio`](studio.md) | the settings of a project: its flowchart on a canvas, then one item of the config at a time |

All are QML on Quickshell and share `apps/kit`:

- `apps/kit/ui`: the theme and the controls of the apps, taken from eco's
  kit and kept to what Omunculus shows. `Theme` holds the colours — text
  tones lifted to 4.5:1 on the background, `faint`, for a mark beside a
  text naming the same thing, as a tab's digit, to 3:1 — and the layout
  tokens every layout reads instead of numbers of its own:
  `Theme.space` (the window's margin `page`, `section`, `block`, `inset`,
  `insetTop`, `trail`, `gap`, `tight`, `line`, `row` and `cell`, with
  `pageShort`, `sectionShort` and `blockShort` for a window under 560 px
  tall), `Theme.size` (a header `strip`, a list `row` and a stacked one, a
  section `rule`, a `control` and a dense one, a `chip`, a bubble's `gutter`,
  `bubbleInset` and `measure`) and `Theme.type` (the pixel size and letter
  spacing of a `name`, `stamp`, `body`, `cardBody`, `kicker`, `meta`,
  `header`, `section`, `tab` and its digit, and `input`). `mise run
  check:spacing` (part of `mise run check`) fails on a margin, padding,
  spacing or height written as a number in the console, the chat or the kit, but 0, 1
  and a negative reach past an item; `scripts/check-spacing.allow` lists the
  kit's drawn geometry it leaves out.

  The controls: `Masthead`, the window's top line, the name (left out under
  560 px), the crumbs of where the window is, those that lead somewhere as
  links, and its tools on the right; `TabRail`, an app's pages in a fixed order down the left edge,
  ↑ ↓ Home End moving along it, with `PageBar`, the commands of the page on
  screen beside it, ranked by its `CommandRow` — BACK apart, the page's main
  action solid on the left, the others outlined on the right, the guarded
  ones last behind a hairline, those of one group joined as one control with
  the checked one lit — and the page's readout at its end, which gives way
  first. When the names do not fit, BACK is only its chevron and the actions
  take their short names, then all but the main one their icons, then the
  lowest ranked move into the `ActionMenu` of a `⋯` button; BACK and the main
  action stay. Under 700 px the rail is hidden and the bar's page switcher
  (when the app gives it its pages) lists the pages. `Tab` is a section
  switch, `01 CHAT`, underlined while shown. `TraceButton`, `IconButton` and
  `Chip` are the buttons; each with a `reason` reads disabled and says why
  on hover. `ChipStrip` keeps chips on one line that scrolls sideways;
  `TagChip` is a `#name` chip with an optional menu; `NoticeChip` a notice
  to follow or close; `ActionMenu` a view's rare actions behind `⋯`, in a
  `MenuPopup` of `ChoiceRow`s on a `PopupFrame`. `DataTable` lists records
  as rows of columns, stacked into lines under 700 px, grouped under section
  rules, with a status, tools on the right and an empty state. `ToastStack`
  shows what a window tells as toasts at its bottom right, each a
  `StatusMessage`: information closes itself, an error stays until closed.
  `Field`, `FieldError`, `TextBox`, `SyncedBox`, `NumberField`, `TextBlock`,
  `Dropdown`, `PickRow` and `SecretPicker` are the form's inputs, `ProgressTrack`
  a fraction filled, `BranchFlowStrip` a worktree branch indicator,
  `CommandPalette` a keyboard-driven command overlay, `Panel`, `ModalDialog`,
  `ConfirmDialog` and `DialogFooter` the frames. `FlowCanvas` is a canvas that moves, zooms and pinches, with its
  `ZoomControl`. `Breakpoints.js` holds the widths the apps change their
  layout at (narrow under 700 px, wide from 1100, tight under 420) and the
  margins, control heights and indents at each; buttons, chips, captions
  and tips never grow past what holds them or the window, eliding or
  wrapping instead. `TextAudit`, when an app loads it, logs each text that
  escapes its box, the window or a clipping item, as a `text-fit:` line.
  `FilePicker` and `FileChip` are the files a message carries and a file
  attached in a conversation; `Portrait` an agent's picture, which the app
  fetched, or while it has none its initial in its colour; and `Prose`, what
  an agent wrote as Markdown as it was written, each line break kept and a
  line after a list that is no item of it a paragraph of its own, rather
  than more of the last item; an image shows as its alt text and is never
  loaded (`Markdown.js`); its web addresses, bare or linked, are links in
  the accent that the pointer turns over, an inline code span sits on a tint, Tab reaches, Left and Right pick
  and Enter opens with `xdg-open`, only http and https. It knows nothing of
  Omunculus.
- `apps/kit/views`: the views of a conversation, for the apps that show one:
  `Composer`, `SpeechTurn`, `AgentTurn` (with `ToolCalls`), `TeamNote`,
  `WorkLines`, `ThreadView` (with `ThreadRow` and `LogLine`), `TreeOutline`, `RequestDecision` (with `QuestionForm` and
  `JobPreview`), `CostView`, `ArtifactsView` and `JobsTable`. They are built
  from `apps/kit/ui` and read the client's JS helpers (`../client/Tree.js`);
  neither folder reads them. A view that reads the app's state, such as the
  requests, the progress, the tones and the drafts, takes it as one required
  property, `app`, and names the members it reads in a comment at its top; a
  view that holds others hands them the same `app`, which each app sets to
  its `Conversation` (`apps/kit/client/Conversation.qml`): the console's is
  `Omunculus.talk`, the chat's the same name. `ArtifactsView` and `CostView`
  take `scope: "project"` for every readable conversation and keep the
  conversation as the default; the chat's panel sets it, the console does not.
  The kit never names an app. An app imports them with
  `import "kit/views"`.
- `apps/kit/client`: `Http`, which makes each request through `curl` to either
  a local Unix socket or a remote HTTP/HTTPS endpoint (accepting a socket path,
  an `http://`/`https://` URL string, or an endpoint object `{url, socket,
  token}`, attaching `Authorization: Bearer <token>` from the explicit `token`
  argument, endpoint object, or `OMUNCULUS_TOKEN` for HTTP/HTTPS targets),
  saves answers into files, posts messages with files through `post-with-files`
  on Unix sockets or direct `curl` on HTTP(S), and saves and opens attached
  files through `open-attachment` or `curl`; `AgentImages`, which keeps the
  agents' images in Quickshell's cache; `EventStream`, which reads a WebSocket
  through `curl` on a Unix socket or an `http://`/`https://` endpoint (mapped
  to `ws://`/`wss://` with `Authorization: Bearer` from `token` or
  `OMUNCULUS_TOKEN`) and emits its JSON events; `Registry`, which reads the
  local server's `/v1/projects` and configured peer servers from `GET /v1/nodes`
  (`loadNodes()`), optionally discovers projects hosted on each peer node
  (`discoverRemoteProjects`, tagging discovered entries with `nodeId` and
  `nodeKind` and keeping local projects authoritative on id collisions), tracks
  each project's works, setup, conversations, summaries, project-wide runs and
  requests and read marks, and follows every project's stream (passing any
  per-project `token`); `AnalyticsClient`, which queries `GET /v1/analytics`
  (`refresh(endpoint, token)` with `days` and `projectFilter`) and
  `GET /v1/projects/{id}/resources` (`fetchProjectResources(endpoint,
  projectId, token)`) over Unix sockets or HTTP(S) and emits `updated` and
  `resourcesUpdated`; `ConflictsClient`, which inspects worktree conflicts
  (`inspect` -> `GET /works/{id}/conflicts`), applies resolutions or aborts
  (`resolve` -> `POST /works/{id}/conflicts/resolve`), runs sequential batch
  merges (`mergeBatch` -> `POST /works/merge-batch`), and starts OAuth 2.0
  Device Authorization sessions (`startDeviceAuth` ->
  `POST /auth/{provider}/device`), emitting `inspected`, `resolved`,
  `batchMerged` and `deviceAuthStarted`; `Conversation`, one conversation of
  one project as a window shows it (below); `JobsClient`, the project's
  scheduled jobs, whose list a job or fire tick refreshes through a 250 ms
  settle timer (a burst of ticks coalesces, and an in-flight read keeps one
  pending reload); and `Requests.js`, the helpers
  that read a request's status and participants, the decisions it gathers
  from below and the option a reply chose, the request holding a question
  as it climbs and the works it climbed from, whether the harness opened it
  and the questions it then passes on, and build a reply; `Progress.js`,
  which derives from a conversation's state and stage events where its
  works are, nested by stage and level, with what each does, waits on and
  spent, and fits one-line stages and phrases to a width in characters;
  `Tree.js`, which lays those works out as the tree page's rows in the order
  they were made, what shows and what folds, words each work's state and
  moves through it by key, groups one conversation's works by state
  (`byState`), and, across every readable conversation's works, runs and
  requests, derives the project-wide progress and groups the chat's panel
  draws (`projectProgress`, `projectByState`), with the work in focus
  (`focus`, `inFocus`, `select`); `Chat.js`, the rules the chat app shares: a
  project's group on the sidebar (`Projects.group`), its chat, a work's depth
  and kind, and the depth of every work across a project (`projectDepths`);
  `Sidebar.js`,
  which makes of the registry's reads the sidebar's rows (their second line
  and mark), their groups and order, and the folded strip's marks;
  `Calls.js`, which groups a run's tool calls into rows and reads the diff
  of an edit or a write from its args; `Phrases.js`, which says a tool call
  in plain words and in brief; `Events.js`, which says any event in one
  plain sentence for the log, and tells a hook's call from a tool's; `Project`, the project a window is on, or
  only the registry it was opened on, and whether the server answers, which
  the console and the studio share; `Notices`, what a window tells, as its
  `ToastStack` shows them, with a pinned error while the server does not
  answer, which the three apps use; and `Model.js`, which reads the text a
  model event carries.

`Conversation` is the state of one conversation and the calls on it, and the
`app` of every view in `apps/kit/views`. Its inputs are properties: the
`Http` it goes through, the project's `socket` and `project`, `me` (who the
window acts as), the `notices` it tells, the app's `theme` (the colours
`toneOf` reads), the project's `setup` and every project's `boardSetups`, and
`canWrite`, `canCreate` (a first message may make the conversation) and `firstAgent` (with no default agent, start with the first talkable one); it knows no app. `open(id)` reads the conversation's history and
snapshot and follows its WebSocket, `close()` leaves it with nothing of it, and
`take(snapshot)` is where every snapshot arrives, from `refresh()` after each
event or from a harness. It holds the works, runs, requests, inbox and prompts
of the snapshot; the threads the events fold into (`thread(key)`, with
`appended` and `edited` counting their changes); `progress`, `spend`,
`activeRunId`, `streaming`, the drafts, folded cards and what is `sending`; and
`send`, `stopRun(runId, cb)` (posting `POST /v1/projects/{id}/runs/{run_id}/stop`
for `runId` or `activeRunId`), `note`, `reply`, `escalate`, `fold`, `copy`,
`openAttachment` and `openArtifact`. `derive(works,
runs, requests)` is the `Progress.build` of the conversation's state, for the
conversation's own works or, in the chat's panel, a project's merged. What
only an app does with it goes out as signals: `recorded(event)` (the console
makes of each event a row of its log), `cleared()`, `replayed()`,
`created(id)`, `openFailed(id)`, `summarized(id, summary)`, `acted()`,
`deviceAuthReceived(payload)` and `budgetWarningReceived(payload)`. It refuses a message to a work that is not its own, and one before the project's setup is read. The first message of
a conversation not made yet makes it.

The chat app's rules, which the sidebar, the thread and the tree share:

- Project group: from every conversation of the project, "needs-you" when a
  request waits on you or a work is broken with nobody to take it (its state is
  `broken`, or it `waits` for nothing it names; a conversation whose last run
  ended in an error with nothing running counts too), else
  "working" while a run is open, else "quiet". A project that does not answer
  is quiet, with the reason "unreachable". Quiet also carries the newest
  work and its state, and `unread` when that is newer than the server's
  per-principal read mark of the conversation; a project with no mark yet is
  not unread. The works of its other conversations still count in the group
  and the tree; merging the works, runs and requests of the several
  conversations is `Tree.projectByState` and `Chat.projectDepths`.
- Project chat: the oldest conversation of the project the person may write
  in; with none, the first message creates one. `Chat.chat` keeps that primary
  chat unless the person names another conversation; `undefined` or `""`
  keeps it, and an unknown id falls back to it. No server data carries a
  per-conversation `canWrite`: writing is allowed by the project's
  capabilities, which the app passes to the conversation, and `Chat.chats`
  leaves out only a conversation an app marks `canWrite: false` itself.
- Tree: the project's works in "needs-you" (the same rule as the group:
  a work waits on you or is broken), "working" and "done". A healthy topic is
  the chat itself and not an entry: the works below it are. A topic that
  waits on you or is broken is an entry of its own.
- Work kind: a work row has no depth. It is the depth of the runs that worked
  on it (the lowest), else one more than its parent's, 0 for a root. Depth 0
  is the "topic", the depth-0 agent's own work; below it a work that goes
  through no workflow is a "round", the coordinator's own work included, and
  one that goes through a workflow is an "item".

Each app reaches the kit through a `kit` link to `apps/kit/`, since
Quickshell imports only from within the folder it runs. The kit imports no
app.
