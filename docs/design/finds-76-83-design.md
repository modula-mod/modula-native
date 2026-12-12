# Finds 76, 81, 82, 83 — what was real, what was built, what is parked

Entries 74–88 of X_UI_INSPIRATION.md read; this slice was briefed on 76, 81,
82, and 83 if the extension is real. It is not (below).

## 76 — On-device voice-note transcripts: already real, hardened

Already on main: recipient-requested `SFSpeechRecognizer` with
`requiresOnDeviceRecognition`, permission on first open, transcript under the
waveform, no server transcription, transcript directory in the account purge.
Gaps closed here:

- The shared singleton kept transcripts in memory across an account change,
  and an in-flight recognition could re-cache them after the directory purge.
  Now reset in the shared account-change path, with a generation guard.
- Cache files were the raw attachment id, unprotected plaintext. Now a SHA-256
  filename with complete file protection; a legacy file is read once, rewritten
  hashed/protected, and deleted. The temporary decrypted audio is also
  complete-protection and its extension is whitelisted.
- No silent language fall-through: current locale only, and only when it is
  available on-device. The transcript carries "names and numbers may be wrong"
  and a Remove transcript action. The speech-recognition usage string now
  mentions voice notes, which it did not.

Not built, deliberately: indexing/search over transcripts (needs explicit
consent design — the words of private voice notes must not become searchable
by side effect), a Moliboo summary (needs the same consent plus a verified
local-only path for this surface), language choice beyond the current locale,
and any claim about E2EE voice notes beyond what the attachment already is.
Romanian/mixed speech accuracy is a phone check, not a promise.

## 81 — Core Haptics: already real, two patterns and a stop

Already on main: `ModulaHapticTexture` (like/save/repost/share/error) over
Core Haptics with UIKit fallbacks, one `HapticGate` for Settings intensity,
drag threshold/drop semantics in wide use — so no new drag-reorder pattern;
that would be a second vocabulary. Added: patterns as testable data
(`EventSpec`, bounded at 0.4 s), `installComplete` fired only after the
catalogue confirms an install, `packTear` for the Moliboo pack, and a real
`stop()` — the current pattern player is retained, a new texture stops the
old one, closing the pack stops the tear, and UIKit fallback delays are
cancellable tasks instead of fire-and-forget dispatch.

Not built: game-opt-in haptic patterns. Games are web packages; giving them a
bridge to the Taptic Engine is a capability/permission decision (rate limits,
user setting, approved pattern list), not a texture. AHAP files and dynamic
parameters had no surface that needed them. Feel is a physical-device check.

## 82 — Prefetching: mostly real; authority separation in Gubic detail

Already on main: budgeted image prefetch (data saver / expensive / low power),
inbox thread prefetch, stories/reels/home neighbours, warm cache for feed and
inbox, Module Detail fetching catalogue, listing, versions and grants in
parallel, and Gubic detail painting the list copy immediately. The API sends
`Cache-Control: no-store` and the client reloads ignoring local cache, so
ETag/validator work is a server contract change, not a client slice — and a
visible-row detail sweep would spend data on games nobody opened.

Built: Gubic detail and achievements in parallel with cancellation checks;
the list copy is labelled as such (checking / couldn't check); install,
manage and library changes wait for the server's detail, while playing a
locally runnable installed game stays available. A failed refresh no longer
presents stale availability as current.

Parked: speculative detail prefetch (needs a measured hit rate and a data
budget first), response validators (server), Hub row prefetch (the Hub and
Gubic hub files are in open PRs #627/#621), and any caching of price,
entitlement or availability beyond the screen that fetched it.

## 83 — Control Center / Lock Screen controls: PARKED, extension is not real

Verified on main: the Xcode project has three targets (app, unit tests, UI
tests) — no widget/control extension; the entitlements carry only
`aps-environment`, no App Group. `group.digital.modula.app.native` exists only
as a string in the shell snapshot and the account purge, with a comment that
enabling it is a Mac step. Building controls tonight would mean a new target,
signing and entitlements work — Andrei's Mac and decision, not a code slice.

When unparked, in order: (1) App Group + extension target on the Mac, with the
minimum state (no identity name, no unread content on the lock screen by
default); (2) one button control that only deep-links (Moliboo or capture),
auth checked in-app; (3) configurable instances only after module identity in
the App Group is invalidated on account change and uninstall — the purge list
already anticipates the suite, but nothing writes it safely yet. Toggles only
for true booleans the app can confirm; Focus is not one until its state can be
read and written outside the app honestly.
