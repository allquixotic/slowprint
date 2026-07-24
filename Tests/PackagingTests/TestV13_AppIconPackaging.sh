#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$ROOT/scripts/lib/app_icon.sh"

TEST_DIR="$(mktemp -d)"
trap 'rm -rf "$TEST_DIR"' EXIT
TEST_APP="$TEST_DIR/slowprint.app"
mkdir -p "$TEST_APP/Contents/Resources"
cp "$ROOT/packaging/Info.plist" "$TEST_APP/Contents/Info.plist"

install_macos_app_icon \
  "$ROOT/packaging/assets/slowprint-app-icon-1024.png" \
  "$TEST_APP"
validate_macos_app_icon "$TEST_APP"

ICON_NAME="$(plutil -extract CFBundleIconFile raw \
  "$TEST_APP/Contents/Info.plist")"
[[ "$ICON_NAME" == "slowprint.icns" ]] || {
  echo "V13 failed: CFBundleIconFile does not name slowprint.icns."
  exit 1
}

ICON_PATH="$TEST_APP/Contents/Resources/$ICON_NAME"
[[ -s "$ICON_PATH" ]] || {
  echo "V13 failed: declared ICNS resource is absent or empty."
  exit 1
}

rg -q 'applicationIconImage' \
  "$ROOT/Sources/SlowprintApp/SlowprintApp.swift" || {
  echo "V13 failed: the running app does not install its Dock icon."
  exit 1
}

echo "V13 app icon packaging passed."
