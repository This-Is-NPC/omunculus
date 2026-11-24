# standard

The standard team has three depths with one job each. The concierge is the
only agent that talks with the person; below it, a coordinator and an
investigator work out what is wanted and what is there; below them, an
implementer and a reviewer build and check what was agreed. It needs no
tools beyond the built-in ones.

| Agent | Depth | Does |
| --- | --- | --- |
| concierge | 0 | talks with the person, answers, opens an investigator round when nothing has to be built, hands a feature to the coordinator, and forwards a new message to the work under way that already covers it |
| coordinator | 1 | gathers the requirements, writes them as the goal of the build and opens it through the workflow `delivery`; never builds |
| investigator | 1 | reads the project and reports, or lays out options for a brainstorm; never builds |
| implementer | 2, workflow only | builds what the goal says |
| reviewer | 2, workflow only | checks what was built against the goal; changes nothing |

## What the pack enforces

Its depth layers are the rules, not the texts:

- `[policy.depth.0]` and `[policy.depth.1]` deny `fs.write`: nothing above
  depth 2 writes a file, whatever an agent is granted.
- `[policy.depth.2]` requires the workflow `delivery`: a work at depth 2 goes
  through it (the implementer, then the reviewer), and a work naming an agent
  there is refused.

## How a request flows

1. The person writes to the concierge. A question it answers itself.
2. A message about a work already under ## Works is forwarded to that work,
   and the person is told. The core cannot refuse a new work for it: that
   step is the concierge's text.
3. A request that builds nothing becomes a work for the investigator.
4. A feature becomes a work for the coordinator, which asks whoever gave it
   the work for what is missing (the question reaches the person through the
   concierge), then opens the build with the requirements as its goal.
5. The reviewer's pass or break returns up the chain; the concierge tells the
   person.

## Using it

The `standard` preset imports it and sets what a project alone may set:
`omunculus preset standard`. To import it into a project of your own, see
[how to import a pack](../../../docs/how-to-import-a-pack.md); it needs one
model for its role `team`, and the project sets `[policy] default_agent =
"concierge"` and `max_retries` (a pack cannot).

## Tasks

The eval scenarios are `eval/tasks/standard/brainstorm`, which must open no
work at depth 2, and `eval/tasks/standard/feature`, which must open exactly
one.
