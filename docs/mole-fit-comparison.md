# dig vs. Mole for Mac (mole.fit)

Research notes on the paid GUI by the same author, used to inform what dig builds
**after** CLI parity. Feature ideas only — none of its design, wording, branding
or assets are copied, and dig keeps its own name and icon per Mole's trademark
policy.

Captured 2026-08-05 from mole.fit.

## The assumption this corrected

I had been treating mole.fit as a superset of the CLI. It is not.

**The paid app does not have `purge`, `installer` or `touchid`** — mole.fit says
so itself, listing them as terminal-only. So once dig reaches CLI parity it will
cover three things the paid app does not, in a GUI, for free. That is the clearest
statement of dig's reason to exist.

The relationship is two overlapping circles, not nested ones:

```
  CLI only            both                    mole.fit only
  ────────            ────                    ─────────────
  purge               clean                   Software (app updates)
  installer           optimize                Privacy Check
  touchid             analyze                 Clean Screen
  JSON output         status                  fan control
  watch mode          menu bar HUD            per-process power/temp
```

## What mole.fit has that the CLI does not

Post-parity candidates. None of these is a Mole CLI feature, so under dig's own
rule — parity before enhancement — none ships until the parity matrix is clear.

| Feature | What it does | Notes for dig |
|---|---|---|
| **Software** | App updates across Mac App Store, Sparkle, Electron, Homebrew cask/formula, GitHub Releases. Plus startup-item management and 15+ leftover categories on uninstall | The largest single feature. Homebrew and Sparkle are tractable; MAS is not scriptable. Would need the privileged helper for startup items |
| **Privacy Check** | Live camera and microphone *use* — not permission lists — with per-app notifications and a "stop notifying for this app" control | Genuinely useful and unrelated to cleaning. macOS exposes this without root |
| **Clean Screen** | Blanks the display to a flat colour for wiping the screen and keyboard, with an input lock | Small, self-contained, pleasant. Cheap to build |
| **Fan control** | On Macs that have fans | Requires root and hardware access. Your M5 Air is fanless, so unverifiable here |
| **Per-process power and temperature** | In the process list | Mole's `status` JSON carries only pid, ppid, name, command, cpu, memory and memory_bytes. This must come from `powermetrics`, which needs root — so it is helper-gated, not parity |

## Presentation ideas worth stealing

Patterns, not pixels. Several are cheap and improve what dig already has.

| Idea | dig today | Worth doing |
|---|---|---|
| Results sorted by deletion impact | Clean groups by category, sorted within | Yes — an "impact" sort across categories |
| **Hardlink-aware sizing** | Inherited — Mole's `get_dir_size_kb` runs `du -skP`, and `du` counts a hard-linked file once per invocation | Partly done. The gap is *across* candidates: each gets its own `du`, so a file hardlinked into two of them is counted twice in the total. Mole has the same limitation, and it already tracks dev+inode identity in `common.sh` for aliased paths, so the pieces exist |
| Right-click in the treemap to trash or reveal | Reveal and Open buttons in the footer, no context menu | Yes — a context menu is the obvious gesture. Note trashing from Analyze is *not* a CLI capability, so it is post-parity |
| Sortable process list with click-to-pin | Top five, fixed order | Yes — cheap, and pinning is genuinely useful while watching a leak |
| 60-second sparklines | 60 samples at a 2s interval, so ~120s | Trivial to align; theirs is the more honest window |
| Menu bar icon-only compact mode | Icon plus CPU percentage | Yes — a compact mode belongs in Settings |
| Menu bar right-click quick menu | Left-click popover only | Yes |
| Bento grid layout | Adaptive `LazyVGrid`, uniform tiles | Maybe. Varying tile sizes suit a dashboard, but dig's grid reflows cleanly and a bento needs breakpoints |

## Where dig already differs deliberately

| | dig | mole.fit |
|---|---|---|
| Price | Free, GPL-3.0 | $19 one-time, 2 Macs |
| Platform | macOS 26+, Apple Silicon only | macOS 14+, Apple Silicon and Intel |
| Trial | No limits | Two free uses per tool; scanning always free |
| `purge`, `installer`, `touchid` | Parity goal | Not in the GUI at all |
| Source | Open | Closed |

dig's narrower platform floor is a deliberate trade: macOS 26 only is what makes
unconditional Liquid Glass possible.

## What this does not change

Nothing here alters the parity plan. mole.fit is a useful map of where a GUI can
go once the CLI is fully covered, and a reminder that three of dig's parity
targets are things the paid app never attempted.
