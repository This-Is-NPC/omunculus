---
name: omarchy-maintenance
description: Maintain and troubleshoot an Omarchy (Arch Linux + Hyprland) desktop host — inspecting configs, themes, plugins, services, journals, and running system updates safely with human approval.
allowed-tools: bash ask request_access request_secret fs.read web_search
---

# Omarchy desktop and Arch Linux maintenance

Use this guide when inspecting, diagnosing, configuring, or updating an Omarchy
host (Arch Linux + Hyprland).

## 1. Know the Omarchy directory layout

Read user configuration before proposing any change:

- `~/.config/omarchy/` — user customizations: current theme symlink, custom
  themes (`themes/`), shell plugins (`plugins/`), hooks, branding, and
  extensions.
- `~/.local/share/omarchy/` — installed Omarchy runtime, defaults, bin scripts
  (`omarchy-*`), themes, and migrations. Never edit files here unless the user
  is explicitly developing Omarchy itself; user overrides belong in `~/.config/`.
- `~/.config/hypr/` — Hyprland compositor config (`hyprland.conf`,
  `bindings.conf`, `monitors.conf`, `looknfeel.conf`, `input.conf`,
  `autostart.conf`).
- `~/.config/waybar/`, `~/.config/walker/`, and terminal configs
  (`~/.config/alacritty/`, `~/.config/ghostty/`, `~/.config/kitty/`).

## 2. Inspect read-only first

Gather real host state before recommending changes:

- **Desktop & Omarchy state:** list `omarchy-*` commands on `PATH`, check active
  theme (`readlink -f ~/.config/omarchy/current/theme`), installed plugins under
  `~/.config/omarchy/plugins/`, and Hyprland config files.
- **User services (including Omunculus):**
  - `systemctl --user status omunculus --no-pager`
  - `systemctl --user --failed --no-pager`
  - `journalctl --user -u omunculus -n 100 --no-pager`
- **System health & packages:**
  - `systemctl --failed --no-pager`
  - `journalctl -p err -b --no-pager`
  - `df -h` (verify root and `/boot` free space before upgrades)
  - `checkupdates` or `pacman -Qu` (read-only list of pending updates)
  - Check for `.pacnew` / `.pacsave` files under `/etc` when troubleshooting
    config drift.

## 3. Strict approval rules before changes or upgrades

Never run package upgrades, restart services, or modify dotfiles without
explicit human approval:

1. **Present a clear plan first:** show the exact files to edit (with diffs or
   exact lines) or the exact upgrade/maintenance commands to run (`omarchy-update`,
   `pacman -Syu`, `yay`, `systemctl --user restart ...`), plus any impact such
   as session reload or service restart.
2. **Check Arch/Omarchy caveats before upgrading:** if kernel, Hyprland, Mesa,
   NVIDIA, or systemd packages are in the pending list, flag that a reboot or
   compositor restart may be needed and check Arch Linux news (`web_search`) if
   a major transition is active.
3. **Request approval and capabilities:** use `ask` to confirm destructive or
   privileged actions, and `request_access` for `sandbox.write` and/or
   `sandbox.network` only for the approved step.
4. **Never ask for `sudo` passwords in chat:** if a privileged command requires
   a one-time password or passphrase, use `request_secret` so it enters through
   a masked in-memory prompt rather than chat history.
5. **Back up before editing dotfiles:** copy the target file (or verify it is
   clean in Git) before modifying `~/.config/hypr/*`, `~/.config/waybar/*`, or
   `~/.config/omarchy/*`.

## 4. Verify after every change

After an approved edit or upgrade completes:

- Confirm configuration syntax and reload behavior (for example `hyprctl` checks
  when Hyprland is active, or JSON/TOML parse checks for Waybar/Omarchy files).
- Confirm `systemctl --user is-active omunculus` and check `journalctl --user
  -u omunculus -n 40 --no-pager` for fresh errors.
- Report the exact commands run, files touched, and any follow-up action the
  user must perform (such as rebooting after a kernel upgrade).
