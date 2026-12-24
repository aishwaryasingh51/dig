# dig — design

Maintained alongside the code. When a visual, motion or copy convention changes,
change it here in the same commit — and note it in
[progress.md](progress.md). See *Keeping the docs true* in `AGENTS.md`.

## The idea

dig should feel like an app Apple shipped. A person who knows Finder, System
Settings and Activity Monitor should find nothing to learn about how dig works,
only about what Mole does.

That means the system draws the chrome, the content uses the system's own
containers, and dig's personality lives in two places only: its accent colour
(clay, the colour of turned earth) and its words. The verb is in the name; the
dashboard is still the **Burrow**.

The rules below come from Apple's Human Interface Guidelines and *Adopting
Liquid Glass* (developer.apple.com, as of macOS 27). Where this document says
"Apple:", it is quoting them.

## Liquid Glass: the control layer, never the content

> Apple: "Liquid Glass forms a distinct functional layer for controls and
> navigation elements … Don't use Liquid Glass in the content layer."

- **The system draws all of dig's glass.** The sidebar, toolbar, search field,
  sheets, popovers, menus, the inspector and every standard control pick it up
  on their own. dig applies `glassEffect` nowhere. (An earlier version put glass
  on every card, row and button; that was the single biggest reason it did not
  look native.)
- **Content uses native containers.** `Table` for anything with columns,
  `Table` + `DisclosureTableRow` for hierarchy (Clean), grouped `Form` for
  settings-like screens (Maintenance, Settings, the editor sheets), `.inspector` for
  details of a selection (Analyze), `ContentUnavailableView` for every empty,
  idle, loading and error state.
- **Two flat pieces fill the gaps** (`App/Design/DigComponents.swift`): `Tile`
  for dashboard readings and `Notice` for an inline message above content. Both
  draw on `.fill.quaternary`, a system fill that adapts to appearance, Increase
  Contrast and the Liquid Glass transparency setting by itself.
- **No custom backgrounds behind bars.** The window, sidebar and toolbar
  backgrounds are the system's. Content that scrolls under the toolbar gets the
  standard scroll-edge effect.

## The window

A standard title bar with a unified toolbar (`.windowToolbarStyle(.unified)`).

- **Title and subtitle.** Every section sets `.navigationTitle` to its name and
  `.navigationSubtitle` to the one line that matters most right now — "91 items
  · 531.6 MB · 1 kept", "~/Documents", "Version 1.78.0". Apple: titles are short
  and never the app's name.
- **Toolbar groups.** At most three groups, then the primary action:
  1. how the content is shown (expand, filter, view options);
  2. what to do with it (scan again, protected paths, search folders);
  3. the **one** primary action, trailing, `.borderedProminent` — "Clean…",
     "Move to Trash…", "Uninstall…", "Optimize".

  Icons only for the first two groups (with labels for VoiceOver and the
  overflow menu); text for the primary action. Groups are separated with
  `ToolbarSpacer(.fixed)`.
- **Every toolbar command is also in the menu bar.** Each section publishes its
  commands with `.focusedSceneValue(\.sectionActions, …)` and the **Actions**
  menu renders them (`App/Shell/SectionCommands.swift`). ⌘R is each section's
  refresh, under its own name; ⌘⌫ opens the section's removal confirmation, as
  in Finder. The **Go** menu holds ⌘1–⌘9 for the sections.
- **Nothing important at the bottom of the window.** Apple: people move windows
  so the bottom edge is off-screen. dig has no bottom bars; totals live in the
  subtitle, actions in the toolbar.

## Sidebar

`NavigationSplitView` with a `.sidebar` list in four groups (Apple: at most two
levels, succinct labels):

| Group | Sections |
|---|---|
| — | Burrow |
| Free Up Space | Clean, Purge, Installers, Apps |
| Inspect | Analyze, History |
| Maintain | Optimize, Maintenance |

Icons take the accent colour, so a person who sets a system accent colour sees
theirs. A section with work running shows a small spinner; a section with
reclaimable space found shows it as a badge.

| Section | Symbol |
|---|---|
| Burrow | `gauge.with.dots.needle.67percent` |
| Clean | `sparkles` |
| Purge | `shippingbox` |
| Installers | `arrow.down.app` |
| Apps | `square.grid.3x3` |
| Analyze | `chart.pie` |
| History | `clock.arrow.circlepath` |
| Optimize | `wand.and.stars` |
| Maintenance | `wrench.and.screwdriver` |

The menu bar item uses `MenuBarTrowel`, a one-colour template of the app icon’s trowel,
simplified for 18pt (no arc or collar, a slit down the blade). Never a stock symbol:
the old `mountain.2.fill` “soil mound” read as mountains (owner, 2026-12-24).

## Colour

System semantic colours everywhere: `.primary`, `.secondary`, `.tertiary` for
text; `.fill.*` and `.separator` for surfaces and rules; `.green`, `.orange`,
`.red` for status. They carry vibrancy, Dark Mode and Increase Contrast with
them, which hand-picked hex values did not.

**The accent is the brand.** Clay lives in the asset catalog
(`AccentColor.colorset`, wired with
`ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME`), so prominent buttons, the
sidebar, checkboxes, switches and sparklines all take it — and all yield to a
person's own accent choice. Never `.tint(.digClay)` a control; that fights the
system setting.

**Fixed hues only where colour is data** (`App/Design/DigPalette.swift`):

| Token | Use |
|---|---|
| `digClay` | Folders in the disk map |
| `digCopper` | Files in the disk map |
| `digBone` | Labels drawn on those fills, in both appearances |

`Color.digHealth(_:)` (0–100) and `Color.digLoad(_:)` (0–1) map onto system
green → orange → red, so "70%" means the same thing on every gauge. Colour is
never the only signal: every gauge carries its number, every status its word.

## Dashboard (Burrow)

One `LazyVGrid` of identical `Tile`s — `.adaptive(minimum: 220)`, 12pt gaps,
every tile exactly `DigMetrics.tileHeight` (150pt) tall. A reading that does not
fit belongs in another tile, not a taller one, so the grid stays a grid at any
width.

Each tile: a caption label (`.subheadline`, secondary), the headline value
(`.title` semibold, monospaced digits, `.numericText()` transitions), one line
of detail (`.callout`, secondary), and at most one visual: a Swift Charts
sparkline, a bar chart, or a system `Gauge` (`.linearCapacity`, or
`.accessoryCircularCapacity` for health). The machine's name, OS and uptime go
in the window subtitle, not in a header card.

## Tables

- Name first; attributes next; **Size**; then **Location** last and flexible —
  it takes the spare width and truncates in the middle, as in Finder, so Size
  never scrolls out of view.
- Sizes are right-aligned, monospaced digits, formatted by `ByteString` ("4.25
  GB", never Mole's "4.25GB"). Where the review screens show what Mole will
  remove, Clean still shows Mole's own size string per row.
- Paths display with the home folder as `~` (`String.abbreviatingHome`);
  tooltips, copies and anything handed to Mole keep the full path.
- Every table has a context menu (Show in Finder, Copy Path, and the row's own
  actions) and a double-click primary action. Where rows have checkboxes, Space
  toggles the selected rows.
- Column headings are nouns in title case. Section headers everywhere are title
  case too (Apple: section headers no longer render in capitals).

## Whole-screen states

Every section's idle, loading, empty and error states are
`ContentUnavailableView` — via `LoadingState` and `FailureState` for the two
that recur — with a title-case heading, one or two sentences, and the one
action that moves things on. Idle screens offer the section's first step as a
prominent button with the default keyboard shortcut.

## Sheets

Title (`.title3` semibold) and a one-line explanation at the top; native
content; buttons at the bottom trailing edge, Cancel first and the default
action last and prominent. Lists that a sheet edits get Apple's square + / −
buttons directly beneath them. Confirmations of anything destructive are
`confirmationDialog`s with a `.destructive` role button.

## Motion

Progress is the system's: spinners and gauges. Values roll with
`.contentTransition(.numericText())`; gauges and charts animate with
`.smooth(duration: 0.5–0.6)`. No decorative or idle animation anywhere. A
cleanup tool that fidgets reads as untrustworthy.

## Typography

System text styles only — no fixed point sizes, except the menu bar readout,
which macOS sizes for the menu bar. Monospaced digits wherever a number updates
in place or lines up in a column. Monospaced type only for literal output: paths
in popovers and Mole's own report text.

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

3. **Show the CLI's own numbers** for what will be removed. dig's parsed bytes
   are for totals and sorting only.
4. **Admit gaps.** If the preview could not be fully read, a `Notice` says how
   many entries are missing and what will happen to them.
5. **Say what was protected on failure** — the whitelist was restored, because
   that is the user's actual worry.
6. **Report partial outcomes honestly.** 40 of 50 succeeded says exactly that
   and leaves the 10 failures selected.
7. **Say whether it is recoverable**, every time: Clean is permanent; Purge,
   Installers and Apps go to the Trash unless the person chooses otherwise.
   One exception: a Homebrew app is deleted by Homebrew even then. Say so with
   the warning icon, and label the button "Uninstall", never "Move to Trash".

The primary action is `.borderedProminent` in the accent colour; the
confirmation's destructive button carries `role: .destructive`, which the
system draws in red.

## Writing

Plain, calm, specific. The app is about to delete the user's files, so it never
sounds excited about it.

- Say what will happen, in numbers: "132 items · 4.64 GB".
- Title case for headings, buttons, menu items and column headings; sentence
  case for descriptions and notices. An ellipsis on any button or menu item that
  asks for more before acting ("Clean…", "Search Folders…").
- Name the failure honestly — "Clean Didn’t Finish" — then the actual error.
- **Every notice and error says which item, why, and what to do**, whenever dig
  knows (owner's requirement, 2026-12-24). Name the file or app, not "1 item";
  show a hidden line break as ↵; if no reason was given, say that. A reason is
  never hover-only. Don't claim a cause dig doesn't know. The wording lives in
  DigKit where practical (`UnkeepableText`, `Outcome.notes`) so it is tested.
- No exclamation marks. No "Oops". No celebration of deletion.
- Curly quotes and apostrophes in all user-facing text.
- **Never name Mole or `mo` in the interface** (owner's requirement,
  2026-11-12). Mole is a prerequisite, not part of the product. Say what
  happens ("Listing what would be removed"), not who does it. Where the engine
  itself must be referred to — installing, updating or removing it — call it
  "the cleanup engine"; the only places its name appears are the `brew install
  mole` command and the licence credit in About, which GPL and Mole's trademark
  policy require. Advice from the CLI addressed to a terminal user ("run mo …
  --debug") is filtered out before display (`AppUninstaller.mentionsCLI`).
- **Nothing a person can do in dig opens Terminal.** Administrator access is
  asked for in dig with `AdminAccessSheet` (a short sheet before the action)
  or `AdminPasswordField` (inline, in a review sheet). With Touch ID for sudo
  on, the password is optional — left empty, macOS shows its own Touch ID
  dialog when the work starts. The copy says what needs access and why, in one
  sentence, and that the password is used once and not stored.

## Accessibility

Non-negotiable, not a later pass.

- Every tile is one accessibility element with a label and a spoken value;
  charts are hidden and summarised in that value.
- Every icon-only toolbar item has a text label (used by VoiceOver, Voice
  Control and the overflow menu).
- Colour is never the only signal.
- Reduce Transparency, Increase Contrast and the Liquid Glass transparency
  setting need no code: dig draws no glass or custom materials of its own.
- Full keyboard navigation through standard tables, lists and forms, plus the
  Actions and Go menus.

## App icon

`App/Resources/dig.icon`, authored in Icon Composer (Xcode 26's `.icon`
format — a native Liquid Glass bundle of `icon.json` plus vector SVG layers,
not an asset-catalog imageset).

A diagonal forged **hand trowel** (handle, collar, neck, blade and screen-blended
blade ridge) sweeping over a translucent cleared-space **glass arc**. It sits on
a warm terracotta-to-clay linear gradient (`srgb 0.851, 0.541, 0.329` down to
`srgb 0.620, 0.310, 0.176`), with a dark-mode earth specialization
(`srgb 0.185, 0.100, 0.072` down to `srgb 0.095, 0.050, 0.035`). The trowel and
arc layers carry Icon Composer's `glass: true`, so the system renders them in
Liquid Glass with its own lighting.

Wired via `ASSETCATALOG_COMPILER_APPICON_NAME = dig` in `scripts/genproj.py`.
