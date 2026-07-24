#!/usr/bin/env bash

# Keep optional artifacts honest: a skipped PKG must not leave an older,
# potentially unsigned file that appears to belong to the current release.
cleanup_optional_pkg_artifact() {
  local pkg_path="$1"
  local installer_identity="$2"

  if [[ -z "$installer_identity" ]]; then
    rm -f -- "$pkg_path"
  fi
}
