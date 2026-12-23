<div align="center">

<img src="docs/media/banner.svg" alt="dig: a native macOS app for cleaning, analysing and monitoring your Mac, built on Mole" width="100%">

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/media/hero-dark.png">
  <img src="docs/media/hero-light.png" alt="dig Burrow dashboard showing system health, memory, CPU, and disk overview" width="700">
</picture>

<sub><em>Burrow overview showing live system health, processor, memory, storage, and busiest processes.</em></sub>

<br><br>

[**Compare**](#what-dig-adds-to-mole) ·
[**Tour**](#the-tour) ·
[**Quickstart**](#quickstart) ·
[**Safety**](#safety-model) ·
[**Architecture**](#how-it-fits-together) ·
[**Changelog**](CHANGELOG.md) ·
[**Status**](docs/progress.md)

</div>

---

dig is a native macOS app for cleaning, analysing and monitoring your Mac. It is a SwiftUI front end for [Mole](https://github.com/tw93/Mole) (`mo`), the open-source cleanup CLI by [tw93](https://github.com/tw93). **Mole does all the scanning and deleting.** dig gives it a live dashboard, a disk treemap, an app uninstaller, and a review screen where you pick over what a cleanup would remove before it runs.

dig never decides what to clean. Where Mole cannot be driven without a terminal, dig loads Mole's own shell functions and calls them. Nothing opens Terminal, and nothing is removed that you did not see and agree to.

> **Status:** all nine sections work. The live record of what is built, what was verified against the real CLI and what is still risky is [docs/progress.md](docs/progress.md).

> dig is an independent project. It is not affiliated with, endorsed by, or supported by the Mole project or [mole.fit](https://mole.fit/). Report dig's bugs here, not upstream.

## What dig adds to Mole

| | **Mole CLI** | **dig** |
|---|---|---|
| Interface | Terminal commands and menus | Native SwiftUI window, menu bar readout, Actions menu |
| Clean | `mo clean`, review by dry run | Candidates listed with sizes (items with unusual names counted separately); untick what you want to keep, then clean |
| Purge and Installers | Paginated menu on the terminal | Per-item selection, removed to the Trash |
| Uninstall | Confirms only at a real terminal | Reviewed in dig's own sheet against Mole's plan, bound to that plan |
| Analyze | Terminal view | Disk treemap where area is size |
| Admin steps | `sudo` prompt in the terminal | One approval in dig (Touch ID or password); no Terminal |
| Who decides what is cleaned | Mole | Mole, still |

Parity is the bar: every user-facing Mole command that can be driven safely is reachable from the app. The row-by-row table is in [docs/progress.md](docs/progress.md#mole-parity--the-baseline).

## The nine sections

| Section | What it does |
|---|---|
| **Burrow** | Live dashboard: processor, memory, disk, network, battery, busiest processes |
| **Clean** | Preview the caches Mole would remove, untick what you want to keep, then clean |
| **Purge** | Build artifacts in your project folders: `node_modules`, `.build`, `target` and the rest of Mole's list |
| **Installers** | Leftover `.dmg`, `.pkg`, `.iso`, `.xip` and installer `.zip` files |
| **Apps** | Installed apps with sizes; review what goes, then uninstall in the app |
| **Analyze** | Disk treemap, Mole's whole-Mac overview, external volumes |
| **History** | What was removed, and whether it can still be recovered |
| **Optimize** | Refresh caches, flush DNS, repair file associations, with a streamed log |
| **Maintenance** | Touch ID for sudo, slimming Intel code from apps, updating the cleanup engine |

## The tour

Light and dark follow your GitHub theme. Purge, Installers, Apps and Analyze are not pictured because their populated screens show real folders and app names.

| Clean | Optimize |
|:---:|:---:|
| <picture><source media="(prefers-color-scheme: dark)" srcset="docs/media/clean-dark.png"><img src="docs/media/clean-light.png" alt="dig Clean Review screen listing cache and temporary file candidates with checkboxes and sizes" width="420"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="docs/media/optimize-dark.png"><img src="docs/media/optimize-light.png" alt="dig Optimize screen showing a dry-run preview of macOS maintenance and optimization tasks" width="420"></picture> |
| Review cache and cleanup candidates before confirming a permanent clean. | Preview system optimization tasks before running them in-app. |

| History | Maintenance |
|:---:|:---:|
| <picture><source media="(prefers-color-scheme: dark)" srcset="docs/media/history-dark.png"><img src="docs/media/history-light.png" alt="dig History screen showing a chronological timeline of previous cleanup operations" width="420"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="docs/media/maintenance-dark.png"><img src="docs/media/maintenance-light.png" alt="dig Maintenance screen showing Touch ID for sudo, slimming, and update controls" width="420"></picture> |
| Activity timeline tracking completed cleanup and maintenance runs. | In-app system maintenance controls including Touch ID, app slimming, and updates. |

### Settings

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/media/settings-dark.png">
  <img src="docs/media/settings-light.png" alt="dig Settings window showing general configuration options" width="320">
</picture>

Cleanup engine location and version, detailed logs, hardware summary, and refresh cadence.

### Built for macOS 26

dig uses Liquid Glass unconditionally: glass toolbars and controls, a single clay accent, and colour reserved for data. Every toolbar command is also a menu command (⌘R, ⌘⌫), so it works with the toolbar hidden. The rules are in [docs/design.md](docs/design.md).

## Quickstart

**Requirements:** macOS 26 (Tahoe) or later, Apple silicon (M1 or newer, no Intel build), and Mole: `brew install mole`. dig is verified against Mole 1.78 and says so when the installed version is outside that series. Xcode 26 or newer is only needed if building from source.

### Download

Download `dig-1.0.zip` (and `dig-1.0.zip.sha256`) from the [Releases](https://github.com/aishwaryasingh51/dig/releases) page, then extract `dig.app` to `/Applications` (or double-click in Finder and drag `dig.app` to Applications). If you are upgrading from an earlier build, quit dig and remove the old `/Applications/dig.app` first — `ditto` merges into an existing app bundle rather than replacing it:

```bash
brew install mole
shasum -a 256 -c dig-1.0.zip.sha256   # optional integrity check
rm -rf /Applications/dig.app           # if upgrading from an earlier build
ditto -x -k dig-1.0.zip /Applications/
```

The release download is **ad-hoc signed and not notarised** (dig is not on the Mac App Store), so macOS blocks the first open. Allow it via **System Settings → Privacy & Security → Open Anyway**. If macOS instead reports that *"dig" is damaged and can't be opened* without offering **Open Anyway**, run:

```bash
xattr -dr com.apple.quarantine /Applications/dig.app
```

See the [Changelog](CHANGELOG.md) for release notes and known limits.

### Build from source

```bash
git clone https://github.com/aishwaryasingh51/dig && cd dig
brew install mole
scripts/install-local.sh    # Release build, signed with your local identity, installed to /Applications
```

<details>
<summary>Build, test and development notes</summary>

`xcode-select` on some machines points at the Command Line Tools, not Xcode. Every `xcodebuild` call then needs `DEVELOPER_DIR`, or fix it once with `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`.

```bash
scripts/check.sh            # DigKit tests + app build (the everyday loop)
scripts/check.sh --live     # also the opt-in live tests against real Mole

# Build the app by hand. Use -scheme, not -target: with -target the local
# package does not resolve and DigKit cannot be imported.
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project dig.xcodeproj -scheme dig -configuration Debug \
  CODE_SIGNING_ALLOWED=NO build
```

The fast suite is read-only and mocked. The live tests skip themselves when no `mo` is installed and are sandboxed: a throwaway `HOME`, a throwaway trash directory and a 20 MB APFS disk image. They never touch your real home folder, never uninstall and never escalate privileges.

Debug builds also take `-digSnapshot <dir>`: dig walks every section in light and dark, writes window screenshots and quits.

Working notes, invariants and CLI quirks are in [AGENTS.md](AGENTS.md).

</details>

## Safety model

dig deletes files, so the rules are explicit and each one is tested.

- **Clean deletes permanently.** That is how `mo clean` works, and dig cannot change it. A confirmation says so before every clean.
- **Purge, Installers and uninstall go to the Trash** (uninstall can be made permanent with an explicit opt-in). dig calls Mole's `mole_delete` in trash mode, which refuses a permanent delete if the Trash is unavailable. Exception: the app itself, if installed with Homebrew, is removed by Homebrew and cannot be put back. A test checks that the file *arrives* in a trash folder, not merely that it is gone.
- **Unticked means protected.** dig keeps the paths you unticked, never a list to delete, and hands them to Mole as its own whitelist. Mole then keeps everything under a kept folder, and dig shows that wider set rather than just what you clicked.
- **The whitelist round-trip is crash-safe.** The file is backed up byte for byte, a recovery lock is dropped, and your file is restored when the clean ends. If dig dies mid-clean, the next launch restores it. A symlinked file (Stow dotfiles) is written through, not replaced.
- **Purge checks what is in use before deleting.** Removals are re-checked with Mole's own protection test (in use, LaunchAgents, authored content) and refused with a plain-English reason. If that check is unavailable, removal fails closed.
- **Mistakes lean toward under-cleaning.** A line the parser cannot read is dropped, so Mole cleans it exactly as plain `mo clean` would. A failed scan reports a failure, never "nothing found".
- **Uninstall is bound to the plan you reviewed.** The sheet shows Mole's plan with a checksum, and the run refuses if anything has changed since. Personal data stays opt-in, one checkbox per path.
- **Quitting never orphans an operation.** dig cancels, and waits for the whitelist to be restored, before it exits. Only one disk-changing operation runs at a time.
- **Nothing runs in Terminal.** Administrator access is granted once in dig, using Touch ID through macOS's dialog, or your password typed into dig, and covers every `sudo` inside that run.
- **dig never defines what to clean.** Target lists, search paths, exclusions and age rules all belong to Mole. A test parses Mole's purge target list out of its source and fails if dig's copy diverges.

The full invariants, with the bugs that taught them, are in [AGENTS.md](AGENTS.md).

## How it fits together

<img src="docs/media/architecture.svg" alt="Three stages: the SwiftUI App, the DigKit package, and the Mole CLI, with the safety boundary between them" width="100%">

- **`App/`** is SwiftUI only: one model per section, created once in `AppModels`, and an `OperationGate` that lets only one disk-changing operation run at a time.
- **`DigKit/`** is a Swift package holding all CLI logic: process handling, strict-but-forgiving decoding of Mole's JSON, the whitelist manager and the bridge.
- **`mole-bridge.sh`** sources Mole's shell libraries and calls its functions for Purge, Installers, uninstall and slimming, since those cannot be driven through `mo` without a terminal.
- **Output format.** Mole emits JSON when stdout is a pipe, so dig always attaches one. `status --watch` drives the live dashboard.
- **Hardware.** dig is developed on a 32 GB M5 but tiers by memory, so an 8 GB M1 gets lighter treemaps and slower polling.

Scope is in [docs/requirements.md](docs/requirements.md), design rules in [docs/design.md](docs/design.md), and what the paid GUI does in [docs/mole-fit-comparison.md](docs/mole-fit-comparison.md).

## Credits and licence

dig exists because of **[Mole](https://github.com/tw93/Mole) by [tw93](https://github.com/tw93)**. Every scan, every cleanup rule and every deletion routine is theirs; dig is the window onto it. Please star and support the upstream project.

dig is [GPL-3.0](LICENSE), matching Mole. Mole was relicensed from MIT to GPL-3.0 in June 2026 and carries a trademark policy asking forks to use their own name and icon. dig honours that: its own name, its own icon, and Mole credited as the upstream it depends on.

dig is not on the Mac App Store. GPLv3 §6 is incompatible with its terms, and dig cannot be sandboxed: it spawns the CLI and reads caches across your user folders.
