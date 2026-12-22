#!/bin/bash
# Build a signed, notarized update without publishing any files.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${DEVELOPER_ID_APPLICATION:?Set your Developer ID Application signing identity}"
: "${ASC_KEY_PATH:?Set your App Store Connect API key file}"
: "${ASC_KEY_ID:?Set your key ID}"
: "${ASC_ISSUER_ID:?Set your issuer ID}"
if [[ $# != 1 || ! -s "$1" ]]; then
  echo "Supply a plain text file containing the release notes." >&2
  exit 2
fi
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
build=$(plutil -extract CFBundleVersion raw Info.plist)
previous=$(/usr/bin/xmllint --xpath 'string(/rss/channel/item[1]/*[local-name()="version"])' appcast.xml)
if [[ ! $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ! $build =~ ^[0-9]+$ || $build -le $previous ]]; then
  echo "Use a new semantic version and increase CFBundleVersion past $previous." >&2
  exit 1
fi
./check.sh
work=$(mktemp -d)
echo "Release workspace $work"
ditto -x -k .build/yappy.zip "$work"
app="$work/yappy.app"
framework="$app/Contents/Frameworks/Sparkle.framework"
f="$framework/Versions/Current"
sign_code() {
  codesign --force --timestamp --options runtime --sign "$DEVELOPER_ID_APPLICATION" "$@"
}
for part in "$f"/XPCServices/*.xpc "$f/Autoupdate" "$f/Updater.app" "$framework"; do
  sign_code "$part"
done
sign_code "$app/Contents/Helpers/Uninstall yappy.app"
sign_code "$app/Contents/XPCServices/Accessibility.xpc"
sign_code --entitlements yappy.entitlements "$app"
codesign --verify --strict --deep "$app"
"$app/Contents/MacOS/yappy" --check-accessibility-service
echo "Accessibility service answered the signed app without prompting"
ditto -c -k --keepParent --norsrc "$app" "$work/notary.zip"
xcrun notarytool submit "$work/notary.zip" --key "$ASC_KEY_PATH" \
  --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" --wait --timeout 10m
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --verbose=2 --type execute "$app"
codesign --verify --strict --deep "$app"
out="$work/release"
mkdir "$out"
archive="$out/yappy-$version.zip"
ditto -c -k --keepParent --sequesterRsrc "$app" "$archive"
ditto -x -k "$archive" "$work/extracted"
xcrun stapler validate "$work/extracted/yappy.app"
codesign --verify --strict --deep "$work/extracted/yappy.app"
cp appcast.xml "$out/"
cp "$1" "$out/yappy-$version.txt"
.build/artifacts/sparkle/Sparkle/bin/generate_appcast \
  --account com.rarecreaturesllc.yap --embed-release-notes \
  --download-url-prefix "https://github.com/rarecreaturesllc/yappy/releases/download/v$version/" \
  --link 'https://github.com/rarecreaturesllc/yappy' "$out"
swift scripts/verify-update.swift "$out/appcast.xml" "$archive"
echo "Ready to publish from $out"
