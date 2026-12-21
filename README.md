<p align="center">
  <img src="docs/logo.png" width="128" alt="DeskRings logo">
</p>

<h1 align="center">DeskRings</h1>

<p align="center">CPU, RAM and GPU load as three rings drawn straight on your macOS desktop.</p>

<p align="center">
  <img src="docs/rings.png" width="760" alt="DeskRings with the RAM process list open, annotated">
</p>

No widget box, no background: just the rings and their numbers, sitting on the wallpaper of every Space. They stay below app windows, so you see them whenever the desktop is uncovered and they never get in the way.

## What it does

- **Three rings**: CPU, RAM, GPU, the percentage inside, the label under it, refreshed every 1.5 s.
- **Colour tells the load**: grey normally, yellow above 80 %, red from 95 %. Each colour can be changed: presets plus hue, saturation and brightness strips, behind a "Change colour" button.
- **Click a ring** to see what is behind it: the ten heaviest processes with their share of CPU, memory or GPU, updated live. In a row the list opens under the ring, its left edge on the ring's; in a column it opens beside the ring, so it never covers the others.
- **Quit a process from the list**: hover a row and click the red ×. Hold Option to force quit a stuck process.
- **Move them**: hold **Command** and drag. Without Command, clicks next to the rings go to the desktop as usual.
- **Settings** (Command + right-click → Settings, or open the app again): a Sizes tab (ring, percentage and label size, ring thickness, row or column, language, open at login) and a Colours tab.

<p align="center">
  <img src="docs/settings.png" width="720" alt="Settings: sizes and colours">
</p>

## Where the numbers come from

| Ring | Source |
|---|---|
| CPU | `host_processor_info`: share of non-idle time across all cores since the last update |
| RAM | `host_statistics64`: app memory + wired + compressed, as Activity Monitor counts "Memory Used" |
| GPU | IOKit `IOAccelerator` → `PerformanceStatistics` → `Device Utilization %` |

Per-process lists use `proc_pid_rusage` (CPU time and memory footprint) and the per-client GPU time the graphics driver publishes in the IO registry. Processes that belong to other users (root daemons, WindowServer) can't be read or quit without admin rights, so they are missing from the CPU and memory lists.

Nothing is sent anywhere. The app reads system counters and draws them.

## Requirements

- macOS 26 or later on Apple silicon (the popup and settings use the native Liquid Glass API)
- Xcode Command Line Tools to build: `xcode-select --install`

## Install

```bash
git clone https://github.com/gixp/deskrings.git
cd deskrings
./install.sh
```

`install.sh` builds the app into `~/Applications/DeskRings.app`, adds a LaunchAgent so it starts at login, and starts it. `./uninstall.sh` removes everything.

A prebuilt zip is on the [Releases](https://github.com/gixp/deskrings/releases) page. It is signed ad hoc and not notarized: on first launch right-click the app and choose **Open**, or run `xattr -dr com.apple.quarantine DeskRings.app`.

## Development

```bash
./build.sh                                 # build into ~/Applications
./build/DeskRings --print --procs          # print the totals and the top processes once
DR_DEMO=1 ./build/DeskRings --popup 0      # fake numbers, open the CPU list (for screenshots)
```

The icon is `docs/icon-1024.png`; `Resources/AppIcon.icns` is made from it with `iconutil`.

## На русском

Три кольца нагрузки CPU, RAM и GPU прямо на рабочем столе macOS, без фона, на каждом рабочем столе и под окнами приложений. Серый цвет при обычной нагрузке, жёлтый выше 80 %, красный от 95 %, цвета меняются в настройках. Клик по кольцу показывает самые тяжёлые процессы, при наведении на строку появляется крестик, чтобы завершить процесс. Двигать: зажать Command и тащить. Установка: `./install.sh`.

See also [Claude Glance](https://github.com/gixp/claude-glance): progress rings for Claude Code chats.

License: MIT.
