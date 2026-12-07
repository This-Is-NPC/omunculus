# central

The home-base concierge and machine manager pack for a host running Omunculus.
The `central` preset imports it alongside the `system` pack, and `omunculus
setup` provisions and registers a `central` project automatically so it is ready
on first launch.

| Agent | Depth | Role |
| --- | --- | --- |
| central | 0 | administers Omunculus projects, bootstraps repos and SSH keys, handles Omarchy maintenance with human approval, and routes requests to other projects |

## Guardrails

- **Human approval:** `configure`, `pack`, `sandbox.write`, and
  `sandbox.network` are sealed to `human`, so config/pack edits, disk writes,
  and network access require explicit approval via `propose_config`,
  `propose_pack`, `propose_job`, `request_access`, or `ask`.
- **No secrets in chat:** one-time confidential values (passphrases, deploy
  tokens, API or sudo secrets) go through `request_secret` (masked in-memory
  prompt); recurring credentials reference `omapass://<account>` (discovered
  with `omapass`) or `$ENV`.
- **Project isolation:** requests targeting an already-registered Omunculus
  project are inspected via `server_project` and dispatched to that project's
  depth-0 agent through `project_dispatch` rather than edited directly from
  `central`.

## Bundled skills

- `central-ops`: safe SSH key management (`ssh_key`), Git repository
  bootstrapping, live project registration (`server_project`), and cross-project
  delegation (`project_dispatch`).
- `omarchy-maintenance`: Omarchy (Arch Linux + Hyprland) desktop inspection,
  configuration, service/journal diagnostics, and approval-gated updates.
- `omunculus-admin`: `server.toml`, `omunculus.toml`, presets, packs, `[auth]`
  (`omapass://`, `$ENV`, `oauth-device`), `[secrets.<tool>]`, `[nodes]`, live
  project creation, and coordination with `steward`, `auditor`, and `refiner`.

## Using it

`omunculus setup` creates `$XDG_CONFIG_HOME/omunculus/projects/central/omunculus.toml`
from the `central` preset, configures `[access]`, bootstraps the local
administrator, and registers `[projects.central]` in `server.toml`.

To apply the preset manually in a folder:

```sh
omunculus preset central
```
