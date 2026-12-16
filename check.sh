#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
./scripts/check-webkit.sh
say -v Samantha -o .build/fixture.aiff 'Please schedule the meeting for Tuesday morning at ten. [[slnc 1400]] Remember to bring your laptop and your notes. [[slnc 1200]] Thank you for your help.'
"$(swift build -c release --show-bin-path)/yappy" --test-audio .build/fixture.aiff
# Run the sandboxed bundle from a temporary folder without registering an input source.
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
ditto -x -k .build/yappy.zip "$work"
# The real input method may already be running. Its registered name and
# sandbox are off limits to a test copy, even one launched outside Finder.
app="$work/yappy.app"
identity="com.rarecreaturesllc.inputmethod.yap.check"
for key in CFBundleIdentifier TISInputSourceID; do
    plutil -replace "$key" -string "$identity" "$app/Contents/Info.plist"
done
plutil -replace InputMethodConnectionName -string "${identity}_Connection" "$app/Contents/Info.plist"
sed "s/com.rarecreaturesllc.inputmethod.yap/${identity}/g" yappy.entitlements > "$work/check.entitlements"
codesign --force --sign - --entitlements "$work/check.entitlements" "$app"
codesign --verify --strict --deep "$app"
"$app/Contents/MacOS/yappy" --check-input
