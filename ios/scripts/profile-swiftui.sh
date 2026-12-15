#!/bin/bash
# Find 494: record ONE SwiftUI Cause & Effect trace on a PHYSICAL iPhone.
# Builds nothing, installs nothing: the Release app must already be on the
# phone from the normal combined loop. Simulator ids are refused.
#
# Usage: ios/scripts/profile-swiftui.sh <device-udid> <label> [template] [process-name]
#   label     home | home-scroll | chats | product-hub | board | moliboo
#   template  an Instruments template xctrace actually lists (default SwiftUI)
#
# Mode is derived from the label, never chosen by hand (review 6343195820):
#   home          COLD LAUNCH, recorded with xctrace --launch of the
#                 installed app by bundle id. --attach needs a process
#                 that is already running, so it can never record its
#                 own cold launch; that was the blocker.
#   everything    ATTACH to the already-running app. Launch Modula
#   else          yourself first and stop just before the scripted
#                 interaction, so launch noise stays out of the trace.
#
# UNPROVEN ON A MAC: no Mac run has happened yet (the combined build owns
# the Mac, and this fix was written without one). The default template
# name "SwiftUI", the exact shape of "xctrace list templates" output and
# the --launch bundle-id form are therefore checked at run time and fail
# loudly with xctrace's own list, never silently. The fake-xcrun test
# beside this script proves the branching and the trimming, not Apple's
# output. First real session: record what xctrace actually listed in the
# runbook before trusting any trace.
set -euo pipefail

UDID="${1:-}"; LABEL="${2:-}"; TEMPLATE="${3:-SwiftUI}"
APP="${4:-Modula}"
BUNDLE_ID="${MODULA_BUNDLE_ID:-digital.modula.app.native}"
[ -n "$UDID" ] && [ -n "$LABEL" ] || { echo "usage: $0 <device-udid> <label> [template] [process-name]" >&2; exit 2; }
case "$LABEL" in
  home) MODE="launch" ;;
  home-scroll|chats|product-hub|board|moliboo) MODE="attach" ;;
  *) echo "unknown label: $LABEL (home, home-scroll, chats, product-hub, board, moliboo)" >&2; exit 2 ;;
esac

command -v xcrun >/dev/null || { echo "xcrun not found: run this on the Mac" >&2; exit 1; }
# The device must be a real, connected iPhone in xctrace's own list.
DEVICES="$(xcrun xctrace list devices 2>/dev/null)"
printf '%s\n' "$DEVICES" | grep -F "($UDID)" >/dev/null || { echo "device $UDID not in xctrace list devices" >&2; exit 1; }
if printf '%s\n' "$DEVICES" | awk '/^== Simulators ==/{s=1} /^== /&&!/Simulators/{s=0} s' | grep -F "($UDID)" >/dev/null; then
  echo "refusing simulator $UDID: find 494 is physical-iPhone proof only" >&2; exit 1
fi

# Template must be one xctrace lists. Lines are trimmed before the exact
# match (section headers and any indentation must not decide this), and
# a miss prints the raw list so the operator can pass the exact name as
# the third argument instead of guessing.
if ! TEMPLATES="$(xcrun xctrace list templates 2>&1)"; then
  echo "xcrun xctrace list templates failed; nothing recorded. Its output:" >&2
  printf '%s\n' "$TEMPLATES" >&2; exit 1
fi
if ! printf '%s\n' "$TEMPLATES" \
      | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' \
      | grep -Fx -- "$TEMPLATE" >/dev/null; then
  echo "template '$TEMPLATE' is not listed by xctrace on this Mac; nothing recorded." >&2
  echo "The default name is unproven until this first run. Pass an exact name below as argument 3, and note it in docs/performance/x494-swiftui-cause-effect.md:" >&2
  printf '%s\n' "$TEMPLATES" >&2; exit 1
fi

SHA="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
OUT="${TMPDIR:-/tmp}/modula-x494-${LABEL}-${SHA}-$(date +%Y%m%d-%H%M%S).trace"
echo "Recording $LABEL ($MODE) on $UDID (template: $TEMPLATE)"
if [ "$MODE" = "launch" ]; then
  echo "COLD LAUNCH: swipe Modula away in the app switcher first, keep the phone unlocked, and do not tap the icon - xctrace launches $BUNDLE_ID itself."
  echo "Let it reach the first feed row, touch nothing else, then Ctrl-C here."
  xcrun xctrace record --template "$TEMPLATE" --device "$UDID" \
    --output "$OUT" --launch -- "$BUNDLE_ID"
else
  echo "ATTACH: Modula must already be running in the foreground (attach cannot start it), stopped just before the $LABEL interaction."
  echo "Do the one scripted interaction from docs/performance/x494-swiftui-cause-effect.md, then Ctrl-C here."
  xcrun xctrace record --template "$TEMPLATE" --device "$UDID" \
    --attach "$APP" --output "$OUT"
fi
echo "Trace: $OUT"
echo "Fill the runbook table from this trace only. No counts, no claim."
