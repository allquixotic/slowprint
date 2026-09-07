#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

swift package describe >/dev/null
swift build
swift test --parallel

if rg -n 'Process\s*\(|/usr/bin/lp(stat|admin|options)?|osascript|python(3)?' Sources; then
  echo "Runtime source contains a forbidden subprocess or print CLI reference."
  exit 1
fi

bash -n scripts/bootstrap.sh scripts/check.sh scripts/package.sh \
  scripts/lib/app_icon.sh \
  scripts/lib/release_artifacts.sh \
  scripts/lib/signing_identity.sh \
  Tests/PackagingTests/TestV14_PauseSpinnerLayout.sh \
  Tests/PackagingTests/TestV16_CorePrintingQueue.sh \
  Tests/PackagingTests/TestV19_LaunchAgentPackaging.sh \
  Tests/PackagingTests/TestV22_SigningIdentityDiscovery.sh \
  Tests/PackagingTests/TestV25_SingleVisibleApplication.sh \
  Tests/PackagingTests/TestV26_ApplicationTermination.sh \
  Tests/PackagingTests/TestV27_ConfigurationPersistence.sh \
  Tests/PackagingTests/TestV28_BackgroundAgentDockPolicy.sh \
  Tests/PackagingTests/TestV30_AgentBundleIdentity.sh \
  Tests/PackagingTests/TestV13_AppIconPackaging.sh \
  Tests/PackagingTests/TestV12_ReleaseArtifactCleanup.sh
bash Tests/PackagingTests/TestV12_ReleaseArtifactCleanup.sh
bash Tests/PackagingTests/TestV13_AppIconPackaging.sh
bash Tests/PackagingTests/TestV14_PauseSpinnerLayout.sh
bash Tests/PackagingTests/TestV16_CorePrintingQueue.sh
bash Tests/PackagingTests/TestV19_LaunchAgentPackaging.sh
bash Tests/PackagingTests/TestV22_SigningIdentityDiscovery.sh
bash Tests/PackagingTests/TestV25_SingleVisibleApplication.sh
bash Tests/PackagingTests/TestV26_ApplicationTermination.sh
bash Tests/PackagingTests/TestV27_ConfigurationPersistence.sh
bash Tests/PackagingTests/TestV28_BackgroundAgentDockPolicy.sh
bash Tests/PackagingTests/TestV30_AgentBundleIdentity.sh
plutil -lint packaging/Info.plist packaging/slowprint.entitlements \
  packaging/Agent-Info.plist \
  packaging/PrivacyInfo.xcprivacy \
  packaging/com.allquixotic.slowprint.agent.plist >/dev/null

echo "slowprint checks passed."
