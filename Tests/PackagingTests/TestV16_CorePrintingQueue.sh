#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BRIDGE="$ROOT/Sources/CCUPSBridge/SlowprintCUPSBridge.c"
AGENT_RUNTIME="$ROOT/Sources/SlowprintAgentKit/SlowprintAgentRuntime.swift"
PACKAGE_SCRIPT="$ROOT/scripts/package.sh"
PPD="$ROOT/packaging/slowprint.ppd"

if rg -q 'IPP_OP_CUPS_CREATE_LOCAL_PRINTER' "$BRIDGE"; then
  echo "V16 forbids temporary CUPS-Create-Local-Printer registration."
  exit 1
fi

rg -q 'IPP_OP_CUPS_ADD_MODIFY_PRINTER' "$BRIDGE"
rg -q 'cupsDoFileRequest' "$BRIDGE"
rg -q '"/admin/"' "$BRIDGE"
rg -q 'host: "127\.0\.0\.1"' "$AGENT_RUNTIME"
rg -q 'port: 8_631' "$AGENT_RUNTIME"
rg -q 'currentDeviceURI = "ipp://127\.0\.0\.1:' "$AGENT_RUNTIME"
rg -q 'queueDescriptorURL' "$AGENT_RUNTIME"
rg -q 'slowprint\.ppd' "$PACKAGE_SCRIPT"

test -f "$PPD"
cupstestppd "$PPD" >/dev/null

echo "V16 permanent Core Printing queue regression passed."
