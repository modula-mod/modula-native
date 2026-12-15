#!/bin/bash
# Find 494: record ONE SwiftUI Cause & Effect trace on a PHYSICAL iPhone.
# Builds nothing, installs nothing: the Release app must already be on the
# phone from the normal combined loop. Simulator ids are refused.
#
# Usage: ios/scripts/profile-swiftui.sh <device-udid> <label> [template] [process-name]
#   label     home | chats | product-hub | board | moliboo (one interaction)
#   template  an Instruments template xctrace actually lists (default SwiftUI)
set -euo pipefail

UDID="${1:-}"; LABEL="${2:-}"; TEMPLATE="${3:-SwiftUI}"
APP="${4:-Modula}"
[ -n "$UDID" ] && [ -n "$LABEL" ] || { echo "usage: $0 <device-udid> <label> [template] [process-name]" >&2; exit 2; }
case "$LABEL" in home|chats|product-hub|board|moliboo) ;; *) echo "unknown label: $LABEL" >&2; exit 2;; esac

command -v xcrun >/dev/null || { echo "xcrun not found: run this on the Mac" >&2; exit 1; }
# The device must be a real, connected iPhone in xctrace's own list.
DEVICES="$(xcrun xctrace list devices 2>/dev/null)"
printf '%s\n' "$DEVICES" | grep -F "($UDID)" >/dev/null || { echo "device $UDID not in xctrace list devices" >&2; exit 1; }
if printf '%s\n' "$DEVICES" | awk '/^== Simulators ==/{s=1} /^== /&&!/Simulators/{s=0} s' | grep -F "($UDID)" >/dev/null; then
  echo "refusing simulator $UDID: find 494 is physical-iPhone proof only" >&2; exit 1
fi
xcrun xctrace list templates 2>/dev/null | grep -Fx "$TEMPLATE" >/dev/null || {
  echo "template '$TEMPLATE' not listed by xctrace; available:" >&2
  xcrun xctrace list templates >&2; exit 1; }

SHA="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
OUT="${TMPDIR:-/tmp}/modula-x494-${LABEL}-${SHA}-$(date +%Y%m%d-%H%M%S).trace"
echo "Recording $LABEL on $UDID (template: $TEMPLATE, app process: $APP)"
echo "Do the one scripted interaction from docs/performance/x494-swiftui-cause-effect.md, then Ctrl-C."
xcrun xctrace record --template "$TEMPLATE" --device "$UDID" \
  --attach "$APP" --output "$OUT"
echo "Trace: $OUT"
echo "Fill the runbook table from this trace only. No counts, no claim."
