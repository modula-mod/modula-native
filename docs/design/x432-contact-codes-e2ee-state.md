# X audit round 2 — find 432: refreshable scoped contact codes, clear E2EE state

Checked 2026-12-15 against native main 0f426a32 and server main f639ca1b,
open native PRs 765-770, 771-777 and 701, open server PRs including 466
(double opt-in introductions, draft), 468 (presence/passport/keys, draft),
493 (principals, migration 188 provisional) and 505 (migration 189
provisional). Original Modula adaptation; the find's source is a secondary
guide, not an official specification, and no wording or code is copied.

## Built: every conversation states its real encryption state

Already real: one-to-one encryption enablement, the audit R1
treated-as-encrypted rule (server state or local record, plain only when
both say off), a composer router that fails closed with no plain fallback,
safety numbers with QR, devices, key-change pause, session reset, consented
report disclosure, and (open native PR 773) per-message encryption truth in
the message tray.

The genuine gap was the conversation surface. Only one-to-one chats had an
encryption row in Chat info, and it always read "End-to-end" with a filled
lock, turned on or not. Groups, requests and unknown kinds said nothing.
The info screen claimed messages "are end-to-end encrypted. Only you and
<name> can read them. Modula can't." — a proven-guarantee claim Modula has
not earned: the two-phone round-trip proof (text and an encrypted photo,
both ways) is still owed. Neither the metadata the server still sees nor
the AI boundary was stated anywhere in the chat.

Now `ConversationEncryptionTruth` decides one state from real inputs (kind,
the R1 rule through the store, and the loaded message ids, where only an
envelope id proves ciphertext) and Chat info shows it for every
conversation:

- Plain one-to-one, group, request or unknown: "Not end-to-end", open lock,
  what readable form means, and for groups that no switch exists yet.
- Encryption on: "On · in testing", no plain fallback, earlier plain
  messages stay plain (loaded envelope/plain counts are named, local
  unsent bubbles excluded), and the outstanding two-phone proof said in
  the copy itself. Remove that sentence only when the proof exists.
- A non-direct chat carrying an encryption record: "Paused", matching the
  router's fail-closed block — never called encrypted, never ordinary.
- What Modula can still see, from the envelope row the server really
  stores: sender, recipient, device, times, envelope kind and size,
  disappearing setting, delivery/read times when recorded, encrypted
  attachment count and size, public keys; reporting named as the one
  consented exception.
- Moliboo and AI in this chat, scoped to what this screen can prove: the
  Moliboo composer search is never handed the conversation, messages or
  draft; in a chat with encryption on, only typed search words leave,
  after per-opening consent, and that search is not end-to-end encrypted;
  Translate is Apple's on-device Translation. No wider server claim is
  made from a chat screen.

The same over-claim is corrected in the report-disclosure preview and the
Moliboo search disclosure. Safety number, devices, reset and the turn-on
button stay one-to-one only, and a group can never be offered the switch.

Not claimed: working E2EE. Compile, review and the two-phone proof are all
still owed; nothing here changes crypto, routing or the server.

## Not built: refreshable scoped contact codes — and why not here

No contact code or scoped invite was found in the server domains or migrations or in native messaging, and no QR, contact-code or invite file exists in the native tree (the safety-number QR is key verification, not reachability).
What does exist must be built on, not duplicated: message requests with
pending/accept/decline membership states, blocks, draft 466's double
opt-in introductions and scoped trust receipts, draft 468's communication
passport, and principals (493) freezing who an identity is. A code slice
needs a migration, and 188 (493) and 189 (505) are both provisional in
flight on top of a queue of provisional 187s; it also cannot be enforced
end to end tonight, because redemption has to land inside the request
pipeline (who may open a direct chat, acting-identity rules, blocks) and
call permissions have no call-authorisation seam to enforce against. A
table of hashed codes with no enforced redemption would be a fake control.

Contract for the slice when the migration queue and 466/468 settle:

- Code: server-issued, at least 128 bits, shown once, stored only as a
  keyed hash; refresh is revoke-and-reissue, never a new view of the old
  secret. Scoped to one identity (not the account, not a phone number),
  a label (event, business, personal), an expiry, a redemption cap, and
  permissions limited to what can be enforced: may open a message request,
  and only later may call, when calls check it.
- Redemption: authenticated identity only, rate-limited per redeemer and
  per code, constant-shape failures (unknown, expired, revoked and capped
  read the same), blocks always win, and the result is a pending message
  request in the existing screening flow — never an active chat, never a
  follow, never contact details. The owner sees which code a request came
  through; the redeemer learns only the identity the code was for.
- Abuse: per-identity live-code cap, redemption velocity limits, instant
  revocation that also stops unaccepted requests from that code, audit
  rows without the secret, and no code in logs, URLs that get logged, or
  analytics. QR is only an encoding of the same code, with the expiry and
  scope printed beside it.
- E2EE: a code grants reachability, never keys. Encryption stays a
  separate one-to-one turn-on with its own safety number, and no code copy
  may imply a private or encrypted channel.
