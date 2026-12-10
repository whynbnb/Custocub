# Homebrew guide

Custocub has a dedicated **Homebrew** screen in the sidebar, separate from the app inventory. It is optional: when Homebrew is not installed or the feature is disabled, no `brew` process runs and the Homebrew sidebar entries are hidden.

For storage paths and performance notes, see [data.md](data.md).

## Requirements and availability

- Custocub's Homebrew features require **Homebrew 7.0 or later**.
- The version is read once at launch with `brew --version`.
- On an older Homebrew, the Homebrew screen shows the current version, the required version, a copyable `brew update && brew upgrade` command, and a **Check version again** button.
- Everything unrelated to Homebrew keeps working normally.
- After upgrading Homebrew, `brew update` re-detects the version and unlocks the features without restarting.

### Master switch

- Homebrew support is on by default and only activates when a `brew` executable is detected.
- If Homebrew is not installed, nothing is shown or run.
- The switch only controls the Homebrew management screen. Homebrew apps remain classified as the **Homebrew** source in the app inventory; source counts, platform detection, Gallery, size cache, and snapshots behave as before.
- When the switch is off, the Homebrew sidebar entries disappear, no `brew` command runs, and the package list is not read. Saved snapshot files stay on disk.
- Turning it back on reloads the package list automatically.

## Homebrew tabs

The Homebrew screen has eight sections: **Packages**, **Explore**, **Latest Additions**, **Upgrade**, **Tap**, **Services**, **Cleanup**, and **Configuration & Diagnostics**.

### Packages

- Reads the installed inventory with a single `brew info --json=v2 --installed` call.
- Mixes **Formula** (command-line packages) and **Cask** (GUI app packages) in one list, sorted by display name instead of grouping by type.
- Uses Homebrew's own metadata: cask `artifacts` and download format appear as capsule tags — **Font**, **CLI**, **Installer**, **Plugin**, **DMG**, **PKG**, **ZIP**, **TAR**, and **Git**. Formula tags include **Service** and **Keg-only**. A normal app cask gets no extra “App” tag, because that is the expected default.
- Shows installed and latest versions, tap, install time, dependencies, `outdated`, `pinned`, and `auto_updates` state.
- Filter by kind, outdated, or pinned; search by name, description, or version.
- In the detail panel, every command row puts its action button first (install, upgrade, reinstall, uninstall), followed by the command text and a copy button. Uninstall is shown in red.
- Direct dependencies and reverse dependencies appear as small clickable chips. Selecting one jumps to its detail, scrolls the package list to the matching row, and highlights it.

### Explore

**Explore** lists every Formula and Cask in the Homebrew repository, whether or not it is installed.

- Catalog source: the official `formula.json` and `cask.json` from `formulae.brew.sh`.
- Download counts: `analytics/install/{30,90,365}d.json` and `analytics/cask-install/{30,90,365}d.json`, the same anonymous statistics behind `brew formula-analytics`.
- By default it shows the most downloaded packages in the last 30 days. Switch the range between 30, 90, and 365 days, and the list size between 50, 100, 200, 500, or all.
- Search covers names, display names, aliases, descriptions, taps, and versions. While searching, every match is shown regardless of the list limit.
- Sort by downloads or name; filter by Formula/Cask; show or hide installed packages; optionally hide deprecated or disabled packages. Installed packages are shown by default.
- In the **All** view, Formula and Cask share one list and the `#rank` column is a continuous combined ranking; the share column uses the combined downloads of both. Selecting one type switches rank and share to that type's own statistics.
- Installed packages are badged, and their installed version appears in the detail panel.
- The detail panel's **Links** card opens the project homepage, the package definition (`.rb`) in the Homebrew tap on GitHub, and the upstream source or download URL. Third-party taps also get a link to the tap repository. Each link can be copied; the same card appears for installed packages.
- Every row has an Install button; the detail panel also installs. If nothing matches, the empty state offers to run `brew install` with the typed name.
- The header's outdated count is clickable and jumps to **Upgrade**.
- The catalog is cached locally: catalog files expire after one day and download counts after one hour. Once cached, opening Explore costs no network request.

### Tap

**Tap** manages third-party Homebrew repositories and lists the packages they contain.

- Add a tap with `user/repo` or a GitHub URL such as `https://github.com/user/homebrew-repo`. Custocub runs `brew tap`, which clones the repository into Homebrew's `Library/Taps` directory.
- Installed taps are read with `brew tap-info --json --installed`. Formula and Cask names come from `formula_names`, `cask_tokens`, `formula_files`, and `cask_files`.
- The tap catalog is parsed from the local `.rb` files. Descriptions, versions, homepages, artifact tags, and download formats appear without another network request and without trusting the tap first.
- Homebrew 7 refuses to load untrusted taps. The detail pane shows the trust state; **Trust** and **Untrust** run `brew trust --tap` / `brew untrust --tap` after confirmation. Trusting only writes Homebrew's trust record; it does not execute scripts from the tap.
- **Discover Taps** aggregates Homebrew's official anonymous 30-day install statistics by tap. Third-party package names in that data look like `user/tap/name`, so Custocub can rank taps by real installs and show their formula/cask counts and busiest packages. The list can be searched by tap or package name and added directly.
- Discovery only includes taps with recent install activity; it is not an exhaustive registry. The footer links to GitHub's `homebrew-tap` topic for broader browsing, and any tap can still be added by name.
- **Remove Tap** runs `brew untap`. Installed packages are not uninstalled. Official taps cannot be removed here.
- Refresh re-reads the tap list and the selected tap's local catalog. Tap catalogs are not cached separately; they are read directly from the cloned repository. The discovery list is cached for one day in the Explore catalog folder.

### Latest Additions

- **Off by default.** Enable it in **Settings → Homebrew → Latest Additions**. It requires a local Git executable; if Git is not found, the switch stays disabled and cannot be turned on.
- When off, the section is hidden and Custocub does not maintain the local history or read Git.
- Lists packages that were not present the last time Custocub read the Homebrew catalog.
- Packages that were renamed are marked with a **Renamed** badge, using the mappings in Homebrew's `formula_renames.json` / `cask_renames.json`. Enable **Only renames** to filter the list to them, or **Hide renames** to exclude them.
- Homebrew does not publish a creation date. Custocub compares each catalog update with a local index instead of querying GitHub search or another service, so the local index adds no extra network request.
- Custocub also reads Homebrew's own local `formula_names.before.txt` / `cask_names.before.txt` diff. Packages from the most recent `brew update` are included even when Custocub first ran afterwards. These files are read directly and do not run `brew`.
- For **Last 7 days**, **Last 30 days**, and **Last 60 days**, Custocub can read local Homebrew tap Git history. If the taps are missing, it creates a blob-less shallow clone under `~/Library/Caches/Custocub/BrewHistory` (about 130 MB on the first read) and queries added files with `git log`. The first read asks for confirmation; later reads update incrementally.
- The first catalog load establishes a baseline; later additions are recorded whenever the catalog updates. Git dates are commit or merge dates; other entries use the Homebrew update time or the first time Custocub saw the package. None of these are official upstream dates. Records older than 60 days are discarded.
- Filter by **Last 7 days**, **Last 30 days** (default), or **Last 60 days**. Only packages whose recorded date falls inside the selected range are shown; entries older than 60 days are discarded.
- The catalog cache refreshes at most once a day. Use **Refresh Catalog** to check immediately.
- The index lives next to the catalog cache and does not touch installed packages or saved snapshots.

### Upgrade

**Upgrade** lists every outdated Formula and Cask with installed and latest versions, and offers per-row upgrade, selected upgrade, and **Upgrade All**. **Check for Updates** runs `brew update`.

**Upgrade policy**

Custocub does not silently inherit whatever `HOMEBREW_*` variables your shell exports. Each brew invocation gets an explicit policy, selectable from the Upgrade tab or **Settings → Homebrew → Upgrade**:

| Policy | Cask scope |
| --- | --- |
| Standard | Homebrew's own default: formulae plus auto-updating casks whose installed bundle is behind the tap version. `:latest` casks are skipped. |
| Non-greedy | Explicitly skips auto-updating and `:latest` casks; only regular formulae and versioned casks are upgraded. |
| Greedy | Also upgrades auto-updating and `:latest` casks. |

The policy is applied consistently:

- `brew info --json=v2 --installed` and `brew outdated` mark the same packages as outdated, which drives the upgradable count and the Upgrade table.
- `brew upgrade` receives `--greedy` only in Greedy mode.
- Copied upgrade commands and the command shown in the package detail include the same flag.

Changing the policy reloads the inventory immediately, so counts update without restarting or running `brew update`.

### Services

**Services** manages formulae that ship a `service` definition (postgresql, redis, nginx, …). It reads `brew services info --all --json`, so it shows real daemon state rather than a guess:

| Field | Meaning |
| --- | --- |
| `status` | `started` / `stopped` / `scheduled` / `none` / `error` / `unknown` / `other` |
| `running` | whether the process currently has a PID |
| `registered` | whether it is registered to start at login (or boot) |
| `schedulable` | whether it is a timed task (`interval` / `cron`) |

Actions map one-to-one to Homebrew's subcommands:

| Action | Command | Effect |
| --- | --- | --- |
| Start | `brew services start <name>` | Start now and register at login |
| Start All | `brew services start --all` | Start every registered service |
| Stop | `brew services stop <name>` | Stop and unregister |
| Stop All | `brew services stop --all` | Stop and unregister all |
| Restart | `brew services restart <name>` | Stop if needed, then start |
| Run once | `brew services run <name>` | Run without registering |
| Stop immediately | `brew services kill <name>` | Kill but keep registered |
| Stop, keep auto-start | `brew services stop --keep <name>` | Stop without unregistering |
| Clean unused | `brew services cleanup` | Remove stale service files |

Running and registered services are grouped first, scheduled tasks are marked, and the detail pane shows the launch command, PID, exit code, run-as user, working directory, service file, and log paths with an **Open log** button.

### Cleanup

**Cleanup** analyzes first, then runs Homebrew's real cleanup commands. Analysis uses read-only commands only (`-n` dry runs plus directory sizing), so nothing changes until you press Run.

| Action | Command | What it does |
| --- | --- | --- |
| Standard cleanup | `brew cleanup` | Removes stale downloads, old kegs, stale lock files, and logs |
| Remove unneeded dependencies | `brew autoremove` | Uninstalls formulae installed only as dependencies and no longer needed |
| Clean all caches | `brew cleanup --prune=all` | Deletes every download cache, including current versions; installed packages stay |
| Wipe download cache | `brew cleanup --prune=all --scrub` | Also clears the Ruby cache and temporary files |
| Repair prefix links | `brew cleanup --prune-prefix` | Removes only broken symlinks and empty directories |

The screen shows reclaimable size for standard and deep cleanup, a per-directory cache breakdown (`downloads`, `api`, `bootsnap`), old kegs, unneeded dependencies, and a `brew missing` health check. Destructive actions ask for confirmation first.

### Configuration & Diagnostics

A single **Configuration & Diagnostics** tab combines two read-only inspections:

- `brew config` — parsed into grouped sections (version, taps, paths, toolchain, system, environment) with a filter box, plus raw output and a copy button.
- `brew doctor` — runs with `--json` to get structured findings (falls back to parsing plain text on older Homebrew). Findings are grouped by severity (error / warning / note) with affected packages, remediation text, copyable fix commands, and links. Raw output is available too.

Diagnostics never modify anything; they only report.

## Homebrew snapshots

There are two kinds of snapshots:

| Snapshot | Records | Purpose |
| --- | --- | --- |
| App snapshot | GUI apps + the Homebrew cask list at that moment | Rebuild the GUI app set; the cask tab can be exported and installed directly |
| Homebrew snapshot | Homebrew formula + cask list | Full package-manager backup, independent of the GUI inventory |

An app snapshot carries a `casks` array and the snapshot screen has a **Homebrew Cask** tab where you can copy the install command, copy the Brewfile, or export a Brewfile or install script. Older snapshots without the field still load with an empty cask list.

Homebrew snapshots live in the sidebar under **Homebrew Snapshots**. They can be renamed, annotated, compared, and exported.

Storage:

```text
~/Library/Application Support/Custocub/BrewSnapshots/<UUID>.json
```

## Proxy

**Settings → Homebrew** can route Homebrew's `curl` traffic and Explore catalog downloads through a **SOCKS5** or **HTTP** proxy. Enter the host and port, then use **Test Connection** to verify the path to `formulae.brew.sh`.

- Git has its own proxy priority: `http.proxy` in `git config` overrides the `http_proxy` / `all_proxy` environment variables. `brew update`'s `git fetch` therefore normally uses the Git configuration rather than the app proxy.
- **Override Git Proxy for brew (Child Processes)** is off by default. When enabled, Custocub injects command-level `http.proxy` / `https.proxy` entries, including URL-specific `http.<url>.proxy` keys, into brew's child processes. It never writes the global Git configuration.
- SOCKS5 uses remote DNS (`socks5h`), so hostnames are resolved through the proxy instead of the local resolver.
- Only processes started by Custocub are affected. System, Git, and Homebrew configuration files are left untouched.
- The same tab shows the proxy entries from `git config --global` read-only, so the effective Git configuration is visible without being editable.

## Command log

Every command Custocub runs is streamed into a live log:

- The command line, prefixed with `$`.
- Real-time stdout/stderr output, aggregated by line.
- A success or failure footer with the exit code and duration.
- A collapsible panel at the bottom of the Homebrew screen, plus a standalone log window with recent command history.
- Running commands can be cancelled: `SIGINT` first, then `SIGTERM` / `SIGKILL` if Homebrew does not exit.

## Exports

- Export the current inventory as a `Brewfile` for `brew bundle`.
- Export formulae only or casks only to back up each half separately.
- Export any Homebrew snapshot as a `Brewfile`, a formula-only or cask-only `Brewfile`, or a ready-to-run install script.
- Copy a single package's `brew install …` command.

Custocub always uses the real `brew` binary, so it respects the installed prefix, taps, and Homebrew configuration.
