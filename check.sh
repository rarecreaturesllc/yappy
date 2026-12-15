#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
say -v Samantha -o .build/fixture.aiff 'Please schedule the meeting for Tuesday morning at ten. [[slnc 1400]] Remember to bring your laptop and your notes. [[slnc 1200]] Thank you for your help.'
"$(swift build -c release --show-bin-path)/yap" --test-audio .build/fixture.aiff
# Run the sandboxed bundle from a temporary folder without registering an input source.
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
ditto -x -k .build/yap.zip "$work"
"$work/yap.app/Contents/MacOS/yap" --check-input
