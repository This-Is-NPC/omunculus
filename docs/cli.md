# The command line

<!-- Written by `mise run docs:cli` from lib/mix/tasks/omunculus.ex and priv/tools/*/tool.toml; edit those, not this file. -->

## The binary

The `omunculus` binary: `omunculus [--config <path>] <name> [--key value]`
dispatches the tool `<name>` through `Omunculus.CLI.main/1`, and
`omunculus serve --config <server.toml>` starts the HTTP server.

### Dispatch

`omunculus send` is the `send` tool, `omunculus inbox` the `inbox` tool:
the same `{name, args, view}` in and `{ok, output, emit, chain}` out the
model uses, with the trigger `cli`. Replacing the folder named `send`
replaces the command. A name the catalog does not hold is a refusal.

`--config <path>` is the only flag of the binary itself, and it comes
first. Without it the file is `./omunculus.toml` in the working directory;
`bin/omunculus` passes that path unless the first argument is already
`--config`, `serve` or `socket`, and makes a relative `--config` absolute against
the caller's directory. The project root is the directory of that file,
or its `[project] root` resolved against it; the store is its
`[store] path`, resolved against it too. No environment variable
chooses the file. A missing file is a refusal, except for a tool whose
manifest sets `config = false`, as `preset`, which writes the file.

After the name come `--key value` pairs, or one bare value, which goes to
the first required key of the tool's parameters: `omunculus send "count
to 5"` gives `message`. A second bare value, or a `--key` without a value,
is a usage error, except for a key the tool declares boolean, which stands
alone (`omunculus update --check`) or takes `true` or `false`. A key the parameters do not list is still passed on.
Every value arrives as text; a tool that takes JSON decodes it.

### Output

Stdout is the tool's `output`, then what the runs it caused gave the
person, a blank line apart: the text of each reply of an agent that had
no work, each report on a root work and each question to an account,
as `Question (request <id>): <reason>`, in the order they were written.
An empty one is a success with nothing to print. A refusal or a
failure is one line on stderr, a reason without a sentence of its own printed as the Elixir
term, and the exit status 1; success is 0, and there is no other. A
command that opens runs returns once every run it opened, directly or
through other runs, has finished, and fails with the errors of any of
them, one per line.

### The project's lock

A command takes the project's lock and first recovers what a process
that stopped left: it closes the runs left open and makes due again the
runs that never began. While a server holds the lock, the command goes
to it over the project's local socket, runs there as the local user,
under the project's `[access]`, and returns the same output. A project
held by another direct command is refused as in use.

### Commands that are not tools

`omunculus --config <project.toml> access bootstrap --issuer <issuer>
--subject <subject>` seeds the first project administrator; only the
owner of the config file may, and only while the project has no member.

`omunculus serve --config <server.toml>` starts the HTTP server on the
projects its registry lists, until it is stopped.

`omunculus socket <server.toml> [<id>] [--any]` prints a project of the
registry and its local socket, separated by a tab; the app launchers use it.
The id may be left out when the registry holds one project. With `--any` and
no id, a registry of several prints an empty id and the socket of its first
project by id.

## The commands

Each command is a builtin tool whose manifest lists the `cli` trigger.

### `omunculus ask`

```text
omunculus ask <question> [--options <options>] [--to <to>]
```

Asks a question or decision to whoever gave you your work (a root work: the person who opened the conversation), or to the account or agent named in to. question says what is needed and why, written to the receiver in their language as it should reach them, without request or work IDs, stage names or notes for agents; when the receiver is to pick one of named answers, name each in options (approve, deny, revise, ...), in the receiver's language, and say what each means in question: they get them as choices, and may still answer in words; never list the choices only in question. Omit options for a free-text answer. Optional to names an account of the project or an agent; omit to to ask whoever gave you your work. The run ends and resumes when the request is answered.

Also called by a model.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `question` | string | yes |  |
| `options` | JSON array | no |  |
| `to` | string | no | Optional name of an account of the project or of an agent. Omit to to ask whoever gave you your work. |

### `omunculus changes`

```text
omunculus changes [--patch true] [--work_id <work_id>]
```

Lists the files the calls of a work changed, call by call, or with patch their unified diff: of this run's work, or of a work below it; from the command line, of the work named.

Also called by a model.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `patch` | boolean | no |  |
| `work_id` | string | no |  |

### `omunculus comment`

```text
omunculus comment <body> [--inbox_id <inbox_id>] [--request_id <request_id>] [--work_id <work_id>]
```

Writes a comment on the work, request, or inbox.

Also called by a model and a chain.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `body` | string | yes |  |
| `inbox_id` | string | no |  |
| `request_id` | string | no |  |
| `work_id` | string | no |  |

### `omunculus config`

```text
omunculus config [--item <item>] [--section <section>] [--whole true]
```

Reads the project's setup, as JSON. Without arguments, an index: the file's revision and, for each section (agents, workflows, models, workspaces, auth, secrets, packs, tools, policy, access, names), each item's size in bytes. Then read a section whole with section, or one item with item: an agent or workflow with what the config runs, its pack and, as file, the table configure writes; and in tools every tool of the catalog with its description, whether or not an agent is granted it.

Also called by a model.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `item` | string | no | One item: &lt;section&gt;.&lt;name&gt; (agents.seller, secrets.&lt;tool&gt;), policy or access; with section, its name alone. |
| `section` | string | no | One section printed whole: agents, workflows, models, workspaces, auth, secrets, packs, policy, access or names. |
| `whole` | boolean | no | The whole setup at once, for a client; a real project's is longer than a call returns. |

### `omunculus configure`

```text
omunculus configure <item> --value <value> --revision <revision> [--from <from>]
```

Writes one item of the config (agents.&lt;name&gt;, models.&lt;name&gt;, workflows.&lt;name&gt;, workspaces.&lt;name&gt;, auth.&lt;name&gt;, secrets.&lt;tool&gt;, policy or access) from a JSON table, or removes it for null, while the file is at the revision config printed. The rest of the file keeps what it holds; a provider written without a key keeps the literal key the file holds for it; [auth] store and the tables of the process (project, execution, store, tools, mcp) are not items. A file changed since revision is refused with omunculus.toml changed since it was read; read it again. A result that does not load is refused with the reason, and the file stays as it was. The file is rewritten whole through a temporary file, keys in order and long text as multi-line strings. It needs project.manage_config.

Also called by a chain.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `item` | string | yes | The item: &lt;section&gt;.&lt;name&gt;, policy or access. |
| `value` | string | yes | The item as a JSON table, or null to remove it. |
| `revision` | string | yes | The SHA-256 of the file config printed. |
| `from` | string | no | An item of the same section removed in the same write, which renames it. |

### `omunculus escalate`

```text
omunculus escalate <reason> --origins <origins> [--to <to>]
```

Raises received requests you cannot answer as one question. origins maps each distinct part name to its received request ID; the receiver sees each origin's question and who asked it. reason is what the receiver is asked, written to them in their language as it should reach them: the merged question alone, without request or work IDs, stage or part names, or notes for agents. Optional to names an account of the project or an agent; omit to to raise it to whoever gave you your work. The run ends; the answer returns with the linked origins for distribution.

Also called by a model.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `reason` | string | yes |  |
| `origins` | JSON object | yes |  |
| `to` | string | no | Optional name of an account of the project or of an agent. Omit to to raise it to whoever gave you your work. |

### `omunculus inbox`

```text
omunculus inbox
```

Lists unread notifications, one per line: id agent: body. An empty inbox prints empty inbox and still succeeds. Listing waits on no decision and parks no work.

### `omunculus inbox_read`

```text
omunculus inbox_read <inbox_id>
```

Marks a notification as read: the next inbox listing leaves it out.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `inbox_id` | string | yes | The notification, by the id inbox lists. |

### `omunculus jobs`

```text
omunculus jobs <action> [--agent <agent>] [--args <args>] [--as <as>] [--channel <channel>] [--condition <condition>] [--condition_args <condition_args>] [--conversation_id <conversation_id>] [--delivery <delivery>] [--end_at <end_at>] [--message <message>] [--name <name>] [--owner <owner>] [--reason <reason>] [--request_id <request_id>] [--schedule <schedule>] [--state <state>] [--timezone <timezone>] [--tool <tool>] [--workflow <workflow>] [--workspace <workspace>]
```

Reads and changes the project's scheduled jobs. action is list, show, history, preview, create, edit, duplicate, pause, resume, run, archive or read. list prints each job with its state, schedule, next fire and what its fires cost; show prints one job (name) with its next fires and totals; history prints the newest events of one: its changes, its moves between states and its fires; preview takes a schedule, a timezone and an agent or workflow and prints the next three fires and an estimate of what each costs from that target's recent fires or runs, or says there is none. create takes a name, a target (agent with message, workflow with message, or tool with args), a schedule and a timezone: the schedule is a 5-field cron expression, "every 30m" or "every 2h", or "daily at 09:00", read in the timezone, an IANA name such as America/Sao_Paulo; the job runs as owner, an account or agent name, or as whoever created it. edit changes the fields it is given on a job and bumps its version; an empty text clears a field. duplicate copies a job under the name given as, as a draft; resume starts it. pause and resume move a job between paused and active; run queues one fire now; archive removes a job and keeps its history; read marks what the job delivered as read. A job with delivery owner_inbox hands the final reply of each fire to its owner's mailbox as a message from the job. It needs job.create for create and duplicate, job.manage for the other changes and job.read for the reads and read. Refused without a [jobs] table in omunculus.toml.

Also called by a chain.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `action` | string | yes |  |
| `agent` | string | no | Target: an agent of depth 0 that is sent the message at each fire. |
| `args` | JSON object | no | The arguments of the tool target, as a JSON object. |
| `as` | string | no | For duplicate, the name of the copy. |
| `channel` | string | no | How the call came, kept in the job's history; cli without it. |
| `condition` | string | no | A tool that gates each fire before any model is spent. It prints {"run": true} to go on, or {"run": false, "reason": "..."} to skip the fire, adding "pause": true to also pause the job; any other answer skips the fire. |
| `condition_args` | JSON object | no | The arguments of the condition tool, as a JSON object. |
| `conversation_id` | string | no | For create, the conversation every fire goes to; it cannot change later. Without it each fire opens its own. Whoever reads the conversation reads the job. |
| `delivery` | string | no | owner_inbox: each fire's final agent reply arrives in the owner's mailbox as a message from the job, one thread per job. Empty for none. |
| `end_at` | string | no | An ISO 8601 instant, such as 2026-12-31T23:59:00Z, after which no fire starts. |
| `message` | string | no | What an agent or workflow target is sent at each fire. |
| `name` | string | no | The job: its name, or its id for a job that was archived. For create, the new job's name: letters, digits, dot, underscore and dash. |
| `owner` | string | no | An [accounts] name or an agent: who the fires act as. Without it, whoever creates the job. |
| `reason` | string | no | For pause and resume, why; the history keeps it. |
| `request_id` | string | no | The request whose approval this call carries; set when an approved proposal chains it. |
| `schedule` | string | no | A 5-field cron expression, "every 30m" or "every 2h", or "daily at 09:00". |
| `state` | string | no | For create, whether the job starts active (the default) or as a draft that resume starts. |
| `timezone` | string | no | The IANA time zone the schedule is read in, such as UTC or Europe/Paris. |
| `tool` | string | no | Target: a tool called at each fire with no model, with args. |
| `workflow` | string | no | Target: a workflow that is sent the message at each fire. |
| `workspace` | string | no | The workspace the fires work in. |

### `omunculus login`

```text
omunculus login <provider> [--key <key>] [--redirect_url <redirect_url>]
```

Stores a credential for an [auth.&lt;id&gt;] provider in the JSON file [auth] store names (mode 0600). An api_key provider takes key, or reads it from stdin after the prompt api key: ; an oauth-code provider opens a localhost callback, with PKCE when the provider asks for it; an oauth-device provider prints the verification URI and user code and polls until authorized; a tool provider dispatches its login tool instead. A provider the TOML does not declare is unknown auth provider: &lt;id&gt;.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `provider` | string | yes | The [auth.&lt;id&gt;] provider. |
| `key` | string | no | The API key of an api_key provider; without it, read from stdin. |
| `redirect_url` | string | no | The callback address of an oauth-code login. |

### `omunculus logout`

```text
omunculus logout <provider>
```

Removes a provider's stored credential from the auth store; the TOML is not touched.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `provider` | string | yes | The [auth.&lt;id&gt;] provider. |

### `omunculus model_test`

```text
omunculus model_test <name> [--value <value>]
```

Sends one short prompt, without tools, to a model, as saved or as the JSON table value, and prints {"reply", "ms"}: its reply and how long it took, or why it failed. The provider's credential resolves as a run's does. A model the config lacks is no model &lt;name&gt;. A command model runs in the sandbox an agent's ceiling makes, so only a run tests it.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `name` | string | yes | The model, by its name under [models]. |
| `value` | string | no | The model as a JSON table, as configure would write it; the file stays as it is. |

### `omunculus ocel`

```text
omunculus ocel [--last <last>] [--out <out>]
```

Exports the project's event log as OCEL 2.0 JSON, for process mining tools: the objects (conversations, works, runs, requests, artifacts, jobs) and the events (stage moves, tool calls and their refusals, model replies, requests raised, escalated and answered, artifacts, work ends and job fires), each event related to every object it touches, with agent, model, cost, tokens and duration. It prints the JSON, or writes it to out, a path relative to the project's folder. last keeps the last conversations.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `last` | integer | no | Only the last conversations, as many as this. |
| `out` | string | no | A file to write the JSON to, relative to the project's folder, instead of printing it. |

### `omunculus omapass`

```text
omunculus omapass
```

Prints, as JSON, what a client needs to take a provider's key from omapass, the optional Omarchy password plugin: installed and, once it is, program (the omapass on PATH, or the plugin's own under HOME), accounts (each password's account and folder, never a secret) and error when it could not list them. A key taken from it is key = "!&lt;program&gt; get -- &lt;account&gt;". It runs omapass outside the sandbox, as a ! key does, since the keyring answers only there.

### `omunculus overview`

```text
omunculus overview [--agent <agent>] [--whole true] [--workspace <workspace>]
```

Reads, as JSON, the project as it runs in each workspace. Without arguments, each depth's workflows with their stages and its agents, each named with its size in bytes; with agent, where that agent runs and, for each, its model, its key and its tools and skills classified by the ceiling there, and the names it lists that the catalog lacks.

Also called by a model.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `agent` | string | no | The agent to read in full. |
| `whole` | boolean | no | Every agent in full at once, for a client; a real project's is longer than a call returns. |
| `workspace` | string | no | Only the place of this workspace. |

### `omunculus pack`

```text
omunculus pack [--auth <auth>] [--depth <depth>] [--file <file>] [--models <models>] [--path <path>] [--upgrade true]
```

Imports the pack in path, or the pack of the .omupack file (a path or an https URL), into the project, depth depths below its own when given: writes it to [[packs]] with the models its roles run on and the logins its providers stand for, copies its workspace/ files where none are and creates the jobs of its job templates that the project does not hold. A file is checked against its manifest and the running omunculus, then laid in .omunculus/packs/&lt;name&gt;-&lt;version&gt;; one whose name is imported at another version is refused without upgrade. Without the models, says what it needs and what the pack is: its description, agents, executables, logins, secrets and job templates.

Also called by a chain.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `auth` | string | no | provider=login pairs, comma separated: the config's [auth] provider each of the pack's stands for. |
| `depth` | string | no | How many depths below its own the team works: every agent and depth layer of the pack moves down that many. |
| `file` | string | no | The pack as a .omupack file, relative to the config's directory, or an https URL. Give this or path. |
| `models` | string | no | role=model pairs, comma separated: the config's model each role runs on. |
| `path` | string | no | The pack's folder, relative to the config's directory. Give this or file. |
| `upgrade` | boolean | no | Replace the imported version of the file's pack; the old folder stays until removed by hand. |

### `omunculus pack export`

```text
omunculus pack export <path> [--out <out>]
```

Writes the pack in path as one file, &lt;name&gt;-&lt;version&gt;.omupack, a gzip tar of its folder (VCS and build leftovers left out) with a manifest of the sha256 and mode of every file, and prints the file's path and sha256. The pack's [pack] table must give name, version, description and omunculus. Send the file by any means; the receiver installs it with pack --file. It runs without a config.

Runs without a project config.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `path` | string | yes | The pack's folder, relative to the working directory. |
| `out` | string | no | The file to write; &lt;name&gt;-&lt;version&gt;.omupack in the working directory when left out. |

### `omunculus preset`

```text
omunculus preset <name> [--from <from>]
```

Applies a preset: copies the omunculus.toml of the bundled preset called name, or of from when it is given, onto the config path, and its tools/ beside it when there is one. [tools] paths, the path of each [[packs]] and [execution.sandbox] script are rewritten to absolute locations resolved against from, and the tools/ folder beside the written file is added to paths. A from that is not a folder holding omunculus.toml is unknown preset: &lt;name&gt;. It is the one command that runs without a config.

Runs without a project config.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `name` | string | yes | The preset's name: a bundled one (default, standard, central) unless from names another folder; recorded in the receipt preset &lt;name&gt; applied. |
| `from` | string | no | A folder that holds omunculus.toml, for a preset that is not bundled. |

### `omunculus process`

```text
omunculus process [--bpmn <bpmn>] [--confidence <confidence>] [--last <last>] [--support <support>] [--workflow <workflow>]
```

Reads how the project's works went, mined from its event log instead of run by run: how closely each work followed the workflow the config declares (fitness, and the deviations by kind with their cases: a skipped stage, a repeated one, one out of order, a work that ended outside its last stage), the most frequent variants, each activity's count, mean and 90th percentile duration, cost and refusals, and, when support and confidence are given, the rules the works that ended done keep and how many cancelled works break each: a rule broken often is the mark of a step a gate should enforce. Each case names its work, conversation and runs, to read with runs. workflow keeps one workflow's works and last the last conversations. With bpmn, as-is or to-be, and a workflow, it prints that workflow's BPMN 2.0 instead: mined from the log, or as the config declares it.

Also called by a model.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `bpmn` | string | no | Print the BPMN of the workflow instead: as-is, mined from the log, or to-be, as the config declares it. |
| `confidence` | number | no | The share of the done works that make a rule apply in which it must hold; gives the rules with support. |
| `last` | integer | no | Only the last conversations, as many as this. |
| `support` | number | no | The share of the done works a rule must be kept in to be reported; gives the rules with confidence. |
| `workflow` | string | no | Only the works of this workflow. |

### `omunculus project_dispatch`

```text
omunculus project_dispatch <action> --project <project> [--agent <agent>] [--conversation_id <conversation_id>] [--message <message>] [--node <node>] [--server_config <server_config>] [--subject <subject>] [--wait_ms <wait_ms>]
```

Routes prompts from a central agent to depth-0 agents of other registered projects while preserving store, sandbox, and memory isolation. Refuses self-dispatch to the caller's own project. action send delivers a message to the target project (local or remote node) and optionally waits up to 15000ms. action status returns a bounded summary of runs, works, pending requests, and the latest assistant reply.

Also called by a model.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `action` | string | yes | Operation to perform: send or status. |
| `project` | string | yes | Target registered project id. |
| `agent` | string | no | send: optional target depth-0 agent name (defaults to the target project's default_agent). |
| `conversation_id` | string | no | Optional target conversation id; when omitted, reuses the primary conversation or creates one on send. |
| `message` | string | no | send: prompt text to deliver to the target project's depth-0 agent. |
| `node` | string | no | Optional remote peer node id from server.toml [[nodes]]. |
| `server_config` | string | no | Optional path to server.toml; defaults to OMUNCULUS_SERVER_CONFIG or $XDG_CONFIG_HOME/omunculus/server.toml. |
| `subject` | string | no | send: optional one-line subject for the message. |
| `wait_ms` | integer | no | send: optional bounded wait in milliseconds (0..15000, default 0) for run completion. |

### `omunculus prompt`

```text
omunculus prompt [--run <run>]
```

Prints the assembled prompt of a run, by default the last one to start. No run is no runs, an id the store does not hold unknown run &lt;id&gt;, and a run that never attached an assembled prompt no assembled prompt.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `run` | string | no | The run, by id; without it, the last run to start. |

### `omunculus providers`

```text
omunculus providers [--api <api>] [--probe true] [--provider <provider>] [--url <url>]
```

Lists bundled and user-configured provider templates (`priv/providers/*.toml`
and `~/.config/omunculus/providers/*.toml`) with live autodetection of local
endpoints, or queries a provider's `/models` endpoint when `provider` or `url`
is given.

Runs without a project config.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `api` | string | no | Optional adapter hint (`anthropic-messages`, `openai-responses`, `openai-completions`). |
| `probe` | boolean | no | Probe local providers (`local = true`) for availability; true when omitted. |
| `provider` | string | no | Configured `[auth.&lt;name&gt;]` provider id whose `/models` endpoint should be queried. |
| `url` | string | no | Endpoint base URL override to query `/models` directly. |

### `omunculus reply`

```text
omunculus reply <body> --request_id <request_id> [--attachments <attachments>] [--option <option>] [--parts <parts>]
```

Answers a request with text, optionally picking one of its options to run its tool calls.

Also called by a model.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `body` | string | yes |  |
| `request_id` | string | yes |  |
| `attachments` | JSON array | no | The files the answer carries, each as the server kept it: name, media_type, bytes and sha256. |
| `option` | string | no |  |
| `parts` | JSON object | no |  |

### `omunculus revert`

```text
omunculus revert [--work_id <work_id>]
```

Puts the files a work's calls changed back as they were before it, removing those it added: of this run's work, or of a work below it. Refuses, restoring nothing, when one changed since. Needs sandbox.write. From the command line, of the work named, in the workspace it ran in, under that workspace's write rules.

Also called by a model.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `work_id` | string | no |  |

### `omunculus runs`

```text
omunculus runs [--agent <agent>] [--limit <limit>] [--run <run>]
```

Reads the project's last closed runs, newest first: for each, its agent, its work, how long it took, how it ended or that it stopped without end, its calls, those that failed or were refused, and what the model used; agent keeps only that agent's, limit fewer of them; run gives one of them call by call.

Also called by a model.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `agent` | string | no |  |
| `limit` | integer | no |  |
| `run` | string | no |  |

### `omunculus send`

```text
omunculus send <message> [--agent <agent>] [--attachments <attachments>] [--subject <subject>] [--work_id <work_id>]
```

Delivers the message and opens the first run: of the work work_id names, else of the agent of depth 0 agent names, else of the agent the conversation began with, else of the only agent of depth 0. It writes PROMPTS(message) and EVENTS(prompt); it creates no work and copies the message onto no title. A work waiting on a request, or parked by break, is reopened first, with EVENTS(work) reason reopened_by_prompt; a work waiting on its children stays waiting, and the message opens a run of its agent. A send prints, once the runs it caused have finished, what they gave the person: the text of each reply of an agent that had no work, each report on a root work and each question to an account.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `message` | string | yes |  |
| `agent` | string | no | The agent of depth 0 the message is for, when there is more than one. |
| `attachments` | JSON array | no | The files the message carries, each as the server kept it: name, media_type, bytes and sha256. |
| `subject` | string | no | The message's subject, one line, kept apart from its text. |
| `work_id` | string | no | The work the message is for. |

### `omunculus server_project`

```text
omunculus server_project <action> [--clone_url <clone_url>] [--config_path <config_path>] [--git_init true] [--git_remote <git_remote>] [--id <id>] [--owner <owner>] [--parent_dir <parent_dir>] [--path <path>] [--preset <preset>] [--reuse_existing true] [--server_config <server_config>]
```

Manages full Omunculus projects registered in server.toml and the running server. action list returns JSON listing registered local projects and configured remote nodes. action presets lists bundled presets available on the server. action github_repos lists repositories from an authenticated host gh CLI when available. action create scaffolds or clones a standalone project from a bundled preset with [access] bootstrapped and registers it in the server. action register validates and registers an existing omunculus.toml.

Also called by a model.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `action` | string | yes | Operation to perform: list, presets, github_repos, create, or register. |
| `clone_url` | string | no | create: optional Git repository URL or owner/repo shorthand to clone into the target directory. |
| `config_path` | string | no | register: path to an existing omunculus.toml to register. |
| `git_init` | boolean | no | create: whether to initialize a git repository when none exists (defaults to true). |
| `git_remote` | string | no | create: optional remote URL to configure as origin. |
| `id` | string | no | create or register: project identifier matching ^[a-z0-9][a-z0-9_-]*$ (optional for create when derived from directory name). |
| `owner` | string | no | create: optional local principal name granted admin access alongside the current user. |
| `parent_dir` | string | no | create: parent directory where a cloned repository directory is created when path is omitted. |
| `path` | string | no | create: directory path where the project lives or is scaffolded. |
| `preset` | string | no | create: bundled preset name (defaults to standard). |
| `reuse_existing` | boolean | no | create: whether to reuse an existing omunculus.toml inside the directory instead of refusing to overwrite (defaults to false for CLI create). |
| `server_config` | string | no | Optional path to server.toml; defaults to OMUNCULUS_SERVER_CONFIG or $XDG_CONFIG_HOME/omunculus/server.toml. |

### `omunculus setup`

```text
omunculus setup
```

Prepares the user's side of an installed omunculus. It writes server.toml under $XDG_CONFIG_HOME/omunculus, or ~/.config/omunculus, when the file is missing, with its `[server]` values printed, then runs `systemctl --user enable --now omunculus`, and prints how to start a project. A file that exists is kept and said so; running it again changes nothing that exists. It runs without a config.

Runs without a project config.

### `omunculus ssh_key`

```text
omunculus ssh_key <action> [--comment <comment>] [--name <name>] [--ssh_dir <ssh_dir>]
```

Safe SSH key helper that never reads or returns private key contents. action list lists *.pub public keys and fingerprints in ssh_dir (default ~/.ssh). action generate creates a new Ed25519 keypair (0600 private, 0644 public) without overwriting existing keys and returns only the public key and fingerprint.

Also called by a model.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `action` | string | yes | Operation to perform: list or generate. |
| `comment` | string | no | generate: optional key comment (defaults to omunculus-central). |
| `name` | string | no | generate: key filename matching ^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$ (for example id_ed25519_work). |
| `ssh_dir` | string | no | Optional SSH directory path (defaults to ~/.ssh). |

### `omunculus tools`

```text
omunculus tools
```

Prints the project's catalog as JSON. Under tools, each tool, hook and skill with its name, kind, description, triggers, groups, the secrets it declares and the binding [secrets.&lt;tool&gt;] gives them, a skill's uses, its source (folder, inline or skill) and dir; under mcp, each [[mcp.servers]] with its command and secrets, since a server's tools are known only once a run starts it.

### `omunculus update`

```text
omunculus update [--check true]
```

Updates the installed packages to the latest release. It asks GitHub for the latest release once, with no telemetry, and compares it with the running version. When the release is newer it downloads the omunculus package, and omunculus-apps when that is installed, checks both against SHA256SUMS, installs them with `pacman -U --noconfirm`, run through `pkexec` when it is installed (it asks for the password in its own window) and otherwise through `sudo` in a terminal, and restarts the user unit when it is active. With check, it only says what it found: whether a newer release is out and what it would install, or that it has no package yet. It runs without a config.

Runs without a project config.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `check` | boolean | no | Report the latest release and what would be installed, and install nothing. |

### `omunculus version`

```text
omunculus version
```

Prints the version of the running omunculus. It runs without a config.

Runs without a project config.

### `omunculus web_search`

```text
omunculus web_search <query> [--endpoint <endpoint>] [--limit <limit>]
```

Searches the web for a query and returns formatted titles, URLs, and snippets. Requires sandbox.network in a run.

Also called by a model.

| Argument | Type | Required | Description |
| --- | --- | --- | --- |
| `query` | string | yes | The search query. |
| `endpoint` | string | no | Optional HTTP or HTTPS search endpoint URL overriding the configured default. |
| `limit` | integer | no | Maximum number of results to return (1 to 10, default 5). |
