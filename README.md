# Pulse

A small macOS menu bar monitor: CPU load per core, CPU temperature, memory, the five heaviest apps, and a switch that keeps the Mac awake.

[![Release](https://img.shields.io/github/v/release/vbcherepanov/pulse)](https://github.com/vbcherepanov/pulse/releases/latest)
[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black.svg)](#requirements)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Donate with PayPal](https://img.shields.io/badge/donate-PayPal-0070ba.svg)](https://www.paypal.com/paypalme/vbcherepanov)
[![GitHub Sponsors](https://img.shields.io/badge/sponsor-GitHub-ea4aaa.svg)](https://github.com/sponsors/vbcherepanov)

[Download](https://github.com/vbcherepanov/pulse/releases/latest) · [Changelog](CHANGELOG.md) · [Donate](#support-the-project)

<p align="center">
  <img src="docs/panel.png" alt="Pulse panel: CPU load and temperature, load per core, memory, top five apps, keep awake switch" width="400">
</p>

## The problem

When a Mac gets hot or slow, the question is always the same: what is eating it right now? Activity Monitor answers it, but it is a full window with hundreds of rows, and helper processes of one browser are spread across the list. The other common need sits in a different app: stop the Mac from sleeping while a long build, a download or a model run finishes.

Pulse puts both into the menu bar. The total CPU load is always visible next to the clock. Move the pointer over it and a panel shows which cores are busy, how much memory is used and which apps are responsible. No window to open, no click needed.

## What it does

- **CPU in the menu bar.** Total load in percent, refreshed every 3 seconds.
- **Per-core bars.** One bar per core, user time in green and system time in red.
- **CPU temperature.** The hottest CPU core, next to the load in the panel. A checkbox, "Temperature in menu bar", also puts it next to the percent value in the menu bar. Celsius or Fahrenheit follows System Settings.
- **Memory.** Used and total, counted the same way as "Memory Used" in Activity Monitor (app memory, wired and compressed), plus swap.
- **Load average, uptime, process count.**
- **Top five apps by CPU or by memory.** Helper processes are folded into the app they belong to: nineteen Chrome processes show as one row, `Google Chrome ×19`.
- **Keep Awake.** 30 minutes, 1, 2, 4 or 8 hours, or until turned off. Stops system sleep and display sleep on idle. A checkbox, "Let the display sleep", keeps the Mac awake but lets the screen turn off. The menu bar icon turns into a cup while it is on. A timed mode survives quitting and reopening the app.
- **Opens on hover.** The panel appears when the pointer is over the menu bar item and goes away when it leaves. Click the item or the pin button to keep it open.
- **Launch at login.** A checkbox in the panel.

## What it does not do

- No fan control. Pulse only reads; the fans stay under the control of macOS.
- No GPU, fan speed, battery, disk or network readings.
- No history and no graphs over time: the panel shows the current state only.
- No way to quit or kill a process from the panel.
- No settings window, themes or custom refresh intervals.
- No automatic updates. A new version is a new download from the Releases page.
- Not in the Mac App Store.

## Privacy

Pulse makes no network connections. There is no telemetry, no analytics and no account. It reads CPU and memory counters and the CPU temperature sensors from the system and, for processes of other users, the output of the system `ps` tool. It stores a few small values in its own preferences: the keep-awake choice and its deadline, the menu bar position, whether the temperature goes into the menu bar, and whether launch at login has been set up.

## Install

1. Download `Pulse-<version>.dmg` from the [latest release](https://github.com/vbcherepanov/pulse/releases/latest).
2. Open it and drag Pulse to Applications.
3. Start Pulse. The percent value appears in the menu bar near the clock.

The app is signed with a Developer ID and notarized by Apple, so it opens without a Gatekeeper warning.

On first start Pulse adds itself to login items. Untick "Launch at login" in the panel to turn that off; the choice is remembered.

To remove it, quit Pulse from the panel and delete it from Applications.

## Requirements

- macOS 14 Sonoma or later.
- Apple silicon or Intel. The build is universal; it has been tested on Apple silicon only (the temperature on an M2 Max).

## How it works

- Per-core load comes from `host_processor_info`, memory from `host_statistics64`, swap from `vm.swapusage`.
- CPU of your own processes is measured from the growth of their CPU time between two readings (`proc_pid_rusage`). macOS does not give these numbers for processes of other users, so those come from `ps`.
- The temperature comes from the System Management Controller (`AppleSMC`), read-only and without administrator rights. Apple does not document the sensor names and they differ between chip generations: M1 to M6 are listed in the code, other Apple chips and Intel fall back to a rule on the sensor name. The value shown is the hottest core. Sensors of cores that macOS has powered down report nothing for a few seconds; the last reading is kept for up to 15 seconds meanwhile. On a Mac that gives no reading, the temperature is simply not shown.
- While the panel is closed, only the per-core counters and the temperature are read, every 3 seconds. The process list is read only while the panel is open, every 1.5 seconds.
- Keep Awake holds two power assertions (`PreventUserIdleSystemSleep` and `PreventUserIdleDisplaySleep`). With "Let the display sleep" on, it holds only the first. macOS drops them by itself if the app quits. They show up in `pmset -g assertions` as "Pulse keep awake".
- The panel opens on hover by watching pointer movement. This needs no Accessibility permission and no Screen Recording permission.

One measurement on an M-series Mac with the panel closed: 0.3% of one core and about 70 MB of memory.

## Build from source

Needs Xcode 15 or later. There are no third-party dependencies.

```bash
git clone https://github.com/vbcherepanov/pulse.git
cd pulse
swift test
scripts/build-app.sh            # build/Pulse.app, signed with your Developer ID
scripts/build-app.sh install    # also copies it to /Applications and starts it
```

`SIGN_IDENTITY` selects the signing identity. For a local build without a Developer ID use ad-hoc signing:

```bash
SIGN_IDENTITY=- scripts/build-app.sh
```

A notarized disk image for a release is made by `scripts/release.sh`:

```bash
NOTARY_PROFILE=<profile> scripts/release.sh   # dist/Pulse-<version>.dmg
```

`<profile>` is a keychain profile created with `xcrun notarytool store-credentials`.

## Project layout

- `Sources/PulseCore`: samplers, grouping of processes into apps, keep-awake state, formatting. No UI, covered by tests.
- `Sources/Pulse`: the menu bar item, the panel (SwiftUI) and the power assertions.
- `Tests/PulseCoreTests`: 34 tests, four of them read the real machine.

## Support the project

Pulse is free and open source, with no ads and no subscription. If it is useful to you, support its development with any amount:

- [PayPal](https://www.paypal.com/paypalme/vbcherepanov): a one-time donation.
- [GitHub Sponsors](https://github.com/sponsors/vbcherepanov): monthly or one-time, needs a GitHub account.

Bug reports and ideas are welcome in [Issues](https://github.com/vbcherepanov/pulse/issues).

## License

MIT. See [LICENSE](LICENSE). Copyright 2026 Vitalii Cherepanov.
