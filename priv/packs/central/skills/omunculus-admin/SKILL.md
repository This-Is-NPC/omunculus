---
name: omunculus-admin
description: "Administer an Omunculus host — server.toml, project omunculus.toml files, presets, packs, auth providers (omapass://, $ENV, oauth-device), tool secrets, peer nodes, live project registration, and system agents."
allowed-tools: server_project config overview omapass propose_config propose_pack propose_job request_secret ask fs.read
---

# Omunculus host and project administration

Use this guide when creating or registering projects, configuring models,
authentication, secrets, packs, tools, or peer nodes, and coordinating with the
`system` pack agents.

## 1. Architecture at a glance

- **Server registry:** `$XDG_CONFIG_HOME/omunculus/server.toml`
  - `[server]` — global concurrency/queue/connection limits, plus optional
    `host` and `port` for the TCP HTTP/WebSocket listener.
  - `[auth]` — JWT verifier (`issuer`, `audience`, `algorithm`, `public_key`)
    required whenever TCP `host`/`port` is set.
  - `[projects.<id>]` — maps each project id to its `omunculus.toml` `config`
    path. Every registered project must define `[access]` and have a
    bootstrapped administrator.
  - `[[nodes]]` — optional peer Omunculus servers (`id`, `url` or `socket`,
    `token_env` or `token`).
- **Project config:** `omunculus.toml`
  - `[execution]` & `[execution.sandbox]` — Bubblewrap sandbox, `host = true`,
    `deny_read` credential protections, and `resources = ["sandbox.write",
    "sandbox.network"]`.
  - `[workspaces.<name>]` — named workspace roots (with `[policy] workspace`
    selecting the default whenever workspaces are declared).
  - `[store]` — SQLite store path (`.omunculus/store.sqlite3`).
  - `[tools]` & `[skills]` — tool manifest folders and `agentskills.io` paths.
  - `[auth]` — provider definitions (`api_key`, `oauth-code`, `oauth-device`,
    `tool`) and token store path (`[auth] store = ".omunculus/auth.json"`).
  - `[models.<name>]` — model endpoints bound to `[auth]` providers.
  - `[secrets.<tool>]` — maps tool-declared secrets to `[auth]` providers.
  - `[[packs]]` — reusable teams (`path`, `models`, optional `auth` and
    `depth`). Bundled packs live in `priv/packs/` (`central`, `system`,
    `standard`).
  - `[nodes.<name>]` — remote execution/agent node references.
  - `[access]` & `[accounts]` — role-based capabilities and named participant
    identities.
- **Presets (`priv/presets/`):** starter `omunculus.toml` templates (`central`,
  `default`, `standard`, `codex-like`, `pi-like`) applied with `omunculus
  preset <name>` or via `server_project`.

## 2. Live project management with `server_project`

Use `server_project` instead of hand-editing `server.toml` or restarting the
user unit:

- `action = "list"` — inspect all currently served projects, their config paths,
  and status.
- Creating and registering a project live provisions `omunculus.toml` from a
  chosen preset, adds `[access]`, bootstraps the local administrator, starts the
  project runtime and Unix socket on the running server, and persists
  `[projects.<id>]` into `server.toml` without interrupting existing projects.
- Confirm the project id, workspace/directory, and preset with the user (`ask`)
  before creating or registering a new project.

## 3. Authentication, `omapass://`, and secrets

Never store literal plaintext secrets in `omunculus.toml` or ask for secrets in
chat.

- **Recurring credentials in `[auth.<provider>]`:**
  - `kind = "api_key"` with `key = "omapass://<account>"` (preferred on Omarchy
    with `omapass`), `key = "$ENV_VAR"`, or `key = "!<program> ..."`.
  - Run `omapass` to list whether `omapass` is installed and which account names
    and folders exist (it never prints secret values).
  - `kind = "oauth-device"` or `kind = "oauth-code"` for interactive provider
    logins stored in `[auth] store` (mode `0600`).
- **Tool secrets (`[secrets.<tool>]`):** bind each secret a tool declares to an
  `[auth.<provider>]` entry so the harness injects it cleanly and masks it from
  logs.
- **One-shot secrets:** when a task needs a temporary token, passphrase, or
  bootstrap credential, call `request_secret` so the UI prompts the user with a
  masked in-memory input that never enters chat history or the event log.

## 4. Changing project config and working with the `system` pack

For `central`'s own config (and any project config you administer):

- Inspect first using `config` (index, sections, or specific items) and
  `overview` (depths, workflows, effective tools per agent).
- Propose config, pack, or schedule edits through `propose_config`,
  `propose_pack`, and `propose_job` so Omunculus validates the resulting TOML
  before asking the user to approve it. Never ask the user to edit
  `omunculus.toml` by hand when a proposal tool applies.
- Know when to involve the `system` pack agents bundled alongside `central`:
  - `steward`: designs new multi-agent teams as packs and restructures project
    composition.
  - `auditor`: audits a project for excess grants, unused agents/workflows, or
    broken bindings and proposes minimal cuts.
  - `refiner`: inspects `process` metrics and recent `runs` to fix recurring
    failures, loops, or manual routines.

## 5. Internal UI Deep Links (`omunculus://`)

Chat replies render Markdown links using the `omunculus://` scheme as in-app
navigation controls (for example, `[Create an agent](omunculus://settings/agents/new)`).
Prefer descriptive Markdown link text over bare URLs whenever directing the user
to a configuration screen, item, creation form, or project view.

- **Settings & creation forms** (append `?project=<id>` to switch projects first):
  - `omunculus://settings/agents/new` and `omunculus://settings/agents/<name>`
  - `omunculus://settings/providers/new` and `omunculus://settings/providers/<name>`
  - `omunculus://settings/tools/secrets/new` and `omunculus://settings/tools/secrets/<name>`
  - `omunculus://settings/tools/mcp/<name>` and `omunculus://settings/tools/skills/<name>`
  - `omunculus://settings/models/new` and `omunculus://settings/models/<name>`
  - `omunculus://settings/workflows/new` and `omunculus://settings/workflows/<name>`
  - `omunculus://settings/nodes/new` and `omunculus://settings/nodes/<id>`
  - `omunculus://settings/projects/<id>` and `omunculus://settings/policy`
- **Project views & global workbenches:**
  - `omunculus://projects/<id>/chat`
  - `omunculus://projects/<id>/approvals` (or `/<request_id>`)
  - `omunculus://projects/<id>/artifacts`
  - `omunculus://projects/<id>/jobs`
  - `omunculus://projects/<id>/works/<work_id>`
  - `omunculus://projects/<id>/conflicts/<work_id>`
  - `omunculus://analytics` (with optional `?project=<id>`)
