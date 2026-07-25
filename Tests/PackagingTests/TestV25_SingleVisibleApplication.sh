#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PACKAGE_SCRIPT="$ROOT/scripts/package.sh"
INFO_PLIST="$ROOT/packaging/Info.plist"

rg -q 'BUILD_DIR="\$ROOT/\.build/slowprint-packaging"' "$PACKAGE_SCRIPT" || {
  echo "V25 failed: packaging scratch output is not hidden from app indexing."
  exit 1
}
rg -q 'LEGACY_APP="\$ROOT/build/slowprint\.app"' "$PACKAGE_SCRIPT" || {
  echo "V25 failed: packaging does not clean up the obsolete indexed app."
  exit 1
}
test "$(plutil -extract LSMultipleInstancesProhibited raw "$INFO_PLIST")" = \
  "true" || {
  echo "V25 failed: the shipped app permits simultaneous GUI instances."
  exit 1
}

echo "V25 single visible application regression passed."
