#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
VIEW="$ROOT/Sources/SlowprintApp/SlowprintSettingsView.swift"
MODEL="$ROOT/Sources/SlowprintApp/SlowprintAppModel.swift"

if rg -Fq \
  'set: { value in Task { await model.setDelay(seconds: value) } }' \
  "$VIEW"
then
  echo "V27 failed: Seconds still defers its state mutation to an unordered task."
  exit 1
fi
rg -Fq 'set: { value in model.setDelay(seconds: value) }' "$VIEW" || {
  echo "V27 failed: Seconds does not mutate model state synchronously."
  exit 1
}
rg -q 'ConfigurationSaveQueue' "$MODEL" || {
  echo "V27 failed: model does not serialize configuration writes."
  exit 1
}
rg -Fq '.disabled(model.isLoadingConfiguration)' "$VIEW" || {
  echo "V32 failed: controls accept edits before saved settings finish loading."
  exit 1
}

echo "V27 configuration persistence regression passed."
