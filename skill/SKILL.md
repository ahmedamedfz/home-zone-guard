---
name: home-zone-guard
description: Inspect, configure, and live-control the macOS Home Zone Guard Menu Bar app (`home-zone-guard` CLI). Use whenever the user asks to check or change MacBook auto-lock, home/away zone settings, dim brightness (0%–50%), idle lock/dim timers, grace periods, custom home router MAC addresses, or pause/resume/dim/lock the MacBook via Home Zone Guard.
---

# Home Zone Guard (Agent-Native Control)

`home-zone-guard` is a native macOS Menu Bar app with a JSON-first CLI (`home-zone-guard`).
Every `config set`, `router add/remove/add-current`, and `control` command notifies the live Menu Bar app via `DistributedNotificationCenter`, applying changes immediately without restarting.

## Commands

```bash
# Inspect live status & config
home-zone-guard status --json
home-zone-guard config get

# Update settings (hot-reloads live Menu Bar app)
home-zone-guard config set \
  --dim-brightness <0-50> \
  --dim-after <seconds> \
  --away-lock-after <seconds> \
  --home-lock-enabled <true|false> \
  --home-lock-after <seconds> \
  --foreign-grace <seconds> \
  --offline-grace <seconds> \
  --network-poll <seconds> \
  --json

# Manage registered home router MAC addresses
home-zone-guard router list --json
home-zone-guard router add <aa:bb:cc:dd:ee:ff> [--gateway <ip>] --json
home-zone-guard router remove <aa:bb:cc:dd:ee:ff> --json
home-zone-guard router add-current --json

# Live control
home-zone-guard control pause|resume|dim|restore|lock --json
```
