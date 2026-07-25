#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BRIDGE="$ROOT/Sources/CCUPSBridge/SlowprintCUPSBridge.c"
APP_MODEL="$ROOT/Sources/SlowprintApp/SlowprintAppModel.swift"
PACKAGE_SCRIPT="$ROOT/scripts/package.sh"
POSTINSTALL="$ROOT/packaging/scripts/postinstall"
PPD="$ROOT/packaging/slowprint.ppd"

if rg -q 'IPP_OP_CUPS_CREATE_LOCAL_PRINTER' "$BRIDGE"; then
  echo "V16 forbids temporary CUPS-Create-Local-Printer registration."
  exit 1
fi

rg -q 'IPP_OP_CUPS_ADD_MODIFY_PRINTER' "$BRIDGE"
rg -q 'cupsDoFileRequest' "$BRIDGE"
rg -q '"/admin/"' "$BRIDGE"
rg -q 'host: "127\.0\.0\.1"' "$APP_MODEL"
rg -q 'port: 8_631' "$APP_MODEL"
rg -q 'deviceURI = "ipp://127\.0\.0\.1:' "$APP_MODEL"
rg -q 'forResource: "slowprint".*withExtension: "ppd"' "$APP_MODEL"
rg -q 'slowprint\.ppd' "$PACKAGE_SCRIPT"
rg -q -- '--scripts "\$ROOT/packaging/scripts"' "$PACKAGE_SCRIPT"
rg -q 'ipp://127\.0\.0\.1:8631/ipp/print' "$POSTINSTALL"
rg -q '/usr/sbin/lpadmin' "$POSTINSTALL"
rg -q -- '-P "\$PPD"' "$POSTINSTALL"

test -f "$PPD"
test -x "$POSTINSTALL"
cupstestppd "$PPD" >/dev/null

echo "V16 permanent Core Printing queue regression passed."
