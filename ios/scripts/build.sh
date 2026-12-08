#!/bin/bash
# Plain simulator compile-check for the Modula iOS app (no test bundles).
#
# Usage (from the repo root):
#   ios/scripts/build.sh [derivedDataPath] [logFile]
#
# Use this when the change touches no tests: plain xcodebuild build builds
# only the app target, so ModulaTests and ModulaUITests (178 Swift files,
# about 34k LOC) are not compiled or linked. When the change touches tests,
# use ios/scripts/build-for-testing.sh instead.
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
# COMPILER_INDEX_STORE_ENABLE=NO: the index store is only consumed by the
# Xcode IDE (jump-to-definition, diagnostics). CLI compile-checks do not
# read it, so skipping the index write saves time on every build. Both CI
# workflows (.github/workflows/ios-unit-tests.yml and
# cloud-ios-acceptance.yml) already build this tree with the same flag.
#
# One build at a time: gate the call on pgrep -x xcodebuild first and
# never kill another build.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"

DERIVED_DATA="${1:-ios/build/DerivedData}"
LOG_FILE="${2:-/tmp/build-$(basename "$ROOT").log}"

xcodebuild build \
  -workspace ios/Modula.xcworkspace \
  -scheme Modula \
  -configuration Debug \
  -destination "generic/platform=iOS Simulator" \
  -derivedDataPath "$DERIVED_DATA" \
  COMPILER_INDEX_STORE_ENABLE=NO \
  > "$LOG_FILE" 2>&1

echo "BUILD SUCCEEDED (log: $LOG_FILE)"
