#!/bin/bash
# Canonical simulator compile-check for the Modula iOS app.
#
# Usage (from the repo root):
#   ios/scripts/build-for-testing.sh [derivedDataPath] [logFile]
#
# Do NOT add -sdk iphonesimulator to this invocation. The -destination
# already selects the simulator SDK for app targets, while Xcode builds
# host-only Swift macro targets (MLXHuggingFaceMacros from mlx-swift-lm)
# for macOS. An explicit -sdk sets SDKROOT globally and forces the macro
# plugin to build against the iOS Simulator SDK; the resulting binary
# cannot execute on the macOS host, so every build fails with:
#   MLXHuggingFaceMacros produced malformed response
# (2026-12-04: this broke build-for-testing on every branch at once;
# device builds were unaffected because the watcher never passes -sdk.)
#
# One build at a time: gate the call on pgrep -x xcodebuild first and
# never kill another build.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"

DERIVED_DATA="${1:-ios/build/DerivedData}"
LOG_FILE="${2:-/tmp/build-$(basename "$ROOT").log}"

xcodebuild build-for-testing \
  -workspace ios/Modula.xcworkspace \
  -scheme Modula \
  -configuration Debug \
  -destination "generic/platform=iOS Simulator" \
  -derivedDataPath "$DERIVED_DATA" \
  COMPILER_INDEX_STORE_ENABLE=NO \
  > "$LOG_FILE" 2>&1

echo "TEST BUILD SUCCEEDED (log: $LOG_FILE)"
