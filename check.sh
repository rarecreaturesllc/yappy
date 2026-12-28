#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
# CI runs the native fixtures without packaging, speech synthesis or input registration.
run_checks() {
    swiftc -warnings-as-errors -O -target arm64-apple-macos26.0 Accessibility/Field.swift Sources/AccessibilityProtocol.swift Tests/FieldChecks.swift -o "$work/check-field"
    "$work/check-field"
    # The helper is built outside the package, so compile it here as well.
    swiftc -module-name YappyAccessibility -swift-version 5 -typecheck -target arm64-apple-macos26.0 \
        Accessibility/*.swift Sources/AccessibilityProtocol.swift
    # The helper is an XPC service, where NSWorkspace never updates the front app.
    if grep -n frontmostApplication Accessibility/*.swift; then
        echo "The helper must ask a new NSRunningApplication whether its app is in front" >&2
        exit 1
    fi
    ./scripts/check-delivery.sh
    ./scripts/check-webkit.sh
}
if [[ "${1:-}" == "--ci" ]]; then
    swift build --disable-automatic-resolution
    "$(swift build --show-bin-path)/yappy" --check-audio
    "$(swift build --show-bin-path)/yappy" --check-delivery
    run_checks
    exit 0
fi

./build.sh
run_checks
say -v Samantha -o .build/fixture.aiff 'Please schedule the meeting for Tuesday morning at ten. [[slnc 1400]] Remember to bring your laptop and your notes. [[slnc 1200]] Thank you for your help.'
"$(swift build -c release --show-bin-path)/yappy" --test-audio -submitOnReturn YES .build/fixture.aiff
# Run the sandboxed bundle from a temporary folder without registering an input source.
ditto -x -k .build/yappy.zip "$work"
# The real input method may already be running. Its registered name and
# sandbox are off limits to a test copy, even one launched outside Finder.
app="$work/yappy.app"
# IMK unit tests use an in-process editor. Also verify that the signed app
# can notify the focused editor when its keyboard input source changes.
codesign -d --entitlements - --xml "$app" > "$work/signed.plist"
test "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.temporary-exception.mach-lookup.local-name:0' "$work/signed.plist")" = com.apple.tsm.portname
identity="com.rarecreaturesllc.inputmethod.yap.check"
for key in CFBundleIdentifier TISInputSourceID; do
    plutil -replace "$key" -string "$identity" "$app/Contents/Info.plist"
done
plutil -replace InputMethodConnectionName -string "${identity}_Connection" "$app/Contents/Info.plist"
sed "s/com.rarecreaturesllc.inputmethod.yap/${identity}/g" yappy.entitlements > "$work/check.entitlements"
codesign --force --sign - --entitlements "$work/check.entitlements" "$app"
codesign --verify --strict --deep "$app"
"$app/Contents/MacOS/yappy" --check-input
"$app/Contents/MacOS/yappy" --check-delivery
