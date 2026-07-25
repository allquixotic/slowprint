#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$ROOT/scripts/lib/signing_identity.sh"

IDENTITIES='
  1) AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA "Apple Development: Example Developer (AAAAAAAAAA)"
  2) BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB "Developer ID Application: Example Developer (BBBBBBBBBB)"
  3) CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC "Developer ID Installer: Example Developer (BBBBBBBBBB)"
     3 valid identities found
'

application="$(
  printf '%s\n' "$IDENTITIES" |
    select_signing_identity "Developer ID Application"
)"
installer="$(
  printf '%s\n' "$IDENTITIES" |
    select_signing_identity "Developer ID Installer"
)"

[[ "$application" == \
  "Developer ID Application: Example Developer (BBBBBBBBBB)" ]]
[[ "$installer" == \
  "Developer ID Installer: Example Developer (BBBBBBBBBB)" ]]

grep -Fq 'CODESIGN_IDENTITY="$(resolve_application_identity)"' \
  "$ROOT/scripts/package.sh"
grep -Fq 'INSTALLER_IDENTITY="$(resolve_installer_identity)"' \
  "$ROOT/scripts/package.sh"
grep -Fq 'macOS Tahoe may reject an ad-hoc signed SMAppService agent' \
  "$ROOT/scripts/package.sh"

if rg -n \
  'Developer ID (Application|Installer): Sean|B6XDYNLMPU|AKHN23E7KD' \
  "$ROOT/scripts"
then
  echo "Signing identity or team ID was hard-coded." >&2
  exit 1
fi

echo "V22 signing identity discovery passed."
