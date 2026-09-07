#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
APP_INFO="$ROOT/packaging/Info.plist"
AGENT_INFO="$ROOT/packaging/Agent-Info.plist"
AGENT_PLIST="$ROOT/packaging/com.allquixotic.slowprint.agent.plist"

test -f "$AGENT_INFO" || {
  echo "V30 failed: agent has no independent bundle identity."
  exit 1
}
test "$(plutil -extract CFBundleIdentifier raw "$AGENT_INFO")" = \
  "com.allquixotic.slowprint.agent"
test "$(plutil -extract CFBundleIdentifier raw "$AGENT_INFO")" != \
  "$(plutil -extract CFBundleIdentifier raw "$APP_INFO")"
test "$(plutil -extract LSBackgroundOnly raw "$AGENT_INFO")" = "true"
test "$(plutil -extract BundleProgram raw "$AGENT_PLIST")" = \
  "Contents/Helpers/slowprint-agent.app/Contents/MacOS/slowprint-agent"

# Optionally inspect the actual signed bundle after packaging, not just inputs.
if [[ $# -gt 0 ]]; then
  APP="$1"
  AGENT="$APP/Contents/Helpers/slowprint-agent.app"
  test -x "$AGENT/Contents/MacOS/slowprint-agent"
  test ! -e "$APP/Contents/MacOS/slowprint-agent"
  test "$(plutil -extract CFBundleIdentifier raw "$AGENT/Contents/Info.plist")" = \
    "com.allquixotic.slowprint.agent"
  test "$(plutil -extract LSBackgroundOnly raw "$AGENT/Contents/Info.plist")" = "true"
  test "$(plutil -extract CFBundleShortVersionString raw "$AGENT/Contents/Info.plist")" = \
    "$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")"
  test "$(plutil -extract CFBundleVersion raw "$AGENT/Contents/Info.plist")" = \
    "$(plutil -extract CFBundleVersion raw "$APP/Contents/Info.plist")"
  codesign --verify --strict "$AGENT"
  # Background Task Management retains this launch constraint across upgrades.
  codesign -dv "$AGENT" 2>&1 | rg -x 'Identifier=slowprint-agent' >/dev/null
  codesign --verify --deep --strict "$APP"
fi

echo "V30 independent background agent identity passed."
