#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$ROOT/scripts/lib/release_artifacts.sh"

TEST_DIR="$(mktemp -d)"
trap 'rm -rf "$TEST_DIR"' EXIT
PKG_PATH="$TEST_DIR/slowprint-test.pkg"

touch "$PKG_PATH"
cleanup_optional_pkg_artifact "$PKG_PATH" ""
[[ ! -e "$PKG_PATH" ]] || {
  echo "V12 failed: stale PKG survived without an Installer identity."
  exit 1
}

touch "$PKG_PATH"
cleanup_optional_pkg_artifact "$PKG_PATH" \
  "Developer ID Installer: Test Identity (TESTTEAM)"
[[ -e "$PKG_PATH" ]] || {
  echo "V12 failed: cleanup removed a PKG when an Installer identity was set."
  exit 1
}

echo "V12 optional PKG cleanup passed."
