# How to talk to a project from the chat app

**The question:** how do I talk to a project from `omunculus-chat`, and answer
what its team asks me?

This page is not enough on its own: it links to the pages that already
explain the project and the server, and adds only what the chat needs. Nothing
here was run on a desktop; where a result depends on the window, the step says
what you should see, in words.

## Before you start

- omunculus installed with its apps ([how to install](how-to-install-and-remove.md)),
  and a Wayland session.
- A project from the `standard` preset: a team whose depth-0 concierge is the
  only agent that talks with you
  ([the standard team](packs.md#the-standard-team)).

## Steps

1. Start the project from the preset, in an empty folder.
   [How to start a project](how-to-start-a-project.md) has the steps; use
   `omunculus preset standard` where it shows `omunculus preset default`.

2. Serve it. [How to run the server](how-to-run-the-server.md) steps 1 to 4
   give it the `[access]` table, make you its administrator, write
   `server.toml` and start `omunculus serve --config server.toml`. Leave the
   server running.

3. Open the chat on that registry.

   ```bash
   omunculus-chat --config server.toml
   ```

   The window opens on the sidebar. The project is a row under QUIET with
   "nothing said yet". `--project <id>` (the id you gave in `server.toml`)
   opens straight on its chat.

4. Pick the project. Its primary chat opens with one field under "What does
   <project> need?" and the header above it: the plus for another chat,
   EXCHANGES, and the toggles TREE, FILES, COST and JOBS. A chat name and
   dropdown appear only once the project has more than one chat. Picking the
   project marks its conversations read on the server, so `new:` clears here
   and in another window that reads the server.

5. Write a message and send it. It goes to the concierge; you are not asked
   whom. The thread shows your message as a bubble, a live line says who is at
   work, and the concierge's answer follows. With the `fake` model the answer
   is the first line of the agent's prompt
   ([how to start a project](how-to-start-a-project.md)). To have real
   answers, [log in to a provider](how-to-log-in-to-a-provider.md).

6. This step needs a real model: the `fake` model hands no work down and
   asks nothing, so [log in to a provider](how-to-log-in-to-a-provider.md)
   first. When the team asks you something, its project moves to NEEDS YOU on the
   sidebar and a card appears in the thread. Answer it on the card; it folds
   to one line with your answer. A message that makes the team hand work down
   shows as lines of the hierarchy under it; open TREE to see them by state.

7. To work on one of those works, pick it in TREE. The thread narrows to its
   branch and the composer says "Iterating on: <work>"; a message there goes
   to that work, and "Show chat" goes back to the whole chat. The header's
   EXCHANGES chip, off by default, shows the requests the agents make to each
   other. A project with more than one chat lists them in the header; the plus
   starts a new one, whose first message makes it. PROJECT SETUP in the sidebar
   shows the project's team and workflows read-only.

## Troubleshooting

- "no socket at …; start `omunculus serve` first": the server does not run
  ([how to run the server](how-to-run-the-server.md#what-can-go-wrong)).
- The row says "server not reachable": the app asks again every fifteen
  seconds; check the server.
- The composer is off with "you may not write in this project": your account
  lacks `conversation.create` or `conversation.send`. Bootstrap yourself as
  in step 2.
- The composer says it reads what you may do: wait for it; it asks again.

## Where to go next

- [The chat](chat.md): what each part reads, and its limits.
- [The screens](screens.md#the-chat): the chat's screens in order of use.
