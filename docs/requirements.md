# dig — requirements

Maintained alongside the code: when scope is added, dropped or reinterpreted,
change it here in the same commit and note it in [progress.md](progress.md).
Per-item build state lives in progress.md, not here — this file says *what dig
must do*, that one says *how far along it is*.

## Goal

**Everything Mole does, in a native macOS app, free.**

That is the whole philosophy. dig is not a reinterpretation of Mole and not a
subset of it: every command, flag and configuration surface the CLI exposes must
be reachable from the app. Parity is the baseline, not the ambition.

Two rules follow from it:

1. **Parity before enhancement.** No feature that Mole does not have ships while
   any part of Mole's surface is still unreachable. Menu bar widgets, on-device
   intelligence and GPU work are all post-parity.
2. **Mole owns the behaviour.** dig never decides what to clean, where to look,
   or how to remove it. Where a command cannot be driven through `mo`
   non-interactively, dig sources Mole's libraries and calls its functions.

`docs/progress.md` carries the parity matrix and the current score.

## Platform

| Requirement | Value | Why |
|---|---|---|
| Architecture | arm64 only, M1 and newer | Stated project scope; no Intel build |
| Minimum OS | macOS 26.0 (Tahoe) | Liquid Glass is 26.0+, and dig uses it unconditionally |
| Toolchain | Xcode 26+, Swift 6, strict concurrency | Matches the deployment target |
| Sandbox | Off | dig spawns the CLI and reads caches across the user domain; App Sandbox permits neither |
| Hardened runtime | On, with library validation disabled | Required to execute the ad-hoc-signed Go binaries Mole ships |
| Distribution | Developer ID + notarisation | Not the Mac App Store — incompatible with GPLv3 §6 and with running unsandboxed |
| Licence | GPL-3.0 | Matches the CLI dig is built on |

## Functional

### F1 — Burrow (dashboard) · shipped

Live system view driven by `mo status --watch`, at a 2-second interval.
Health score, CPU (including per-core), memory, disk, network, battery, thermals,
trash size, busiest processes. Must degrade gracefully when the hardware does not
report something (fanless Macs, GPUs with no utilisation counter).

Core topology is read from sysctl, not the CLI — Mole reports 0 performance
cores on M5 because it matches the name "Performance" and the M5 calls that tier
"Super".

### F2 — Menu bar · shipped

Always-available readout at a slower interval (5s). CPU, memory, free space,
health. Opens the main window; quits the app.

### F3 — Clean with review · shipped

The flagship. Run `mo clean --dry-run`, parse the preview, present every
candidate grouped by category with sizes, let the user deselect, then clean.

Selective cleaning is achieved by writing deselected paths into Mole's whitelist
and running `mo clean`. **This mutates a real user file and must be crash-safe**
(backup → sentinel → write → run → restore, with recovery on next launch).

Must show a total, a per-category total, and how many candidates dig could not
parse — silently under-reporting is not acceptable.

That Mole honours the whitelist is verified against the real CLI rather than
assumed (`WhitelistLiveTests`). If that test ever fails, this feature must not
ship in its current form.

### F12 — Whitelist management · shipped

`mo clean --whitelist` and `mo optimize --whitelist`, driven through Mole's own
`lib/manage/whitelist.sh`. Two modes, two config files — `mo uninstall
--whitelist` does not exist; Mole errors and points at the other two.

Patterns are stored in Mole's portable `~/…` form. The picker emits a literal
`$HOME`, which matches nothing; Mole's own UI converts before saving, and dig
does the same. A live test proves a pattern saved through dig actually leaves
the CLI's candidate list — storing something that looks right but never matches
is the failure mode this guards.

Saving rewrites the whole file, so hand-edited entries are shown and preserved
rather than silently dropped. The editor refuses to open while dig holds its
temporary managed block on the clean whitelist, since a save then would drop
those protections mid-run.

### F4 — Analyze · shipped

Disk treemap from `mo analyze --json <path>`. One directory level per call;
drilling down re-invokes. Results cached per path. Must handle the flag-before-
path requirement.

### F5 — Apps · shipped

Inventory from `mo uninstall --list` with real app icons, size and source
(Homebrew / direct). **Uninstalling happens entirely in dig — never in
Terminal** (owner's requirement, 2026-11-12). `AppUninstaller` runs Mole's own
`batch_uninstall_applications` through the bridge (`uninstall-plan`,
`uninstall-run`), replacing only Mole's terminal prompt with dig's review sheet:
the app and its leftovers, personal data as opt-in checkboxes (kept by
default, as Mole does), system-level remnants listed as kept. Trash by default;
permanent is an opt-in toggle. Apps needing administrator access get it in the
sheet, through `AdminAccess` (see F10).

### F6 — Purge and Installers · shipped

Both CLI commands are TUI-locked, so dig cannot drive them through `mo`. It
drives **Mole's own shell functions** instead: `mole-bridge.sh` sources
`lib/clean/project.sh` and `bin/installer.sh` and calls `scan_purge_targets`,
`filter_nested_artifacts`, `filter_protected_artifacts`, `scan_all_installers`
and `mole_delete` (trash mode; never `safe_remove`, which deletes permanently).

**No cleaning policy may live in dig.** Target lists, search paths, exclusion
rules and the deletion routine are Mole's, so dig finds and removes exactly what
the CLI would — including after the CLI updates itself.

An earlier implementation reimplemented the scan in Swift and diverged badly: 13
of 34 purge targets, `vendor` and `Pods` wrongly excluded, an invented age
filter, no project-indicator requirement, 3 of 9 installer locations. A test now
parses `MOLE_PURGE_TARGETS` out of Mole's source and fails if dig's list drifts.

Removal runs with `MOLE_DELETE_MODE=trash`, so it is recoverable, and it inherits
Mole's path validation, whitelist handling and history logging.

### F7 — Optimize · shipped

`mo optimize` streamed into a log view. A real run always asks for
administrator access first (in dig, via `AdminAccess`), so every step runs.
Preview needs none.

### F13 — Maintenance · shipped

All in dig, nothing in Terminal (owner's requirement, 2026-11-12):

- **Touch ID for sudo** — status, then `mo touchid enable|disable` under
  `AdminAccess`.
- **Cleanup engine updates** — `brew outdated` check and `brew upgrade mole`,
  run by dig. Never `mo update`.
- **Slim apps** — the bridge's `slim-scan` lists what Mole's
  `collect_slim_candidates` offers; the person ticks apps; `slim-run` calls
  Mole's `slim_one_app` on exactly those (copy, verify, swap, original to the
  Trash). Nothing ticked by default.
- **Not offered:** removing the engine (`mo remove` takes its confirmation
  inline, from a terminal only — dig would have to type Enter into a fake
  terminal) and shell completion (a CLI feature).

### F8 — History · shipped

Activity timeline from `mo history --json`, including per-file deletion records
and whether each was recoverable.

### F11 — Explanations · shipped

Every cleanup candidate carries a plain-English description of what it is and
what the user notices after removing it, plus a **confidence level**: checked,
inferred from its location, or unrecognised.

**Explanations must never come from a language model.** Facts come from
`PathKnowledge`, a table that can be read, reviewed and tested. The on-device
model was evaluated for this and produced confident falsehoods about what
deleting a cache costs — the specific failures are pinned as regression tests.
A model may be used for cleanup summaries and disk search, where being wrong is
visible and costs nothing; never where a deletion decision rides on it.

dig does not adjudicate safety. Mole decided the path is a candidate; dig
explains what it is so the user can decide.

### F9 — Self-managing CLI runtime

dig installs and updates its own copy of the Mole CLI:

- Fetch the latest release from the GitHub API
- Download the source tarball plus `binaries-darwin-arm64.tar.gz`
- **Verify every asset against `SHA256SUMS` before writing to disk, and fail
  closed.** This is mandatory: dig strips the quarantine attribute so the
  binaries will execute, which removes Gatekeeper from the loop, leaving the
  checksum as the only integrity check.
- Install to a versioned directory, swap a `current` symlink atomically
- Keep the previous version for one-click rollback
- Prefer an existing Homebrew install when present, with a setting to override
- Never call `mo update`

### F10 — Privileged operations

**Now:** `AdminAccess` (`dig-admin.sh`). One `sudo -v` up front — Touch ID via
macOS's dialog, or the password typed into dig, sent on stdin and never
stored — then the command runs with a private controlling terminal (via
`/usr/bin/script`) so the approval covers every `sudo` inside it, while stdin
and stdout remain pipes. Used by Optimize, Touch ID, and uninstalls that need
admin.

**Later, possibly:** `dig-helper`, a root daemon registered via
`SMAppService`, for system caches in `clean`.

**The helper must validate its client's code signature** (audit token →
`SecCodeCheckValidity` against a requirement pinned to the Team ID) and accept
only a fixed allowlist of subcommands, never arbitrary argv. Without both, any
local process could drive a root daemon. There must be a test asserting an
unsigned client is refused.

## Non-functional

### N1 — Safety

dig is a tool for deleting files. In order of importance:

1. Nothing is deleted that the user did not see and agree to.
2. Where dig deletes, it deletes to the Trash.
3. A bug in parsing must cause under-cleaning, never over-deletion.
4. A crash mid-operation must not leave the user's configuration modified.
5. Destructive actions are previewable, and previews are honest about gaps.

### N2 — Honesty

Sections ship when they work. No dead controls, no fake progress. When dig
cannot do something — no CLI installed, no privileges, an unparseable preview —
it says so plainly and says what would fix it.

### N3 — Resilience to CLI drift

dig auto-updates the CLI beneath itself, so the JSON contract can change without
warning. Every model field must tolerate missing, null and wrong-typed values.
Fixtures captured from a real CLI are the regression contract; a known-good
version range is recorded, with pin and rollback available.

### N4 — Process hygiene

No leaked child processes. Streaming processes are owned by an explicit handle
whose lifetime is the consumer's, with tests proving termination on both
`stop()` and deinit.

### N5 — Accessibility

VoiceOver labels and values on every tile; Reduce Transparency honoured
throughout; colour never the sole carrier of meaning; full keyboard navigation.

### N6 — Trademark and attribution

Distinct name and icon, Mole credited as upstream, no implication of endorsement
by tw93 or mole.fit — as the Mole trademark policy asks.

## Out of scope

- Intel Macs, and macOS 15 or earlier
- Mac App Store distribution
- Reimplementing Mole's cleanup logic (except F6, where the CLI offers no
  automatable path)
- Any network activity beyond fetching Mole releases from GitHub
- Telemetry or analytics of any kind
