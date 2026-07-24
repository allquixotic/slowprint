#!/usr/bin/env bash
set -euo pipefail

JUST_VERSION="1.57.0"
JUST_ARM64_SHA256="0381db216c2f97ce31d838a1562c1064dfbfa73f5a8a81581338a2cd9217df47"
JUST_X86_64_SHA256="5e6ade3698095576274b2b32cc9e5d467185e8e40b04949004c04cc3d7e962dc"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LOCAL_BIN="${SLOWPRINT_LOCAL_BIN:-"$HOME/.local/bin"}"

if ! xcode-select -p >/dev/null 2>&1; then
  echo "Apple Command Line Tools are required. Opening Apple's installer…"
  xcode-select --install
  echo "Finish that installer, then run this script again."
  exit 2
fi

if ! command -v swift >/dev/null 2>&1; then
  echo "Swift is missing after Command Line Tools setup."
  echo "Install current Xcode from Apple, select it with xcode-select, then rerun."
  exit 2
fi

SWIFT_VERSION="$(swift --version | sed -n '1s/.*Swift version \\([0-9][0-9.]*\\).*/\\1/p')"
case "$SWIFT_VERSION" in
  6.3|6.3.*) ;;
  *)
    echo "slowprint requires stable Swift 6.3.x; found ${SWIFT_VERSION:-unknown}."
    echo "Install/update current Xcode or Swift 6.3.3 from https://swift.org/install/macos/."
    exit 2
    ;;
esac

JUST_BIN="$(command -v just || true)"
JUST_CURRENT="$("$JUST_BIN" --version 2>/dev/null | awk '{print $2}' || true)"
if [[ "$JUST_CURRENT" != "$JUST_VERSION" ]]; then
  MACHINE="$(uname -m)"
  case "$MACHINE" in
    arm64)
      ARCHIVE="just-${JUST_VERSION}-aarch64-apple-darwin.tar.gz"
      EXPECTED_SHA256="$JUST_ARM64_SHA256"
      ;;
    x86_64)
      ARCHIVE="just-${JUST_VERSION}-x86_64-apple-darwin.tar.gz"
      EXPECTED_SHA256="$JUST_X86_64_SHA256"
      ;;
    *)
      echo "Unsupported Mac architecture: $MACHINE"
      exit 2
      ;;
  esac

  TEMP_DIR="$(mktemp -d)"
  trap 'rm -rf "$TEMP_DIR"' EXIT
  URL="https://github.com/casey/just/releases/download/${JUST_VERSION}/${ARCHIVE}"
  echo "Installing just ${JUST_VERSION} in ${LOCAL_BIN}…"
  curl --fail --location --proto '=https' --tlsv1.2 "$URL" -o "$TEMP_DIR/$ARCHIVE"
  ACTUAL_SHA256="$(shasum -a 256 "$TEMP_DIR/$ARCHIVE" | awk '{print $1}')"
  if [[ "$ACTUAL_SHA256" != "$EXPECTED_SHA256" ]]; then
    echo "just archive checksum mismatch."
    exit 1
  fi
  tar -xzf "$TEMP_DIR/$ARCHIVE" -C "$TEMP_DIR" just
  mkdir -p "$LOCAL_BIN"
  install -m 0755 "$TEMP_DIR/just" "$LOCAL_BIN/just"
  JUST_BIN="$LOCAL_BIN/just"
fi

echo "Resolving exact SwiftPM dependencies…"
"$JUST_BIN" --justfile "$ROOT/justfile" --working-directory "$ROOT" resolve
echo "Running slowprint tests…"
"$JUST_BIN" --justfile "$ROOT/justfile" --working-directory "$ROOT" test

echo
echo "Bootstrap complete."
echo "Add ${LOCAL_BIN} to PATH if needed, then run: just bundle"
