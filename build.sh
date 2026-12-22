#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
bin="$(swift build -c release --show-bin-path)/yappy"
# Sign outside synced folders, which may attach Finder metadata after signing.
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
app="$work/yappy.app"
mkdir -p "$app/Contents/"{MacOS,Resources} .build/yappy.iconset docs
"$bin" --render
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        suffix=""
        if [[ $scale == 2 ]]; then suffix="@2x"; fi
        sips -z $((size*scale)) $((size*scale)) .build/icon.png --out ".build/yappy.iconset/icon_${size}x${size}${suffix}.png" >/dev/null
    done
done
iconutil -c icns .build/yappy.iconset -o "$app/Contents/Resources/yappy.icns"
sips -s format tiff -z 32 32 .build/dog.png --out "$app/Contents/Resources/Dog.tiff" >/dev/null
cp -f "$bin" "$app/Contents/MacOS/yappy"
cp -f Info.plist "$app/Contents/"
cp -f .build/checkouts/FluidAudio/LICENSE "$app/Contents/Resources/FluidAudio-LICENSE.txt"
cp -f ThirdParty/Handy-LICENSE.txt "$app/Contents/Resources/"
mkdir -p "$app/Contents/Frameworks"
framework="$app/Contents/Frameworks/Sparkle.framework"
ditto --norsrc --noextattr "$(dirname "$bin")/Sparkle.framework" "$framework"
cp -f .build/artifacts/sparkle/Sparkle/LICENSE "$app/Contents/Resources/Sparkle-LICENSE.txt"
codesign --verify --deep --strict "$framework"
helper="$app/Contents/Helpers/Uninstall yappy.app"
mkdir -p "$helper/Contents/"{MacOS,Resources}
cp "$app/Contents/Resources/yappy.icns" "$helper/Contents/Resources/"
swiftc -warnings-as-errors -O -target arm64-apple-macos26.0 Installer/Install.swift Uninstaller/*.swift -o "$helper/Contents/MacOS/Uninstaller"
cp Uninstaller/Info.plist "$helper/Contents/"
# Keep Accessibility in its own XPC service so the input method stays sandboxed.
service="$app/Contents/XPCServices/Accessibility.xpc"
mkdir -p "$service/Contents/MacOS"
swiftc -module-name YappyAccessibility -swift-version 5 -O -target arm64-apple-macos26.0 Accessibility/*.swift Sources/AccessibilityProtocol.swift \
  -o "$service/Contents/MacOS/Accessibility"
cp Accessibility/Info.plist "$service/Contents/"
for nested in "$helper" "$service"; do
  for key in CFBundleShortVersionString CFBundleVersion; do
    plutil -insert "$key" -string "$(plutil -extract "$key" raw Info.plist)" "$nested/Contents/Info.plist"
  done
  codesign --sign - "$nested"
done
codesign --force --sign - --entitlements yappy.entitlements "$app"
codesign --verify --deep --strict "$app"
ditto -c -k --keepParent --norsrc "$app" .build/yappy.zip
mkdir "$work/check"
ditto -x -k .build/yappy.zip "$work/check"
codesign --verify --deep --strict "$work/check/yappy.app"
echo "Built and verified .build/yappy.zip"
