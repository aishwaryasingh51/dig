#!/bin/bash
# Stop hook: keep the documentation honest.
#
# Flags two kinds of drift:
#
#   1. Uncommitted — Swift files changed in the working tree with no matching
#      doc edit staged alongside them.
#   2. Committed — the last commit touching Swift is newer than the last commit
#      touching any doc. This is the case the first version of this hook missed
#      entirely: once the work was committed the tree was clean, so the check
#      passed and the docs silently rotted for several milestones.
#
# Fires at most once per HEAD commit, recorded in .git/dig-docs-checked. The
# uncommitted warning fires once per HEAD plus dirty-Swift-file set, recorded in
# .git/dig-docs-checked-dirty. Without that, a Stop hook that blocks on a condition the model may legitimately decide
# not to act on would loop forever.
#
# Runnable by hand too:  ./.claude/hooks/check-docs.sh

set -uo pipefail

root="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null)}"
[ -n "$root" ] || exit 0
cd "$root" 2>/dev/null || exit 0
git rev-parse --git-dir >/dev/null 2>&1 || exit 0

DOCS=(README.md AGENTS.md CLAUDE.md docs/progress.md docs/design.md docs/requirements.md docs/mole-fit-comparison.md)

emit() { # $1 = reason, $2 = short summary
    cat <<JSON
{
  "decision": "block",
  "reason": $(printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))'),
  "systemMessage": $(printf '%s' "$2" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')
}
JSON
}

guidance="Update the docs to match, then stop again. docs/progress.md is required — move a marker, add a verified finding, or adjust a risk. Then check the others: README.md (what dig is, for a newcomer; status lives in docs/progress.md, not here), AGENTS.md (invariants, CLI quirks, build commands), docs/design.md (visual, motion or copy rules), docs/requirements.md (scope added, dropped or reinterpreted). If a change genuinely needs no doc update, say so in one line and stop again — this fires only once per commit and will not block you twice."

# --- 1. Uncommitted drift ----------------------------------------------------
swift_dirty=$(git status --porcelain -- '*.swift' 2>/dev/null | wc -l | tr -d ' ')
if [ "$swift_dirty" -gt 0 ]; then
    docs_dirty=0
    for doc in "${DOCS[@]}"; do
        n=$(git status --porcelain -- "$doc" 2>/dev/null | wc -l | tr -d ' ')
        docs_dirty=$((docs_dirty + n))
    done
    if [ "$docs_dirty" -eq 0 ]; then
        dirty_state="$(git rev-parse --git-dir)/dig-docs-checked-dirty"
        dirty_key=$( { git rev-parse HEAD 2>/dev/null; git status --porcelain -- '*.swift' | awk '{print $NF}' | sort; } | shasum | awk '{print $1}')
        if [ "$(cat "$dirty_state" 2>/dev/null)" != "$dirty_key" ]; then
            printf '%s' "$dirty_key" > "$dirty_state"
            files=$(git status --porcelain -- '*.swift' | awk '{print $NF}' | head -8 | tr '\n' ' ')
            emit "$swift_dirty Swift file(s) are modified but no documentation is: ${files}
$guidance" "Docs check: $swift_dirty Swift file(s) changed, no docs touched."
            exit 0
        fi
    fi
fi

# --- 2. Committed drift ------------------------------------------------------
head=$(git rev-parse HEAD 2>/dev/null) || exit 0
state="$(git rev-parse --git-dir)/dig-docs-checked"
[ "$(cat "$state" 2>/dev/null)" = "$head" ] && exit 0

swift_ts=$(git log -1 --format=%ct -- '*.swift' 2>/dev/null)
[ -n "$swift_ts" ] || exit 0

docs_ts=0
for doc in "${DOCS[@]}"; do
    ts=$(git log -1 --format=%ct -- "$doc" 2>/dev/null)
    [ -n "$ts" ] && [ "$ts" -gt "$docs_ts" ] && docs_ts=$ts
done

if [ "$swift_ts" -gt "$docs_ts" ]; then
    printf '%s' "$head" > "$state"
    swift_commit=$(git log -1 --format='%h %s' -- '*.swift')
    docs_commit=$(git log -1 --format='%h %s' -- "${DOCS[@]}")
    emit "The code has moved ahead of the documentation.

  last Swift commit: $swift_commit
  last docs commit:  $docs_commit

$guidance" "Docs check: code committed after the last documentation update."
    exit 0
fi

printf '%s' "$head" > "$state"
exit 0
