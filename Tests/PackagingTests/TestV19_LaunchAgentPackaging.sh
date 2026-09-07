#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PACKAGE="$ROOT/Package.swift"
PACKAGE_SCRIPT="$ROOT/scripts/package.sh"
AGENT_PLIST="$ROOT/packaging/com.allquixotic.slowprint.agent.plist"
APP_MODEL="$ROOT/Sources/SlowprintApp/SlowprintAppModel.swift"
AGENT_RUNTIME="$ROOT/Sources/SlowprintAgentKit/SlowprintAgentRuntime.swift"

rg -q 'executable\(name: "slowprint-agent"' "$PACKAGE"
rg -q 'name: "SlowprintAgentKit"' "$PACKAGE"
rg -q 'name: "SlowprintAgentControl"' "$PACKAGE"

test -f "$AGENT_PLIST"
test "$(plutil -extract Label raw "$AGENT_PLIST")" = \
  "com.allquixotic.slowprint.agent"
test "$(plutil -extract BundleProgram raw "$AGENT_PLIST")" = \
  "Contents/Helpers/slowprint-agent.app/Contents/MacOS/slowprint-agent"
test "$(plutil -extract RunAtLoad raw "$AGENT_PLIST")" = "true"
test "$(plutil -extract KeepAlive raw "$AGENT_PLIST")" = "true"
plutil -convert json -o - "$AGENT_PLIST" \
  | jq -e '.MachServices["com.allquixotic.slowprint.agent"] == true' >/dev/null

rg -q '\$BIN_DIR/slowprint-agent' "$PACKAGE_SCRIPT"
rg -Fq '"$AGENT_APP/Contents/MacOS/slowprint-agent"' "$PACKAGE_SCRIPT"
test "$(rg -c -- '--sign.*\$AGENT_APP|^      "\$AGENT_APP"' "$PACKAGE_SCRIPT")" -ge 2
rg -q 'Contents/Library/LaunchAgents' "$PACKAGE_SCRIPT"
rg -q 'codesign --force --options runtime --timestamp' "$PACKAGE_SCRIPT"

if rg -q 'IPPHTTPServer|PrintCoordinator|CUPSLocalPrinterRegistrationBackend' "$APP_MODEL"; then
  echo "V19 requires the LaunchAgent, not the SwiftUI app, to own print runtime."
  exit 1
fi
rg -q 'IPPHTTPServer' "$AGENT_RUNTIME"
rg -q 'PrintCoordinator' "$AGENT_RUNTIME"
rg -q 'CUPSLocalPrinterRegistrationBackend' "$AGENT_RUNTIME"

if test -d "$ROOT/packaging/scripts" \
  && rg -q '/usr/sbin/lpadmin|ipp://127\.0\.0\.1:8631' "$ROOT/packaging/scripts"
then
  echo "V19 forbids package-time queue creation without a live agent."
  exit 1
fi

echo "V19 LaunchAgent packaging regression passed."
