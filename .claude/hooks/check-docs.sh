#!/bin/bash
# Stop hook: keep the docs honest.
#
# If a session leaves uncommitted Swift changes but has not touched
# docs/progress.md, block and say so. Committing source and docs together
# leaves a clean tree, so this is silent in the normal case.
#
# Exits 0 with no output when there is nothing to say — a hook that chatters is
# a hook people disable.

set -uo pipefail

root="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null)}"
[ -n "$root" ] || exit 0
cd "$root" 2>/dev/null || exit 0
git rev-parse --git-dir >/dev/null 2>&1 || exit 0

# Uncommitted Swift changes, excluding anything already ignored.
swift_changed=$(git status --porcelain -- '*.swift' 2>/dev/null | wc -l | tr -d ' ')
[ "$swift_changed" -gt 0 ] || exit 0

progress_touched=$(git status --porcelain -- docs/progress.md 2>/dev/null | wc -l | tr -d ' ')
[ "$progress_touched" -eq 0 ] || exit 0

files=$(git status --porcelain -- '*.swift' 2>/dev/null | awk '{print $NF}' | head -8 | tr '\n' ' ')

# decision:block feeds `reason` back to the model and continues the turn. The
# condition clears as soon as progress.md is updated, so this cannot loop.
cat <<JSON
{
  "decision": "block",
  "reason": "$swift_changed Swift file(s) changed without updating docs/progress.md: ${files}. Update docs/progress.md to reflect what changed — move markers, add a verified finding, or adjust a risk. Also check whether CLAUDE.md (invariants, CLI quirks), docs/design.md (visual or interaction rules) or docs/requirements.md (scope) need the same change. If the change genuinely needs no doc update, say so explicitly and stop again.",
  "systemMessage": "Docs check: $swift_changed Swift file(s) changed, docs/progress.md untouched."
}
JSON
