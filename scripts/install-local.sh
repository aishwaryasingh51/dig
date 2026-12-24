#!/bin/bash
# Builds a Release dig, signs it with the local Apple Development identity, and
# installs it to /Applications. For daily use on this Mac; not a distributable
# build (that needs Developer ID signing and notarisation — see progress.md).
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
# .noindex keeps Spotlight from listing the build's dig.app as a second copy.
# It is a subfolder because macOS mktemp only fills in trailing X's.
tmp="$(mktemp -d "${TMPDIR:-/tmp}/dig-release.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
derived="$tmp/derived.noindex"

identity=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')
if [[ -z "$identity" ]]; then
    echo "No code-signing identity found; building ad hoc." >&2
    sign_args=(CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=)
else
    echo "Signing with: $identity"
    sign_args=(CODE_SIGN_IDENTITY="$identity" CODE_SIGN_STYLE=Manual)
fi

xcodebuild -project dig.xcodeproj -scheme dig -configuration Release \
    -derivedDataPath "$derived" "${sign_args[@]}" build 2>&1 | grep -E "error:|BUILD (SUCCEEDED|FAILED)" || true
app="$derived/Build/Products/Release/dig.app"
[[ -d "$app" ]] || { echo "Release build failed." >&2; exit 1; }
codesign --verify --deep --strict "$app"

if pgrep -x dig >/dev/null; then
    echo "Quitting the running dig…"
    osascript -e 'tell application id "'"$(defaults read "$app/Contents/Info" CFBundleIdentifier)"'" to quit' >/dev/null 2>&1 || true
    sleep 2
fi
dest=/Applications/dig.app
rm -rf "$dest.new"
ditto "$app" "$dest.new"
rm -rf "$dest"
mv "$dest.new" "$dest"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$dest"
echo "Installed $dest ($(defaults read "$dest/Contents/Info" CFBundleShortVersionString 2>/dev/null || echo dev))"
