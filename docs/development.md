# Development guide

## Requirements

- macOS 15 or later
- Xcode with Swift 6 and the macOS 15 SDK
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) if you edit `project.yml`
- Homebrew 7.0+ only if you want to test the Homebrew features

## Build

Open the generated project:

```bash
open Custocub.xcodeproj
```

Select the `Custocub` scheme and run.

Command-line build:

```bash
xcodebuild -project Custocub.xcodeproj \
  -scheme Custocub \
  -configuration Debug \
  -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO build
```

After editing `project.yml`, regenerate the project:

```bash
xcodegen generate
```

## Regression checks

Run `bash Tests/run.sh` on macOS with Xcode. The checks use temporary snapshots and a local subprocess fixture; they do not require Homebrew. GitHub Actions also builds the app for arm64 and x86_64.

## Versioning

Version numbers live in `project.yml`:

```yaml
MARKETING_VERSION: "1.8"
CURRENT_PROJECT_VERSION: "9"
```

- `MARKETING_VERSION` is the user-facing version.
- `CURRENT_PROJECT_VERSION` is the build number.
- Bundle identifier: `me.whynbnb.Custocub`
- The app targets macOS 15 with Swift 6 strict concurrency.

## App icon

The icon is drawn entirely in code. To regenerate every macOS icon size:

```bash
swift Tools/GenerateAppIcon.swift
```

This writes the full AppIcon set into `Custocub/Resources/Assets.xcassets/AppIcon.appiconset`. The artwork is placed inside the standard macOS rounded-square shape with transparent margins and a soft shadow, so it renders consistently in the Dock, Finder, and inside the app.

## Project structure

```text
Custocub/
├─ App/
│  ├─ CustocubApp.swift           # App entry point, menu commands, quit handling
│  ├─ CustocubStore.swift         # Scan, snapshots, gallery, selection, search
│  ├─ BrewStore.swift             # Homebrew inventory, snapshots, catalog, commands
│  ├─ AppPreferences.swift        # Constants, language, appearance, name style
│  ├─ BrewProxySettings.swift     # Homebrew proxy configuration
│  ├─ Localization.swift          # Runtime English/Chinese switching
│  ├─ TerminationCoordinator.swift# In-flight save coordination
│  └─ WorkspaceLayout.swift       # Sidebar/window/detail-pane layout memory
├─ Models/
│  ├─ AppSource.swift             # Source and platform enums
│  ├─ AppRecord.swift             # App record, localized names, sort keys
│  ├─ AppSnapshot.swift           # App snapshot and cask list
│  ├─ AppChange.swift             # Snapshot comparison and Markdown report
│  ├─ GalleryItem.swift           # Gallery item model
│  ├─ AppCollection.swift         # Favorites and collections
│  ├─ AppIconHistory.swift        # Snapshot-derived icon history entry
│  ├─ AppStory.swift              # Per-app retrospective
│  ├─ BrewPackage.swift           # Formula/cask record, tags, cask snapshot entry
│  ├─ BrewVersion.swift           # Homebrew version parsing and minimum check
│  ├─ BrewCatalog.swift           # Explore entries, download stats, query
│  ├─ BrewSnapshot.swift          # Homebrew snapshot and Brewfile builder
│  └─ BrewUpgradePolicy.swift     # Standard / non-greedy / greedy
├─ Services/
│  ├─ AppScanner.swift            # Directory discovery, Info.plist, source detection
│  ├─ AppNameLocalizer.swift      # InfoPlist.loctable / InfoPlist.strings names
│  ├─ HomebrewIndex.swift         # Caskroom index
│  ├─ SteamDetector.swift         # Steam shortcuts and libraries
│  ├─ JetBrainsToolboxIndex.swift # Toolbox install locations
│  ├─ MachOReader.swift           # Mach-O architecture parsing
│  ├─ DirectorySize.swift         # App size measurement
│  ├─ SizeCache.swift             # Persistent size cache
│  ├─ IconProvider.swift          # Icon loading, prefetching, 192px PNGs
│  ├─ SnapshotRepository.swift    # Snapshot persistence and derived cache
│  ├─ SnapshotIconStore.swift     # Snapshot icon sidecars and fingerprints
│  ├─ InventoryReport.swift       # HTML, PDF, and CSV reports
│  ├─ ChildProcessRegistry.swift  # Terminates child processes on quit
│  ├─ SwiftLensIntegration.swift  # SwiftLens detection and open-file handoff
│  ├─ BrewService.swift           # brew discovery, streaming, JSON inventory
│  ├─ BrewSnapshotRepository.swift# Homebrew snapshot persistence
│  ├─ BrewCleanupService.swift    # Cleanup analysis
│  ├─ BrewHealthService.swift     # brew config / doctor parsing
│  ├─ BrewServicesService.swift   # brew services parsing
│  ├─ BrewCatalogService.swift    # Explore download, cache, decoding
│  └─ GitProxyService.swift       # Read-only Git proxy inspection
├─ Views/
│  ├─ ContentView.swift
│  ├─ SidebarView.swift
│  ├─ AppListView.swift
│  ├─ GalleryView.swift
│  ├─ AppDetailView.swift
│  ├─ ComparisonView.swift
│  ├─ SettingsView.swift
│  ├─ AppStoryView.swift          # App Story sheet
│  ├─ AppShareCard.swift          # 1200×760 PNG share card
│  ├─ IconHistoryView.swift       # Snapshot icon history sheet and list
│  ├─ InsightsView.swift          # Read-only collection insights
│  ├─ CommandPaletteView.swift    # ⌘K command palette
│  ├─ GalleryPresentationView.swift # Presentation window
│  ├─ HomebrewView.swift          # Homebrew shell and Packages
│  ├─ BrewSnapshotListView.swift  # Homebrew snapshots and Brewfile export
│  ├─ BrewComparisonView.swift    # Homebrew snapshot comparison
│  ├─ BrewPackageDetailView.swift # Formula/cask detail and commands
│  ├─ BrewConsoleView.swift       # Live command log
│  ├─ BrewCleanupView.swift       # Cleanup analysis and actions
│  ├─ BrewHealthView.swift        # Configuration & diagnostics
│  ├─ BrewServicesView.swift      # Background services
│  ├─ BrewExploreView.swift       # Full catalog browse and search
│  ├─ BrewUpgradeView.swift       # Outdated list and upgrades
│  ├─ BrewCatalogDetailView.swift # Catalog entry detail
│  ├─ Components.swift
│  └─ FileActions.swift
└─ Resources/
   ├─ Assets.xcassets
   ├─ en.lproj/Localizable.strings
   └─ zh-Hans.lproj/Localizable.strings
```

## Localization

- Every user-facing string goes through `L.t(...)` or `LocalizedStringKey`.
- Add each key to both `Resources/en.lproj/Localizable.strings` and `Resources/zh-Hans.lproj/Localizable.strings`. The two files should have identical key sets.
- Language switching is instant: `LocalizationBundle` swaps the active language and the views re-render without a restart.
- App names are separate from UI strings. `AppNameLocalizer` reads `InfoPlist.loctable` and `<language>.lproj/InfoPlist.strings`; the display style is stored in `appNameStyle`.

## Snapshot data

- `Snapshots/<UUID>.json` is the immutable source of truth. Do not rewrite or migrate it in place.
- `SnapshotCache` is a disposable derived cache. If its format changes, bump `SnapshotRepository.cacheVersion` so existing caches are rebuilt.
- Snapshot icons are written as sidecar PNGs under `SnapshotCache/Icons`.
- Keep the 192 px snapshot icon size; lowering it degrades Gallery and share cards.
- All writes use atomic file writes.

## Design conventions

- Keep the app list as a native SwiftUI `Table`. Do not replace it with a custom grid.
- Snapshots remain immutable; derived data is the only thing that may be discarded.
- Settings is a separate standard window, opened with **⌘,**.
- Entering a list page does not auto-select the first row; sidebar selection keeps the highlight.
- The sidebar order is **App**, **Homebrew**, **Sources**, **Collections**.
- The detail pane stays collapsed by default and remembers its width.
- All child processes must be registered with `ChildProcessRegistry` so quit leaves no background commands running.
- Prefer system appearance and the global accent color over hard-coded colors.
