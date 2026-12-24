# Changelog

## v1.0.2 — 2026-12-24

A new menu bar icon. What dig cleans and removes hasn’t changed.

### Changed

- The menu bar icon is now dig’s trowel, matching the app icon, instead of mountains.

## v1.0.1 — 2026-12-24

Clearer messages. What dig cleans and removes hasn’t changed.

### Changed

- Notices and errors now say which item, why, and what to do. Clean names the items it can’t protect and lets you show them in Finder; Purge and Installers list every item that wasn’t moved and why; uninstall warnings name the app.
- A finished or stopped clean has an Open History button.

### Fixed

- After a failed restore of your protected list, the Try Repair Again button is now on every screen where Clean is locked.
- Uninstall advice that quotes a name containing a dash is no longer hidden.
- When an uninstall fails, dig no longer tells you to type a command or open Terminal. It now says in plain words what happened and what to do next, including for apps installed with Homebrew.

## v1.0 — 2026-12-23

First public release of **dig**, a native macOS SwiftUI front end for [Mole](https://github.com/tw93/Mole) (`mo`).

### Requirements

- **macOS 26 (Tahoe)** or later
- **Apple silicon** (M1 or newer; no Intel build)
- **Mole CLI** (`brew install mole`), verified against Mole 1.78

### What's included

- **Burrow** — live dashboard with health ring, processor, memory, disk, network, battery, busiest processes, Swift Charts sparklines, and a 5-second menu bar readout.
- **Clean** — review the caches Mole would remove before running it (items with unusual names are counted separately), with per-item unticking (kept via Mole's own whitelist), honest totals accounting for ancestor coverage, plain-English explanations for cache candidates (with confidence shown), external volume support, and a whitelist editor.
- **Purge** — scan and remove build artefacts across Mole's target list (`node_modules`, `.build`, `target`, and the rest), moved to the Trash.
- **Installers** — scan leftover `.dmg`, `.pkg`, `.iso`, `.xip`, and installer `.zip` files, moved to the Trash.
- **Apps** — installed app inventory with icons, search, a Homebrew/Other source column, and in-app uninstall reviewed against Mole's own plan.
- **Analyze** — squarified disk treemap with breadcrumb drill-down and Reveal in Finder, whole-Mac overview, and external volume picker.
- **History** — timeline of past operations and whether removed items can still be recovered (read-only lookups hidden).
- **Optimize** — preview and run optimisation tasks with a streamed, marker-aware log.
- **Maintenance** — Touch ID for `sudo`, Intel-code slimming from universal apps, and in-app cleanup engine updates (`brew upgrade mole`).
- **Native macOS 26 experience** — Liquid Glass toolbars, controls, and sheets, a single clay accent, a toolbar-paned Settings window (General, Alerts), full Actions menu and keyboard shortcut parity (`⌘R`, `⌘⌫`), and memory-tiered rendering and polling (8 GB to 32 GB+ Macs).

### Safety and verification

- **Crash-safe whitelist round-trip** — backs up `~/.config/mole/whitelist` byte for byte, preserves symlinks and permissions, drops a recovery sentinel, recovers at launch if interrupted, and locks Clean if a repair fails.
- **Trash-only removal** — Purge, Installers, and Uninstall (by default) call Mole's trash deletion mode, refusing a permanent delete if the Trash is unavailable. Exception: the app itself, if installed with Homebrew, is removed by Homebrew and cannot be put back (its leftovers still go to the Trash). Purge removals are re-checked with Mole's in-use, LaunchAgent, and authored-content guards and fail closed if the check is unavailable.
- **Plan-bound uninstall** — verified with a SHA-256 checksum over Mole's reviewed plan; personal data stays opt-in per path.
- **In-app administrator approval** — Touch ID through macOS's dialog, or your password typed into dig, with no Terminal handoff; quitting cancels active work and waits for whitelist restoration without orphaning child processes.
- **Test coverage** — verified by about 200 fast unit/mock tests and 25 opt-in live sandboxed tests against Mole 1.78, plus light and dark visual checks across every screen.

### Known limits

- **Not notarised.** The prebuilt `dig-1.0.zip` download is ad-hoc signed, so macOS blocks the first open. Allow it via **System Settings → Privacy & Security → Open Anyway**. If macOS instead reports that *"dig" is damaged and can't be opened* and does not offer **Open Anyway**, remove the download quarantine attribute with `xattr -dr com.apple.quarantine /Applications/dig.app` (or build from source using `scripts/install-local.sh`).
- **Clean deletes permanently.** `mo clean` removes caches permanently rather than moving them to the Trash. dig cannot change that and asks for confirmation before every run.
- **Sandboxed test coverage for Clean, Purge, and Installers.** These flows have been verified in sandboxed home folders (and a mounted 20 MB APFS disk image for external clean), not yet in a full real run on a throwaway macOS user account.
- **System-changing maintenance actions not yet run for real.** Touch ID for `sudo` on/off, an admin-needing uninstall, a real app slim, and a real engine update have passing plumbing and sandboxed tests, but have not yet been exercised live against a real Mac setup.
- **System-cache cleaning is not yet included.** It requires a privileged helper (planned for a future release) and is skipped unprivileged, as Mole does.
