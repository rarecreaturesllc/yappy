#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
bin="$(swift build -c release --show-bin-path)/yap"
# Sign outside synced folders, which may attach Finder metadata after signing.
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
app="$work/yap.app"
mkdir -p "$app/Contents/"{MacOS,Resources} .build/yap.iconset docs
"$bin" --render
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        suffix=""
        if [[ $scale == 2 ]]; then suffix="@2x"; fi
        sips -z $((size*scale)) $((size*scale)) .build/icon.png --out ".build/yap.iconset/icon_${size}x${size}${suffix}.png" >/dev/null
    done
done
iconutil -c icns .build/yap.iconset -o "$app/Contents/Resources/yap.icns"
sips -s format tiff -z 32 32 .build/dog.png --out "$app/Contents/Resources/Dog.tiff" >/dev/null
cp -f "$bin" "$app/Contents/MacOS/yap"
cp -f Info.plist "$app/Contents/"
cp -f .build/checkouts/FluidAudio/LICENSE "$app/Contents/Resources/FluidAudio-LICENSE.txt"
mkdir -p "$app/Contents/Frameworks"
framework="$app/Contents/Frameworks/Sparkle.framework"
ditto --norsrc --noextattr "$(dirname "$bin")/Sparkle.framework" "$framework"
cp -f .build/artifacts/sparkle/Sparkle/LICENSE "$app/Contents/Resources/Sparkle-LICENSE.txt"
codesign --verify --deep --strict "$framework"
codesign --force --sign - --entitlements yap.entitlements "$app"
codesign --verify --deep --strict "$app"
ditto -c -k --keepParent --norsrc "$app" .build/yap.zip
mkdir "$work/check"
ditto -x -k .build/yap.zip "$work/check"
codesign --verify --deep --strict "$work/check/yap.app"
echo "Built and verified .build/yap.zip"
