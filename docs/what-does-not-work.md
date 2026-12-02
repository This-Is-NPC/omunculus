# What does not work

The defects known today, each with what happens and what to do until it is
fixed. Limits of the platform or of a provider are not here: they are
under [Known limitations](../README.md#known-limitations).

## 1. The console does not show an agent's reply as it arrives

Seen running, on the console's chat page.

**What happens.** Your message shows as soon as it is sent, but the agent's
reply does not: its turn takes no room in the timeline although the reply is
recorded. Opening the conversation again from the conversations page shows
every reply.

**What to do in the meantime.** Press BACK and open the conversation again
from the conversations page, or read the reply in the mailbox.

## 2. A cold prompt can miss the earlier part of a conversation

Seen in a read-only store probe, on the cold `## Conversation summaries` path.

**What happens.** Committed summary ranges that share an endpoint, such as
`[1..4]` and `[4..10]`, cannot both enter the cover. The store keeps the wider
or newer range and drops the other, so a run whose session starts over gets
`[4..10]` under `## Conversation summaries` and no summary of events 1 to 3,
although a committed node holds them.

**What to do in the meantime.** Read the missing range with `zoom` in a run
that has the memory tools, or rely on the raw recent turns under
`## Recent conversation` and the full history. There is no gapless guarantee
for a cold prompt.

**Evidence.** `Store.conversation_summaries/2` through
`Summaries.covering/5`: a probe that commits `[1..4]` and `[4..10]` returns
only `[4..10]`.
