# The chat

`apps/chat/` is your projects and one chat with each, a client of the server
like the others, on the same kit. The sidebar's rows are projects, never
conversations: you pick a project and talk to it. This page describes what the
app does today: the sidebar, the main area, the thread, the panel and its
limits. Each screen in order of use is in [the screens](screens.md#the-chat).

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
- who you are, and whether the server answers.

Notices from the app appear as toasts at the bottom right, and each can be
dismissed.

There is no Settings entry yet: nothing stands behind it.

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
unfold, to start a project and to search, which unfolds the sidebar.

What you looked at is kept by the app, in Quickshell's state directory
(`seen.json`), as the server records no read mark: picking a project records
its newest activity, and a project the app meets for the first time starts as
seen. A project that did not answer is asked again every fifteen seconds.

## The main area

Picking a project opens its chat in the main area. Its header has the
project's name, the line its row says, and the toggles TREE, FILES, COST and
JOBS, which open the right panel on that tab and close it when pressed
again; the open tab is a plain checked chip, as the accent is only for what
waits for you. The chat is the project's oldest conversation (`Chat.chat`); you may write
when the project's capabilities include `conversation.create` and
`conversation.send`.

## The thread

The thread is the project's chat read as history, newest at the bottom, in a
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

The composer sends to the chat. When you may not write in the project it is
off and the reason shows above it. With a work in focus (picked in the
panel's tree), a line says "Showing only: <work>" with a control that shows
the whole chat again; the thread then shows that work's branch alone, with the
tool calls and notes of its agents, and, when the work is of the chat, your
messages go to it. A work of another conversation of the project is only
looked at: the thread says so, and the composer sends to the chat. Picking
another project resets the thread: the folds you made and the scroll position
are not kept.

On a phone the thread takes the window's width and keeps the same lines and
their indent; the work's lines and the buttons use their shorter forms, and
"Show everything" reads "All".

Exchanges between agents are not shown in the chat yet.

## The panel

The panel shows the tab the header toggles opened, with the tab's name and a
close control above it (on a phone, the four tabs take the name's place).

- **TREE** lists the project's works as NEEDS YOU, WORKING and DONE, each
  group with its count and each entry with the agents it handed work down to.
  DONE shows the latest three, with SHOW ALL for the rest. Picking a work puts
  it in focus, which narrows the thread, and fills its row; picking it again
  lets go. The fold of DONE is not kept: it is closed again when the panel
  opens.
- **FILES** lists the documents the chat's agents made, by work or by name,
  and opens a file or version with its preview.
- **COST** adds up what the chat used, by work and then by agent, naming the
  model of each row.
- **JOBS** lists the project's jobs with their next fire. It only lists: jobs
  are made and changed elsewhere. It reads them each time the tab opens and does not refresh them while it
  stays open.

FILES and COST cover the chat's conversation only; when the project has other
conversations, a line says so. The panel draws the kit's views (`TreeOutline`,
`ArtifactsView`, `CostView`, `JobsTable`) and rebuilds none of them.

## What the thread and the panel read

The state singleton holds one `Conversation`, the kit's model of a conversation
(`apps/kit/client/Conversation.qml`, [the kit](clients.md)), as `Omunculus.talk`:
the chat of the project picked, and the `app` of every kit view the thread and
the panel draw. It is opened on the project's chat once that is known and
closed when you pick another project or leave; it reads and writes on the
picked project's own socket. If the history cannot be read, it is closed and
read again when you pick the project again or the server answers again. What
the thread and the panel show comes from `talk` (`talk.conversationId`,
`talk.loaded`).

The chat is the project's oldest conversation, whoever may write in it: a
project you may not write in, or whose permissions are not read yet, shows its
chat read-only. You may send when the project's capabilities include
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

The panel's tree is `Omunculus.tree`: the project's works by state
(`Tree.byState`), from the works of every conversation of the project: the
chat's, which `talk` keeps current, and the others', read by the registry. The
chat's runs and requests are all it has: the project's other conversations
count in the tree by their works alone, their depth comes from the parent
chain and what they ask of you is not seen there. The kit's `TreeOutline`
draws it, one outline per group, from `Omunculus.projectProgress` with
`roots` set to the group's works. COST, FILES and the artifacts cover the
chat's conversation only.

The panel docks beside the chat on a wide window (1100 px and over). On a
medium one (700 to 1100 px) it lies over the right of the chat, under the
header, so the chat keeps its width.

## On a phone

Under 700 px wide the sidebar is the first screen. Picking a project shows its
chat with a back control in the header, and the panel rises from the bottom
over the chat, with the four tabs in its own top line; pressing outside it, or
its close button, lowers it.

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

- Exchanges between agents are not shown in the chat.
- The project's other conversations count in TREE by their works alone: their
  depth comes from the parent chain and what they ask of you is not seen
  there.
- FILES and COST cover the chat's conversation only.
- There is no Settings entry.
- The fold of DONE in TREE is closed again each time the panel opens.
- JOBS is read when its tab opens, not while it stays open.

## What it keeps

Quickshell's state directory holds `seen.json`. `seen.json` stays on this
machine. What reaches the server is what you send, answer or register
through NEW PROJECT.
