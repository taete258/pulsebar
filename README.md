<p align="center">
  <img src="docs/images/app-icon.png" width="112" alt="PulseBar Icon" />
</p>

<h1 align="center">PulseBar</h1>

<p align="center">
  Low-footprint unified macOS Menu Bar system monitor built with <strong>Swift 6 + AppKit + lightweight SwiftUI + Darwin/Mach/IOKit C APIs</strong> (0 external dependencies).
</p>

<p align="center">
  <img src="docs/images/menubar-pills.png" width="520" alt="PulseBar Unified Menu Bar Pills" />
</p>

## Screenshots

| Menu Bar & Layout Settings | General & Security |
| --- | --- |
| <img src="docs/images/settings-layout.png" alt="PulseBar Settings — Menu Bar & Layout" /> | <img src="docs/images/settings-security.png" alt="PulseBar Settings — General & Security" /> |

## Features
- **Single Tight Menu Bar Slot → Unified Overview & Quick Controls**:
  - Bento Grid & Compact List popovers with in-popover drill-downs (`CPU`, `GPU`, `RAM`, `Net`, `Disk`, `Power`, optional `AI`) + Full Dashboard (`⌘E`) + Widget Customizer + Settings (`⌘,`)
  - Independently clickable menu bar controls inside one tightly packed status item: **Wi-Fi** (toggle, nearby scan, Keychain Copy Password with 30s auto-clear), **Language** (instant Carbon input source switcher), **Battery** (proportional vector icon, charging/plugged status, **Auto / High / Saver** mode with **Touch ID**), and **Date & Time** (EventKit mini calendar + native macOS Notification Center trigger)
  - Customizable **Visual Themes** (`Icons (A)`, `Pills (C)`, `Classic`), fixed-width anti-jitter slots, adjustable **Font Size**, gap spacing, separator, and **Drag & Drop Item Order**
- **Power & Optional Electricity Cost**: Live **Current Use (W)** and **Current Charge (+/-W)**, plus optional electricity cost tracking (`฿ THB` / `$ USD` / `€ EUR` per kWh) with hourly or daily refresh and sleep-gap protection
- **Optional Local-First AI Stats**: Disabled by default; supports **Claude Code CLI** (token counts from `~/.claude/projects/**/*.jsonl`, plan quota from `claude -p /usage`), **AGY CLI** (`agy usage --json` + local fallback), and **Ollama Local** (strictly loopback `127.0.0.1`)
- **Low Resource Footprint**:
  - ~3.0 MB `.app` bundle (~1.6 MB binary) with `-Osize` and dead-code stripping
  - Zero-retention popover & window teardown (`contentViewController = nil` on close) and `AppIconCache` purge when idle
  - Visibility-gated collectors, idle throttling, and automatic pause on sleep

## Build & Package

```bash
# Run tests
swift test

# Build release PulseBar.app (Hardened Runtime ad-hoc signed)
zsh scripts/build_app.sh

# Build compressed DMG installer
zsh scripts/build_dmg.sh
```

To install into `/Applications`, download `PulseBar-1.1.0-arm64.dmg` from [Releases](https://github.com/taete258/pulsebar/releases/latest) and drag **PulseBar.app** to **Applications**.

## Touch ID for macOS Power Mode (Optional)
Switching `pmset` system power mode (`Auto` / `High` / `Saver`) requires root privileges. On first setup, PulseBar installs a strictly scoped sudoers rule at `/etc/sudoers.d/pulsebar-pmset` (`root:wheel`, `0440`, validated with `visudo -cf`, **no wildcards and no shell**) allowing only `/usr/bin/pmset -a <powermode|lowpowermode> <0|1|2>`. Subsequent switches are gated by **Touch ID (`LAContext`)** inside PulseBar.
