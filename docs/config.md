# The TOML

All configuration is one file. Nothing in the SQLite store is configuration,
and the harness has no defaults for a key that lives here. A missing file is
an error; a missing required table is an error; an unknown
`[execution] resources` name is an error.

The file is `./omunculus.toml`, or whatever `--config` named. Paths inside
it are relative to the file. `[project] root`, if set, is the project root
instead of the file's directory.

## Required tables

`[execution]` is mandatory: `backend` (`"bubblewrap"` or `"remote"`), `runtimes`, `environment`,
`timeout_ms`, `max_output_bytes`, `max_concurrent`, `max_queue`,
`queue_timeout_ms`, `resources`. `resources` is the universe of sandbox
capabilities this project admits — `sandbox.write` and `sandbox.network`
are the two names the executor knows — and a name outside that list is
refused rather than ignored. `max_concurrent`, `max_queue` and
`queue_timeout_ms` bound the executor's processes and, in a pool of
their own, the runs: at most `max_concurrent` runs are open at once, up
to `max_queue` more wait for a slot, each for at most `queue_timeout_ms`,
and a run that gets no slot fails with `:queue_full` or
`:queue_timeout`.

Seven keys of `[execution]` are optional. `host = true` shows a command
the machine read-only, as the person sees it, with their home overlaid so
that what it writes there stays in the run's scratch; without it a
command sees only the runtimes, the workspace and the folders of the
catalog's tools. `deny_read` lists paths, absolute or under `~`, a
command may not read; `write` lists paths it may also write, given
`sandbox.write`; `read`, in the same form, lists paths it may also read,
always read-only, so name none that holds credentials; one that is not
there is left out. `variables` is a table of environment variables
every command gets with the value written there, apart from `environment`,
which passes the server's own. `node` names a configured `[nodes.<name>]`
entry as the default remote execution target when `backend = "remote"`.

`max_resident` is a positive integer: how many resident processes may
live at once, those a tool with `keep_alive_ms` and the `bash` shell keep
for a run ([the contract](tools.md#contract)). They count in
this pool, apart from `max_concurrent`, so a resident process never makes
the run's own sandboxed calls queue; without the key they are not counted.

`read` and `variables` let a command use tools that live outside its
workspace, such as a read-only folder of tools the person keeps: a
command's home is its run's scratch, so nothing the person keeps in their
own home is there. Name the folder in `read` and give the command an
environment variable that points at it:

```toml
[execution]
read = ["~/tools"]
variables = { TOOLS_DIR = "/home/<you>/tools" }
```

`variables` takes the absolute path, `~` is not expanded in it. A command
reads `$TOOLS_DIR` and finds the folder there, read-only: it cannot change
it. Under `host = true` the folder is visible already.

A root in `runtimes` is read-only inside the sandbox and exposes every
binary it contains; it is not a per-binary allowlist, so keep those
installations outside workspaces. The executor installs neither
Bubblewrap nor a runtime.

`[execution.sandbox]` is mandatory for `backend = "bubblewrap"` and optional for
`backend = "remote"`: `script`, `command`, `runner` and `exec`. The coordinator
the model runs, the Deno (or other) flags, and the wrapper that feeds it stdin
are here, not constants in the core.

`[store] path` is mandatory, relative to the file. That is the SQLite
database. Creating the file creates twelve tables. Stores made by earlier versions without conversations, participant columns or escalation links must be recreated before opening them with this version.

`[store] changes`, optional, is the directory where the files each model call changed are kept. `[store] attachments`, optional, is the directory where the files attached to conversations are kept, each under its SHA-256; it needs `[store] attachment_bytes`, the most one file may hold, and that key needs it. Without them a message or an agent can attach nothing, and artifacts ([tools](tools.md#artifacts)), whose content is kept there too, cannot be written. `[store] temp_ttl_days`, optional, is a positive integer: how many days temporary (`retention = "temp"`) artifact blobs stay in `[store] attachments` before reference-counted garbage collection deletes unreferenced expired files while keeping the append-only event log and any blob still referenced by a `saved` artifact, an unexpired `temp` artifact, or a conversation attachment.

`[access]` is optional for direct CLI use and required for a project exposed by the HTTP server. It names `creator_role`, `bootstrap_role` and `[access.roles.<name>]` tables, each with `scope = "project"` or `"conversation"` and a `capabilities` list. Memberships are project state in SQLite; role definitions stay in TOML. See [the server guide](server.md).

`[models.<name>]` needs `api`. Every `[agents.<x>]` needs `model`, pointing
at one of those names. Without `[models]`, or without an agent's `model`,
the load fails.

An agent may have an `image`, a picture (`.png`, `.jpg`, `.jpeg`, `.webp`
or `.gif`) relative to the config's directory, or to the pack's folder for
an agent a pack brings, that clients show for it. A path that is not such
a file is refused at load.

`[policy] assemble` (or `agents.<x>.assemble`) names the tool that builds
the assembled prompt. Without it the opening of a run fails.

`[policy] max_retries` is mandatory: a non-negative integer, how many
times a work whose model stopped without `end` gets another run before
the harness breaks it ([the cycle](cycle.md)). `[workspaces.<w>.policy]
max_retries`, or `[policy] max_retries` in the workspace's `config` file,
sets it for the works in that workspace.

`[policy] max_reopens` is optional: a non-negative integer, how many
times in a row a parent may send one work below it back with `reopen`.
The rounds counted are the work's reopens since an answer to a request
of the parent's work last came. Once they reach `max_reopens`, the next
`reopen` does not send the work back: the parent asks instead, whoever gave
it its work ([requests](requests.md#who-a-request-goes-to)), with a question naming the work and the instructions it
would have gone back with, and waits on the answer, the broken work still
waiting on it ([the cycle](cycle.md#work)). Without it a parent reopens
a work as often as it likes. A workspace sets it the same way as
`max_retries`.

`[policy] reply_before_done` is optional: `false` unless set. With `true`, a
depth-0 root work that has taken a message or had a child return cannot close
until a `notify` on that work comes after the last such event. A job's fire
and a run that hands over because its context is full are exempt. A refused
`continue` says `refused: this work received a child return; notify the person
before closing it`. The key is a scalar of `[policy]`: a pack may set it, and
the project's own value wins over the pack's. The `standard` pack sets it to
`true` ([the standard team](../priv/packs/standard/README.md)).

`[policy] default_agent` is optional: the name of an agent of depth 0
that is not `workflow_only`, the front desk that receives a new
conversation when the person names no agent.
A message that names no agent, and whose conversation has no agent yet, goes
to it, so a client need not name the agent; a client also reads the key as
`default_agent` under `policy` in `GET /config/policy`, to say whom an
empty recipient goes to. It is absent there when not set. Loading a config where it names an unknown agent, an
agent below depth 0 or a workflow-only agent refuses with
`{:policy, {:invalid, :default_agent}}`. It belongs to the project: set
it in `omunculus.toml` only. A pack's `policy` holds depth layers only,
and a workspace's policy does not change whom a new conversation goes to.

`[policy] last_run_output_bytes` is optional: a positive integer, how
many bytes of each tool call's output the `## Last run` section of the
assembled prompt keeps; the rest is cut and a line says how many bytes
were cut. Without it the section keeps each output whole. A workspace
sets it the same way as `max_retries`.

`[policy] report_required` is optional: a list of the report fields
(`done`, `decided`, `pending`, `files`, `verify`) every report that ends a
run must give. Without it, no field is required but that a report gives at
least one. The key is only in `omunculus.toml`; `done`, `work`, `break`,
`wait` and `request_access` all read it. See [the report](cycle.md#the-report).

`[policy] tool_output_bytes` is optional: a positive integer, how many
bytes of each tool call's output the model gets back during the run,
from a call it makes directly or through `tools.*`; the rest is cut the
same way. The recorded call keeps the output whole. Without it the model
gets each output whole. A workspace sets it the same way as
`max_retries`.

`[policy] conversation_bytes` is optional: a positive integer, how much
of its conversation's works and exchanges a run without a work is shown
under `## Works` and `## Conversation`, the newest that fit. The same limit
bounds the summaries and recent turns under `## Conversation summaries` and
`## Recent conversation` for a run whose session starts over, when committed
summaries exist. Without it they are shown whole.

`[policy] media_bytes` is optional: a positive integer, the most an image
or a PDF a tool shows the model may hold ([Media](tools.md#media)). A
larger one, or any without this key or without `[store] attachments`, is
not shown and the call's output says why. There is no default.

`[policy] memory_bytes` is optional: a positive integer. With it, a run's
prompt carries the newest memory entries that fit in that many bytes
under `## Memory`, in the context after the instructions
([Memory](tools.md#memory)). Without it the prompt carries none; an agent
reads memory with `recall`. There is no default. Conversation summaries need
no key of their own: the harness enqueues a `nap` when a run with a
conversation closes, and a run whose session starts over gets the
conversation's committed summaries under `## Conversation summaries`.

`[policy] send_catalog` is optional: `true` sends every run the
catalog's model tools, not only its own, so all agents' requests start
alike and a provider's cache serves them; a call to a tool the run does
not have is refused and recorded as failed.

`[policy] session_ttl_ms` and `session_max_bytes` are optional and go
together: a run of an agent whose last run on the work, or in the
conversation for a run without a work, paused and closed within
`session_ttl_ms` continues that session, told only what happened since;
a history longer than `session_max_bytes`, or one that cannot be rebuilt
exactly, starts over ([the cycle](cycle.md#assemble)).

`[policy.budget]` is optional: a monthly USD spend guardrail evaluated before
opening a model call in a run.

```toml
[policy.budget]
limit_usd = 50.0
warn_pct = 80
on_exceed = "fallback_local" # "block" | "fallback_local"
fallback_model = "local_qwen"
```

| Key | Meaning |
| --- | --- |
| `limit_usd` | Required, positive number: monthly USD spend threshold for the project. |
| `warn_pct` | Optional number from `1` to `100`: emits a transient `budget_warning` stream notice once spend reaches this percentage of `limit_usd`. |
| `on_exceed` | Required: `"block"` refuses the run with `budget_exceeded`; `"fallback_local"` switches the run to `fallback_model` when set (or refuses if none is configured). |
| `fallback_model` | Optional, allowed only when `on_exceed = "fallback_local"`: names a declared `[models.<name>]` table to route runs to once `limit_usd` is reached. |

## Catalog

```toml
[tools]
paths = ["/abs/or/relative/tools"]

[tools.my_inline]
name = "my_inline"
kind = "tool"
triggers = ["model"]
description = "…"
module = "Omunculus.Tools.Read"
```

Discovery walks `paths` in order, then the skills of `[skills] paths`
([Skills](#skills)), then `[[mcp.servers]]`, then inline
`[tools.<name>]` tables. The last declaration of a `name` wins; a tool
named as a group (a name in some manifest's `groups`) is skipped and
logged, so a name in a ceiling list is a tool or a group. There is
no magical `priv/tools`, `~/.omunculus/tools` or `<project>/tools` outside
what `paths` lists, with one exception: a name the command line or the
harness dispatches (`send`, `assemble`, …) that the catalog does not hold
is looked up among the package's own `priv/tools` folders, and used when
its `triggers` include that trigger. A name in the ceiling that is not in
the catalog is blocked.

`[[mcp.servers]]` is `name`, `protocol_version`, either `command` (stdio) or
`url` (Streamable HTTP), an optional `headers` map (HTTP only, supporting
`${VAR}` interpolation from resolved `secrets`), an optional `timeout_ms`
(positive integer), and an optional `secrets` table binding variables to
`[auth]` providers, as `[secrets.<tool>]` does for a tool. Individual
`[agents.<name>]` tables may also declare `mcp_secrets = { <server> = { <VAR> = "<provider>" } }`
to override or bind per-agent credentials for that MCP server.
The version goes on `initialize`. There is no global protocol constant.
Stdio MCP discovery runs in a restricted sandbox; HTTP MCP requires
`sandbox.network` (`policy.network != "none"`). A server that fails to list,
or whose secrets do not resolve, is skipped and logged, not fatal to the
run.

A run reads the catalog the project has with `config` and `section`
`tools`, or one tool with `item` `tools.<name>`: its description, groups
and tags, whether or not the agent is granted it. The index lists each
tool with its size. Reading does not widen what an agent may call.

## Skills

```toml
[skills]
paths = ["~/.agents/skills", ".agents/skills"]
```

Each path, relative to the config file's directory with `~` the home, holds
Agent Skills in the agentskills.io format, the one `~/.agents/skills` and a
repository's `.agents/skills` hold for other agents: a folder with a
`SKILL.md` whose YAML frontmatter has `name` (lowercase letters, digits
and single hyphens, at most 64, equal to the folder's name) and
`description` (1 to 1024 characters). A skill joins the catalog as
`skill.<name>`, in the group `skills`, and the ceiling governs it as it
governs a tool: an agent lists `skills`, or one `skill.<name>`, in its
layers, and reads them through the `skill` tool ([Skills](tools.md#skills)).
Its `allowed-tools`, space separated, names the tools it uses: each entry's
name before any `(…)`, in lowercase, matched to the catalog. A client draws
them; they grant nothing, the ceiling decides.
A folder that breaks the format is skipped and logged; of two
skills with a name, the one of the later path wins. Without `[skills]`
there are none. The presets declare the two paths above.

## Tool secrets

A `command` tool's manifest declares the secrets its process needs
(`secrets = ["GH_TOKEN"]`); the config binds each to the `[auth]`
provider whose credential it is:

```toml
[auth.github]
kind = "api_key"
key = "omapass://dev/github"

[secrets.gh]
GH_TOKEN = "github"

[[mcp.servers]]
name = "github"
command = ["github-mcp-server", "stdio"]
protocol_version = "2025-03-26"
secrets = { GITHUB_PERSONAL_ACCESS_TOKEN = "github" }

[[mcp.servers]]
name = "juriweb"
url = "https://api.example.com/mcp/advanced"
protocol_version = "2025-03-26"
headers = { Authorization = "Bearer ${MCP_TOKEN}" }
timeout_ms = 30000
secrets = { MCP_TOKEN = "juriweb_default" }
```

To bind a separate credential per agent (for example, one bot token per agent):

```toml
[agents.bot_a.mcp_secrets.juriweb]
MCP_TOKEN = "juriweb_bot_a"

```

A provider resolves as a model's does: `$VAR`, `omapass://<account>`, `!cmd`, a
literal, or a stored login. A provider `[auth]` lacks does not load. A declared name
left unbound, or a bound name the tool does not declare, refuses the
call. The value reaches only that tool's process, as the read-only file
`/run/secrets/<NAME>` named by `<NAME>_FILE`, removed when the process
ends; it never enters the execution policy, the store or the events,
and what the call returns has it masked as `***`. `[execution]
environment` stays what every process of a run receives.

## Settings

`[settings.<key>]` holds what a tool needs to know that is not a secret.
A tool reads it through a view of the same key and the source `settings`
(`[views.lsp] source = "settings"`, [Views](tools.md#views)); a view whose
key has no table reads an empty one. Each `[settings.<key>]` must be a
table. The core does not look inside: the tool that reads it does.

`lsp` reads one table per language, each with the `command` of the
language server and the file `extensions` it serves. There is no default:
without a table the tool says no server is declared.

```toml
[settings.lsp.rust]
command = ["rust-analyzer"]
extensions = ["rs"]

[settings.lsp.typescript]
command = ["typescript-language-server", "--stdio"]
extensions = ["ts", "tsx", "js", "jsx"]
```

The first language, in name order, that lists a file's extension serves it.
The command runs in the workspace root, inside the run's sandbox
([Code intelligence](tools.md#code-intelligence)).

`bash` reads `max_timeout_ms` of `[settings.bash]`, the longest `timeout_ms`
a call may ask for; without it a call may not ask for more than
`[execution] timeout_ms` ([Shell](tools.md#shell)).

## Formatting after a write

`[settings.format]` is optional: it maps a file extension, without its dot,
to the command `write`, `edit` and `patch` run on each file they wrote. The
command is a list of strings with `{file}` in at least one, which becomes the
file's path; it has no default and nothing is formatted without it.

```toml
[settings.format]
ex = ["mix", "format", "{file}"]
js = ["prettier", "--write", "{file}"]
```

The command runs in the workspace root inside the run's sandbox, under its
policy; its program must be one the run's runtimes hold
([`[execution] runtimes`](#required-tables)). A key whose value is not such a
command is reported in the call's output, and the file stays as written. A
formatter that fails does not undo the write
([Editing files](tools.md#editing-files)).

## Artifacts in a bucket

`[settings.s3]` is optional: the S3-compatible bucket the artifact tools
`push_artifacts` and `pull_artifacts` copy to and from, one table for both
([tools](tools.md#artifacts-in-a-bucket),
[how to sync artifacts to S3](how-to-sync-artifacts-to-s3.md)). It is a
`[settings.<tool>]` table like the others, read when a call runs. Every key
is required once the table is there.

```toml
[auth.bucket_id]
kind = "api_key"
key = "omapass://dev/bucket-id"

[auth.bucket_secret]
kind = "api_key"
key = "$BUCKET_SECRET"

[settings.s3]
bucket = "my-artifacts"
endpoint = "https://s3.eu-west-1.amazonaws.com"
region = "eu-west-1"
prefix = "omunculus"
path_style = false
credentials = { access_key_id = "bucket_id", secret_access_key = "bucket_secret" }
```

| Key | Holds |
| --- | --- |
| `bucket` | the bucket's name |
| `endpoint` | the service's URL, scheme and host (and port), no path: `https://s3.<region>.amazonaws.com`, `http://localhost:9000`, `https://<account>.r2.cloudflarestorage.com`, `https://s3.<region>.backblazeb2.com` |
| `region` | the region SigV4 signs for (`auto` for R2) |
| `prefix` | the folder of the bucket every key goes under; `""` for its root |
| `path_style` | `true` sends `<endpoint>/<bucket>/<key>` (MinIO and most self-hosted services), `false` sends `<bucket>.<endpoint host>/<key>` |
| `credentials` | binds `access_key_id` and `secret_access_key`, and optionally `session_token`, each to an `[auth]` provider |

The credentials are never in the file: each name is an `[auth]` provider
that resolves as a model's does (`$VAR`, `omapass://<account>`, `!cmd`, a
literal or a stored login, [Models and auth](#models-and-auth)), when a tool
call needs it.

## Models and auth

### Compatible providers

A model is any server that speaks one of the APIs below, or a program or an
Elixir module of your own. Which provider and model a project uses is its
`[models.<name>]` table; nothing else changes.

| `api` | Speaks | For example |
| --- | --- | --- |
| `anthropic-messages` | Anthropic's Messages API (`/messages`) | Anthropic |
| `openai-responses` | OpenAI's Responses API (`/responses`) | OpenAI |
| `openai-completions` | OpenAI's Chat Completions API (`/chat/completions`) | OpenAI, OpenRouter, and servers compatible with it such as Ollama, vLLM or LM Studio |
| `command` | the sandbox NDJSON protocol, from a program the run starts | a local CLI or a wrapper of your own |
| `module` | an Elixir adapter of the package | `Omunculus.Model.Fake`, for runs without a network |

```toml
[auth.anthropic]
kind = "api_key"
key = "$ANTHROPIC_API_KEY"

[models.claude]
provider = "anthropic"
api = "anthropic-messages"
url = "https://api.anthropic.com/v1"
model = "claude-sonnet-4-5"
timeout_ms = 120000
body = { max_tokens = 32000 }

[auth.openrouter]
kind = "api_key"
key = "$OPENROUTER_API_KEY"

[models.router]
provider = "openrouter"
api = "openai-completions"
url = "https://openrouter.ai/api/v1"
model = "anthropic/claude-sonnet-4-5"
timeout_ms = 120000
```

A model's `provider` names an `[auth.<name>]` login, whose key the adapter
sends; a local server that needs none leaves `provider` out.

### The adapters

`api` is `openai-completions`, `openai-responses`, `anthropic-messages`,
`command` or `module`. `module` names an Elixir adapter (`Omunculus.Model.Fake`
is the one the default preset uses). `command` runs a program over the
sandbox NDJSON protocol (a `{"type":"delta","text":"..."}` line passes
partial reply text to the run without recording it) and takes `command`, `model`, optional `provider`
and `params`. `module` takes optional `params`. The HTTP adapters take
`url`, `model`, `timeout_ms`, and optional `temperature`, `headers`,
`provider`, `stream`, `retries`, `code_mode` and `media_types`; an `anthropic-messages`
model also needs `body = { max_tokens = n }`, the most a reply may take,
thinking included. `timeout_ms` is a positive integer in milliseconds or
`"infinity"` to wait without a receive timeout, useful for slow local inference.
With `stream = true` the adapter asks for
server-sent events and passes the reply text to the run as it arrives;
the recorded turn is the same as without it. `retries` sends a request
again that many times on a rate limit, a timeout, a server error or a
dropped connection, after the delay the server asks for; without it a
failed request fails the call. `code_mode = true` also offers the model
`__omunculus_execute`, which runs JavaScript in the sandbox calling
`tools.<name>(args)` through the same authorized, recorded path as its
other calls. Every HTTP adapter records, with each turn in
`EVENTS(model)`, the `usage` object the server returns (input, cached
input and output tokens) and the `model` that answered, the one the request
named when the reply names none; streamed, `openai-completions` asks for it
with `stream_options.include_usage`. The two OpenAI adapters also take an optional
`prompt_cache_key`, sent as is in every request, which OpenAI uses with
the prompt's prefix to route requests to the server holding that prefix
in cache.
`media_types` lists the media types the model takes, among `image/png`,
`image/jpeg`, `image/gif`, `image/webp` and `application/pdf`; `[]` is a
model that takes no media. Without it the adapter sends all of them. What
the model does not take is not sent, and the tool result says so
([Media](tools.md#media)).

Every model takes an optional `handoff_tokens`, a positive integer: the
size of a request, in the tokens the reply's `usage` reports, past which
a work's own run on that model must report. From the first reply past it
that is not the run's first, the run refuses every call but `comment`,
`done`, `continue` and `break`, telling the model to comment what is done,
what remains and the next step; that comment, or a second reply without
it, stops the run, and the work's retry starts from the report as its
last comment ([the cycle](cycle.md#a-run-whose-context-is-full)). Set it
to about half the context the model's server allows, so the report fits.
Without it a run's context grows until the server refuses the request.

Every model takes an optional `price`, what the model costs in US dollars
per million tokens. It is a table of all four rates, none assumed:

```toml
[models.haiku]
# …
price = { input = 0.10, output = 0.50, cache_write = 0.125, cache_read = 0.01 }
```

`input` is for the tokens read that were not cached, `cache_write` for those
that entered the provider's cache, `cache_read` for those it served from the
cache and `output` for the tokens written. A rate is a number of at least
zero; a missing rate, an extra key or another type refuses the config.
With it the server prices each reply by the `[models.<key>]` that made it (each reply is recorded with that key next to the provider's own id), in
[`GET /usage`](server.md), and the chat's COST tab shows the dollars per
work, per agent and in all. A model with no `price` has no dollars: the tab says "no
price set for <model> in the project config".

Every model takes an optional `fallback`, a list of other declared model names
under `[models.<name>]`. When a run's primary model fails with a retryable or
unavailability error (rate limit, timeout, network/server error, or missing
credential), the run tries each fallback model in order. A model may not list
itself, and every name must be declared under `[models]`.

```toml
[models.claude]
provider = "anthropic"
api = "anthropic-messages"
url = "https://api.anthropic.com/v1"
model = "claude-sonnet-4-5"
timeout_ms = 120000
body = { max_tokens = 32000 }
fallback = ["router", "local_qwen"]
```

Every HTTP adapter takes an optional `body` table, merged over the
request body it builds: a key of `body` replaces the request's key of the
same name, and two tables merge key by key. It sets what the adapters
have no key for, and replaces what they send, such as the
`anthropic-messages` `max_tokens`:

```toml
[models.router.body]
reasoning = { effort = "high" }
max_tokens = 16000
```

```toml
[auth]
store = ".omunculus/auth.json"

[auth.anthropic]
kind = "oauth-code"
authorize_url = "https://claude.ai/oauth/authorize"
token_url = "https://console.anthropic.com/v1/oauth/token"
# …

[models.claude]
provider = "anthropic"
api = "anthropic-messages"
url = "https://api.anthropic.com/v1"
model = "claude-sonnet-4-5"
timeout_ms = 120000
body = { max_tokens = 32000 }
```

`kind` is `api_key` (`key` = `$VAR`, `omapass://<account>`, `!cmd`, or a
literal; empty falls through to a stored login), `oauth-code`, `oauth-device`,
`tool` (`login` / `refresh` names), or `none` (keyless local endpoints such as
Ollama or vLLM). Any provider may also set an optional base `url`; HTTP models
referencing that `provider` inherit its `url` automatically unless `[models.<name>]`
specifies its own `url` override. An `omapass://<account>` key resolves
natively outside the sandbox through `omapass` (the optional Omarchy keyring
plugin, found on `PATH` or under
`~/.config/omarchy/plugins/io.github.this-is-npc.omapass/bin/omapass`),
trimming trailing line endings without invoking a shell; `omunculus omapass`
lists the available accounts. Credentials are the JSON file, mode 0600, not the
project SQLite. `login` and `logout` write that file.

An `oauth-code` provider exchanges the login code at `token_url`. When its
`credential` keeps a refresh token (`credential.refresh`), the provider
names where that token is refreshed in `refresh.token_url`; loading refuses
one without the other:

```toml
credential = { access = "access_token", refresh = "refresh_token", expires = "expires_in" }
refresh = { token_url = "https://console.anthropic.com/v1/oauth/token" }
```

An `oauth-device` provider implements the OAuth 2.0 Device Authorization Grant
(RFC 8628) for headless terminals and clients. `device_url`, `token_url` and
`client_id` are required; `scope` and `audience` are optional strings:

```toml
[auth.github_device]
kind = "oauth-device"
device_url = "https://github.com/login/device/code"
token_url = "https://github.com/login/oauth/access_token"
client_id = "Iv1.0123456789abcdef"
scope = "read:user repo"
```

## Nodes and remote execution

`[nodes.<name>]` is optional in `omunculus.toml`. Each table declares a remote
worker node that `[execution] backend = "remote"` targets. A node specifies
either an HTTP/HTTPS endpoint (`url`) or a distributed BEAM node (`node =
"worker@host"`), never both, and optionally authenticates with either an
environment variable (`token_env`) or an `[auth.<provider>]` entry (`auth`),
never both:

```toml
[nodes.gpu_box]
url = "https://worker.internal:4000"
token_env = "OMUNCULUS_WORKER_TOKEN"

[nodes.beam_worker]
node = "omunculus@10.0.0.12"
```

Set `[execution] backend = "remote"` and `[execution] node = "<name>"` to run
commands on that node by default; individual `[agents.<name>]` or
`[workspaces.<name>]` tables may also set `node = "<name>"` to route specific
agents or workspaces to a declared node. Every referenced node name must exist
under `[nodes]`.

In the server registry (`server.toml`), optional `[[nodes]]` array-of-tables
entries declare peer Omunculus servers for multi-node client discovery
(`GET /v1/nodes`):

```toml
[[nodes]]
id = "gpu-lab"
url = "https://gpu-lab.internal:4000"
token_env = "GPU_LAB_TOKEN"

[[nodes]]
id = "local-peer"
socket = "/run/omunculus/peer.sock"
```

Each `[[nodes]]` entry needs a unique `id`, exactly one of `url` (HTTP/HTTPS)
or `socket` (resolved relative to the registry file), and at most one of
`token_env` or `token`. `GET /v1/nodes` exposes the node id, kind, endpoint and
whether authentication is configured, redacting tokens and variable names.

## Accounts

`[accounts]` is optional. It names the identities a request can be addressed
to with `to`: each name maps to `{ kind = "agent", agent = "<name>" }`, an
agent of the project, or `{ kind = "human", issuer = "<issuer>", subject =
"<subject>" }`.

```toml
[accounts]
owner = { kind = "human", issuer = "local", subject = "1000" }
```

The names are the project's own; the core knows none. A name cannot be an
agent's, so `to` never reads two ways. Without `to`, a request goes to the
account that gave the asker its work, and needs no entry here
([requests](requests.md#who-a-request-goes-to)). `[accounts]` is edited in the
file only, like `[project]` and `[store]`.

## Jobs

`[jobs]` is optional. It holds the limits and the policy of scheduled jobs
([how to schedule a job](how-to-schedule-a-job.md)); the jobs themselves are
data in the store, never in this file. Without the table the project has no
jobs. With it, every key is required, because nothing has a default:

```toml
[jobs]
max_parallel = 2
min_interval_minutes = 5
max_jobs = 50
missed = "skip"
lateness_seconds = 60
failures_before_pause = 3
agent_may_create = false
```

| Key | Meaning |
| --- | --- |
| `max_parallel` | Fires of the project that run at once. |
| `min_interval_minutes` | The shortest gap a schedule may have between two fires. A cron expression is measured over its next 50 fires. |
| `max_jobs` | Jobs the project holds that are not archived. |
| `missed` | What a fire that came due while the server was down becomes: `skip` records it as missed, `run_once` runs the latest one. |
| `lateness_seconds` | How long after its time a fire may still start before it is late. |
| `failures_before_pause` | Consecutive failed fires that pause a job. |
| `agent_may_create` | `true` lets an agent's `propose_job` create the job at once, owned by that agent; `false` asks the person first. |

`missed`, `lateness_seconds`, `failures_before_pause` and `max_parallel` are
read by the scheduler; the store reads `min_interval_minutes`, `max_jobs` and
`agent_may_create`. Schedules are read in an IANA time zone from the host's
`tzdata`, so a zone the host does not know is refused.

The capabilities `job.create`, `job.manage` and `job.read` go in `[access]`
roles, project or conversation. A job linked to a conversation is read by
whoever holds `job.read` there, which is how a client sees only its own jobs.

## Interceptors

`[[interceptors]]` is optional. Each rule turns an action of an agent into a
review request to the accounts it names, in order
([requests](requests.md#interception)).

```toml
[[interceptors]]
action = "ask"            # ask | comment | attach | grant | tool
to = "requester"          # optional: only actions that reach this account
accounts = ["owner"]      # reviewers, in order

[[interceptors]]
action = "tool"
tool = "promote"          # required with action = "tool", forbidden otherwise
workflow = "release"      # optional; stage needs workflow
stage = "promote"
accounts = ["owner"]
```

| Key | Meaning |
| --- | --- |
| `action` | Required: `ask`, `comment`, `attach`, `grant` or `tool`. |
| `tool` | The tool's name; required with `action = "tool"`, refused otherwise. |
| `to` | Optional: `"requester"` (the account that opened the conversation), an `[accounts]` name or an agent name. Only actions whose target is that account match; a `tool` has no target and takes none. |
| `agent` | Optional: only actions of this agent. |
| `workflow`, `stage` | Optional: only actions from a work in this workflow, at this stage. `stage` needs `workflow`. |
| `accounts` | Required, non-empty: the reviewers in order, each an `[accounts]` name or an agent name. |

The file is refused, naming the rule by its position, for an unknown key or
name, a missing or empty `accounts`, `tool` without `action = "tool"` or the
reverse, `to` on a tool, and `stage` without `workflow` or not a stage of it.
The harness has no rules of its own. A rule applies to agents: what a person
does is never held. `[[interceptors]]` is edited in the file only.

## Agents, policy, workflow

```toml
[policy]
mode = "auto"
assemble = "assemble"
max_retries = 3

[agents.concierge]
depth = 0
model = "fake"
tools = ["break", "catalog", "continue", "delegate", "done", "end", "fs.read", "reply", "store", "work"]
text = """
You are the project concierge.
"""

[workflows.delivery]
steps = [
  { name = "to_do", agent = "worker" },
  { name = "review", agent = "reviewer", deny = ["fs.write"] },
]
```

A work goes through a workflow when it names one (`work` and `delegate`
take `workflow` beside `agent`), and keeps it: its stages are the
workflow's. A work may name a workflow whose stage agents are all of its
depth. `workflows = [...]` on `[policy]`, or on a `[policy.depth.<n>]`
for that depth alone, requires them: a work there goes through one of
them — the only one when it names none — and naming an agent is refused.

```toml
[policy.depth.1]
workflows = ["delivery"]
```

Each of `workspace`, `depth`, a workflow step, an agent and `[policy]` is
a ceiling layer: `mode`, `granted` / `tools`, `negotiable`, `human`,
`deny`, `pinned`, and the per-tool `overrides` below. Intersected, not unioned. [The ceiling](ceiling.md) is
the rule.

`pinned` (names or groups) turns on [on-demand schemas](tools.md#on-demand-schemas):
a run whose effective tools include `tool_search` is sent only the schemas of
its `pinned` tools and of `tool_search`, and finds the others with it. There is
no code default: a layer without `pinned` sends every schema.

`text` is what the assemble tool puts first in the prompt. It is not a
system role and it is not the message from `send`.

### A worktree per work

```toml
[workflows.delivery]
isolate = "worktree"
steps = [{ name = "to_do", agent = "worker" }]
```

`isolate` is optional. Absent, a workflow's works share the workspace.
`"worktree"` is the only value; any other fails the load with
`{:workflow, "delivery", {:invalid, :isolate}}`. A work of such a
workflow runs, and its commands and tools run, in its own git worktree,
its root in place of the workspace's: `<workspace root>/.omunculus-worktrees/<work id>`
on the branch `work/<work id>` (or `<prefix><slug>-<short_id>` when `[worktree] prefix` is set). See [the cycle](cycle.md#a-worktree-per-work)
for when it is created and removed.

Optional `[worktree]` configures branch naming, post-creation setup hooks, and
a per-worktree port pool across isolated works:

```toml
[worktree]
prefix = "agent/"
setup_hook = "scripts/worktree-setup.sh"
port_start = 4100
port_end = 4199
```

| Key | Meaning |
| --- | --- |
| `prefix` | Optional non-empty string prepended to generated worktree branch names (`<prefix><slug>-<short_id>`). |
| `setup_hook` | Optional relative path inside the workspace run inside each newly created worktree with `WORKTREE_PATH`, `WORK_ID`, and (when allocated) `PORT` in its environment. |
| `port_start`, `port_end` | Optional port pool bounds (`1024`..`65535`, `port_end >= port_start`); both keys go together. Each active worktree is allocated a free port exposed as `PORT` and released when the worktree is removed. |

The workspace root must be the root of a git repository with a commit; a
work of an isolating workflow in any other workspace opens no run, and the
command fails saying so. The harness lists `.omunculus-worktrees/` in the
repository's `.git/info/exclude`, so the worktrees are never committed or
shown by `git status`, and `[store] changes` leaves them out of the
files it records for the workspace. The commits the harness makes in a
worktree, and the merge commit, take the identity of its environment's
`GIT_AUTHOR_NAME`, `GIT_AUTHOR_EMAIL`, `GIT_COMMITTER_NAME` and
`GIT_COMMITTER_EMAIL`; without them git refuses and the work's command fails
with git's reason.

## Overrides

Each ceiling layer, and a workflow, may override three keys of a tool's
manifest under `overrides.<tool>`:

```toml
[policy.depth.0.overrides.work]
schema = "staged"

[policy.depth.1.overrides.done]
then = []

[workspaces.app.overrides.done]
chains = ["comment", "end"]

[agents.worker.overrides.done]
then = ["end"]

[workflows.delivery.overrides.work]
then = []

[workflows.delivery]
steps = [
  { name = "review", agent = "reviewer", overrides = { done = { then = [] } } },
]
```

- `then` replaces the manifest's `then`, under the same rule: every name
  in the effective `chains`, `end` only last.
- `chains` restricts the manifest's `chains`; a name the manifest does not
  list is an error.
- `schema` names one of the manifest's `[schemas.<variant>]`; that
  variant is what the model sees instead of `parameters`.

Any other key under `overrides.<tool>` fails the load. Each key resolves
on its own: the most specific layer that sets it wins, in the order
policy, workspace, depth, agent, workflow, stage. A workflow's overrides
apply to the runs in its stages. The ceiling snapshot of a run carries the
resolved overrides, and every call in that run, chain steps and hooks
included, sees the catalog with them applied. Outside a run only policy
and workspace apply; that is what the CLI uses, including which argument
is positional.

Checks against the manifest wait for the catalog: an override that does
not fit its manifest keeps a run from opening, and fails a call outside a
run. An override of a tool that is not in the catalog is ignored.

## Proposing a change

An agent of the system team changes the file through `propose_config`, and
the person applies it ([the system team](../priv/packs/system/README.md),
[requests](requests.md)). A proposal for `agents.<name>`, `models.<name>`
and the other items is a patch over the table the file holds for the item:
a key it gives replaces the file's, a nested table is changed key by key,
a key given as `null` is removed, and a key it leaves out stays. A list is
replaced whole, so a proposal for `granted = ["lsp"]` writes `["lsp"]`; to
add `lsp` to `["memory"]` it gives `["memory", "lsp"]`. `null` as the value
removes the item. The request shows the person the item as the config runs
it, with its pack's keys, layers and overrides, before and after.
`configure`, the tool that writes the file, still takes the whole table.

## Workspaces

```toml
[workspaces.app]
root = "app"
deny = ["delete"]
config = "omunculus.toml"
```

`root` is a directory, relative to the project root. `client` and
`summary`, both optional text, say who the workspace is for and what it
holds; the `project` tool prints them. Ceiling keys and
`overrides` on the section are a layer. Any other global table
(`execution`, `models`, `agents`, `workflows`, `tools`, `policy`, `mcp`,
`auth`) overlays the global file: the workspace wins, a list replaces
rather than concatenates. Ceiling keys and `overrides` inside an overlaid
`policy`, `agents` or `workflows` table do not overlay. `[store]` stays
global.

`config` is a second TOML relative to that `root` that may hold only
`[policy]`, `[agents]`, `[workflows]`, `[mcp]`, `[execution]`,
`[project]`, `[tools]`, `[models]` and `[auth]`. Precedence is global, then the inline
section, then the file. The ceiling keys and `overrides` of the file's
`[policy]` join the section's layer, the file's `overrides` winning per
key. Missing file is an error. A permanent grant with
`scope = workspace` writes that file when it exists.

### Creating workspaces

```toml
[project]
workspaces_dir = "workspaces"
```

`[project] workspaces_dir`, a folder relative to the config file, is
where the `project` tool's `create` makes the folder of a new workspace
and the `[workspaces.<name>]` table that names it
([tools](tools.md#workspaces-of-projects)). It is optional, and `create`
is refused without it.

### A folder per conversation

```toml
[project]
conversations = "clients"
```

With `[project] conversations`, a folder relative to each workspace's
root and inside it, each conversation works apart: its runs, and the
calls made in it, have `<workspace root>/clients/<conversation id>` as
their root in place of the workspace's, so what one conversation writes
another neither reads nor changes, and a tool that names what it
publishes after its root (the dream team's deploy tools) publishes each
conversation's apart. The folder starts, the first time a run or call of
the conversation needs it, as a copy of the workspace's files as they
are then — the templates and the `AGENTS.md` a pack copied there —
leaving out the conversations' folder itself and what omunculus keeps
inside the workspace: the config file, the store with the files beside
it, `[store] changes` and `attachments`, and `[auth] store`. A file added
to the workspace later reaches only the conversations that start after.
A call with no conversation — the direct CLI without `[access]`, which
opens none — works in the workspace's root. With `[execution] host`,
commands see the machine read-only, the other conversations' folders
included; `deny_read` can name the folder.

## What a load will not invent

No model from the environment. No store path next to the binary. No
sandbox flags from a module attribute. No catalog from the package unless
`paths` pointed at it (a preset's rewritten `paths` usually does), beyond
the command-line and harness lookup under [Catalog](#catalog).
`$VAR` in an `[auth]` key and names listed in `[execution] environment`
are the two times the process environment is read, and both are declared
in this file.

## Errors a load names

The command line prints these on stderr before a tool runs, or when a run
needs what is missing:

| Line | When |
| --- | --- |
| `` no config at <path>; run `omunculus preset <name>` `` | file missing |
| `omunculus.toml is missing [execution]; required keys: …` | table or keys absent |
| `omunculus.toml is missing [execution.sandbox]` | sandbox table absent |
| `omunculus.toml [execution] resources includes unknown name <name>` | a resource the executor does not know |
| `omunculus.toml is missing [models]` | no adapters |
| `omunculus.toml is missing [store]` | no store path |
| `omunculus.toml agent <name> is missing model` | agent without `model` |
| `omunculus.toml [policy] max_retries is required, a non-negative integer` | `max_retries` absent or invalid |
| `omunculus.toml [jobs] must be a table` | `[jobs]` is not a table |
| `omunculus.toml [jobs] must give <key>: it has no default` | a key of `[jobs]` is absent |
| `omunculus.toml [jobs] has an unknown key <key>` | a key `[jobs]` does not hold |
| `omunculus.toml [jobs] <key> must be a positive integer` | `max_parallel`, `min_interval_minutes`, `max_jobs`, `lateness_seconds` or `failures_before_pause` invalid |
| `omunculus.toml [jobs] missed must be skip or run_once` | `missed` invalid |
| `omunculus.toml [jobs] agent_may_create must be true or false` | `agent_may_create` invalid |
| `omunculus.toml [accounts] must map names to …` | `[accounts]` is not a table |
| `omunculus.toml [accounts.<name>] must be {kind = "agent", agent = <an agent>} or {kind = "human", …}` | an account is not an identity, or names an absent agent |
| `omunculus.toml [accounts.<name>] is also the name of an agent: pick another name` | an account named like an agent |
| `omunculus.toml [policy] default_agent must name an agent of depth 0 that is not workflow_only` | `default_agent` names no such agent |
| `omunculus.toml [policy] max_reopens must be a non-negative integer` | `max_reopens` invalid |
| `omunculus.toml [policy] <key> must be a positive integer` | `last_run_output_bytes`, `tool_output_bytes`, `conversation_bytes`, `memory_bytes`, `media_bytes`, `session_ttl_ms` or `session_max_bytes` invalid |
| `omunculus.toml [policy] session_ttl_ms and session_max_bytes go together` | one of the two without the other |
| `omunculus.toml [policy] report_required must list report fields: done, decided, pending, files, verify` | `report_required` is not a list of those names |
| `omunculus.toml [policy] send_catalog must be true or false` | `send_catalog` invalid |
| `omunculus.toml [policy.budget] limit_usd is required, a positive number` | `[policy.budget]` `limit_usd` missing or non-positive |
| `omunculus.toml [policy.budget] warn_pct must be a number between 1 and 100` | `warn_pct` out of range |
| `omunculus.toml [policy.budget] on_exceed must be block or fallback_local` | `on_exceed` invalid |
| `omunculus.toml [policy.budget] fallback_model goes only with on_exceed = "fallback_local" and must name a model` | `fallback_model` invalid or set with `on_exceed = "block"` |
| `omunculus.toml [store] temp_ttl_days must be a positive integer` | `temp_ttl_days` invalid |
| `omunculus.toml [models.<name>] fallback may not name itself` | model lists itself in `fallback` |
| `omunculus.toml [models.<name>] fallback names unknown model <target>` | `fallback` names an undeclared model |
| `omunculus.toml [worktree] <key> is not valid` | `[worktree]` `prefix`, `setup_hook`, `port_start` or `port_end` invalid |
| `omunculus.toml [nodes.<name>] <key> is not valid` | `[nodes.<name>]` endpoint or auth key invalid |
| `omunculus.toml [execution] node names unknown node <name>` | `[execution] node` names an undeclared node |
| `omunculus.toml is missing assemble` | no assemble tool named |
| `assemble returned an empty prompt` | assemble ran and produced nothing |
| `overrides.<tool>.chains names <name>, which the <tool> manifest does not chain` | an override widens `chains` |
| `overrides of <tool> leave a then outside its chains or with end not last` | an override breaks the `then` rule |
| `overrides.<tool>.schema names <variant>, which the <tool> manifest does not declare` | an override names an unknown schema |
| `pack <pack> requires tools the project lacks: …` | an imported pack names tools no `[tools] path` holds |
| `pack <pack> needs omunculus <requirement> and this is <version>: …` | a pack's `[pack] omunculus` is not met by the running version |
| `` not logged in to <id>; run `omunculus login --provider <id>` `` | credential missing |
| `store tables differ from this schema; recreate the store` | a store whose tables differ from the schema |
| `project is in use by another Omunculus process` | another direct command holds the project |

A reason without a sentence of its own prints as the Elixir term. Over
the server's socket and in a tool's output the same sentences come
without the `; run …` part, which only the command line adds.
