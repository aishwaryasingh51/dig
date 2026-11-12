# dig — design

Maintained alongside the code. When a visual, motion or copy convention changes,
change it here in the same commit — and note it in
[progress.md](progress.md). See *Keeping the docs true* in `CLAUDE.md`.

## The idea

A mole digging through earth. You surface into lamplight; you tunnel down into
dark soil. Every visual decision comes back to that: warm, earthy, tactile —
the opposite of the cold chrome-and-neon that cleanup utilities default to.

The app is called **dig** because that is the verb. Sections are named for what
a mole does, not what a program does: the dashboard is the **Burrow**.

## Colour

Defined in code in `App/Design/DigPalette.swift`, so the values and the contrast
reasoning live in one reviewable place. The single exception is `AccentColor`,
which macOS will only read from an asset catalog — see below.

| Token | Light | Dark | Use |
|---|---|---|---|
| `digBackground` | `#FAF4EC` | `#17110D` | Window base — sand above, tunnel below |
| `digSurface` | `#FFFBF6` | `#2B1F17` | Cards, sidebars, popovers |
| `digFur` | `#D9CDBF` | `#3E3A36` | Hairlines, inactive chrome |
| `digText` | `#2B1F17` | `#F2E9DE` | Primary text |
| `digTextSecondary` | `#6B5A4A` | `#B3A594` | Labels, captions |
| `digClay` | `#9E4F2D` | `#B5623C` | **Primary accent** — selection, primary action |
| `digAmber` | `#B87A1E` | `#E8A33D` | Lamplight — progress, the "digging" state |
| `digCopper` | `#7D5236` | `#9C6644` | Secondary accent, tool metal |
| `digMoss` | `#4F7042` | `#6B8F5E` | Healthy, safe, space reclaimed |
| `digRust` | `#8C3721` | `#A4442E` | Destructive — a burnt red, never `#FF0000` |
| `digNose` | `#C07E77` | `#D89A94` | The mole's nose. Empty states and the mascot only |

`digBone` is deliberately **not** appearance-aware. It sits on clay or copper
fills that are saturated in both modes, so flipping it to dark ink in light mode
would put dark text on a dark-enough surface and fail contrast.

### The accent colour is an asset, not a modifier

`.tint(.digClay)` does **not** change sidebar selection on macOS — the system
draws that from the app's accent colour asset. `digClay` is therefore duplicated
into `App/Resources/Assets.xcassets/AccentColor.colorset` (both appearances) and
wired with `ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME`. Changing the primary
accent means changing it in **both** places, or the sidebar silently reverts to
system blue.

Light mode is **fresh-turned earth** seen from above. Dark mode is **the
tunnel**. Accents are darkened in light mode to hold contrast against sand —
`digClay` at its dark value on `#FAF4EC` does not pass, which is why the light
variant differs rather than reusing one hex for both.

### Semantic ramps

`Color.digHealth(_:)` maps a 0–100 score and `Color.digLoad(_:)` a 0–1
fraction onto moss → amber → rust. Use these instead of hand-picking a colour
per gauge, so a "70%" means the same thing everywhere in the app.

Never encode meaning in colour alone: every gauge carries its number, and every
status tile carries a label.

## Liquid Glass

The API is macOS 26.0+ (`glassEffect(_:in:)`, `GlassEffectContainer`,
`Glass.regular/.clear`, `.tint(_:)`, `.interactive(_:)`). dig targets 26.0, so
there are no availability branches anywhere in the codebase.

Four rules, enforced by `App/Design/DigGlass.swift`:

1. **Tint sparingly.** Glass already refracts what is behind it; a saturated
   tint turns that into mud. `digCard()` is untinted. `digAccentCard()` exists
   for the one accented surface on a screen — reach for it at most once.
2. **Group nearby glass.** Sibling surfaces share a `GlassEffectContainer`
   (`DigGlassGroup`) so they blend rather than stacking into a brighter slab.
3. **Never nest glass in glass.** Layering multiplies blur and destroys
   legibility. A glass card holds flat content.
4. **Always honour Reduce Transparency.** Every helper falls back to an opaque
   surface with the same geometry. This is correctness, not polish.

Interactive glass (`.interactive(true)`) is for surfaces the user can act on —
rows, buttons. Static readouts do not shimmer under the pointer.

## Motion

Progress is **displacement**: soil falling, a tunnel extending. Reserve motion
for scan and clean progress, where it communicates that work is happening to
real files. Everything else holds still.

- Value changes use `.contentTransition(.numericText())` so numbers roll rather
  than pop.
- Gauges animate with `.smooth(duration: 0.5–0.6)` — long enough to read as
  physical, short enough not to lag a 2-second sampling interval.
- No decorative idle animation anywhere. A cleanup tool that fidgets reads as
  untrustworthy.

## Typography

System font throughout. Rounded (`design: .rounded`) for numerals in gauges and
tiles — it reads warmer and suits the earthy palette. Default design for body
and labels. Monospaced digits (`.monospacedDigit()`) anywhere a number updates
in place, so the layout does not jitter.

## Iconography

SF Symbols only, so weights and optical sizes stay consistent with the OS.

| Section | Symbol |
|---|---|
| Burrow | `chart.bar.xaxis.ascending` |
| Clean | `sparkles` |
| Analyze | `chart.pie` |
| Apps | `square.grid.3x3` |
| Purge | `shippingbox` |
| Installers | `arrow.down.app` |
| Optimize | `speedometer` |
| History | `clock.arrow.circlepath` |
| Mole | `wrench.and.screwdriver` |

The menu bar uses `mountain.2.fill` — a soil mound, legible at 16pt.

### App icon

`App/Resources/dig.icon`, authored in Icon Composer (Xcode 26's `.icon`
format — a bundle of `icon.json` plus layer PNGs, not an asset-catalog
imageset).

A **shovel** standing in earth: the dome is the blade, the vertical pill the
shaft, the horizontal pill the grip. It sits on a linear gradient from copper
(`srgb 0.668, 0.475, 0.259` — the palette's `digCopper`) at the base up to white,
so the tool reads as rising out of soil. The three layers carry Icon Composer's
`glass: true`, which ties the icon to the Liquid Glass surfaces inside the app.

The verb, not the animal: the app is called dig, and a shovel survives being
scaled to 16pt in a way a mole silhouette would not.

Wired via `ASSETCATALOG_COMPILER_APPICON_NAME = dig` in `scripts/genproj.py`.
The build compiles it to `dig.icns` plus an `Assets.car` entry and sets
`CFBundleIconName`. Because `App/` is a synchronized folder, dropping the
`.icon` in needed no project edit.

## Screen-specific conventions

**Analyze.** Area is size, and nothing else encodes magnitude. Directories take
the clay ramp and files copper, shaded by rank so neighbours stay distinguishable
without a legend. Labels are drawn only where a rectangle has room for them
(> 74 × 34pt); everything else relies on hover and the footer. Single click
selects, double click drills in.

**Optimize.** A log, not a progress bar: Mole reports what it is doing step by
step, and dig renders those markers rather than inventing a percentage it cannot
know. `➤` is a section in `digClay`, `→` a step, `✓` already-fine in `digMoss`,
`◎` needs-attention in `digAmber`, `✗` a failure in `digRust`.

**Clean explanations.** Every candidate has an info popover saying what it is and
what happens after. The confidence badge is not decoration — `checked` in moss,
`from its location` in copper, `unrecognised` in grey. Someone deciding what to
delete is entitled to know whether dig verified this exact path or is reasoning
from where it sits. "dig does not have a description for this one" is a perfectly
good answer; a plausible guess is not.

**History.** Every removal states whether it is recoverable. A trashed item gets
`trash` in moss; a permanent removal gets `xmark.bin` in rust. This is the only
place a user can find out what is still retrievable, so it is never implied.

## Layout

`NavigationSplitView`: sidebar of sections, detail pane per section. Sidebar
190–260pt, detail minimum 620×460. Window minimum 900×620.

Dashboard tiles are a `LazyVGrid` with `.adaptive(minimum: 210)`, so the grid
reflows from one column to four as the window grows without breakpoints.

## Destructive screens

Clean, Apps, Purge and Installers can remove files. They follow one shape:

1. **Preview before anything happens.** The screen opens on an explanation and
   a Scan button, not on a running operation.
2. **The default selection follows who does the deleting.**

   | Screen | Default | Why |
   |---|---|---|
   | Clean | everything **ticked** | Mole deletes; unticking is the only way to protect something, so the ticked state mirrors what would happen anyway |
   | Apps | n/a — one app at a time | |
   | Purge, Installers | everything **unticked** | these are the user's own project directories and downloads rather than caches. Nothing is staged for removal until they choose it |

   This asymmetry is deliberate. Ticking everything by default is honest when it
   reflects what the tool would do without you; it is presumptuous when dig is
   the one doing the removing.
3. **Show the CLI's own numbers.** Sizes come from Mole's strings
   (`103.4MB`), not from dig's re-parse of them. dig's parsed bytes are for
   totals and sorting only.
4. **Admit gaps.** If the preview could not be fully read, say how many entries
   are missing and what will happen to them. A short list the user believes is
   complete is worse than an honest one.
5. **Say what was protected on failure.** The error state confirms the whitelist
   was restored, because that is the user's actual worry.
6. **Report partial outcomes honestly.** When dig does the removing, a run where
   40 of 50 items succeeded says exactly that and leaves the 10 failures
   selected — it does not collapse to a single "failed".
7. **Say that it is recoverable**, every time. "Still recoverable from the Trash
   until you empty it" is the sentence that lets someone press the button.

Destructive buttons use `digClay` (the primary accent), never `digRust` — rust
marks a *warning about* destruction, not the ordinary act of cleaning, which is
the whole point of the app.

## Writing

Plain, calm, specific. The app is about to delete the user's files, so it never
sounds excited about it.

- Say what will happen, in numbers: "132 items · 4.64 GB".
- Name the failure honestly: "dig lost the tunnel", then the actual error.
- No exclamation marks. No "Oops". No celebration of deletion.
- Theme flavour is allowed in headings and empty states ("Not dug out yet"),
  never in anything the user needs to make a decision from.

## Accessibility

Non-negotiable, not a later pass.

- Every tile is one accessibility element with a label and a spoken value.
- Decorative sparklines are `.accessibilityHidden(true)`; their data is in the
  tile's value.
- Reduce Transparency swaps glass for opaque surfaces everywhere.
- Colour is never the only signal.
- Full keyboard navigation via the standard sidebar/list behaviour — do not
  replace lists with custom hit-testing.
