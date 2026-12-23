# dig

A native macOS app for cleaning, analysing and monitoring your Mac.

dig is a SwiftUI front end for [Mole](https://github.com/tw93/Mole) (`mo`), the
open-source CLI by [tw93](https://github.com/tw93). Mole does the scanning and
deleting; dig gives it a native interface — a live system dashboard, a disk
treemap, an app uninstaller, and a review screen that lets you pick over what a
cleanup would remove before it runs.

> dig is an independent project. It is not affiliated with, endorsed by, or
> supported by the Mole project or [mole.fit](https://mole.fit/). Please report
> dig's bugs here, not upstream.

## Requirements

- macOS 26 (Tahoe) or later
- Apple Silicon (M1 or newer) — there is no Intel build
- The Mole CLI: `brew install mole` — dig is tested against the 1.78.x series
  and says so when the installed Mole is outside it

## Status

**[docs/progress.md](docs/progress.md) is the live status** — milestones, what
has been verified against the real CLI, and the open risks.

Deliberately not repeated here. An earlier version of this file carried its own
status table, which went stale within a few sessions while progress.md stayed
current: two copies of the same facts means one of them is wrong. One line that
points somewhere true beats a table that quietly is not.

## What dig does

| Section | |
|---|---|
| **Burrow** | Live dashboard — processor, memory, disk, network, battery, busiest processes |
| **Clean** | Preview every cache Mole would remove, untick what you want to keep, then clean |
| **Analyze** | Disk treemap where area is size; Mole's whole-Mac overview; external volumes |
| **Apps** | Installed apps with sizes; review what goes, then uninstall in the app |
| **Purge** | Build artifacts in your project folders — `node_modules`, `.build`, `target` and the rest of Mole's list |
| **Installers** | Leftover `.dmg`, `.pkg`, `.iso`, `.xip` and installer `.zip` files |
| **Optimize** | Refresh caches, flush DNS, repair file associations |
| **History** | What was removed, and whether it can still be recovered |
| **Maintenance** | Touch ID for sudo, slimming Intel code from apps, updating the cleanup engine |

## How it talks to Mole

Mole picks its output format by looking at stdout: `status` and
`uninstall --list` emit JSON whenever stdout is not a terminal. dig always
attaches a pipe, so it gets machine-readable output without passing a flag.
`status --watch` streams newline-delimited JSON on an interval, which is what
drives the live dashboard.

Things worth knowing if you work on this — the full list is in
[AGENTS.md](AGENTS.md):

- **`analyze` needs its flag before the path.** `mo analyze --json ~/Documents`
  works; `mo analyze ~/Documents --json` silently prints nothing.
- **A watch process must be owned, not just iterated.** Breaking out of a
  `for await` loop does not kill the child if anything still holds the stream.
  `MoleWatch` exists so the lifetime is explicit.
- **Purge and Installers call Mole's own functions.** Neither command can be
  driven without a terminal, so `mole-bridge.sh` sources Mole's libraries and
  calls its scan, whitelist and `mole_delete` routines. No cleaning policy
  lives in dig.
- **Uninstall runs in dig too.** Mole's `mo uninstall` takes its confirmation
  only from a real terminal; dig runs the same uninstaller through the bridge
  and the person confirms in dig's review sheet instead.
- **Administrator access is granted in dig.** `AdminAccess` runs a command
  after one `sudo -v` (Touch ID through macOS's own dialog, or the password
  typed into dig), giving it a private controlling terminal so that one
  approval covers every `sudo` inside — while its stdin and stdout stay pipes,
  so no prompt or menu is reachable. Nothing in dig opens Terminal.

## Safety

dig deletes files, so the rules are explicit:

1. Nothing is removed that you did not see and agree to, and every destructive
   action asks first.
2. Purge, Installers and uninstall go to the **Trash**. **Clean deletes
   permanently** — that is how `mo clean` works — and its confirmation says so.
3. A parsing bug must cause under-cleaning, never over-deletion.
4. A crash or quit mid-operation must not leave your configuration modified.

The one file dig writes on your behalf during a clean is Mole's whitelist. It is
backed up byte for byte, sentinel-guarded, written through a symlink if it is
one, carries Mole's defaults when you had no file, and is restored on the next
launch if dig dies mid-clean.

## Building

```bash
scripts/check.sh            # DigKit tests + app build (the everyday loop)
scripts/check.sh --live     # also the live clean tests against real Mole
scripts/install-local.sh    # Release build, signed locally, into /Applications
```

The fast suite is read-only and mocked. The opt-in live-CLI tests skip
themselves when no `mo` is installed and are sandboxed: they run against a
throwaway `HOME`, `MOLE_TEST_TRASH_DIR`, and a throwaway 20 MB APFS disk image,
never touching your real home folder or escalating privileges.

## Licence

dig is [GPL-3.0](LICENSE), the same licence as the Mole CLI it builds on.

Mole was relicensed from MIT to GPL-3.0 in June 2026 and carries a trademark
policy asking forks to use their own name and icon. dig honours that: different
name, different icon, and Mole credited as the upstream it depends on.
