# App Store readiness — evidence and decisions owed (2026-12-15)

Code audit of this checkout only. Nothing here is legal advice or a
declaration; items marked Andrei/legal must be decided by Andrei (and
a lawyer where noted) before submission.

## Fixed in this PR

- Display name and permission strings use lowercase **modula**.
- Draft privacy text no longer says in-app deletion is unavailable:
  Settings > Account > Delete Account is real
  (`POST /v1/account/deletion-requests`, 7-day grace, cancellable,
  password step-up). Wording is factual only; the document stays a
  draft (0.1.1-draft).
- Reporting: the live post menu already reports
  (`POST /v1/reports`, author target with the post id in details),
  comments report with `targetType: "comment"`, messages and profiles
  report, Settings lists `/v1/reports/me`, and blocking exists. The
  stale `reportPost`/`reportComment = false` flags made the
  data/accessibility menu hide rows the live menu shows; both now
  agree. Not proven: server acceptance of every category string
  (e.g. comment `illegal-content`) — verify against Greenfield
  before submission; a refused report errors, it does not fake success.

## Background modes — verified, unchanged

- `audio` + `voip`: real CallKit (`CXProvider`), PushKit
  (`PKPushRegistry`, registered only when the server reports VoIP on),
  and call/live audio sessions.
- `remote-notification` is **absent on purpose**: there is no silent
  push handler (`didReceiveRemoteNotification`); notifications are
  alert/badge/sound through `UNUserNotificationCenter`. Adding the
  mode without an implementation would invite rejection. Add it only
  together with a real silent-push handler.

## Privacy manifest — inventory, NOT yet declared

`ios/PrivacyInfo.xcprivacy` still has empty
`NSPrivacyCollectedDataTypes`, which is not true of this app. It was
not filled in unilaterally: linked/tracking/purpose answers are a
legal declaration for Andrei, and App Store Connect privacy answers
must match. Code-evidenced inventory to confirm (all appear linked to
the account, none used for tracking, purpose App Functionality unless
Andrei decides otherwise):

| Apple type | Evidence |
|---|---|
| EmailAddress | sign-in / account |
| Name | display name, handle |
| UserID | account/actor ids |
| DeviceID | APNs + VoIP push tokens registered to the server |
| PhotosorVideos | posts, stories, profile/cover uploads |
| AudioData | voice notes sent; dictation/speech are on-device |
| EmailsOrTextMessages | messages and In-Mail |
| OtherUserContent | posts, comments, reports, module data |
| CustomerSupport | support cases |
| OtherDiagnosticData | optional, user-reviewed diagnostics in a support case |
| PreciseLocation | location shared in a comment/message (100 m accuracy requested; only when the person chooses) |
| SearchHistory | saved searches (`/v1/search/saved`) |
| ProductInteraction | likes, follows, saves, reactions |

Decide/verify before declaring: Contacts (address book is read
on-device for friends, but a contact can be attached to a comment —
that selected contact leaves the device), GameplayContent,
BrowsingHistory (in-app browser state), PurchaseHistory (no payments
live today), CrashData/PerformanceData (no crash SDK found),
SensitiveInfo/Health/Fitness (none found), and whether E2EE message
content changes any answer. Required-reason APIs already declared:
file timestamp C617.1, system boot time 35F9.1, UserDefaults CA92.1 —
re-check against the final archive's privacy report, including SDK
manifests (LiveKit, React Native).

## Decisions owed (Andrei / legal)

1. `ITSAppUsesNonExemptEncryption` is absent. The app contains real
   E2EE/crypto code, so `false` must NOT be set by an agent. Needs
   export-compliance advice (exemption, annual self-classification,
   or CCATS) and then the key set accordingly.
2. Privacy policy and terms are drafts: operator/data controller,
   retention, server locations/processors, legal bases, governing
   law, liability, age/minors, UGC moderation commitments and
   response times. A public privacy policy URL and support URL are
   also required for App Store Connect.
3. Confirm the privacy inventory above, then fill the manifest and
   App Store Connect answers together.
4. Age rating, UGC declaration (reporting/blocking/filtering),
   account deletion is in-app (done), sign-in options review
   (passkeys currently fail: associated domains missing), and a
   demo/review account.
5. Modules/downloadable code (Guideline 4.7 / 2.5.2): what ships in
   the submitted build is a product/legal call; nothing here changes it.
