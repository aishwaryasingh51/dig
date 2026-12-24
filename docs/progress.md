# dig — progress

Living status of the project. **Read this first** to see where things stand and
what to pick up next.

**Maintenance:** update this file in the same commit as the code it describes.
`.claude/hooks/check-docs.sh` runs on `Stop` and flags both uncommitted drift and
committed drift (Swift committed after the last doc change). Run it by hand any
time. See *Keeping the docs true* in `AGENTS.md` for what it cannot catch.

Last updated: 2026-12-24 · macOS 27.2.1 · Mole CLI 1.78.0 (tested series: 1.78.x)

| Marker | Meaning |
|---|---|
| ✅ | Done and verified — builds, tests pass |
| 🚧 | In progress |
| ⏳ | Planned, not started |
| 🔬 | Verified against the real CLI or hardware, not assumed |
| ⚠️ | Known gap or risk |

---

## At a glance

| | |
|---|---|
| Build | ✅ `BUILD SUCCEEDED`, arm64, macOS 26.0 target |
| Tests | ✅ 222 passing in 29 suites, plus 25 opt-in live tests in 4 suites — on Mole 1.78 |
| Sections shipped | **9 of 9** — every sidebar item works (Maintenance section added) |
| App icon | ✅ diagonal copper hand trowel over a cleared-space glass arc, Liquid Glass `.icon` with vector SVG layers |

---

## Mole parity — the baseline

**dig's philosophy: everything Mole does, packaged natively and free.** Parity is
the bar, not a stretch goal.

Re-audited against **Mole 1.71.0** (2026-11-12) by reading the dispatcher's
routes and each script's argument parsing, not the help text. How dig drives
each row: **direct** (non-interactive invocation), **bridge** (dig sources
Mole's functions in `mole-bridge.sh`), **file** (dig writes Mole's config
through Mole's own writer), **admin** (run under `AdminAccess`, approval
granted in dig). Nothing runs in Terminal.

| Mole surface | dig | How | Notes |
|---|---|---|---|
| `clean` | ✅ | direct | Review + per-item keep via the whitelist; permanent, confirmed |
| `clean --dry-run` | ✅ | direct | The review screen; 1.71 annotations parsed |
| `clean --whitelist` | ✅ | bridge | Editor; mandatory safety set shown locked |
| `clean --external PATH` | ✅ | direct | Offered when an external drive is mounted; preview, run and unticked-item protection proven live on a mounted disk image (`ExternalCleanLiveTests`) |
| `clean` system caches (needs sudo) | ⚠️ | — | Skipped unprivileged, as Mole does; full clean needs M9 |
| `uninstall --list` | ✅ | direct | Inventory |
| `uninstall NAME --dry-run` | ✅ | bridge | `uninstall-plan`: Mole's batch scan, stopped at its prompt; shown as a native list |
| `uninstall NAME` | ✅ | bridge | **In-app.** `uninstall-run` runs Mole's `batch_uninstall_applications`, confirmed in dig's sheet, bound to the reviewed plan 🔬 |
| `uninstall --permanent` | ✅ | bridge | Opt-in toggle; re-plans |
| `uninstall --with-data` | ✅ | bridge | Per-item: each personal-data path is its own checkbox, off by default |
| `uninstall` needing admin | ✅ | bridge + admin | Approval in the sheet; Mole's `ensure_sudo_session` finds it cached |
| `optimize` / `--dry-run` | ✅ | direct | Streamed log; admin steps skipped unprivileged |
| `optimize` with admin steps | ✅ | admin | Every real run asks for access in dig first; all steps run |
| `optimize --whitelist` | ✅ | bridge | Same editor, optimize mode |
| `analyze --json PATH` | ✅ | direct | Treemap; partial scans flagged |
| `analyze --json` (no path) | ✅ | direct | Whole-Mac overview, as a list (entries overlap) |
| `analyze` external volume | ✅ | direct | Volume picker |
| `status` / `--watch --interval` | ✅ | direct | One stream app-wide |
| `status --proc-cpu-alerts/-threshold/-window` | ✅ | direct | Settings; alerts shown in Burrow |
| `history --json` | ✅ | direct | Timeline |
| `history --limit N` | ✅ | direct | Picker; Mole's default is 20 |
| `purge` (scan + remove) | ✅ | bridge | Mole's scan; removal via `mole_delete` to the Trash; `SweepView` surfaces pre-delete protection refusals with plain-English reasons |
| `purge --paths` | ✅ | file | Folder editor via `write_purge_config` |
| `purge --include-empty` | ✅ | bridge | Toggle; hidden by default, as Mole does |
| `purge --yes` | n/a | — | Selects everything non-recent; dig's per-item selection supersedes it |
| `installer` | ✅ | bridge | Mole's scan (NUL-separated in 1.71); removal to the Trash |
| `installer --dry-run` | n/a | — | Needs a TTY selector; the bridge scan is the preview |
| `touchid status` | ✅ | direct | Maintenance section |
| `touchid enable/disable` | ✅ | admin | Access sheet, then `mo touchid enable|disable` |
| `slim --dry-run` | ✅ | direct | Maintenance section: Intel code reclaimable |
| `slim` | ✅ | bridge | `slim-scan` lists (Mole's `collect_slim_candidates`); ticked apps go to Mole's `slim_one_app` via `slim-run` |
| `update` | ✅ | direct | `brew upgrade mole`, run by dig |
| `remove` / `--dry-run` | n/a | — | Not offered: its terminal-only confirmation is inline and can't be replaced without faking a terminal (2026-11-12) |
| `completion` | n/a | — | A shell feature for the CLI; removed from dig (2026-11-12) |
| `--debug` (global) | ✅ | direct | Settings: detailed logs for streamed Clean and Optimize runs |
| `mo` interactive menu | n/a | — | dig *is* the menu |

Removed or never real: `installer --type/--max-depth/--hidden/--no-ignore`
(internal `fd` arguments, never user flags); `uninstall --whitelist` (errors);
`clean --select/--categories/--exclude` (removed upstream).

**Parity: every user-facing row is ✅ or a justified n/a, except** `clean`'s
system-cache steps (need the M9 privileged helper).

## Milestones

### M1 — DigKit foundation ✅

The layer that drives the CLI. No UI.

- ✅ `MoleProcess` — one-shot runner, always pipes stdout 🔬
- ✅ `MoleStream` / `MoleWatch` — NDJSON streaming with owned process lifetime
- ✅ `MoleClient` — typed API for every CLI command dig uses
- ✅ Models: `SystemStatus` (26 keys), `AnalyzeResult`, `AppInventoryItem`, `HistoryLog`
- ✅ `CleanListParser` — handles the malformed-line cases real output contains 🔬
- ✅ `ByteString`, `DecodingHelpers` (drift-tolerant decoding)
- ✅ Fixtures captured from Mole 1.48.1, scrubbed of personal data

### M2 — App shell + Burrow ✅

- ✅ Xcode project generated by `scripts/genproj.py`, idempotent, synchronized folders
- ✅ `DigPalette` — earth palette, light and dark
- ✅ ~~`DigGlass`~~ — glass on content cards; removed in the native pass (2026-11-12), see below
- ✅ `RootView` — `NavigationSplitView` with all 9 sections listed
- ✅ Burrow dashboard — live `status --watch`, health ring, tiles, sparklines
- ✅ Menu bar extra — CPU/memory/free space at 5s
- ✅ `HardwareTopology` — corrects Mole's M5 core miscount 🔬

### M3 — Clean review ✅

The flagship. What mole.fit charges for.

- ✅ `WhitelistManager` — crash-safe protect/restore; a failed restore throws `restoreFailed`, keeps the sentinel, and locks Clean until next launch repairs it, 16 tests
- ✅ Launch-time recovery wired into `RuntimeState`
- ✅ `CleanReviewModel` — inverted selection (tracks deselections)
- ✅ `CleanView` — category tree, per-item ticks, honest totals
- ✅ Live proof that Mole honours the whitelist 🔬
- ⚠️ Not yet exercised against a real (non-sandboxed) clean — see *Risks*

### M4 — Device scaling ✅

- ✅ `DeviceCapability` — tiers by memory; governs GPU work, treemap budget, inference eagerness
- ✅ `DisplayProfile` — reads real refresh rate; adaptive vs fixed 🔬

### M5 — Self-managing CLI runtime ⏳

- ⏳ `ReleaseFetcher` — GitHub Releases API
- ⏳ SHA256 verification against `SHA256SUMS` (**mandatory**, fail closed)
- ⏳ Versioned install + atomic `current` symlink swap
- ⏳ Quarantine stripping via `removexattr`
- ⏳ Auto-update check + rollback
- ⏳ Settings toggle: prefer system Homebrew `mo`
- 🔬 Release assets confirmed: `binaries-darwin-arm64.tar.gz` + `SHA256SUMS`
- 🔬 Go binaries are `adhoc, linker-signed` → will execute on arm64

### M6 — Analyze + Apps ✅

- ✅ `TreemapLayout` — squarified algorithm in DigKit, 13 geometry tests
- ✅ Analyze view — Canvas treemap, breadcrumb, drill-down, reveal in Finder
- ✅ Per-path result cache; node count capped by `DeviceCapability`
- ✅ Apps grid with real `NSWorkspace` icons, search, Homebrew badge
- ✅ Uninstall behind a mandatory dry-run preview
- 🔬 Both CLI paths verified working

### M7 — Explanations ✅

Not a Mole feature. dig-only, and it ships because it costs nothing at runtime
and makes the Clean screen legible. Anything *further* here — on-device
summaries, natural-language search — waits until parity is done.

- ✅ `PathKnowledge` — reviewed table, 100% coverage of the 132 real candidates
- ✅ Confidence shown per entry: checked · from its location · unrecognised
- ✅ Popover on every Clean row; VoiceOver reads the explanation
- ❌ **On-device model rejected for this use** — see below 🔬
- ⏳ Model still viable for cleanup summaries (past tense, nothing riding on it)
- ⏳ Model still viable for natural-language Analyze search

**Why the model was rejected here.** `SystemLanguageModel` is available on this
machine and answers in 1.3–2.4s, but it invented consequences with complete
confidence. It claimed clearing Safari's cache "will remove your saved browsing
history, cookies" — history is `~/Library/Safari/History.db`, cookies
`~/Library/Cookies`, neither in Caches. It claimed clearing Homebrew's cache
"will remove all of your Homebrew packages" — packages are in
`/opt/homebrew/Cellar`, untouched. It marked all three samples unsafe, including
a 23 MB download cache. Grounding it in supplied facts stopped the invention but
it still *inverted* a consequence, describing the pre-deletion state as the
post-deletion one. On a screen for deciding what to delete, prose that can flip
meaning is worse than none.

### M8 — GPU work ⏳

- ⏳ Measure the Canvas treemap before reaching for Metal
- ⏳ Soil-grain / tunnel-depth shaders via `.colorEffect` / `.layerEffect`
- ⏳ Gate ambient effects on tier **and** battery state

### M8b — Optimize ✅

- ✅ Streams `mo optimize` into a marker-aware log view
- ✅ Runs unprivileged; system steps skipped, and the screen says so 🔬

### M9 — Privileged helper ⏳

- ⏳ `dig-helper` target, `SMAppService.daemon` registration
- ⏳ XPC protocol with fixed subcommand allowlist
- ⏳ **Client code-signature validation** — test that an unsigned client is refused
- ⏳ Unlocks Optimize and system-cache cleaning
- ⚠️ Needs a Developer ID cert; only an Apple Development cert is present

### M13 — Whitelist management ✅

- ✅ `mole-bridge.sh` drives Mole's `get_all_cache_items`, `load_whitelist`, `save_whitelist_patterns`
- ✅ Editor sheet from Clean and Optimize toolbars; 79 caches, grouped by Mole's categories
- ✅ Hand-edited entries surfaced and preserved — a save rewrites the whole file
- ✅ Refuses to open while dig holds its temporary clean block on the same file
- ✅ Live test proves a pattern saved through dig leaves the CLI's candidate list 🔬

### M10 — Purge + Installers ✅

- ✅ `mole-bridge.sh` — sources Mole's libs, calls its own scan/remove functions 🔬
- ✅ `MoleScanner` — no cleaning policy in dig; all of it inherited from Mole
- ✅ Removal via Mole's `mole_delete` with `MOLE_DELETE_MODE=trash` (was `safe_remove`, which deleted permanently — fixed)
- ✅ Purge removals re-checked with Mole's `is_protected_purge_artifact` (in use, LaunchAgent, authored content) and refused with a reason; installers unchecked, as in Mole. Not reproduced: scan-identity binding, "recently modified" hint (2026-12-23) 🔬
- ✅ Uninstall exit 10 (a removal step fails) covered by `partialFailureIsReported`; installer scan failures now fail with Mole's stderr, and its EXIT trap is restored (2026-12-23)
- ✅ Shared `SweepView`; nothing selected by default
- ✅ Test parses `MOLE_PURGE_TARGETS` from Mole's source and fails on divergence
- ⚠️ Superseded a Swift reimplementation that diverged badly — see findings

### M11 — History ✅

- ✅ Session timeline, per-file deletions, recoverability shown

### M12 — Ship 🚧

- ✅ Public GitHub repo (`ohmygodjim/dig`), branch `main`
- ✅ App icon — Liquid Glass `.icon` with vector SVG layers, diagonal copper hand trowel over a cleared-space glass arc 🔬
- ✅ GPL-3.0 `LICENSE` and Mole credit in place (`README.md`)
- ✅ v1.0 released 2026-12-23 — tag `v1.0`, ad-hoc signed zip + checksum from `scripts/package-release.sh`, `CHANGELOG.md`
- ✅ v1.0.1 released 2026-12-24 — clearer notices and errors, uninstall failure text
- ✅ v1.0.2 released 2026-12-24 — the trowel menu bar icon
- ⏳ Real Clean / Purge / Installers pass outside a sandboxed HOME (throwaway macOS account)
- ⏳ Developer ID signing + notarisation

---

## Verified findings

Things established by running something, not by assuming. Each has a test or a
comment at the relevant code.

| Finding | Where it matters |
|---|---|
| Piping stdout is what makes Mole emit JSON — no flag exists for `status`/`uninstall --list` | `MoleProcess` |
| `analyze` needs `--json` **before** the path; Go's `flag` stops at the first non-flag arg | `MoleClient.analyze` |
| `mo clean --external` runs without a TTY; a mounted APFS disk image passes Mole's checks (diskutil: `Internal` false, `BusProtocol` "Disk Image"). With default whitelist only `.TemporaryItems` is a candidate — `.DS_Store` and `._*` are kept by Mole's `FINDER_METADATA` default; an unticked external item survives via the same whitelist block 🔬 | `ExternalCleanLiveTests` |
| ~~`uninstall`'s `[y/N]` reads plain stdin~~ — true on 1.48; since 1.71 Mole refuses to confirm without a TTY, and a dry run exits 4 🔬 | `MoleClient.uninstallPreview`, `AppUninstaller` |
| Mole honours `~/.config/mole/whitelist` — whitelisting removes exactly that path from the next preview | `WhitelistLiveTests` |
| `clean-list.txt` can split one entry across two lines when a path contains a newline | `CleanListParser` |
| Breaking a `for await` loop does **not** kill a watch process while anything holds the stream | `MoleWatch` |
| Mole reports `p_core_count: 0` on M5 — it matches "Performance", the M5 says "Super" | `HardwareTopology` |
| MacBook Air is fixed 60 Hz (`min == max` refresh interval), not ProMotion | `DisplayProfile` |
| Mole release assets ship a `SHA256SUMS` covering every file | M5 design |
| mole.fit is **not** a superset of the CLI — no `purge`, `installer` or `touchid` | parity plan |
| Mole's `get_dir_size_kb` uses `du -skP`, so sizes are hardlink-aware within one candidate but double-count across candidates | `mole-bridge.sh` |
| A `.icon` bundle in a synchronized folder needs no project edit — only `ASSETCATALOG_COMPILER_APPICON_NAME` | `scripts/genproj.py` |
| A docs check that only looks at the working tree goes silent the moment work is committed | `check-docs.sh` |
| A correct icon can still show as a placeholder: Launch Services caches per bundle id, so `lsregister -f` + `killall iconservicesagent Dock` is part of changing it | app icon |
| `.tint()` does not colour sidebar selection — that needs an `AccentColor` asset | `Assets.xcassets` |
| Mole reports `memory.pressure` as an empty string on this hardware | `BurrowView` |
| `purge --dry-run` lists nothing without a TTY; `installer --dry-run` paginates. Neither can be scraped correctly | `MoleScanner`, `mole-bridge.sh` |
| `optimize --dry-run` *does* work non-interactively, so Optimize ships before the helper | `OptimizeView` |
| `URL.path(percentEncoded:)` appends a trailing slash for directory URLs but not files | `ScanCandidate.init` |
| The on-device model invents deletion consequences, and even when grounded can invert them | `PathKnowledge` |
| Apple Intelligence is enabled here — `SystemLanguageModel.default.availability` is `.available` | `PathKnowledge` |
| Mole's purge/installer logic is **sourceable**: dig calls its functions instead of reimplementing them | `mole-bridge.sh` |
| Reimplementing Mole's scan diverged immediately — 13 of 34 targets, wrong exclusions, 3 of 9 installer paths | `MoleScanner` |
| `purge.sh` guards main with `MOLE_SKIP_MAIN`, `installer.sh` with `MOLE_TEST_MODE` | `mole-bridge.sh` |
| `get_dir_size_kb` returns 0 for regular files — installers need `du` | `mole-bridge.sh` |
| Whitelist patterns are stored as `~/…`; the picker's literal `$HOME` matches nothing, and `clean.sh` expands `~`, `$HOME` and `${HOME}` on read | `MoleWhitelist` |
| `uninstall --whitelist` does not exist — Mole errors and points at clean/optimize | parity matrix |
| Mole 1.71's installer scan emits NUL-separated paths; dig's line-based reader returned nothing | `mole-bridge.sh` installer-scan |
| `load_whitelist` returns patterns expanded to absolute paths, while items and the file use `~/…`; the bridge contracts them back | `mole-bridge.sh` whitelist-load |
| Mole 1.71 merges `SAFETY_WHITELIST_PATTERNS` into every clean whitelist; no save can remove them | editor "Always protected by Mole" |
| Mole 1.71 preview rows read `<size>[, N items][, counted under <ancestor>]` or `size unknown`; covered rows are already inside their ancestor's size | `CleanListParser.parseAnnotation` |
| Mole's whitelist keeps everything under a kept plain directory **and every ancestor** of a kept path — verified against `is_path_whitelisted` 🔬 | `WhitelistMatch`, Clean "kept with …" |
| Mole silently drops whitelist entries containing `..`, `//` or control characters | Clean "can't be kept" |
| `mo clean` rescans when it runs rather than replaying the preview; dig rescans a preview older than 10 min before allowing a clean, and reports Mole's own counts from `history` afterwards | `CleanReviewModel` |
| Mole's history timestamps are local time (`date '+%Y-%m-%d %H:%M:%S'`) | `CleanReviewModel.actualResult` |
| Foundation's `Process` makes each child a process-group leader and `terminate()` signals the group, so cancelling reaches Mole's grandchildren 🔬 | `ProcessTreeTests` |
| `mole_delete` ignores the whitelist; Mole's purge filters whitelisted candidates itself before deleting 🔬 | `mole-bridge.sh` purge-scan/remove |
| `URL.resolvingSymlinksInPath` strips `/private` instead of adding it; use `realpath` for Mole's physical paths | tests |
| `safe_remove` ends in `rm -rf` and ignores `MOLE_DELETE_MODE`; only `mole_delete` trashes, and it refuses to fall back to permanent 🔬 | `mole-bridge.sh` remove |
| `mo clean` deletes permanently — `history` shows `trashed: 0` | Clean confirmation |
| Creating `~/.config/mole/whitelist` switches off Mole's defaults (replacement semantics); a file holding only dig's block exposed `ms-playwright*`/`Cypress*` caches 🔬 | `WhitelistManager` baseline |
| In bash, `${v/#pat/\~}` emits a literal backslash-tilde; hold the `~` in a variable | `mole-bridge.sh` |
| `bin/uninstall.sh` guards `main` with a `BASH_SOURCE` check, so it is sourceable; its only TTY gate is inside `_batch_preview_and_confirm`, and in trash mode an app in a user-writable folder needs no sudo 🔬 | `mole-bridge.sh` uninstall-* |
| `sudo` with no terminal keys its cache to the calling process; with no tty at all, Mole's `request_sudo_access` opens an AppleScript dialog titled "Mole" | `AdminAccess` |
| `/usr/bin/script -q /dev/null` gives its child a pty as controlling terminal, passes extra fds through (so stdio can be restored to pipes), propagates the exit status, and its death hangs up the child 🔬 | `dig-admin.sh` |
| With Touch ID for sudo on, `sudo` without a terminal shows macOS's Touch ID dialog 🔬 | `AdminPasswordField` |
| Under `dig-admin.sh`, one real Touch ID approval satisfied `sudo -n true` from the main shell, a subshell, a command substitution and a nested subshell 🔬 | `AdminAccess` |
| `mo slim` lists without a terminal but chooses only in its menu; `slim.sh` guards main with `MOLE_TEST_MODE` | `mole-bridge.sh` slim-* |
| Mole's uninstall plan for Usage4Claude via the bridge matched `mo uninstall --dry-run` row for row (app + 3 kept personal-data paths) 🔬 | `AppUninstaller.plan` |
| Mole 1.78 splits whitelist Format 2: `FINDER_METADATA` and `DS_STORE` are optional rows re-added when `# mole_whitelist_format=2` is absent, and Playwright's default narrowed to exact `ms-playwright` 🔬 | `WhitelistManager`, `MoleWhitelist` |
| Mole's `is_path_whitelisted` is ASCII case-insensitive (matching APFS), handles `?`/`[`/mid-path `*`/`**` folder by folder, and treats a lone trailing `*` as a prefix match crossing `/` 🔬 | `WhitelistMatch` |
| Mole 1.78 fixes the M5 `p_core_count: 0` miscount; `HardwareTopology` remains as a safeguard | `HardwareTopology` |
| A corrupted `NSSplitView Subview Frames` value in user defaults can collapse the window height; `DigApp` self-heals it on launch | `DigApp` |

---

## Risks

| Risk | State |
|---|---|
| Whitelist mutation losing user config | ✅ Mitigated — backup, sentinel, launch recovery, 13 tests |
| Clean never run for real outside a sandboxed HOME | ⚠️ **Open** — do this on a throwaway account before shipping |
| CLI JSON drift after auto-update | ✅ Mitigated — drift-tolerant decoding + fixtures; ⏳ pin/rollback still to build |
| Quarantine stripping bypasses Gatekeeper | ⏳ Checksum verification not yet written — must land with M5 |
| Root helper abused by another process | ⏳ Signature validation not yet written — must land with M9 |
| Leaked child processes | ✅ Mitigated — `MoleWatch` + 2 lifetime tests |
| Docs drifting behind the code | ✅ Mitigated — `Stop` hook now catches committed drift; README no longer duplicates status |
| Purge deleting something not regenerable | ✅ Mitigated — Mole's own targets, exclusions and `mole_delete` in trash mode (verified arriving in the Trash); divergence test |
| dig's behaviour drifting from the CLI's | ✅ Mitigated — no cleaning policy in dig; test fails if the target lists differ |

---

## Review pass — 2026-11-12 (branch `review-fixes`)

Phased review and hardening pass covering safety, parity, accessibility, and local installation.

- ✅ Phase 0 safety: defaults kept during clean (C1), Purge/Installers really trash (C2), honest confirmations (C3), one operation at a time + state kept across navigation (C4), stop/quit safety (H4), stale-preview guard + Mole's actual results (H3)
- ⏳ Step 7: real Clean/Purge/Installers pass on a throwaway macOS account — **needs the owner** (admin rights)
- ✅ Phase 1: 1.71 preview format, whitelist editor state, NUL-safe scans, installer scan, uninstall via Terminal, version check, medium fixes
- ✅ Phase 2 steps 14–17: window reopen, Clean review polish, honest Sweep copy + errors, Settings/About/Go menu
- ✅ Step 18 accessibility pass
- ✅ Phase 3 parity: re-audited against 1.71; every row ✅ or justified n/a except system-cache clean (needs M9)
- ✅ Phase 4: `scripts/install-local.sh` — Release build signed with the local Apple Development identity, installed to `/Applications` and launched cleanly 🔬

### Independent review (2026-11-12)

A reviewer pass over the branch found 10 issues; all fixed with tests:
whitelist wiped when unreadable or not UTF-8; symlinked whitelist replaced;
Purge ignoring Mole's whitelist; failed scans or filters reading as empty or
unfiltered; "trashed" reported for paths already gone; lossy path decoding;
stale-preview guard bypassable from an open dialog; concurrent Clean dry runs
via ⌘R; Remove enabled with only hidden rows ticked; a fresh handoff script
deleted by the next.

## Native UI pass — 2026-11-12

Against Apple's HIG and *Adopting Liquid Glass* (macOS 27). Full rules in
[design.md](design.md).

- ✅ **No glass in the content layer.** 26 glass cards and 49 glass buttons removed; the system draws all of dig's glass (sidebar, toolbar, controls, sheets, inspector)
- ✅ Standard title bar: each section's title + a live subtitle; the hidden title bar and the app-named window are gone
- ✅ Native containers: `Table` (Apps, Purge, Installers, History, Analyze overview), outline `Table` with `DisclosureTableRow` (Clean), grouped `Form` (Maintenance, Settings, whitelist sheet), `.inspector` (Analyze), `ContentUnavailableView` for every idle/empty/loading/error state
- ✅ Actions in the toolbar — ≤3 groups plus one prominent primary action; no bottom bars; every toolbar command mirrored in a new **Actions** menu (⌘R refresh, ⌘⌫ removal confirmation)
- ✅ System colours throughout; clay stays as the asset-catalog accent and yields to a person's own accent colour
- ✅ Dashboard: one grid of identical fixed-size tiles (owner's request); Swift Charts sparklines and core bars; system gauges for health, storage and battery
- ✅ Sidebar grouped (Free Up Space · Inspect · Maintain); Settings as toolbar panes (General, Alerts)
- ✅ Finder conventions: Size before a flexible, middle-truncated Location column; `~` paths; context menus and double-click on every table; Space toggles checkbox rows
- ✅ History hides lookups — `mo uninstall --list` logs an "uninstall" session that changed nothing (`Session.isLookup`) 🔬
- ✅ Title-case section headers from Mole's category keys ("Compiler Cache") 🔬
- ✅ Real window snapshots: `-digSnapshot` now writes the window server's composite (`*-window.png`), glass and controls included — the "glass chrome needs a human look" gap is closed for layout and colour

## In-app only, no Mole in the UI — 2026-11-12

Owner's requirement: every feature runs in dig, never in Terminal, and the
interface never names Mole. See AGENTS.md invariant 11 and design.md *Writing*.

- ✅ **Uninstall in-app.** `AppUninstaller` + bridge `uninstall-plan`/`uninstall-run` run Mole's own batch uninstaller with only its terminal prompt replaced; native review sheet (removed / personal data as checkboxes / kept), result sheet. 4 live tests in a sandbox `HOME` with Mole's test Trash: plan matches Mole, removal is recoverable and selective, a stale plan is refused, unoffered data can't be slipped in 🔬
- ✅ Every user-facing "Mole"/`mo` removed — App strings, DigKit error descriptions, bridge stderr; the section is now **Maintenance**; Shell Completion removed. Kept: `brew install mole` and the About credit (GPL / trademark policy)
- ✅ **Nothing opens Terminal.** `TerminalHandoff` deleted. `AdminAccess` (`dig-admin.sh`) grants administrator access in dig — Touch ID via macOS's dialog or the password typed into dig — and runs the command with a private controlling terminal so one approval covers it, stdio still piped. Used by Optimize (every real run), Touch ID on/off, admin-needing uninstalls. 4 plumbing tests with a stub `sudo` 🔬
- ✅ Slim in-app: list from Mole's `collect_slim_candidates`, tick apps, Mole's `slim_one_app` on exactly those; an unoffered path is refused (live test) 🔬
- ✅ Engine updates in-app with `brew upgrade mole`; engine removal and shell completion dropped
- ⚠️ Not yet run for real: Touch ID on/off, an admin-needing uninstall, a real slim, a real update. Each changes the system, so each wants the owner present

## Review & QA pass — 2026-12-23 (branch `native-ui`)

- ✅ **Mole 1.78 verification:** `MoleCompatibility.testedSeries` bumped to `["1.78"]`; `WhitelistMatch` ported to 1.78's `is_path_whitelisted` (Format 2 `FINDER_METADATA` + `DS_STORE` split, `ms-playwright` narrowing, ASCII case-folding, prefix-glob semantics); whitelist file permissions preserved on write. M5 `p_core_count` fixed upstream in 1.78.
- ✅ **Correctness & concurrency:** `MoleProcess` drains output while writing stdin (no pipe deadlock on large batches); `MoleWatch` stream cancellation waits for child exit with SIGKILL escalation; `CleanListParser` strips only real size annotations and drops ambiguous lines; `mole-bridge.sh` fails `whitelist-save` loudly (exit 4) and reports partial uninstall outcomes on exit 9.
- ✅ **UI & Invariant 11 hardening:** centralized CLI text sanitiser (`UserFacingText`) so user-facing strings never name the engine; `RecoveryBanner` + Clean lock on failed recovery; Clean keeps unticked rows across manual rescan and avoids claiming unconfirmed whitelist restoration; Analyze clears stale map while loading a new folder; Maintenance disables changes while another task holds the gate and blocks Intel-code check while slimming; `HistoryView` actions and `SectionCommands` parity; `SettingsView` hardware text & Invariant 11 cleanup; `RemovalSheet` footer fix; `OptimizeView` VoiceOver labels; `DigApp` self-healing corrupted `NSSplitView` frame height.
- ✅ **Verification loop:** `scripts/check.sh` runs every stage, prints a pass/fail table, uses local `build/DerivedData.noindex` (deleted when it finishes), and discovers live suites from source.
- ✅ **Round 3 polish & verification:** `OptimizeView` hard top scroll-edge plus `--dry-run` rewrite / `.userFacing` line sanitisation, `AnalyzeView` bounded ellipsis truncation on narrow treemap tiles, `CleanView` singular/plural grammar, `SettingsView` deduplicating `DeviceCapability.current.summary`; all 42 light+dark captures re-verified after the `DigApp` split-view self-heal.
- ✅ **Round 4 safety fixes:** a new whitelist session recovers an unrestored one first and refuses (backup untouched) if it cannot; Clean stays locked until "Try Repair Again" succeeds, and the stopped screen no longer claims a restore; purge removal fails closed without Mole's in-use check; an interrupted removal keeps the items already trashed; `userFacing` matches `mo` only as a command and rewrites `MOLE_*`; Sweep shows per-item refusal reasons. 194 tests / 26 suites.
- ✅ **Round 5 parser hardening:** a path with a newline in it (e.g. `Logs/mole⏎,`) reaches the clean list as two lines; the head is a different real path (Mole's own log folder), so `CleanListParser` now drops **both** halves (counted in `malformedLines`), and the Clean notice reads “N items have unusual names”, counting a split pair once (`droppedItemCount`).
- ✅ **v1.0 audit — Homebrew uninstall wording:** Homebrew-cask apps are removed permanently via `brew uninstall --cask` even in Trash mode (leftovers still go to the Trash); the in-app uninstall sheet, `README.md`, and `CHANGELOG.md` were updated to state the exception (with unit test coverage).
- ✅ **After v1.0 — uninstall failure text:** a failed uninstall showed the engine’s terminal advice (`brew uninstall --cask`, “restart Terminal”, `mole touchid`), and two Finder suggestions were blanked whole. `AppUninstaller.failureText` now words the known cases and drops only the sentences that name a command; a test reads every suggestion from the installed engine. 202 tests / 28 suites, plus the uninstall live suite (5) and the Debug app build. Not seen on screen: it needs a real failed uninstall. Open: a failed engine upgrade still shows Homebrew’s own last error line, which could contain advice to run a command.
- ✅ **Notices say which, why and what to do** (owner's request, 2026-12-24): the Clean notice and confirmation name the items that can't be kept (“mole↵,” in ~/Library/Logs), with Show in Finder; uninstall notes name apps; Purge/Installers results are a sheet listing every item left behind with its reason (including already-gone, failed and protected, which the bridge reported and dig dropped); protected-list errors are plain words, and Try Repair Again now also shows on the failed and review screens (it was missing there while Clean stayed locked); “Can’t be kept” opens on click; Open History buttons. Also fixed: advice quoting a name like 'App - Helper' was dropped as a command. Review fixes: the unkeepable warning follows the ticks (items under a kept folder drop out); something not found on disk isn’t offered for renaming; already-gone items leave the Purge/Installers table and are counted apart; no visible message names the engine’s config folder; reasons joined into sentences end with a full stop. 222 tests / 29 suites and the Debug build. The live suites (25) passed and the Clean notice was checked on screen after these review fixes.
- ✅ **Menu bar icon** (owner’s request, 2026-12-24): the app icon’s trowel as a template image replaces the `mountain.2.fill` symbol.
- ✅ **One dig in Spotlight** (owner’s report, 2026-12-24): builds go to `.noindex` folders and packaging deletes its build afterwards; old build copies removed.

## Release checklist (local daily use)

| | |
|---|---|
| ✅ | Every parity row ✅ or justified n/a against Mole 1.78 (system-cache clean needs M9) |
| ✅ | Full suite (222) and live clean suites (25) green — `scripts/check.sh --live` |
| ✅ | Independent review pass; all 10 findings fixed with tests |
| ✅ | Release build installed to `/Applications` and launching |
| ⏳ | **Real Clean / Purge / Installers pass on a throwaway macOS account** — needs the owner (admin rights) |
| ✅ | Visual pass of every screen, light and dark, via `-digSnapshot` real window captures, after the native UI pass |
| ✅ | `clean --external` against a mounted volume — a disk image, which Mole accepts as external; a physical USB drive is a nice-to-have, not a blocker |
| ⏳ | One week of daily use with no surprises |

## Next up

All nine sections work. What is left is depth rather than breadth:

1. **M7 Foundation Models** — explanations in Clean, natural-language Analyze
2. **M5 self-managing runtime** — makes dig standalone without Homebrew
3. **M9 privileged helper** — widens Optimize and system-cache Clean
4. **M8 GPU work** — measure the Canvas treemap before reaching for Metal
5. Before any real-world clean: exercise M3 on a throwaway macOS account
