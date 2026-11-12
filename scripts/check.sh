#!/bin/bash
# The build-and-test loop: DigKit's fast suite, then the app build.
#   scripts/check.sh          fast suite + app build
#   scripts/check.sh --live   also the opt-in live clean tests (~1 min)
# Exits non-zero on the first failure. Never deletes anything: every suite is
# read-only or sandboxed (see AGENTS.md).
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

echo "== DigKit tests"
out=$(cd DigKit && swift test 2>&1) || { echo "$out" | grep -E "error:|✘" | head -40; exit 1; }
echo "$out" | grep -E "Test run with" | tail -1
# A filter or crash that runs nothing must not read as a pass.
echo "$out" | grep -qE "Test run with [1-9][0-9]* tests" || { echo "no tests ran"; exit 1; }

if [[ "${1:-}" == "--live" ]]; then
    echo "== Live clean tests"
    live=$(cd DigKit && DIG_LIVE_CLEAN_TESTS=1 swift test --filter "WhitelistLiveTests|ExternalCleanLiveTests|UninstallLiveTests" 2>&1) \
        || { echo "$live" | grep -E "error:|✘" | head -40; exit 1; }
    echo "$live" | grep -E "Test run with" | tail -1
fi

echo "== App build"
build=$(xcodebuild -project dig.xcodeproj -scheme dig -configuration Debug CODE_SIGNING_ALLOWED=NO build 2>&1) \
    || { echo "$build" | grep -E "error:" | sort -u | head -40; exit 1; }
echo "$build" | grep -E "warning: .*App/" | sort -u | head -20 || true
echo "$build" | grep -E "BUILD SUCCEEDED"
