# Home Zone Guard

A lightweight, native macOS Menu Bar app and agent-native CLI that keeps your MacBook awake and unlocked inside your trusted home network (ideal for running local AI agents and background automations), while automatically locking **fail-closed** whenever you leave home, connect to a foreign network, or close the lid.

## Why Home Zone Guard?

If you run autonomous AI agents or long-running desktop workflows on your MacBook at home, macOS auto-lock interrupts them. Turning off auto-lock globally is dangerous—take your laptop to the office or a café once and coworkers or strangers can access an unlocked machine.

MacBooks also lack GPS hardware; Wi-Fi triangulation (CoreLocation) typically drifts 30–65m indoors and triggers false locks. **Home Zone Guard** solves this by fingerprinting your home router's **hardware MAC address** across all local interfaces (Wi-Fi & Ethernet), requiring zero Location Services permissions and zero stored passwords.

## Features

- **Native Apple Menu Bar UI (`MenuBarExtra`):** Built with Swift & SwiftUI (`LSUIElement`, no Dock icon) matching macOS Control Center aesthetics—live status toggle, brightness slider, circular quick-action buttons, active network readout, and a dedicated macOS `Settings…` window.
- **Fail-Closed Security:** Designed to pair with macOS **Require password after screen saver begins or display is turned off → Immediately**. Even if the app is stopped or the lid is closed at home and opened at the office, macOS guarantees the screen is locked.
- **0% Backlight-Off Idle Dimming:** Uses `DisplayServices` to dim the built-in display down to `0%` (backlight completely off) after configurable idle seconds at home—keeping the screen dark and power-efficient while macOS and desktop GUI agents remain 100% live and unblocked. Restores brightness instantaneously on any mouse/keyboard input.
- **Smart Dual Grace Periods:**
  - **Foreign router detected** (e.g., office/café Wi-Fi): locks immediately after a short grace period (default `5s`).
  - **Temporarily offline / router reboot** (`gw=none`): waits through a configurable offline grace period (default `180s`) so brief Wi-Fi drops or router reboots at home never interrupt your agents.
- **Custom Router MAC Management:** Add your current router with one click, or manually add custom router MAC addresses (and optional gateway IPs) from the Settings window or CLI. Supports multiple home routers/APs (e.g., separate Wi-Fi and Ethernet subnets).
- **Agent-Native CLI + Live IPC:** Every setting and control action is exposed via a structured `--json` CLI (`home-zone-guard`) that hot-reloads the running Menu Bar app over `DistributedNotificationCenter`—no restarts required. Includes a ready-to-use AI agent skill in [`skill/SKILL.md`](skill/SKILL.md).

## How It Works

| State | Trigger | Behavior |
| :--- | :--- | :--- |
| **HOME (Safe)** | Any registered router MAC detected in local ARP table (`en0`, `en5`, etc.) | Holds IOKit `PreventUserIdleDisplaySleep` + `PreventUserIdleSystemSleep` assertions; dims display to `homeDimBrightness` (0%–50%) after `homeIdleDimSeconds`; optional `homeLockEnabled`. |
| **AWAY (Fail-Closed)** | Foreign router MAC for `foreignGraceSeconds` (`5s`) **or** offline for `offlineGraceSeconds` (`180s`) | Releases awake assertions, restores brightness, and calls `SACLockScreenImmediate()`. Locks again after `awayIdleLockSeconds` (default `120s`) of idle while away. |
| **Sleep / Lid Close** | `NSWorkspace.willSleepNotification` | Restores brightness, releases awake assertions, and locks immediately before sleep. |

### Resource Footprint
- **Binary size:** ~155 KB native Swift (`arm64` / `x86_64`)
- **Memory:** ~14 MB physical footprint (`0` leaked pipes/FDs)
- **CPU:** `< 0.1%` idle (1s in-process HID idle check, event-driven `SCDynamicStore` + 10s network poll)
- **Disk I/O:** Config read once at startup; logs append only on state transitions (~1–2 KB/day)

## Requirements

- macOS 14.0+ (tested on macOS 26.2 Apple Silicon)
- Xcode Command Line Tools (`swiftc`)

## Quick Install

```bash
git clone https://github.com/ahmedamedfz/home-zone-guard.git
cd home-zone-guard
make install
```

Then register your current home router:

```bash
home-zone-guard router add-current
```

For maximum fail-closed security, set **System Settings → Lock Screen → Require password after screen saver begins or display is turned off → Immediately**.

### Uninstall

```bash
make uninstall
```

## Agent-Native CLI Reference

All `config`, `router`, and `control` commands update `~/.config/home-zone-guard/config.json` and hot-reload the running Menu Bar app immediately.

```bash
# Inspect live zone, detected router MAC, idle time, brightness, and full config
home-zone-guard status --json
home-zone-guard config get

# Update settings live (pass any subset of flags)
home-zone-guard config set \
  --dim-brightness 0 \
  --dim-after 180 \
  --away-lock-after 60 \
  --home-lock-enabled false \
  --home-lock-after 600 \
  --foreign-grace 5 \
  --offline-grace 180 \
  --network-poll 10 \
  --json

# Manage home router MAC addresses
home-zone-guard router list --json
home-zone-guard router add aa:bb:cc:dd:ee:ff --gateway 192.168.1.1 --json
home-zone-guard router remove aa:bb:cc:dd:ee:ff --json
home-zone-guard router add-current --json

# Live-control the running Menu Bar app
home-zone-guard control pause --json
home-zone-guard control resume --json
home-zone-guard control dim --json
home-zone-guard control restore --json
home-zone-guard control lock --json

# Test configured dim brightness for 2 seconds
home-zone-guard test-dim
```

## Configuration

Stored at `~/.config/home-zone-guard/config.json`:

```json
{
  "awayIdleLockSeconds": 120,
  "foreignGraceSeconds": 5,
  "homeDimBrightness": 0.01,
  "homeGatewayIPs": ["192.168.18.1"],
  "homeIdleDimSeconds": 180,
  "homeIdleLockSeconds": 600,
  "homeLockEnabled": false,
  "homeRouterMACs": ["aa:bb:cc:dd:ee:ff"],
  "networkPollSeconds": 10,
  "offlineGraceSeconds": 180
}
```

Logs are written to `~/Library/Logs/home-zone-guard.log`.

## AI Agent Integration

Copy [`skill/SKILL.md`](skill/SKILL.md) into your agent's skills directory (for Antigravity: `~/.gemini/config/skills/home-zone-guard/SKILL.md`) so you can manage settings in natural language—for example:

> *"Set my away lock timer to 45 seconds, dim brightness to 0%, and add router MAC aa:bb:cc:dd:ee:ff."*

## License

[MIT](LICENSE)
