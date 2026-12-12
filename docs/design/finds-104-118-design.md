# Finds 104-118 — audit and design (12 Dec 2026)

Native main 86089860. Built: 109/110 continuous-motion truth, 111 session
truth. Everything else below is parked with its exact foundation, or
collected post-signer. Nothing false or dummy.

## Built

### 109/110 State symbols, phases, keyframes
Already real: one `ModulaMotionPolicy` (system Reduce Motion OR Modula's
Extra motion reduction), bounces/replace/variable-value call bars, typing
PhaseAnimators already gated, a keyframe like burst. Holes were the loops:
PhaseAnimator/KeyframeAnimator honour neither switch by themselves, and
several repeating symbol effects checked nothing or only the system switch.

- Vocabulary written on the policy: a repeating effect means a real state
  ongoing now, beside text saying so; a bounce is a changed/confirmed
  state; variable value is measured only; phases = discrete poses,
  keyframes = rare celebration, ordinary changes stay simpler.
- `phases(_:still:)` (reduced = one still pose, meaning kept) and
  `allowsCelebration`, unit-tested across both switches.
- Decorative loops removed: GIF empty state, board "coming soon" faces.
- Real states gated on the one policy: offline, charging, incoming-call
  wiggle, call reconnecting, Nodus dictation variable colour.
- Nodus composer PhaseAnimator was wholly ungated -> still mid-pose border
  when reduced. Like burst gated inside the view (caller checked only the
  system switch, so Extra motion reduction still burst).
- Not done: sweeping every one-shot bounce in the app (many files, several
  in open-PR files); they are brief, user-caused, and the policy helper
  `trigger(_:still:)` is the route when each surface is next touched.
  No new decorative celebration invented.

### 111 Active sessions — real contract, two truth bugs
Real today: GET /v1/accounts/me/sessions, DELETE one, DELETE others,
step-up handled in Security Centre, current flag, platform/agent/location/
last-active. Fixed: the current session was listed under "Other sessions"
(so "Just this device" could never show when the server returns it), and a
grouped x3 row kept only the first session, so Sign out revoked one and
left two signed in. Now pure tested grouping (others only, every session
kept, server order), Sign out revokes the whole row and a part-way failure
keeps the still-signed-in sessions visible with the error, readable
last-active date instead of the raw timestamp. Parked: IP/approx-location
accuracy wording and step-up prompt on this page (server fields and the
Security Centre flow are the authority; do not fork step-up), API/module/
E2EE key sessions (separate records), sign-in alerts/audit. Revocation
cannot recall data already copied to a device — say so wherever copy grows.

## Parked, exact foundations

- 104 Solved questions: no solution record anywhere in native. Needs
  server topics/help-space type, solution (who marked, when), followers,
  solved/unsolved filters, notifications, private access checks, edit
  visibility. Client-first would be a fake tick.
- 105 Edit history: messages already have capability-gated edit history and
  posts/comments carry editedAt, but no public post/reply revisions
  contract. Needs server revisions with audience recheck, suppression for
  personal data, tombstones, retention; E2EE history never to the server.
- 106 Live stage: Audio Rooms are real (host/co-host/speaker/listener, 13
  speaking, handRaised, invites). Missing is an ordered request-to-speak
  queue with optional question, rehearsal, captions/text questions.
  Needs server queue order + enforcement and tested capacity first;
  microphone only after acceptance. Not a native-only slice.
- 107 Community onboarding: no join questions/rules-acceptance contract.
  Needs versioned schema, scoped answers, pending state, rate limits,
  audit; interests personalise only, answers never grant age/private/
  moderation access.
- 108 Shared pins: server pins exist (pinned/pinnedAt, capability,
  group-admins-only, previews) and private saves are separate. Missing
  attribution (pinner), expiry, dedicated pin permission, limits/order in
  the DTO — server fields first; the files are also in open PR #631.
- 112 Storage rules: measured usage and a careful clear-cache already real
  (only URL cache + image disk cache; drafts/tmp untouched), package
  storage measured. Per-chat/module keep-for rules need a storage ledger
  classifying cache/packages/offline/documents with sync checks before any
  auto-clear; misclassification deletes the only copy. File in #622/#633.
- 113 Export: real and honest already (idempotent create, current export,
  7-day expiry, no pretend background progress, pending domains named).
  Manifest/checksums/categories/date-ranges are server exporter work;
  credentials excluded, E2EE device-side only, fresh auth. No native gap
  worth inventing ahead of the manifest contract.

## 114-118 Collected post-signer, no dummy modules

Deliveries (licensed carrier APIs only, no scraper; AGPL inspiration only),
People I Care About (user-written notes only, no scores/chat mining), Book
library (copies/locations/loans, permitted metadata), Tabletop (real
player/time fields, co-op/solo/no-score first-class), Practice (piece
lifecycle from real logs, no pitch scoring v1). Shared foundations named
in earlier batches still apply: reminders, private attachments, export,
widgets, scoped sharing grants. Suggested order when modules start:
Practice, Books, Tabletop, People, Deliveries (provider-gated last).
