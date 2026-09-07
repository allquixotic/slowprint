#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
INFO_PLIST="$ROOT/packaging/Info.plist"
APP="$ROOT/Sources/SlowprintApp/SlowprintApp.swift"
AGENT_SOURCES="$ROOT/Sources/SlowprintAgent"

test "$(plutil -extract LSUIElement raw "$INFO_PLIST")" = "true" || {
  echo "V28 failed: bundle lacks LSUIElement, so the agent can claim a Dock tile."
  exit 1
}
rg -Fq 'setActivationPolicy(.regular)' "$APP" || {
  echo "V28 failed: GUI never promotes itself to regular activation."
  exit 1
}
rg -Fq 'NSApplication.shared.activate()' "$APP" || {
  echo "V28 failed: promoted GUI never activates its Dock and menu-bar presence."
  exit 1
}
if rg -q 'import AppKit' "$AGENT_SOURCES"; then
  echo "V28 failed: agent sources import AppKit; the agent must stay UI-free."
  exit 1
fi
rg -Fq 'setActivationPolicy(.accessory)' "$APP" || {
  echo "V28 failed: GUI keeps its Dock tile while flushing after last-window close."
  exit 1
}

echo "V28 background agent dock policy regression passed."
