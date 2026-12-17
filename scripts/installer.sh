#!/bin/bash
# Package the signed Sparkle ZIP as a per-user installer.
set -euo pipefail
umask 022
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
build=$(plutil -extract CFBundleVersion raw Info.plist)
out="$PWD/.build/out/yappy-$version.dmg"
mkdir -p .build/out "$work/image"
app="$work/image/Install yappy.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
cp "$1" "$contents/Resources/yappy.zip"
ditto -xk "$1" "$work/check"
payload="$work/check/yappy.app"
xcrun stapler validate "$payload"
test "$(plutil -extract CFBundleVersion raw "$payload/Contents/Info.plist")" = "$build"
swiftc -warnings-as-errors Installer/Install.swift Uninstaller/Remove.swift Tests/InstallerChecks.swift -o "$work/check-install"
"$work/check-install" "$1"
cp "$payload/Contents/Resources/yappy.icns" "$contents/Resources/"
swiftc -O -target arm64-apple-macos26.0 Installer/*.swift -o "$contents/MacOS/Installer"
cat > "$contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.rarecreaturesllc.yappy.installer</string>
<key>CFBundleExecutable</key><string>Installer</string>
<key>CFBundleName</key><string>Install yappy</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>yappy.icns</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$build</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
</dict></plist>
PLIST
ditto "$payload/Contents/Helpers/Uninstall yappy.app" "$work/image/Uninstall yappy.app"
chmod -R a+rX "$work/image"
codesign --timestamp --options runtime --sign "$DEVELOPER_ID_APPLICATION" "$app"
codesign --verify --strict --deep "$app"
image="$work/yappy-$version.dmg"
hdiutil create -volname "Install yappy" -srcfolder "$work/image" -format UDZO -fs HFS+ "$image"
codesign --timestamp --sign "$DEVELOPER_ID_APPLICATION" "$image"
xcrun notarytool submit "$image" --key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" \
  --issuer "$ASC_ISSUER_ID" --wait --timeout 10m
xcrun stapler staple "$image"
xcrun stapler validate "$image"
spctl -a -t open --context context:primary-signature -v "$image"
mv "$image" "$out"
shasum -a 256 "$out"
