#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
APP="$ROOT/Sources/SlowprintApp/SlowprintApp.swift"
MODEL="$ROOT/Sources/SlowprintApp/SlowprintAppModel.swift"

rg -q 'applicationShouldTerminateAfterLastWindowClosed' "$APP" || {
  echo "V26 failed: closing the last window does not terminate the GUI."
  exit 1
}
rg -Fq 'applicationShouldTerminate(' "$APP" || {
  echo "V26 failed: Quit does not use the AppKit termination delegate."
  exit 1
}
rg -Fq '.terminateLater' "$APP" || {
  echo "V26 failed: Quit does not wait for pending configuration."
  exit 1
}
rg -Fq 'reply(toApplicationShouldTerminate: true)' "$APP" || {
  echo "V26 failed: delayed termination never approves exit."
  exit 1
}
rg -q 'prepareForTermination' "$APP" || {
  echo "V26 failed: app delegate does not invoke termination preparation."
  exit 1
}
rg -q 'prepareForTermination' "$MODEL" || {
  echo "V26 failed: model exposes no termination flush."
  exit 1
}

if rg -Fq 'stopService(' "$APP"; then
  echo "V26 failed: app termination must not stop the background service."
  exit 1
fi

echo "V26 deterministic application termination regression passed."
