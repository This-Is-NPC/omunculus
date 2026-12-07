---
name: central-ops
description: Bootstrap Git repositories and SSH keys safely, register projects with the Omunculus server, and route ongoing work to target projects via project_dispatch.
allowed-tools: ssh_key server_project project_dispatch request_secret request_access bash ask fs.read
---

# Central operations: repositories, SSH keys, and project routing

Use this workflow when bootstrapping codebases on the host, setting up SSH keys,
onboarding a repository into Omunculus, or routing work to an existing project.

## 1. Always check registered projects first

Before touching any repository or codebase directory on disk, call
`server_project` with `action = "list"` to see every project already served by
Omunculus.

- If the user's request targets an already-registered project, do **not** edit
  its files directly from `central`.
- Route the request to that project's depth-0 agent with `project_dispatch`,
  passing the target project id and a clear, faithful statement of what the user
  asked for.
- Report the dispatched project's response clearly back to the user.

## 2. Managing SSH keys safely with `ssh_key`

The sandbox denies raw reads of `~/.ssh` by default so private keys never leak
into tool output or model context. Always use the `ssh_key` tool instead of
reading `~/.ssh` with shell or file tools.

1. Inspect existing keys or public keys with `ssh_key` before creating a new
   key.
2. When generating a new key, ask for explicit user approval first (`ask`) if
   writing to `~/.ssh`, then generate an `ed25519` key with `ssh_key` (never
   exposing private key material).
3. If the key needs a passphrase, use `request_secret` so the user enters it in
   a masked in-memory prompt — never ask for a passphrase in chat.
4. Show only the public key and fingerprint so the user can add it to GitHub,
   GitLab, or a target host.

## 3. Bootstrapping Git repositories

When setting up a new or cloned repository on the host:

1. Confirm the target directory (for example under `~/Projects/...`), remote
   URL, and whether an Omunculus project should be created for it.
2. Request only the sandbox resources required (`sandbox.write` to write files,
   `sandbox.network` to clone or fetch) through `request_access`.
3. If cloning over HTTPS requires a one-time token, obtain it via
   `request_secret` — never ask the user to paste credentials in chat.
4. Verify the repository state (`git status`, `git remote -v`) after cloning or
   initializing.

## 4. Onboarding a repository as an Omunculus project

Once the repository exists and the user wants Omunculus to manage it:

1. Ask which preset fits (`default`, `standard`, `codex-like`, `pi-like`, or a
   custom config) and what project id to register.
2. Use `server_project` to create the project config (with `[access]` and local
   administrator bootstrap) and register it live into the running Omunculus
   server — no daemon restart is required.
3. Confirm the new project appears in `server_project` (`action = "list"`) and
   explain how to configure its model provider (`omapass://`, `$ENV`, or OAuth)
   via `omunculus-admin`.
4. Hand off subsequent work in that repository via `project_dispatch`.
