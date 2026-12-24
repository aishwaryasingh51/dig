#!/bin/bash
# Builds a Release dig for download and zips it, with a checksum, into
# build/release/. Signed AD HOC on purpose: the only local certificate embeds a
# personal email address, which must not be published. Not notarised.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
# .noindex keeps Spotlight from listing the build as a second dig.
derived="$PWD/build/ReleaseData.noindex"
out="$PWD/build/release"
fail() { echo "$*" >&2; exit 1; }

# A clean build, so nothing from an earlier signature or setting survives.
rm -rf "$derived"
mkdir -p "$out"
# Drop earlier packages now, so a failed run leaves nothing to upload.
rm -f "$out"/dig-*.zip "$out"/dig-*.zip.sha256

# The prefix maps and strip settings keep this Mac's paths out of the binary.
if ! xcodebuild -project dig.xcodeproj -scheme dig -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$derived" \
    CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
    ENABLE_HARDENED_RUNTIME=YES CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
    DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES STRIP_SWIFT_SYMBOLS=YES \
    OTHER_SWIFT_FLAGS="\$(inherited) -file-prefix-map $PWD=. -debug-prefix-map $PWD=." \
    build >"$out/build.log" 2>&1; then
    grep -E "error:|BUILD FAILED" "$out/build.log" >&2 || tail -20 "$out/build.log" >&2
    fail "Release build failed (full log: $out/build.log)."
fi
app="$derived/Build/Products/Release/dig.app"
[[ -d "$app" ]] || fail "Release build produced no app."

codesign --verify --deep --strict "$app"
signature=$(codesign -dv --verbose=4 "$app" 2>&1)
if grep -q '^Authority=' <<<"$signature" || ! grep -qx 'TeamIdentifier=not set' <<<"$signature"; then
    fail "Signature carries a developer identity; refusing to package it."
fi
status=0
leaks=$(grep -raFl -- "$HOME" "$app") || status=$?
[[ $status -eq 1 ]] || fail "Home folder path found (or scan failed) in: $leaks"

version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
zip="dig-$version.zip"
# No extended attributes or resource forks: plain unzip would turn them into
# "._" files inside the bundle and break the signature.
ditto -c -k --norsrc --noextattr --keepParent "$app" "$out/$zip"

# Check the copy a downloader gets, not only the build product.
check=$(mktemp -d)
trap 'rm -rf "$check"' EXIT
reject() { rm -f "$out/$zip"; fail "$*"; }
listing=$(/usr/bin/unzip -Z1 "$out/$zip") || reject "Cannot list $zip."
if grep -Eq '(^|/)\._' <<<"$listing"; then reject "$zip contains AppleDouble (._) files."; fi
/usr/bin/unzip -q "$out/$zip" -d "$check" || reject "Cannot extract $zip."
codesign --verify --deep --strict "$check/dig.app" || reject "The extracted app fails signature verification."

(cd "$out" && shasum -a 256 "$zip" >"$zip.sha256")
rm -rf "$derived"
echo "Packaged $out/$zip"
