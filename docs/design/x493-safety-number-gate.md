# Find 493 - per-chat safety number: gated, not shipped

State at native main 0f426a32 (2026-12-15): the two-phone E2EE proof is
UNPROVEN (text and an encrypted photo, both ways, on two physical phones
still owed; PR 788 says the same in user copy). Audit finding: a safety
number was ALREADY user-visible in `E2EEEncryptionInfoView` - 60 digits,
QR, "Mark as verified", green "Verified" - for any direct chat with
encryption on. This change puts that section behind
`SafetyNumberGate.twoPhoneProofRecorded = false`, a compile-time constant
with no remote flag, preference or debug switch, and stops deriving the
digits while gated. The key-change pause and explicit acceptance stay
live: they block sending and claim no verification. Acceptance copy now
says verification is not offered yet and why.

Chat info row title (review 6343195360): fixed in this PR, not left to
merge order. The row in MessagesViews.swift reads
SafetyNumberGate.chatInfoRowTitle, the same decision as the section, so
while the gate is closed - or encryption is off, or the chat is not
direct - it says only "Encryption". PR 788 touches the same row; that is
a hand merge, and the gate-reading title is the one to keep.

## Why the dormant code is not ready to simply switch on

- `E2EESafetyNumber.digits` hashes only the two sorted agreement identity
  keys: no actor id, no device id, no protocol version, no domain
  separation. The same key pair renders the same number in any context.
- 60 digits come from 24 digest bytes taken two at a time modulo 100000:
  truncated and modulo-biased, weaker than the digit count suggests.
- Trust is per actor (`E2EETrustStore`, Keychain), not per chat or per
  device; the QR is the bare digit string, unversioned, and there is no
  scanner - display only.
- "Verified" was a local tap with no record of when or how the comparison
  happened, and nothing separated it verbally from Modula identity
  verification beyond screen context.

## Contract before the gate may open

1. Recorded two-phone proof first, in the same change that flips the
   constant: devices, builds, text and encrypted photo both ways,
   key-change pause observed, no plaintext fallback.
2. Fingerprint v2: domain-separated hash over protocol version, both
   actor ids, both device ids and both identity keys in a defined order;
   unbiased digit rendering; versioned QR payload; test vectors pinned.
3. Local-only verified state per contact device, with date and method
   (scanned / compared), cleared automatically on key change; never
   synced, never a badge, never the word used for identity verification
   without "encryption" beside it ("Check encryption").
4. Key change: sending stays paused until explicit acceptance (already
   true); undelivered old-key messages are never silently resent under
   the new key - failed/uncertain bubbles stay the user's decision.
5. Camera only for the QR scan, with a numeric path that needs no camera;
   VoiceOver-readable groups; alarm copy tested on a physical phone.
6. External crypto review remains its own gate; this document is not one.

No server change is needed for the gate. A future v2 needs real device
ids in the trust record (the service already lists remote devices) and
no server-side trust state, ever.
