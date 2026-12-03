<p align="center">
  <img src="docs/icon.png" width="120" alt="Custocub app icon">
</p>

<h1 align="center">Custocub</h1>

<p align="center">
  A native macOS app inventory and snapshot manager.
</p>

<p align="center">
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <img alt="Platform" src="https://img.shields.io/badge/Platform-macOS%2015%2B-blue?style=flat-square">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-6-orange?style=flat-square">
  <img alt="Homebrew" src="https://img.shields.io/badge/Homebrew-7.0%2B-yellow?style=flat-square">
  <img alt="License" src="https://img.shields.io/badge/License-MIT-lightgrey?style=flat-square">
</p>

> Vibe coded with DeepSeek V4.1 Flash / OpenCode.

**Custocub = custos (Latin: guardian, keeper) + cubby (a small storage compartment).**

Custocub gives you a clear view of every app on your Mac: where it came from, which architecture it runs on, how large it is, and what changed over time. It combines a fast native inventory, historical snapshots, a visual gallery, and optional Homebrew management.

- **Version:** 1.5 (Build 5)
- **Bundle ID:** `me.whynbnb.Custocub`
- **Platform:** macOS 15+
- **UI language:** English / Simplified Chinese (instant switch, follows the system by default)
- **License:** MIT

## Screenshots

<table>
  <tr>
    <td width="50%" align="center">
      <img src="docs/screenshots/app-list-en.png" width="100%" alt="Installed apps"><br>
      <sub>Installed apps</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/screenshots/gallery-en.png" width="100%" alt="Gallery"><br>
      <sub>Gallery</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="docs/screenshots/insights-en.png" width="100%" alt="Insights"><br>
      <sub>Insights</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/screenshots/homebrew-en.png" width="100%" alt="Homebrew"><br>
      <sub>Homebrew packages</sub>
    </td>
  </tr>
</table>

## Highlights

- **Fast, accurate inventory** — native table, background size calculation, and source detection for System, App Store, App Store · iOS, Homebrew, Steam, JetBrains Toolbox, and manual installs.
- **Snapshots and comparison** — immutable app snapshots, visual and field-level comparison, JSON import/export, and Markdown reports.
- **Inventory reports** — self-contained HTML, paginated PDF, or CSV from the current scan or any saved snapshot.
- **Gallery** — icon wall for installed and uninstalled apps, with a snapshot timeline, multi-select filters, and presentation mode.
- **App Story** — per-app retrospective with first/last appearance, version timeline, source changes, icon history, and current app details.
- **Favorites and collections** — curate installed and uninstalled apps; multiple variants with the same Bundle ID stay independent.
- **Insights, ⌘K palette, share cards** — read-only charts, keyboard-driven navigation, and 1200 × 760 PNG cards.
- **Optional Homebrew management** — packages, catalog exploration, third-party taps, upgrades, services, cleanup, diagnostics, proxy support, command log, and independent Homebrew snapshots.
- **Native macOS experience** — virtualized table, resizable columns, remembered layout, light/dark appearance, and instant English/Chinese switching.
- **Localized app names** — show the name the app uses in your language, the original bundle name, or the file name.

## Quick start

Requirements: macOS 15+, Xcode with Swift 6, and optionally Homebrew 7.0+ for the Homebrew screens.

Open the project and run the `Custocub` scheme:

```bash
open Custocub.xcodeproj
```

Command-line build:

```bash
xcodebuild -project Custocub.xcodeproj \
  -scheme Custocub \
  -configuration Debug \
  -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO build
```

Regenerate the project after editing `project.yml`:

```bash
xcodegen generate
```

## Documentation

| Document | Contents |
| --- | --- |
| [Feature guide](docs/features.md) | Inventory, sources, snapshots, reports, Gallery, App Story, icon history, palette, presentation, share cards |
| [Homebrew guide](docs/homebrew.md) | Packages, Explore, taps, latest additions, upgrades, services, cleanup, diagnostics, proxy, command log, snapshots |
| [Data, performance & privacy](docs/data.md) | Storage paths, snapshot cache, size/icon caches, performance, quitting, backups |
| [Development guide](docs/development.md) | Build, project structure, localization, snapshot format, design conventions |

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘R` | Rescan applications |
| `⌘S` | Save the current snapshot |
| `⇧⌘O` | Import snapshots |
| `⇧⌘E` | Export the selected snapshot |
| `⇧⌘B` | Open the Homebrew screen |
| `⇧⌘S` | Save a Homebrew snapshot |
| `⌘K` | Open the command palette |
| `⇧⌘P` | Open Presentation Mode (Gallery, Favorites, or a collection) |
| `⌘,` | Open Settings |

## License

Custocub is released under the [MIT License](LICENSE).

Copyright © 2026 0x574859.

## Acknowledgements

Thanks to the large language model companies, to DeepSeek, and to the various community API relay sites. Without tokens, I could not have run the many tests needed to build this app (even though it did take a few months).

Finally, thanks to Homebrew, the best package manager on macOS.
