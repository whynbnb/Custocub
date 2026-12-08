# Custocub feature guide

This document describes the app inventory, snapshots, Gallery, App Story, and the supporting tools. For Homebrew, see [homebrew.md](homebrew.md). For storage and performance details, see [data.md](data.md).

## App inventory

Custocub scans the standard application locations on every scan:

```text
/Applications
~/Applications
/System/Applications
/System/Library/CoreServices
/Library/Apple/System/Applications
```

- Custocub includes application paths recorded by JetBrains Toolbox, including custom locations. When **Settings → Apps → Detect Steam games** is on, games in Steam libraries are matched with their launch shortcuts and treated like normal apps: they show their bundle ID and Steam App ID, count in the inventory and totals, and use the game install folder for size. Turn the option off to skip Steam libraries and hide Steam game shortcuts. Symlinks are de-duplicated.
- Metadata comes directly from each bundle's `Info.plist`.
- Architecture is read from the Mach-O header; Custocub does not call `lipo`.
- App sizes are measured in the background, so the list appears first and fills in sizes as they become available. Steam game sizes are measured from the game install folder, including games represented by a launch shortcut. Turn off **Settings → Apps → Calculate app sizes** to stop measurement and hide Size Map and the Size column. New snapshots then omit sizes; existing snapshots keep their recorded data.
- Returning to the app triggers a scan at most once every five minutes; launching the app and explicit refresh actions scan immediately. Refreshing when returning to the app can also be turned off.

### Table columns

The app table shows **App**, **Version**, **Source**, **Platform**, **Size**, and **Updated**. System vs. third-party information is available as a filter and in the detail pane, so it is not repeated as a table column.

The table is a native SwiftUI `Table`, backed by `NSTableView`: virtualized rows, native scrollbars, draggable column widths, keyboard selection, and standard context menus.

### Search and filters

- Search matches the displayed name, the original bundle name, Bundle ID, install path, and source name.
- Filter by source, platform, and system/third-party type.
- Sort by app name, version, size, or update date.
- Favorites and collection membership are indicated in the App column.

### App names

**Settings → Apps → Name Display** controls how app names appear across the list, Gallery, detail pane, Insights, command palette, comparison, and share cards:

| Style | Example |
| --- | --- |
| Localized (default) | the name the app shows in the current UI language |
| Original | `CFBundleDisplayName` / `CFBundleName` |
| File name | the `.app` file name without the extension |

Localized names are read from `InfoPlist.loctable` and `<language>.lproj/InfoPlist.strings`. Old snapshots without stored localized names are backfilled from the installed bundle when possible.

### Detail pane

The detail pane is collapsed by default. Use the toolbar button to show or hide it. Its width is remembered separately from the window width.

The detail pane keeps the most common actions visible — **Open**, **Reveal in Finder**, **Favorite**, and **More** — with the rest in the **More** menu:

- Copy Bundle ID
- View in Gallery
- App Story
- Share card
- Add to collection

The divider supports drag-to-resize with a preview line; the new width is applied when the drag ends so the list does not reflow while dragging.

### Size Map

Open **Apps → Size Map** to see disk usage across the current app inventory. Rectangle area is proportional to measured size, and colors group apps by installation source. Hover for the app name and size, or click to select it and use the standard detail pane. Switch to **App List** to search the full inventory by name or path, including apps with zero or unknown size. The map fills in as measurements finish.

## Source detection

| Source | Rule |
| --- | --- |
| System | Path under `/System/`, `/System/Cryptexes/`, or `/Library/Apple/` |
| App Store | A receipt inside the app bundle, with Spotlight metadata as a fallback |
| App Store · iOS | An iPhone or iPad app with store evidence, such as the wrapper's `iTunesMetadata.plist` |
| Homebrew | Links into a known Caskroom or paths recorded in local Cask and package installer receipts. Name-only matches are marked as inferred. |
| Steam | A launch script pointing to a Steam app ID, or an app in a Steam library. A shortcut and a game bundle are matched by app ID, or by a unique exact normalized name when the game lacks a manifest. The game bundle is preferred; the shortcut is used only when there is no bundle. |
| JetBrains Toolbox | App paths recorded in Toolbox's `state.json`, with channel files as a fallback |
| Manual | Apps whose installation source could not be identified, including manually installed apps |

When evidence overlaps, the scanner checks it in this order: **system path → iOS store receipt or wrapper store metadata → Steam → Toolbox → macOS store receipt → Homebrew installation path → Spotlight store ID → Cask name match → manual or unidentified**. For example, an in-bundle store receipt takes priority over a Homebrew path, and a Homebrew installation path takes priority over a Spotlight inference.

Platform markers alone do not identify an installation source. Spotlight and Cask name matches are marked as inferred. A source change counts as an update only when both records have positive evidence for their respective sources.

### Developer apps

Apps whose Bundle ID starts with the fixed prefix `me.whynbnb.` can be grouped as **Developer Apps**:

- Toggle the group in **Settings → Apps → Developer Apps**.
- The sidebar entry appears only when more than two apps match.
- Real sources keep priority in counts. Only manually installed developer apps are counted in the Developer Apps row, so source totals are not double-counted. When the toggle is off, they count under Manual.
- Selecting the group still shows every app with the prefix, including apps from other sources.
- The real installation source is never overwritten; source badges and snapshots stay accurate.

### Manager nodes

The Steam client and JetBrains Toolbox client appear inside their own source categories as manager nodes:

- They carry a **Manager** badge.
- They are not counted again in that category.
- They remain counted under their real source, such as Manual or Homebrew, so source totals still add up.

## Platform and architecture

Custocub reads the main executable's Mach-O header and reports:

- `arm64` — Apple silicon
- `x86_64` — Intel
- Universal — `arm64` + `x86_64`
- iOS — iPhone / iPad apps
- Unknown — scripts or bundles without a regular executable

Each record also includes Bundle ID, version, build number, minimum macOS version, install time, update time, allocated disk size, executable path, and source.

## Snapshots

- Save the current inventory as an immutable snapshot with **⌘S**.
- Rename snapshots and add notes without rewriting other snapshots.
- Import and export individual snapshots as JSON. Imports skip duplicate snapshot IDs and remain available for manual comparison. The sidebar uses the latest local snapshot as its baseline.
- Delete snapshots from the snapshot list.
- Snapshots store apps, size, install/update time, Bundle ID, version, architecture, source, and a 192 px PNG icon.
- App snapshots also include the current Homebrew cask list, when Homebrew is available. Older snapshots without that field still load.

Snapshots are the source of truth. The derived cache used by the UI can be deleted at any time and will be rebuilt.

### Comparison

Select two snapshots to compare:

- Added, removed, and updated apps.
- Field-level changes for each app.
- A **Current State** target, so you can compare a snapshot with the live scan without saving first.
- A **Homebrew Cask** tab when app snapshots contain cask data. An incomplete inventory cannot be compared as an empty list.
- A visual comparison strip with old and new icons side by side.
- Markdown export of the comparison report.

### Snapshot pages

The sidebar includes **All Snapshots**. Select a snapshot to browse its app list and see the details that were recorded at that moment. The app detail pane explains that the data is historical and does not represent what is installed now.

## Inventory reports

Use **More → Export Report** in the toolbar to export the current scan or the selected snapshot:

| Format | Description |
| --- | --- |
| HTML | A single self-contained page with summary cards, source breakdown, and a print-friendly table |
| PDF | A paginated A4 report with the same summary and table |
| CSV | UTF-8 with BOM, including Bundle ID, build, architecture, raw size, update time, and install path |

All three formats indicate whether the planned scan completed, how many locations could not be read, or whether an older snapshot did not record scan coverage. In CSV this appears in the **Scan Coverage** column.

The source breakdown follows the **Show Developer Apps** setting: manually installed developer apps appear under Developer Apps when enabled, and under Manual when disabled.

## Gallery

The Gallery is an icon-grid view of the software collection:

- Installed apps come from the latest scan.
- Uninstalled apps come from historical snapshots, so their icon and last-known metadata remain visible after the bundle is deleted.
- The timeline at the top switches between **Today** and any saved snapshot.
- Multi-select filters cover status, source, platform, and system/third-party type.
- Summary chips for Installed, Uninstalled, System, and Third-party also act as filters.
- Keyboard navigation: arrow keys move focus, Return opens an installed app, and Space selects it and shows details.
- A clock badge on a card opens its icon history.

## Favorites and collections

- Star apps from the detail pane, a context menu, or the command palette.
- Create custom collections and add apps from any context menu.
- Collections can include installed and uninstalled apps.
- Favorites and collections identify apps by install path, so two variants with the same Bundle ID — for example a stable and an RC build — stay independent.
- Legacy Bundle ID-based favorites and collections are migrated automatically.
- Rename or delete collections from the sidebar context menu.

## Insights

**Insights** is a read-only dashboard built from the current scan and saved snapshots:

- App count and total size over time
- Source and platform distribution
- Largest installed apps
- Oldest installed apps
- Snapshot count and apps with icon changes

## App Story

Open **App Story** from the detail pane's **More** menu, the app table context menu, or a Gallery card. It combines current metadata with a retrospective built from saved snapshots:

- First and last appearance, snapshot coverage, and current state
- Version timeline with build, source, size, snapshot name, and date
- Snapshot icon history with version and build for each icon change
- Source changes over time
- **App Info**: version, build, Bundle ID, size, source, platform, architecture, minimum system, install/update times, last scan, install path, and executable path

## Icon history

Icon history is derived entirely from saved snapshots:

- Every snapshot stores each app's icon.
- Consecutive snapshots with the same icon are collapsed; only the snapshots where the icon actually changes are listed.
- If an icon changes and later reverts, both changes appear.
- Open the full timeline from the clock badge on a Gallery card, from the Gallery context menu, or from App Story.
- The detail pane no longer carries a separate icon strip; App Story is the single place for app history and icon changes.

There is no separate scan-time icon log. Save snapshots when you want to keep a richer icon history.

## Command palette

Press **⌘K** to search and act without leaving the keyboard:

- Search installed and uninstalled apps by name, Bundle ID, or path.
- Jump to any saved snapshot.
- Run actions: rescan, save snapshot, open Homebrew, open Gallery, open Favorites, or open Presentation Mode.
- Arrow keys choose, Return runs, Esc closes.
- Choosing an app switches to the right list, selects the row, and scrolls it into view.

## Presentation mode

Open Presentation Mode from the Gallery, Favorites, or a collection, or press **⇧⌘P**:

- A dedicated dark icon wall.
- Controls auto-hide after a few seconds and reappear when the mouse moves.
- Switch between Today and saved snapshots without leaving the presentation.
- Enter full screen for screenshots, recordings, or display.
- Esc or the close button returns to the main window.

## Share cards

Export a 1200 × 760 PNG card for any app from the detail pane's **More** menu, App Story, or the app context menu. The card contains the icon, name, Bundle ID, version, size, source/platform/type, first and last appearance, snapshot coverage, and icon history.

## SwiftLens integration

If [SwiftLens](https://github.com/whynbnb/SwiftLens) is installed (`me.whynbnb.SwiftLens`), the app context menu adds **Open with SwiftLens** for installed bundles. Custocub hands the `.app` to SwiftLens through LaunchServices' open-file mechanism, which also gives the sandboxed receiver access to the bundle.

SwiftLens must handle opened files (`application(_:open:)`) to load them in its window; its command-line summary mode is separate.

## Settings

Settings is a standard separate window, opened with **⌘,**, with five tabs:

| Tab | Contents |
| --- | --- |
| General | Language, appearance, rounded icon clipping |
| Apps | Auto-scan, refresh on activation, size calculation, Steam game detection, name display, Developer Apps, scan directories |
| Homebrew | Enable Homebrew, Latest Additions (off by default, requires Git), status, upgrade policy, proxy, Git proxy inspection |
| Data | Clear icon/size caches, clear Explore catalog, snapshot folders |
| About | Version, links, acknowledgements |
