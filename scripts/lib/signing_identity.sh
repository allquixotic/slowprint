#!/usr/bin/env bash

# Reads `security find-identity` output on stdin and returns the first identity
# whose certificate class matches exactly. User names and team IDs remain
# keychain data and are never embedded in the repository.
select_signing_identity() {
  local certificate_class="$1"
  awk -v prefix="${certificate_class}: " '
    match($0, /"[^"]+"/) {
      identity = substr($0, RSTART + 1, RLENGTH - 2)
      if (index(identity, prefix) == 1) {
        print identity
        exit
      }
    }
  '
}

discover_keychain_identity() {
  local certificate_class="$1"
  local identities
  identities="$(security find-identity -v -p basic 2>/dev/null || true)"
  printf '%s\n' "$identities" |
    select_signing_identity "$certificate_class"
}

resolve_application_identity() {
  if [[ -n "${SLOWPRINT_CODESIGN_IDENTITY:-}" ]]; then
    printf '%s\n' "$SLOWPRINT_CODESIGN_IDENTITY"
    return
  fi

  local identity
  identity="$(discover_keychain_identity "Developer ID Application")"
  if [[ -z "$identity" ]]; then
    identity="$(discover_keychain_identity "Apple Development")"
  fi
  printf '%s\n' "$identity"
}

resolve_installer_identity() {
  if [[ -n "${SLOWPRINT_INSTALLER_IDENTITY:-}" ]]; then
    printf '%s\n' "$SLOWPRINT_INSTALLER_IDENTITY"
    return
  fi
  discover_keychain_identity "Developer ID Installer"
}
