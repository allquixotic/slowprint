#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/scripts/lib/app_icon.sh"
source "$ROOT/scripts/lib/release_artifacts.sh"
source "$ROOT/scripts/lib/signing_identity.sh"
MODE="${1:-bundle}"
VERSION="${2:-0.1.10}"
BUILD_DIR="$ROOT/.build/slowprint-packaging"
DIST_DIR="$ROOT/dist"
APP="$BUILD_DIR/slowprint.app"
AGENT_APP="$APP/Contents/Helpers/slowprint-agent.app"
LEGACY_APP="$ROOT/build/slowprint.app"
DMG="$DIST_DIR/slowprint-${VERSION}.dmg"
PKG="$DIST_DIR/slowprint-${VERSION}.pkg"
APP_ZIP="$BUILD_DIR/slowprint-${VERSION}.zip"
ENTITLEMENTS="$ROOT/packaging/slowprint.entitlements"
APP_ICON_MASTER="$ROOT/packaging/assets/slowprint-app-icon-1024.png"
CODESIGN_IDENTITY="$(resolve_application_identity)"
INSTALLER_IDENTITY="$(resolve_installer_identity)"
NOTARY_PROFILE="${SLOWPRINT_NOTARY_PROFILE:-}"

require_command() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "Required command not found: $1"
    exit 2
  fi
}

validate_version() {
  if [[ ! "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,2}([.-][A-Za-z0-9]+)*$ ]]; then
    echo "Version must resemble 1.2 or 1.2.3: $VERSION"
    exit 2
  fi
}

build_bundle() {
  require_command swift
  require_command plutil
  require_command codesign
  require_command xattr
  mkdir -p "$BUILD_DIR" "$DIST_DIR"
  # Releases before V25 left a runnable app in a Spotlight-visible directory.
  # It is regenerable packaging output, so remove it before creating the
  # hidden scratch bundle.
  rm -rf "$LEGACY_APP"
  rm -rf "$APP"

  echo "Building slowprint ${VERSION} for release…"
  swift build --package-path "$ROOT" -c release
  BIN_DIR="$(swift build --package-path "$ROOT" -c release --show-bin-path)"

  mkdir -p \
    "$APP/Contents/MacOS" \
    "$AGENT_APP/Contents/MacOS" \
    "$APP/Contents/Resources" \
    "$APP/Contents/Library/LaunchAgents"
  install -m 0755 "$BIN_DIR/slowprint" "$APP/Contents/MacOS/slowprint"
  install -m 0755 "$BIN_DIR/slowprint-agent" \
    "$AGENT_APP/Contents/MacOS/slowprint-agent"
  install -m 0644 "$ROOT/packaging/Agent-Info.plist" \
    "$AGENT_APP/Contents/Info.plist"
  install -m 0644 "$ROOT/packaging/Info.plist" "$APP/Contents/Info.plist"
  install -m 0644 "$ROOT/packaging/PrivacyInfo.xcprivacy" \
    "$APP/Contents/Resources/PrivacyInfo.xcprivacy"
  install -m 0644 "$ROOT/LICENSE" "$APP/Contents/Resources/LICENSE"
  install -m 0644 "$ROOT/packaging/slowprint.ppd" \
    "$APP/Contents/Resources/slowprint.ppd"
  install -m 0644 \
    "$ROOT/packaging/com.allquixotic.slowprint.agent.plist" \
    "$APP/Contents/Library/LaunchAgents/com.allquixotic.slowprint.agent.plist"
  install -m 0644 "$ROOT/THIRD_PARTY_NOTICES.md" \
    "$APP/Contents/Resources/THIRD_PARTY_NOTICES.md"
  install_macos_app_icon "$APP_ICON_MASTER" "$APP"
  plutil -replace CFBundleShortVersionString -string "$VERSION" \
    "$APP/Contents/Info.plist"
  plutil -replace CFBundleVersion -string "${SLOWPRINT_BUILD_NUMBER:-1}" \
    "$APP/Contents/Info.plist"
  plutil -replace CFBundleShortVersionString -string "$VERSION" \
    "$AGENT_APP/Contents/Info.plist"
  plutil -replace CFBundleVersion -string "${SLOWPRINT_BUILD_NUMBER:-1}" \
    "$AGENT_APP/Contents/Info.plist"
  # Source downloads can carry quarantine/resource-fork xattrs. Strip them
  # before signing so PKG payloads contain no AppleDouble `._` sidecars.
  xattr -cr "$APP"
  validate_macos_app_icon "$APP"

  if [[ -n "$CODESIGN_IDENTITY" ]]; then
    echo "Signing app with configured Developer ID Application identity…"
    # SMAppService retains the helper's signing identifier as a launch
    # constraint across upgrades. Its new bundle identifier separates Launch
    # Services identity without changing that reviewed executable identity.
    codesign --force --options runtime --timestamp \
      --identifier slowprint-agent \
      --sign "$CODESIGN_IDENTITY" \
      "$AGENT_APP"
    codesign --force --options runtime --timestamp \
      --entitlements "$ENTITLEMENTS" \
      --sign "$CODESIGN_IDENTITY" "$APP"
  else
    echo "No suitable keychain identity found; applying local ad-hoc signature."
    echo "Note: macOS Tahoe may reject an ad-hoc signed SMAppService agent."
    codesign --force --identifier slowprint-agent --sign - "$AGENT_APP"
    codesign --force --sign - "$APP"
  fi
  codesign --verify --deep --strict --verbose=4 "$APP"
  bash "$ROOT/Tests/PackagingTests/TestV30_AgentBundleIdentity.sh" "$APP"
  echo "App bundle: $APP"
}

create_dmg() {
  require_command diskutil
  local staging="$BUILD_DIR/dmg-root"
  rm -rf "$staging" "$DMG"
  mkdir -p "$staging"
  ditto "$APP" "$staging/slowprint.app"
  ln -s /Applications "$staging/Applications"
  diskutil image create from \
    --format ULFO \
    --volumeName "slowprint ${VERSION}" \
    "$staging" "$DMG" >/dev/null
  rm -rf "$staging"
  if [[ -n "$CODESIGN_IDENTITY" ]]; then
    codesign --force --timestamp --sign "$CODESIGN_IDENTITY" "$DMG"
    codesign --verify --verbose=4 "$DMG"
  fi
  echo "DMG: $DMG"
}

create_pkg() {
  require_command pkgbuild
  rm -f "$PKG"
  local args=(
    --component "$APP"
    --identifier "com.allquixotic.slowprint"
    --version "$VERSION"
    --install-location "/Applications"
  )
  if [[ -n "$INSTALLER_IDENTITY" ]]; then
    args+=(--sign "$INSTALLER_IDENTITY")
  fi
  COPYFILE_DISABLE=1 pkgbuild "${args[@]}" "$PKG"
  pkgutil --check-signature "$PKG" || {
    if [[ -n "$INSTALLER_IDENTITY" ]]; then
      exit 1
    fi
    echo "Unsigned PKG created for local testing."
  }
  echo "PKG: $PKG"
}

require_notary_credentials() {
  if [[ -z "$CODESIGN_IDENTITY" ]]; then
    echo "Set SLOWPRINT_CODESIGN_IDENTITY to a Developer ID Application identity."
    exit 2
  fi
  if [[ -z "$NOTARY_PROFILE" ]]; then
    echo "Set SLOWPRINT_NOTARY_PROFILE to a notarytool keychain profile name."
    exit 2
  fi
}

require_release_credentials() {
  require_notary_credentials
  if [[ -z "$INSTALLER_IDENTITY" ]]; then
    echo "Set SLOWPRINT_INSTALLER_IDENTITY to a Developer ID Installer identity."
    exit 2
  fi
}

notarize_artifacts() {
  cleanup_optional_pkg_artifact "$PKG" "$INSTALLER_IDENTITY"
  require_command xcrun
  require_command ditto

  rm -f "$APP_ZIP"
  ditto -c -k --keepParent "$APP" "$APP_ZIP"
  xcrun notarytool submit "$APP_ZIP" \
    --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"

  # Recreate DMG so it includes stapled app.
  create_dmg

  xcrun notarytool submit "$DMG" \
    --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"

  spctl --assess --type execute --verbose=4 "$APP"
  spctl --assess --type open \
    --context context:primary-signature --verbose=4 "$DMG"

  if [[ -n "$INSTALLER_IDENTITY" ]]; then
    create_pkg
    xcrun notarytool submit "$PKG" \
      --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$PKG"
    xcrun stapler validate "$PKG"
    spctl --assess --type install --verbose=4 "$PKG"
  else
    echo "Installer identity not set; skipping notarized PKG."
  fi
  echo "Signed, notarized, and stapled release is ready in $DIST_DIR."
}

install_user() {
  local destination="$HOME/Applications/slowprint.app"
  mkdir -p "$HOME/Applications"
  rm -rf "$destination"
  ditto "$APP" "$destination"
  echo "Installed without admin rights: $destination"
  open "$destination"
}

validate_version

case "$MODE" in
  bundle)
    build_bundle
    ;;
  dmg)
    build_bundle
    create_dmg
    ;;
  pkg)
    build_bundle
    create_pkg
    ;;
  install-user)
    build_bundle
    install_user
    ;;
  sign)
    if [[ -z "$CODESIGN_IDENTITY" ]]; then
      echo "Set SLOWPRINT_CODESIGN_IDENTITY before signing."
      exit 2
    fi
    build_bundle
    ;;
  notarize)
    require_notary_credentials
    build_bundle
    notarize_artifacts
    ;;
  release)
    require_release_credentials
    build_bundle
    notarize_artifacts
    ;;
  *)
    echo "Usage: $0 {bundle|dmg|pkg|install-user|sign|notarize|release} [version]"
    exit 2
    ;;
esac
