# The chat

`apps/chat/` is your projects and a chat with each, a client of the server
like the others, on the same kit. The sidebar's rows are projects, never
conversations: you pick a project and talk to it in one of its chats. This
page describes what the app does today: the sidebar, the header and the
chats, the thread and the work it can focus, the panel and its tabs, and the
project's read-only setup. Each screen in order of use is in
[the screens](screens.md#the-chat).

## Requirements and launch

It needs Quickshell, `curl` and a Wayland session, as the other apps do.
`apps/kit/run chat --config <server.toml>` (the packaged launcher is
`omunculus-chat`) opens it on the whole registry: it reads the projects the
server lists. With `--project <id>`, or when the server serves one project
only, it opens on that project's chat, as the other apps open on a project.

## The sidebar

From the top:

- the app's name and a button that folds the sidebar to one mark per project
  (`Ctrl+B`);
- NEW PROJECT, which opens the dialog that registers a project with the
  running server: its id and the path of its config file;
- the search, which filters the projects by name as you type (`/` focuses it);
- the projects in groups, each with its count;
- PROJECT SETUP, which opens the project's setup read-only; the
  [studio](studio.md) is where it is edited;
- who you are, and whether the server answers.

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

The project open is a filled row. Folded, each project is its first two
letters with the same mark at a corner; the strip also holds the buttons to
unfold, to start a project, to search (which unfolds the sidebar) and to open
the project's setup.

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
conversations. The header has the project's name, the line its row says, the
chats and the ways to move between them, the EXCHANGES toggle, and the
toggles TREE, FILES, COST and JOBS, which open the right panel on that tab and
close it when pressed again. The open tab is a plain checked chip, as the
accent is only for what waits for you.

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
column up to 600 px wide. A project with no chat yet shows one field under
"What does <project> need?"; your first message makes the chat and goes to the
project's default agent, or to the first agent you may talk to. You are never
asked whom to write to.

In the chat:

- What you and the agent you talk to said are bubbles; the notes its team left
  are quoted cards apart from them. A day marker stands before the first line
  of each day, and the chat opens on a mark that says when it started. The
  thread is the kit's `ThreadView`, the same code as the console's chat.
- Each work the team took on is a line of the hierarchy under its words: the
  agent it was handed to, its state, and the works it handed down, at any
  depth. The chevron folds what it handed down; the arrow opens its own thread
  in place, with its agents' runs, their tool calls and their notes; tool
  calls show only inside a work. A work through a workflow shows the stages of
  its path. A light round, a work that goes through no workflow below the
  topic (the sidebar's and the panel's rule), is drawn lighter than a work
  item.
- A question or a review a work made is a card in the thread at its time. You
  answer it there; once answered it folds to one line with your answer.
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

Picking a work in the panel's tree puts it in focus, open or done. The thread
then shows that work's branch alone: the work and everything it handed down,
with the tool calls and notes of its agents. The composer carries the one
focus banner, "Iterating on: <work>", with a control that shows the whole chat
again; the thread does not repeat the line. A message written there goes to
that work, not to the project's front agent, so a message to a done work
iterates it: a done root reopens at its first stage, and a done child reopens
and parks its parent on it ([the cycle](cycle.md#work)). Picking the same work
again lets go.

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
arbiter. With EXCHANGES off, a hidden exchange leaves no row behind, so
keyboard navigation never lands on one.

## The panel

The panel shows the tab the header toggles opened, with the tab's name and a
close control above it (on a phone, the four tabs take the name's place).

- **TREE** lists the project's works as NEEDS YOU, WORKING and DONE, each
  group with its count and each entry with the agents it handed work down to.
  DONE shows the latest three, with SHOW ALL for the rest. Picking a work puts
  it in focus, which narrows the thread, and fills its row; picking it again
  lets go. The fold of DONE is kept by the app: closing the panel and opening
  it again leaves DONE as you left it.
- **FILES** lists the documents the project's agents made, by work or by
  name, across every conversation you may read, and opens a file or version
  with its preview in the conversation it is of.
- **COST** adds up what the project used, by work and then by agent, naming
  the model of each row. It covers every conversation you may read and reads
  the project's usage again while the tab stays open.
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

## PROJECT SETUP

PROJECT SETUP, from the sidebar or the header's info button on a phone, shows
the project's setup as the server read it: the project's id, who you are and
whether the server answers, the socket, the default agent when one is set,
every agent with its depth, whether it is workflow-only and its model, the
workspaces with their roots, and the workflows. It is read-only, says so, and edits nothing:
the [studio](studio.md) owns changing the project.

## On a phone

Under 700 px wide the sidebar is the first screen. Picking a project shows its
chat with a back control in the header and the setup's info button in its
place. The panel rises from the bottom over the chat, with the four tabs in
its own top line; pressing outside it, or its close button, lowers it.

## Keys

| Keys | What they do |
| --- | --- |
| Ctrl+B | fold or unfold the sidebar (not on a phone) |
| / | search the projects (on a phone, only while the sidebar is the screen) |
| Enter · Space | on a project's row, open its chat |
| Tab | onto the thread's newest row |
| Up · Down | the previous or the next row of the thread |
| PgUp · PgDn | five rows up or down |
| Home | the first row |
| End | the end of the thread |

## Limits

- A work of another conversation, picked in TREE, is only marked there: its
  lines are not in the chat on screen, and a message goes to the chat.
- Exchanges are off by default and read-only history; you answer a request
  only when you are its arbiter.
- Picking a project marks every conversation of it read, not only the chat on
  screen.
- A new chat has no title of its own: the header numbers it by creation order
  and shows when it began.
- PROJECT SETUP is read-only; change the project in the studio.
- The chat has no keys dialog and no Quickshell IPC of its own.

## What it keeps

The app keeps no read state of its own in a file: the read marks are the
server's, per principal. What reaches the server is what you send, answer,
register through NEW PROJECT, and the read marks it sets. Agent images live in
Quickshell's cache, not in the project.
