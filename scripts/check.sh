#!/bin/bash
# The build-and-test loop: DigKit's fast suite, then the app build.
#   scripts/check.sh          fast suite + app build
#   scripts/check.sh --live   also every opt-in live suite (~2.5 min)
# Runs every stage even when one fails, prints a pass/fail table, and exits
# non-zero if any stage failed. The suites are read-only or sandboxed (see
# AGENTS.md). The one thing this script deletes is its own app build, the
# default DerivedData folder, when it finishes, pass or fail.
#
# DIG_KEEP_BUILD=1  keep the app build afterwards.
# DIG_DERIVED_DATA  where xcodebuild puts its products (default: build/DerivedData.noindex,
#                   which is git-ignored, so the build never lands in ~/Library).
#                   A folder you set here is never deleted.
# DEVELOPER_DIR     defaults to Xcode.app; xcode-select points at CommandLineTools here.
set -uo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
DERIVED="${DIG_DERIVED_DATA:-$PWD/build/DerivedData.noindex}"

# Test builds pile up and show in Spotlight, so remove ours on the way out.
if [[ -z "${DIG_DERIVED_DATA:-}" && "${DIG_KEEP_BUILD:-}" != 1 ]]; then
    trap 'rm -rf "${DERIVED:?}"' EXIT
fi

names=(); results=(); notes=()
record() { names+=("$1"); results+=("$2"); notes+=("$3"); }

# $1 stage name, rest: the command. Output is kept and only the useful lines shown.
run_tests() {
    local name="$1"; shift
    echo "== $name"
    local out status=0
    out=$("$@" 2>&1) || status=$?
    local summary
    summary=$(echo "$out" | grep -E "Test run with" | tail -1)
    [[ -n "$summary" ]] && echo "$summary"
    if (( status != 0 )); then
        echo "$out" | grep -E "error:|✘" | head -40
        record "$name" FAIL "${summary:-no summary}"
    # A filter or crash that runs nothing must not read as a pass.
    elif ! echo "$out" | grep -qE "Test run with [1-9][0-9]* tests"; then
        echo "no tests ran"
        record "$name" FAIL "no tests ran"
    else
        record "$name" PASS "$summary"
    fi
}

run_tests "DigKit tests" bash -c 'cd DigKit && swift test'

if [[ "${1:-}" == "--live" ]]; then
    # Every suite gated on DIG_LIVE_CLEAN_TESTS, found from the sources so a
    # new live suite cannot be forgotten here. (Filter by type name, never by
    # the @Suite display name.)
    suites=$(awk '
        FNR == 1 { last = ""; inSuite = 0; armed = 0 }
        /^[[:space:]]*\/\/\// { next }
        /^@Suite/ { inSuite = 1 }
        /DIG_LIVE_CLEAN_TESTS/ { if (inSuite) armed = 1; else if (last != "") print last }
        /^(@MainActor )?(final )?struct [A-Za-z0-9_]+/ {
            for (i = 1; i <= NF; i++) if ($i == "struct") { name = $(i+1); break }
            sub(/[:{].*/, "", name); last = name
            if (armed) print name
            armed = 0; inSuite = 0
        }' DigKit/Tests/DigKitTests/*.swift | sort -u | paste -sd'|' -)
    if [[ -z "$suites" ]]; then
        record "Live suites" FAIL "none found"
    else
        run_tests "Live suites ($suites)" bash -c "cd DigKit && DIG_LIVE_CLEAN_TESTS=1 swift test --filter '$suites'"
    fi
fi

echo "== App build"
build_status=0
build=$(xcodebuild -project dig.xcodeproj -scheme dig -configuration Debug \
    -derivedDataPath "$DERIVED" CODE_SIGNING_ALLOWED=NO build 2>&1) || build_status=$?
if (( build_status != 0 )); then
    echo "$build" | grep -E "error:" | sort -u | head -40
    record "App build" FAIL "xcodebuild exit $build_status"
else
    echo "$build" | grep -E "warning: .*App/" | sort -u | head -20
    if echo "$build" | grep -q "BUILD SUCCEEDED"; then
        record "App build" PASS "BUILD SUCCEEDED"
    else
        record "App build" FAIL "no BUILD SUCCEEDED line"
    fi
fi

echo
echo "== Summary"
failed=0
for i in "${!names[@]}"; do
    printf '%-6s %s  %s\n' "${results[$i]}" "${names[$i]}" "${notes[$i]}"
    [[ "${results[$i]}" == FAIL ]] && failed=1
done
exit $failed
