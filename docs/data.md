# Data, performance, and privacy

Custocub keeps its own data under `~/Library/Application Support/Custocub`. It is not sandboxed, but it only reads application directories and writes its own Application Support files.

## Data locations

| Path | Contents |
| --- | --- |
| `Snapshots/<UUID>.json` | App snapshots — the immutable source of truth |
| `Snapshots/Metadata/<UUID>.json` | Snapshot names and notes edited after capture |
| `BrewSnapshots/<UUID>.json` | Homebrew formula + cask snapshots |
| `BrewSnapshots/Metadata/<UUID>.json` | Edited Homebrew snapshot names and notes |
| `collections.json` | Favorites and custom collections |
| `size-cache.json` | Cached app sizes |
| `SnapshotCache/` | Derived snapshot cache (rebuildable) |
| `SnapshotCache/Icons/` | Sidecar PNGs for snapshot icons |
| `BrewCatalog/` | Explore catalog, download counts, the local first-seen index, and the Tap discovery cache |

All JSON writes are atomic. A crash or a forced quit does not leave a half-written snapshot in place.

## Snapshots and the derived cache

- Renaming a snapshot or editing its note only writes a small metadata file. JSON export includes the current name and note together with the original app records and icons.
- The original snapshot JSON keeps the full icon data, so it is portable and self-contained.
- On startup Custocub reads a lightweight derived copy in `SnapshotCache`. It strips the PNG payload, stores only the icon fingerprint and a sidecar location, and loads icon pixels when a card, comparison, App Story, or share card needs them.
- The cache is disposable. Deleting `SnapshotCache` only triggers a rebuild on the next launch.
- The cache format is versioned. Upgrading Custocub may rebuild the cache once; later launches reuse it.
- The snapshot browser lists unreadable files without blocking other snapshots. A cache write failure falls back to the full snapshot data for that session.

The 192 px snapshot icon resolution is intentional and should not be reduced.

## Caches

**Size cache** (`size-cache.json`)

- Entries are invalidated when an app's update or install date changes.
- Entries expire after 7 days.
- Unchanged apps are not re-walked on every scan.
- Turning off **Settings → Apps → Calculate app sizes** stops background measurement and leaves the cache untouched. Turning it back on resumes measuring only missing entries.
- **Settings → Data → Clear Size Cache & Recalculate** forces a full re-measure.
- Sizes are measured in the background with limited concurrency. Completed results are grouped before updating the table, so a slow app does not hold up an entire batch.
- A linked `.app` or linked `Contents` directory is measured at its real location. Other symlinks inside the bundle are skipped to avoid cycles, unrelated files, and double-counting.
- If an app's size cannot be fully measured, it remains unknown and is excluded from measured totals. Size trends omit scans and snapshots with unknown app sizes or reported scan failures.
- Size caches from before complete measurements were required are rebuilt automatically. Existing snapshots keep their recorded sizes.

**Icon cache**

- Icons are loaded asynchronously as rows appear.
- Memory keeps 256 px thumbnails with a 48 MB cost cap instead of full-resolution images.
- Snapshot and disk icons are rendered at 192 px.
- **Settings → Data → Clear Icon Cache** clears memory and the snapshot icon memory cache.

**Explore catalog cache** (`BrewCatalog/`)

- Catalog entries expire after 1 day.
- Download counts expire after 1 hour.
- The Tap discovery list is derived from the 30-day download counts and expires after 1 day.
- Once cached, browsing Explore does not make a network request.

**Homebrew Git history** (`~/Library/Caches/Custocub/BrewHistory`)

- Created on demand when reading the 7-day, 30-day, or 60-day latest-additions range.
- Uses existing Homebrew tap checkouts when present; otherwise keeps blob-less shallow clones.
- About 130 MB on the first read; later reads only fetch updates.
- Safe to delete. Removing it only makes the next Git read download the history again.

## Performance notes

- **Native table** — the app list uses SwiftUI `Table` / `NSTableView` virtualization, native scrollbars, resizable columns, and system selection behavior.
- **Lazy snapshot payloads** — snapshot JSON stays on disk; only lightweight metadata is kept in memory.
- **Sidecar icons** — a snapshot icon is decoded only when it is actually displayed.
- **Background size enrichment** — the list appears before sizes finish; size updates are batched.
- **Search debounce** — typing waits 160 ms before applying the query.
- **Table regeneration for large changes** — when a search or filter change would insert or remove many rows, the table is rebuilt with animations disabled instead of diffing hundreds of rows. This keeps clearing a search fast.
- **No-op scan guard** — returning to the app scans at most once every five minutes; launch and explicit refresh actions are not throttled. **Hold ⌥ while clicking Rescan** to force a full refresh; the button turns orange and every icon is re-measured, along with sizes when size calculation is on.
- **Shared window memory** — the main window width and left sidebar width are global, so switching between the app inventory and Homebrew does not resize the window. The right detail-pane width is still remembered separately for apps and Homebrew.

## Quitting

macOS does not automatically terminate child processes when a parent app exits. Custocub registers every `Process` it starts — `brew`, `git`, `pkgutil`, and helpers — and terminates them on quit:

1. `SIGINT`, so Homebrew can clean up temporary files and locks.
2. `SIGTERM` if the process is still alive.
3. `SIGKILL` as the final fallback.

Snapshot saves get a grace period of up to 5 seconds before the app terminates. Because writes are atomic, even a timeout cannot corrupt an existing snapshot.

## Network and privacy

- Custocub never uploads your inventory.
- Network access is used only to download the Homebrew Explore catalog, its anonymous download counts, the Tap discovery list, and when you explicitly run Homebrew commands.
- Git and Homebrew configuration files are not modified. Proxy overrides are passed only to brew's child processes.
- The app reads application bundles, their `Info.plist`, and their Mach-O headers. It does not inspect personal documents or user data.

## Backup

To move or back up your history, copy:

```text
~/Library/Application Support/Custocub/Snapshots
~/Library/Application Support/Custocub/BrewSnapshots
~/Library/Application Support/Custocub/collections.json
```

The `SnapshotCache`, `size-cache.json`, and `BrewCatalog` folders are derived data and can be omitted.
