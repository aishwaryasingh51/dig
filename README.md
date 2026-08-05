# dig

A native macOS app for cleaning, analysing and monitoring your Mac.

dig is a SwiftUI front end for [Mole](https://github.com/tw93/Mole) (`mo`), the
open-source CLI by [tw93](https://github.com/tw93). Mole does all the scanning
and deleting; dig gives it a native interface — a live system dashboard, a disk
treemap, an app uninstaller, and a review screen that lets you pick over what a
cleanup would remove before it runs.

> dig is an independent project. It is not affiliated with, endorsed by, or
> supported by the Mole project or [mole.fit](https://mole.fit/). Please report
> dig's bugs here, not upstream.

## Requirements

- macOS 26 (Tahoe) or later
- Apple Silicon (M1 or newer) — there is no Intel build
- The Mole CLI, which dig can install and keep updated itself

## Status

Early. `DigKit` — the layer that drives the CLI — is built and tested. The app
target is next.

| Component | State |
|---|---|
| `DigKit` process + streaming layer | working, tested against the real CLI |
| Models for `status`, `analyze`, `uninstall --list`, `history` | working |
| `clean --dry-run` preview parser | working |
| Self-managing CLI runtime + auto-update | not started |
| App shell, Burrow dashboard, menu bar | not started |
| Clean review UI | not started |
| Privileged helper (system caches, `optimize`) | not started |

## How it talks to Mole

Mole picks its output format by looking at stdout: `status` and
`uninstall --list` emit JSON whenever stdout is not a terminal. dig always
attaches a pipe, so it gets machine-readable output without passing a flag.
`status --watch` streams newline-delimited JSON on an interval, which is what
drives the live dashboard.

Two details worth knowing if you work on this:

- **`analyze` needs its flag before the path.** `mo analyze --json ~/Documents`
  works; `mo analyze ~/Documents --json` silently prints nothing, because the Go
  binary uses stdlib `flag` parsing, which stops at the first non-flag argument.
- **A watch process must be owned, not just iterated.** Breaking out of a
  `for await` loop does not kill the child if anything still holds the stream.
  `MoleWatch` exists so the lifetime is explicit. There is a test for this.

## Building

```bash
cd DigKit && swift test
```

The live-CLI tests skip themselves when no `mo` is installed. They are read-only:
nothing in the suite deletes, uninstalls, or asks for privileges.

## Licence

dig is [GPL-3.0](LICENSE), the same licence as the Mole CLI it builds on.

Mole was relicensed from MIT to GPL-3.0 in June 2026 and carries a trademark
policy asking forks to use their own name and icon. dig honours that: different
name, different icon, and Mole credited as the upstream it depends on.
