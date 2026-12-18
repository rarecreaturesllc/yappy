#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
xcrun clang -O2 -fobjc-arc -mmacosx-version-min=26.0 -I InputBridge/include \
  -framework Cocoa -framework InputMethodKit \
  InputBridge/InputBridge.m Tests/DeliveryProperties.m -o "$work/check-delivery"
"$work/check-delivery"
