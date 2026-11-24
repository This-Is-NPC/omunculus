# Packs

A pack is a team distributed as a folder. The repository's own are under
`packs/` (each with the eval tasks that show it works) and
`priv/packs/system`.

## Importing a team

`[[packs]]` imports teams (`Config.Packs`): each names a pack's folder,
whose `pack.toml` holds agents on roles, workflows, tool secrets on
providers, MCP servers and depth layers, and maps its roles to the config's
models and its providers to the config's `[auth]`, and may move the whole
team `depth` depths below its own. The pack's items are laid under the
config's, an item of the config of the same name overriding it key by key
(an agent's `granted` joins the pack's tools, while a `tools` it writes
replaces them); two packs' items of one name
are refused but for depth layers, where the workflows they require add up;
and the pack's `tools/` and `skills/` come before the config's paths.

The `pack` tool imports a pack:

```sh
omunculus pack --path <dir> --models role=model --auth provider=login [--depth n]
omunculus pack --file <file.omupack | https URL> --models role=model [--upgrade]
```

Given a model for each of its roles and a login for each of its providers,
it writes the pack to `[[packs]]` and copies the pack's `workspace/` into
the default workspace, keeping the files there, when the config loads with
it. It lists the pack's `environment/`, which it does not run. Without the
models it writes nothing and says what the pack needs and, in words, its
description, agents, executables (each tool it brings and the program it
runs, and its MCP servers' commands), logins, secrets and job templates;
from a file it prints that card on every install.
With `[project] conversations`, a conversation's folder starts as a copy
of the workspace, so those files reach every conversation that starts
after the import ([config](config.md#a-folder-per-conversation)).

A pack is shared as one file with `omunculus pack export` and installed
with `pack --file`: [how to share a pack](how-to-share-a-pack.md). Its
`[pack]` table is the header that file carries:

```toml
[pack]
name = "sales-desk"
version = "0.2.0"
description = "One line: what the team does."
omunculus = ">= 0.3.0"
```

`version` is semver and names one set of files; `omunculus` is a version
requirement, and a pack that the running omunculus does not meet is
refused when it is loaded, from a folder or a file. A pack imported from a
folder may leave the header out; one that is exported needs all four.

A tool a team's agents use that the pack does not bring goes in
`[pack.requires]`, its name and, as text, where to get it:

```toml
[pack.requires]
bash = "the codex-like preset's tools (priv/presets/codex-like/tools)"
```

Loading a config refuses a pack whose required tools its catalog — the
tool folders of `[tools] paths` and the packs, the skills and the inline
tools — lacks, naming each tool and where to get it, so neither the
`pack` tool nor a run starts with a team that cannot call them. An MCP
server's tools are known only once a run starts it, so a pack cannot
require one. An agent can propose the same import
to the person with `propose_pack`, whose `apply` option calls `pack`.

## Job templates

A pack may offer scheduled jobs. Each `[jobs.<name>]` table of `pack.toml`
is a template with the fields of a job (`agent` or `workflow` with `message`,
or `tool` with `args`; `schedule`, `timezone`, `workspace`, `condition`,
`condition_args`, `delivery`, `end_at`) and a `state`, `active` or
`proposed`, which is required. A template names no `owner` or
`conversation_id`: they belong to the project.

```toml
[jobs.digest]
agent = "chief"
message = "Summarize the week's work."
schedule = "daily at 09:00"
timezone = "Europe/Paris"
delivery = "owner_inbox"
state = "proposed"
```

When the `pack` tool imports the pack, each template becomes a job named
`<pack>.<name>` (here `team.digest`), created like any job, owned by whoever
imports the pack, with the channel `pack` and the pack's name in its origin.
The templates are checked against the config the pack imports into: one the
project's `[jobs]` policy refuses (a schedule faster than
`min_interval_minutes`, an agent the pack lacks) stops the import before
anything is written. A project without a `[jobs]` table imports the pack
and skips its templates, saying so.

Importing again creates the jobs the project lacks and leaves those it has,
as they are, even when the template changed. A job archived since is created
again. A pack's `[jobs]` tables are not laid into the config, so the
project's own `[jobs]` policy is never the pack's. Packs cannot be removed
today (delete the `[[packs]]` entry from the TOML), so there is no removal
step that pauses their jobs; pause or archive one with
[`jobs`](how-to-schedule-a-job.md).

## How a team talks

Pack questions use `ask`, permission forms use `request_access`, and
intermediaries use `reply` or `escalate`; `break` stops failed work. Design
leads and administrators answer known facts and escalate the remaining
named origins to whoever gave them their work, preserving child waits
([requests](requests.md)).
A pack names no account or interceptor of its own: its README says which
`[accounts]` names it expects and which `[[interceptors]]` the project
declares ([config](config.md#interceptors)).

Each of the sales desk's conversations is one client's: the project
importing it sets `[project] conversations`, so no client's design or site
is in another's reach (its proposal is an artifact of the conversation), and
the dream team's deploy tools name each conversation's apps apart. One agent
owns each responsibility: the front desk at depth 0 is the only one that
talks with the client; the project manager at depth 1 is the internal hub,
which starts the seller's sale at its first stage, owns the delivery stages
after it and hands the design and the build to the teams with tools that
compose the goal from the proposal; the seller at depth 2 scopes and
prices. Its depth layer
requires the workflow `engagement` at depth 1, below the front desk, so every
work there is a client's request the project manager works through it: a
work the front desk opens without naming an agent goes through
`engagement`, and one naming an agent is refused. The front desk stays at
depth 0 and holds no work of its own. The design and dev teams are imported
at depth 2, beside the seller, so they answer the project manager and never
the seller. The system team beside the front desk opens no work; a project
whose other agents at depth 0 open works imports the desk a depth below
them.

The sales desk and the dream team's agents name one account, `owner`,
which the project importing them declares in `[accounts]`: the sales desk's
seller asks it the sale and a discount beyond its limit with `to = "owner"`,
and the project manager passes up what only the machine's operator can settle.
The project also declares an interceptor on the clerk's `promote`, whose
reviewers are the project manager and then the owner: the project manager
has the client accept the built site and approves, and the owner's review is
the go-live. Without the interceptor the clerk publishes with nobody's
review. The seller and the project manager ask the client with
`to = "front-desk"`, so the front desk stays the voice to the client; every
other request, with no `to`, goes to the asker's parent. The front desk
batches all received questions in its conversation into one escalation and
distributes the returned text with `reply`; seller and project manager
questions and preview and price approvals use `ask`. It ends on
acknowledgements after delivery and creates new work only for an explicit new
request. See [`packs/sales-desk/README.md`](../packs/sales-desk/README.md).

## The standard team

The `standard` preset imports `priv/packs/standard`, a team of three depths:

- the `concierge`, at depth 0, the only agent that talks with the person.
  It answers, hands a feature to the coordinator, opens a round for the
  investigator when nothing has to be built, and, when a work under way
  already covers a message, `forward`s the message to it rather than opening
  another. It never writes a file;
- the `coordinator` and the `investigator`, at depth 1. The coordinator
  gathers the requirements and writes them as the goal of the work it opens
  through the workflow `delivery`; the investigator reads the project and
  reports, or lays out options. Neither writes a file. A question from them,
  or from depth 2, goes to whoever gave them the work;
- the `implementer` and the `reviewer`, at depth 2 and workflow only: the
  `delivery` workflow builds, then checks.

The pack's depth layers deny `fs.write` at depths 0 and 1 and require
`delivery` at depth 2, so no grant lets an agent above depth 2 write, and a
work there that names an agent is refused. Joining a message to a work under
way is the concierge's text: the core has no rule that refuses a new work
when one covers the request. The preset sets what only a project may:
`default_agent`, `max_retries` (an agent needs it to call `work` again after
a refusal) and the model. See
[`priv/packs/standard/README.md`](../priv/packs/standard/README.md).

## The system team

The default preset imports the system team (`priv/packs/system`):

- the `steward`, at depth 0 beside the concierge, which the person talks
  with by name to change the project itself. It reads the setup with
  `config` and `overview`, writes new teams as packs in the workspace, and
  proposes every change with `propose_config` or `propose_pack`;
- the `auditor`, beside it, which finds what in the config is loose or left
  over — grants past an agent's work, what never runs or cannot run — and
  proposes cutting each with `propose_config` — one member of a granted
  group through the agent's `deny`, and an agent or workflow a pack brings
  through that item's keys in the project's file, which override the
  pack's;
- the `refiner`, which reads the project's last runs with `runs` — where an
  agent stopped without ending, retried, was refused, skipped a step or
  looped — and proposes, with the runs that show it, the change in the
  teams' texts, tools or workflows.

The auditor and the refiner are granted `config`, `overview` and
`propose_config` but not `propose_pack`: importing a pack is the steward's.
They are also granted `propose_job`: the refiner proposes a scheduled job
for a request the runs show the person making by hand, with those runs
cited, and the auditor for a routine the config says is done by hand.

Their proposals go to whoever gave the agent its work; see
[requests](requests.md#who-a-request-goes-to).

Their portraits and their skills (`team-design`, `team-composition`,
`configure`, `audit`, `refine`) are in the pack; see
[`priv/packs/system/README.md`](../priv/packs/system/README.md).
