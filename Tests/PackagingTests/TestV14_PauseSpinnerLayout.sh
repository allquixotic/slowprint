#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SOURCE="$ROOT/Sources/SlowprintApp/SlowprintSettingsView.swift"

rg -q 'Stepper\(' "$SOURCE" || {
  echo "V14 failed: pause duration is not a native Stepper."
  exit 1
}
rg -q '"Seconds"' "$SOURCE" || {
  echo "V14 failed: pause Stepper is not labeled Seconds."
  exit 1
}
rg -q 'in: 0 \.\.\. 3_600' "$SOURCE" || {
  echo "V14 failed: pause Stepper is not bounded to 0–3,600 seconds."
  exit 1
}
rg -q 'format: \.number\.precision' "$SOURCE" || {
  echo "V14 failed: pause Stepper lacks numeric formatting."
  exit 1
}
if rg -q 'TextField\(|Text\("seconds"\)' "$SOURCE"; then
  echo "V14 failed: obsolete nested field or duplicate unit label remains."
  exit 1
fi

echo "V14 pause spinner layout passed."
