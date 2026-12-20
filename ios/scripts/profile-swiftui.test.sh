#!/bin/bash
# Find 494 (review 6343195820): branching test for profile-swiftui.sh
# with a FAKE xcrun. Proves home launches, the rest attach, a missing
# template fails loudly and a simulator is refused. It does NOT prove
# Apple's template name, list output or --launch form: only the first
# Mac run does, and the script says so. Runs anywhere with bash.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"
cat > "$TMP/bin/xcrun" <<'FAKE'
#!/bin/bash
shift # xctrace
case "$1 $2" in
  "list devices")
    printf '%s\n' "== Devices ==" "iPhone (18.0) (PHONE123)" "== Simulators ==" "iPhone 16 Simulator (18.0) (SIM123)" ;;
  "list templates")
    # Headers and padded names on purpose: trimming must handle both.
    printf '%s\n' "== Standard Templates ==" "  SwiftUI  " "Time Profiler" "== Custom Templates ==" ;;
  "record --template")
    printf '%s\n' "$*" >> "$FAKE_XCTRACE_LOG" ;;
  *) echo "fake xcrun: unexpected $*" >&2; exit 3 ;;
esac
FAKE
chmod +x "$TMP/bin/xcrun"
export PATH="$TMP/bin:$PATH" FAKE_XCTRACE_LOG="$TMP/log" TMPDIR="$TMP"
FAIL=0
check() { if eval "$2"; then echo "ok: $1"; else echo "FAIL: $1"; FAIL=1; fi; }

: > "$FAKE_XCTRACE_LOG"
bash "$HERE/profile-swiftui.sh" PHONE123 home >"$TMP/home.out" 2>&1; RC=$?
check "home succeeds" "[ $RC -eq 0 ]"
check "home launches by bundle id" "grep -F -- '--launch -- digital.modula.app.native' '$FAKE_XCTRACE_LOG' >/dev/null"
check "home never attaches" "! grep -F -- '--attach' '$FAKE_XCTRACE_LOG' >/dev/null"
check "home tells operator to swipe away first" "grep -F 'swipe Modula away' '$TMP/home.out' >/dev/null"

: > "$FAKE_XCTRACE_LOG"
bash "$HERE/profile-swiftui.sh" PHONE123 chats >"$TMP/chats.out" 2>&1; RC=$?
check "chats succeeds" "[ $RC -eq 0 ]"
check "chats attaches to running app" "grep -F -- '--attach Modula' '$FAKE_XCTRACE_LOG' >/dev/null"
check "chats never launches" "! grep -F -- '--launch' '$FAKE_XCTRACE_LOG' >/dev/null"
check "attach says app must already be running" "grep -F 'already be running' '$TMP/chats.out' >/dev/null"

: > "$FAKE_XCTRACE_LOG"
bash "$HERE/profile-swiftui.sh" PHONE123 home-scroll >/dev/null 2>&1; RC=$?
check "home-scroll is its own attach trace" "[ $RC -eq 0 ] && grep -F -- '--attach' '$FAKE_XCTRACE_LOG' >/dev/null"

bash "$HERE/profile-swiftui.sh" PHONE123 home NoSuchTemplate >"$TMP/tpl.out" 2>&1; RC=$?
check "missing template fails" "[ $RC -ne 0 ]"
check "missing template prints the real list" "grep -F 'Time Profiler' '$TMP/tpl.out' >/dev/null"
check "missing template records nothing" "[ ! -s '$FAKE_XCTRACE_LOG' ] || ! grep -F NoSuchTemplate '$FAKE_XCTRACE_LOG' >/dev/null"

bash "$HERE/profile-swiftui.sh" SIM123 home >"$TMP/sim.out" 2>&1; RC=$?
check "simulator refused" "[ $RC -ne 0 ] && grep -F 'refusing simulator' '$TMP/sim.out' >/dev/null"
bash "$HERE/profile-swiftui.sh" PHONE123 bogus >/dev/null 2>&1; RC=$?
check "unknown label refused" "[ $RC -eq 2 ]"

[ "$FAIL" -eq 0 ] && echo "profile-swiftui.test.sh: all ok" || echo "profile-swiftui.test.sh: FAILURES"
exit "$FAIL"
