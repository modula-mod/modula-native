# Server requirements for the Modula iOS app

A self-contained implementation spec for the Greenfield API that the Modula iOS app already speaks, plus the gaps that block visible UI, the infrastructure calls need, and a deploy checklist.

A backend developer should be able to implement, flag-on, smoke-test and (after Andy confirms) deploy from this document alone.

| | |
|---|---|
| Written | 29 Nov 2026, 22:25 GMT (Europe/London) |
| Native inventory | [modula-mod/modula-native](https://github.com/modula-mod/modula-native) `origin/main` `560c8b39` |
| Also read | `origin/round/3` `adbe146d`, `origin/round/4` `4979c847`, `origin/round/5` `df90f950`, `origin/round/6` `bb2cb506`, local `round/7` `32edfe51` (layout only; not on origin at write time), `origin/round/8` = main, `origin/integration/29nov` `96373822` |
| Backend inventory | [modula-mod/modula-latest](https://github.com/modula-mod/modula-latest) `origin/main` `59e53599` (merged PR #204, GUBIC `connect-src 'self'` only — no HTTP contract change vs `4f116887`) |
| Latest migration on backend `main` | **112** `moliboo_marketplace` |
| Not done | No backend code was changed. Nothing was deployed. This is not a request to deploy. |

Production deploy state is **not verified** from this box. “Exists on backend main” means the route is in `modula-latest` `main` at `59e53599`. Whether that SHA is on the live VPS, and whether the feature flags below are set, is unknown.

---

## How to read this

- Request and response JSON is the `data` object inside the [standard envelope](#1-global-wire-contract). Dates are ISO-8601 strings. The app also accepts a few snake_case aliases (`next_cursor`, `avatar_url`, …) but the server should emit **camelCase**.
- Auth is `Authorization: Bearer <accessToken>` unless a row says public. Many writes also send `Idempotency-Key` (16–128 printable characters). The app retries some writes; the server must be idempotent when that header is present.
- Pagination is cursor-based: `?limit=&cursor=`. Default limit **20**, maximum **50** (`DEFAULT_PAGE_LIMIT` / `MAX_PAGE_LIMIT` in `@modula/api-contracts`). List responses: `{ "items": [...], "nextCursor": "…" \| null, "hasMore": bool }`. The app also reads `next_cursor` / `has_more`. Sending more than `limit` items and a `nextCursor` is the signal to load another page.
- Status values:

| Status | Meaning |
|---|---|
| **Exists (deployed-unknown)** | On backend `main`. Production may or may not be running this SHA. |
| **Exists, flag-off by default** | Code and migrations are on `main`, but the capability stays false until a `MODULA_*_ENABLED=true` env flag is set on the running API. The iOS UI stays hidden or local-only. |
| **Contract mismatch** | Both sides have a feature, but path, method, or body do not agree. The app behaves as if the feature is missing. |
| **Missing** | The app needs this (or hides UI because it does not exist). Not on `main`, no open PR with the same contract. |
| **Proposed** | Wishlist or a new contract sketched here. Do not implement as if the app already calls it. |

Priority: **P0** blocks a visible, already-built surface. **P1** is built and waiting, or will break a surface once flags are on. **P2** is future, client-conservative, or polish.

---

## Counts (29 Nov 2026)

| Status | Count | Notes |
|---|---|---|
| Exists (deployed-unknown) | **~210** HTTP endpoints the app already calls that also exist on backend `main`, plus the messaging socket, the per-call signalling socket, and the standard push/`modula` payload | Core auth, profiles, feed, posts, conversations v1–v3, drafts/collections, modules, GUBIC, Moliboo, premium, push registration, etc. |
| Exists, flag-off by default | **18** capability switches | Social gaps v1 (5) + messaging features 4 (12, including in-mail folders) + `MODULA_CALLS_ENABLED`. Migrations **096**, **097**, **101**, **106**. |
| Contract mismatch | **3** primary, plus a short list of minor method differences | Browser-extension paths; Modula call-ID claim/advertise; minor verbs. |
| Missing | **2** visible surfaces | Profile **Replies** tab; profile **Likes** tab (public likes). |
| In an open PR the current app depends on | **0** | Open PRs #237–#242 and #250–#252 add APIs the current binary does not call. |
| Proposed (wishlist) | **6** themed items | Animated emoji, chat wallpaper sync, bubble-corner reactions, full-history search upgrades, folders sync (already exists flag-off), effects sync. |

Historical note: earlier work referred to backend PRs **#199** (`andy/backend-gaps-1`, then migration 092) and **#200** (`andy/messaging-features-4`, then migration 093) as open and not deployed. Both are **closed**. The work was carried onto `main` by **PR #213** (merged 28 Nov 2026) and **renumbered to migrations 096 and 097** (092/093 were already used by publisher-release work). Feature switches still **default OFF**.

Round branches 3–8 add **no new server endpoints**. Round 4 / `integration/29nov` hide the Replies and Likes profile shelves until an API exists. Round 6 makes the inbox Unread swipe honour `markUnread` (server vs local).

---

## Top 5 server gaps that block visible features

1. **Turn on the 17 social/messaging flags, then calls, on the deployed API** (P0). Routes already exist on `main` (096/097/101/106). Until the env flags are `true` and the process is running a SHA that includes those migrations, the app will not show server mark-unread, story viewers / reactions / highlights / archive, live comments, or messaging features 4 (pins, saved, disappearing, folders, themes, …).
2. **Browser extensions: path mismatch** (P0). The in-app browser probes `GET /v1/browser-extensions/capabilities` then `GET /v1/browser-extensions`. Backend `main` only has `/v1/extensions/…`. No alias, no global capabilities probe. The host stays off.
3. **Profile Replies and Likes have no API** (P0). From round 4 those shelves are hidden until the server advertises and serves them. See [Missing APIs](#6-missing-apis).
4. **Modula call IDs: contract mismatch** (P0 once calls are on). The app lets the user **choose** a 4–10 digit ID with `PUT /v1/calls/ids/me` and reads `calls.callIds.{enabled,minLength,maxLength}`. Backend **mints** an 8-digit `XXXX XXXX` ID with `POST /v1/calls/ids` (empty body) and advertises `calls.callIDs.{enabled,codeLength,codeFormat}`.
5. **Calls stay off until `MODULA_CALLS_ENABLED=true` and TURN / signalling / ticket pepper are configured** (P0 for the Phone tab and in-chat call buttons). Recents **stats** are not a server gap: they are computed on-device from `GET /v1/me/calls`.

---

## 1. Global wire contract

### Envelope

Success:

```json
{
  "ok": true,
  "data": { },
  "meta": { "requestId": "uuid-or-opaque", "serverTime": "2026-11-29T22:00:00.000Z" }
}
```

Failure:

```json
{
  "ok": false,
  "error": {
    "code": "VALIDATION_FAILED",
    "message": "Human-readable, safe to show",
    "requestId": "…",
    "fieldErrors": { "email": "Enter a valid email" },
    "retryable": false,
    "details": { }
  },
  "meta": { "requestId": "…", "serverTime": "…" }
}
```

The app decodes `data` (or, for some calls, the root if a decoder looks at `value["post"] ?? value`). It never treats a missing `ok` as success.

### Authentication

- Public: register, verify-email, resend-verification, login (`POST /v1/sessions`), refresh, forgot/reset password, some catalogue/health/status, and Apple/passkey *options* where documented.
- Everything else: `Authorization: Bearer <accessToken>`.
- Access tokens are refreshed via `POST /v1/sessions/refresh` `{ "refreshToken" }` when the access token is within 30 seconds of expiry. A `401` that is **not** `STEP_UP_REQUIRED` triggers a refresh once, then a retry. `STEP_UP_REQUIRED` must **not** be treated as a revoked session.
- Step-up: `401` with `code: "STEP_UP_REQUIRED"` (alias `FORBIDDEN_STEP_UP`). Optional `error.details.action` (string) and `error.details.maxAgeSeconds` (int). The app must not show `maxAgeSeconds` as a countdown. The user then posts `POST /v1/auth/step-up/password` or `/v1/auth/step-up/totp` and retries the original call.
- Backend also checks actor capabilities (`social:read`, `post:engage`, `saved:manage`, …). The app does not send those names; a `403 FORBIDDEN` / `CAPABILITY_DISABLED` hides the action.

### Idempotency

Header `Idempotency-Key`. Required by several call and messaging writes. Replays must return the original result (typically `200` rather than a second `201`).

### Error codes the app special-cases

From `@modula/api-contracts` `ApiErrorCode` and `APIError` in `GreenfieldClient.swift`. Servers should emit the canonical code. HTTP mapping is frozen in `API_ERROR_HTTP_STATUS`.

| Code | HTTP | App behaviour |
|---|---|---|
| `VALIDATION_FAILED` | 400 | “Check the details you entered…”; fieldErrors may be shown on auth forms |
| `INVALID_CURSOR` | 400 | Treated as a failed page load |
| `UNAUTHENTICATED` | 401 | Sign in |
| `INVALID_CREDENTIALS` | 401 | “Email or password is incorrect.” |
| `SESSION_EXPIRED` | 401 | Refresh or sign in |
| `STEP_UP_REQUIRED`, `FORBIDDEN_STEP_UP` | 401 | Password / TOTP sheet; **do not** sign out |
| `CHALLENGE_EXPIRED`, `CHALLENGE_INVALID`, `CHALLENGE_REPLAYED` | 401 | Passkey / Apple / step-up retry |
| `EMAIL_VERIFICATION_REQUIRED` (aliases `EMAIL_NOT_VERIFIED`, `VERIFICATION_REQUIRED`) | 403 | “Verify your email…” |
| `ACCOUNT_SUSPENDED` (aliases `ACCOUNT_INACTIVE`, `ACCOUNT_DISABLED`) | 403 | Account not active |
| `FORBIDDEN`, `PERMISSION_DENIED`, `MODULE_PERMISSION_DENIED` | 403 | Permission copy |
| `CAPABILITY_DISABLED` | 403 | Feature off; hide the control |
| `CAPABILITY_UNAVAILABLE` | 503 | Calls, when TURN/config is missing (`details.reason = CALLS_UNAVAILABLE`) |
| `NOT_FOUND` | 404 | |
| `CONFLICT` | 409 | e.g. handle taken, call ID taken |
| `REVISION_CONFLICT` (alias `NOTE_REVISION_CONFLICT`) | 409 | “This record changed. Open it again.” |
| `RATE_LIMITED` (alias `TOO_MANY_REQUESTS`) | 429 | Honour `Retry-After` when present |
| `PAYLOAD_TOO_LARGE` | 413 | “That file is too large…” |
| `SERVER_UNAVAILABLE` or any 5xx | 5xx | Generic “try again in a moment” (draft-safe copy, #271) |

Other contract codes (`PASSKEY_NOT_FOUND`, `UNTRUSTED_RELEASE`, `ARTIFACT_DIGEST_MISMATCH`, mission/AI codes, …) are used by modules / signing and should keep their official HTTP status.

### Pagination

```
GET /v1/…?limit=30&cursor=<opaque>
```

Response `data`:

```json
{ "items": [ ], "nextCursor": "opaque-or-null", "hasMore": false }
```

Invalid `limit` or `cursor` → `400 VALIDATION_FAILED`. Cursor max length 512, no NUL. The app uses various limits (conversations 30, messages 40, story viewers 50, home 30); all must be ≤ 50 or the client should be told the cap — **uncertain** whether every native call already clamps to 50. If a call sends `limit=60` (story archive), the server currently rejects it. **Recommended:** accept up to 60 for archive or advertise `maxPage` on the capability; mark as a minor mismatch, P2.

---

## 2. The 18 flags (all default OFF)

Every switch is advertised on a capability endpoint. The app fails closed when the flag is missing or false. Setting a flag to any value other than the exact string `true` leaves it off.

Do not enable calls until TURN, the ticket pepper, and a smoke test have passed (see [Calls infrastructure](#11-calls-infrastructure-turn--signalling--voip)). Social-gaps and features-4 flags can be enabled independently of calls.

### Social gaps v1 — migration **096** `096_social_gaps_v1`

Schema (already on `main`): `greenfield_conversation_members.marked_unread_at`; tables `greenfield_story_reactions`, `greenfield_story_highlights`, `greenfield_story_highlight_items`. Story viewer lists reuse `greenfield_story_views` (migration 028). Down script exists; **do not run downs in production**.

| # | Env var | Capability the app reads | What it lights up in the app | Dependencies |
|---|---|---|---|---|
| 1 | `MODULA_MESSAGING_MARK_UNREAD_ENABLED` | `GET /v1/messaging/capabilities` → `markUnread: true` (boolean, not a block) | `POST /v1/conversations/:id/unread`. Inbox Unread swipe persists across devices (round 6 already falls back to on-device if this is false). Socket event `conversation.unread`. Does **not** move `last_read_at` / read receipts. | Migration 096. Messaging v3 probe (`version >= 3`). |
| 2 | `MODULA_STORY_VIEWERS_ENABLED` | `GET /v1/stories/capabilities` (`version >= 2`) → `viewers: true` | `GET /v1/stories/items/:id/viewers` on your own story. Viewer count on the item. | Migration 096 + existing 028 views. |
| 3 | `MODULA_STORY_REACTIONS_ENABLED` | `reactions.enabled` | `PUT`/`DELETE` `/v1/stories/items/:id/reaction`, `GET …/reactions`. Socket `story.reaction`. | Migration 096. |
| 4 | `MODULA_STORY_HIGHLIGHTS_ENABLED` | `highlights.enabled` (`titleMaxLength`, `maxItems`); server also sets `archive` from this same flag | Highlights CRUD, `GET /v1/profiles/:handle/highlights`, profile highlight rail, `GET /v1/stories/archive`. | Migration 096. |
| 5 | `MODULA_LIVE_COMMENTS_ENABLED` | `messaging/capabilities` → `liveComments: { enabled, subscribeFrame, unsubscribeFrame, maxPostsPerSocket }` | Live comment and engagement frames on `/v1/messaging/socket`. Frames must be non-empty or the client leaves it off. Defaults: `post.subscribe` / `post.unsubscribe`. | Migration 096 (capability only; comments themselves already exist). Messaging socket must be up. |

### Messaging features 4 — migration **097** `097_messaging_features_4`

Schema (already on `main`): columns on messages/conversations/members; tables `greenfield_message_pins`, `greenfield_saved_messages`, `greenfield_message_edits`, `greenfield_scheduled_messages`, `greenfield_chat_folders`, `greenfield_chat_folder_items`, `greenfield_quick_replies`. A follow-up index is migration **098**. In-mail folders are migration **106** (separate flag).

The app treats a block as on only when `data.<key>.enabled === true`.

| # | Env var | Capability key (enabled shape) | What it lights up | Dependencies |
|---|---|---|---|---|
| 6 | `MODULA_MESSAGING_PINNED_MESSAGES_ENABLED` | `pinnedMessages: { enabled, max, groupAdminsOnly }` | Pin/unpin in a thread, pinned bar, `GET /v1/conversations/:id/pins`. Socket `message.pinned`. | 097 |
| 7 | `MODULA_MESSAGING_SAVED_MESSAGES_ENABLED` | `savedMessages: { enabled }` | Save/unsave a message, Saved list `GET /v1/messages/saved`. Socket `message.saved`. | 097 |
| 8 | `MODULA_MESSAGING_EDIT_HISTORY_ENABLED` | `editHistory: { enabled }` | `GET …/messages/:id/edits` (edit itself is already a v1/v3 route). | 097 |
| 9 | `MODULA_MESSAGING_SCHEDULED_MESSAGES_ENABLED` | `scheduledMessages: { enabled, minLeadSeconds, maxLeadDays, maxPending }` | Schedule / edit / cancel / send-now. Socket `scheduled.updated`. | 097 + worker/scheduler |
| 10 | `MODULA_MESSAGING_DISAPPEARING_MESSAGES_ENABLED` | `disappearingMessages: { enabled, ttlOptionsSeconds: [3600, 86400, 604800, 7776000] }` | Per-chat TTL. Socket `message.expired`. | 097 + sweeper |
| 11 | `MODULA_MESSAGING_CHAT_FOLDERS_ENABLED` | `chatFolders: { enabled, maxFolders, maxChatsPerFolder }` | Folder CRUD and assignment. Socket `messaging.folders.updated`. | 097 |
| 12 | `MODULA_MESSAGING_CHAT_PINS_ENABLED` | `chatPins: { enabled, max }` | Pin a chat in the inbox (`POST /v1/conversations/:id/pin`). | 097 |
| 13 | `MODULA_MESSAGING_NOTIFICATION_LEVELS_ENABLED` | `notificationLevels: { enabled, levels: [...] }` | Per-chat notification level (`POST /v1/conversations/:id/notifications`). | 097 |
| 14 | `MODULA_MESSAGING_QUICK_REPLIES_ENABLED` | `quickReplies: { enabled, max }` | Quick-reply list. Socket `messaging.quick-replies.updated`. See minor mismatch: app may `PATCH` the collection. | 097 |
| 15 | `MODULA_MESSAGING_FORWARDING_ENABLED` | `forwarding: { enabled, maxTargets, kinds: ["text"] }` | Forward a message to other chats. | 097 |
| 16 | `MODULA_MESSAGING_CHAT_THEMES_ENABLED` | `chatThemes: { enabled, themes: [...] }` | `POST /v1/conversations/:id/theme`. | 097 |
| 17 | `MODULA_MESSAGING_INMAIL_FOLDERS_ENABLED` | `inMailFolders: { enabled, maxFolders, maxDepth, systemFolders, categories, trashRetentionDays }` | `/v1/in-mail/folders`. The iOS In-Mail client is **not fully wired** yet — enabling the flag is safe but may not change iOS UI until a later client. | Migration **106** |

### Calls — migrations **090** `090_calls_v1` + **101** `101_group_calls_and_call_ids`

| # | Env var | Capability | What it lights up | Dependencies |
|---|---|---|---|---|
| 18 | `MODULA_CALLS_ENABLED` | `calls.enabled` (and `audio` / `video` follow this flag on `main`) | Phone tab (Favourites / Recents / Contacts / Keypad), in-chat call buttons, CallKit, signalling socket, `GET /v1/me/calls`. `voipPush` is true only when `MODULA_CALLS_VOIP_TOKEN_KEY` is configured. The app offers call UI only when `enabled && (audio \|\| video) && signallingProtocolVersion == 1 && maxParticipants >= 2`. | 090 + 101; `MODULA_CALLS_STUN_URLS`, `MODULA_CALLS_TURN_URLS`, `MODULA_CALLS_TURN_SECRET`, `MODULA_CALLS_TICKET_PEPPER`; coturn; nginx WS location. Without these, routes return `503 CAPABILITY_UNAVAILABLE`. Then fix the [call-ID contract](#mismatch-2-modula-call-ids) before relying on keypad dial-by-ID. |

### Related flags (not in the 18, but relevant)

| Env var | Effect |
|---|---|
| `MODULA_MESSAGING_MEDIA_ENABLED` | Server may advertise `photoVideo: true`. The **iOS client currently forces `photoVideo = false`** even if the server says on. Native photo/video in chats stays off by product choice. |
| `MODULA_GUBIC_PLAY_ENABLED` | GUBIC play. The app also probes `GET /v1/gubic/capabilities` and fails closed. |
| `MODULA_PREMIUM_ENTITLEMENTS_ENABLED` | Premium entitlements / Apple transactions. |
| `MODULA_APPLE_AUTH_ENABLED` | Sign in with Apple. |

---

## 3. Capability probes (full shapes)

The app starts from conservative hard-coded “production” defaults, then **merges** these probes. Missing routes or malformed bodies leave the extra features off.

### `GET /v1/messaging/capabilities`

- **Status:** Exists (deployed-unknown); additive flags default off.
- **Auth:** bearer, `social:read`.
- **The client requires `version >= 3`** before it trusts v3+ keys (groups, voice notes, socket path, calls, mark-unread, live comments, features 4). Backend `main` returns `version: 3`.

```json
{
  "version": 3,
  "groups": true,
  "maxGroupMembers": 256,
  "mentions": true,
  "voiceNotes": true,
  "voiceNoteMaxMs": 60000,
  "voiceNoteMimeTypes": ["audio/mp4", "audio/mpeg", "audio/wav"],
  "photoVideo": false,
  "maxAttachmentsPerMessage": 4,
  "reactionDetails": true,
  "groupReadReceipts": true,
  "historySearch": true,
  "presence": true,
  "presenceOnlineWindowMs": 45000,
  "realtime": {
    "socketPath": "/v1/messaging/socket",
    "heartbeatMs": 25000,
    "singleInstance": true
  },
  "privacyControls": ["readReceipts", "typingIndicators", "presenceVisibility", "notificationPreview"],
  "idempotentSend": true,
  "notificationActions": ["reply", "markRead"],
  "calls": {
    "enabled": false,
    "audio": false,
    "video": false,
    "voipPush": false,
    "maxParticipants": 2,
    "groupCalls": false,
    "callIDs": { "enabled": false, "codeLength": 8, "codeFormat": "XXXX XXXX" },
    "ringTimeoutMs": 30000,
    "negotiationTimeoutMs": 20000,
    "reconnectGraceMs": 30000,
    "signallingProtocolVersion": 1,
    "singleInstance": true
  },
  "markUnread": false,
  "liveComments": { "enabled": false },
  "pinnedMessages": { "enabled": false },
  "savedMessages": { "enabled": false },
  "editHistory": { "enabled": false },
  "scheduledMessages": { "enabled": false },
  "disappearingMessages": { "enabled": false },
  "chatFolders": { "enabled": false },
  "inMailFolders": { "enabled": false },
  "chatPins": { "enabled": false },
  "notificationLevels": { "enabled": false },
  "quickReplies": { "enabled": false },
  "forwarding": { "enabled": false },
  "chatThemes": { "enabled": false }
}
```

When a flag is on, replace the off block with the enabled shape, for example:

```json
{
  "liveComments": {
    "enabled": true,
    "subscribeFrame": "post.subscribe",
    "unsubscribeFrame": "post.unsubscribe",
    "maxPostsPerSocket": 8
  },
  "pinnedMessages": { "enabled": true, "max": 20, "groupAdminsOnly": true },
  "scheduledMessages": { "enabled": true, "minLeadSeconds": 10, "maxLeadDays": 365, "maxPending": 50 },
  "disappearingMessages": { "enabled": true, "ttlOptionsSeconds": [3600, 86400, 604800, 7776000] },
  "chatFolders": { "enabled": true, "maxFolders": 20, "maxChatsPerFolder": 200 },
  "forwarding": { "enabled": true, "maxTargets": 5, "kinds": ["text"] },
  "chatThemes": { "enabled": true, "themes": ["default", "midnight", "sunrise"] }
}
```

Exact numeric caps should match the server constants already in `register-messaging-features-routes.ts`. **Mismatch:** the app decodes custom call IDs as `calls.callIds` (see below). Recommended: emit **both** `callIds` and `callIDs` during a transition.

### `GET /v1/stories/capabilities`

- **Status:** Exists (deployed-unknown); viewers/reactions/highlights/archive default off.
- **Auth:** same as the stories feed (authenticated feed config).
- The client keeps the known-live base (`list`, `create`, `reply`) and, only if `version >= 2`, merges:

```json
{
  "version": 2,
  "viewers": false,
  "reactions": { "enabled": false },
  "highlights": { "enabled": false },
  "archive": false
}
```

Enabled examples:

```json
{
  "version": 2,
  "viewers": true,
  "reactions": { "enabled": true, "kind": "emoji", "singleEmoji": true },
  "highlights": { "enabled": true, "maxPerProfile": 20, "maxItems": 100, "titleMaxLength": 40 },
  "archive": true
}
```

The app reads `highlights.titleMaxLength` (default 40) and `highlights.maxItems` (default 100). It does not currently require `maxPerProfile`, but the server should keep advertising it.

### `GET /v1/gubic/capabilities`

- **Status:** Exists (deployed-unknown).
- **Auth:** bearer.
- Fails closed. The app will not offer play / library / lobbies unless this probe says they are enabled (and `MODULA_GUBIC_PLAY_ENABLED` is on). Exact field list is in `GubicCapabilities` (`ios/Modula/Features/GUBIC/GubicModels.swift`) — treat an absent `enabled` as off.

### `GET /v1/browser-extensions/capabilities`

- **Status:** Contract mismatch (missing on this path). See [Mismatch 1](#mismatch-1-browser-extensions).

---

## 4. Contract mismatches — recommended resolutions

### Mismatch 1. Browser extensions — `/v1/browser-extensions` vs `/v1/extensions`

**Priority:** P0. **Recommended resolution: server aliases** that satisfy the already-shipped iOS probe. Do not wait for an app change; the host fails closed on a 404.

| App today | Backend `main` today |
|---|---|
| `GET /v1/browser-extensions/capabilities` → `{ enabled, schemaVersion }` | no route (only `GET /v1/extensions/:id/capabilities`) |
| `GET /v1/browser-extensions` → catalogue | `GET /v1/extensions`, `GET /v1/extensions/catalogue` |
| Install is local `UserDefaults` | `POST/DELETE /v1/extensions/:id/install`, `POST …/enable`, `POST …/disable` |

**Proposed server contract (additive aliases, no need to rename existing `/v1/extensions` routes):**

```http
GET /v1/browser-extensions/capabilities
Authorization: Bearer …
```

```json
{ "enabled": true, "schemaVersion": 1 }
```

Rules: `schemaVersion` must be `<= 1` or the current app ignores the catalogue. If extensions are not ready, return `{ "enabled": false, "schemaVersion": 1 }` (200), not 404.

```http
GET /v1/browser-extensions
Authorization: Bearer …
```

```json
{
  "items": [
    {
      "id": "modula.extensions.https-everywhere-example",
      "name": "Example",
      "version": "1.0.0",
      "schemaVersion": 1,
      "declarativeNetRequest": [ ],
      "hostPermissions": ["https://*/*"],
      "trusted": true
    }
  ]
}
```

A top-level array is also accepted. The app filters with `isTrusted` and compiles WebKit content rules. It does **not** yet call install/enable on the server (state is on-device). A later client can adopt `POST /v1/extensions/:id/install`; not required to light up the v1 host.

v1 is declarative-only (no arbitrary JS), never injected on login or payment pages — already a client rule.

### Mismatch 2. Modula call IDs

**Priority:** P0 once calls are on. **Recommended resolution: implement the app’s contract on the server** (user-chosen IDs + `callIds` advertisement), and keep `POST /v1/calls/ids` as an optional “suggest / mint one for me” helper. The Phone keypad and Settings row are already built around choosing and looking up an ID.

| | App today | Backend `main` today |
|---|---|---|
| Advertise | `calls.callIds.enabled`, `minLength` (default 4), `maxLength` (default 10) | `calls.callIDs.enabled`, `codeLength` (8), `codeFormat`: `"XXXX XXXX"` |
| Read mine | `GET /v1/calls/ids/me` → `{ "callId": "4821" \| null }` | Same path. **Exists.** |
| Claim | `PUT /v1/calls/ids/me` `{ "callId": "4821" }` + `Idempotency-Key` | **No PUT.** `POST /v1/calls/ids` with **empty body** **mints** an 8-digit id (201 new / 200 replay). |
| Release | not used yet | `DELETE /v1/calls/ids/me` → `{ "revoked": true }` |
| Lookup | `GET /v1/calls/ids/{callId}` → `{ callId, owner, conversationId }` | `GET /v1/calls/ids/:code` with pattern `^[0-9]{4}[ -]?[0-9]{4}$` |
| Dial | After lookup, start a 1:1 call on the existing conversation | `POST /v1/calls/ids/:code/calls` (only in an existing accepted DM; never creates one) |

**Proposed advertisement (emit both keys):**

```json
"calls": {
  "enabled": true,
  "audio": true,
  "video": true,
  "voipPush": true,
  "maxParticipants": 2,
  "signallingProtocolVersion": 1,
  "callIds": { "enabled": true, "minLength": 4, "maxLength": 10 },
  "callIDs": { "enabled": true, "codeLength": 8, "codeFormat": "XXXX XXXX", "minLength": 4, "maxLength": 10 }
}
```

**Proposed claim (what the app already sends):**

```http
PUT /v1/calls/ids/me
Authorization: Bearer …
Idempotency-Key: <16-128 chars>
{ "callId": "4821" }
```

```json
{ "callId": "4821" }
```

Rules to implement:

- Digits only, length in `minLength..maxLength`. Unique.
- Reserve short/vanity and emergency-like values (repeating, 112/911/999-like) → `422`/`400 VALIDATION_FAILED`.
- Taken → `409 CONFLICT`. Claim rate-limit (recommend ≤ 5/day) → `429 RATE_LIMITED`.
- Lookup respects blocks and privacy: blocked/hidden → `404 NOT_FOUND` (no enumeration signal).
- Return `owner: { id, handle, displayName, avatarUrl }` and `conversationId` of the existing 1:1 chat if any (null if none — the app opens a chat first). Do not create a DM from lookup.
- Changing an ID should free the old one only after a cooldown (recommend 30 days) so a recently shared ID cannot be hijacked.
- Keep `POST /v1/calls/ids` (empty body) as mint-if-unset, and `POST /v1/calls/ids/:code/calls` for server-side dial; the current app will not call them until a later client.

Table already on `main` (migration 101): `greenfield_call_ids`. Extend it with `released_at` / cooldown if not already present (verify before altering). **Uncertain:** exact columns beyond `CREATE TABLE greenfield_call_ids` — read the migration before writing a follow-up.

### Mismatch 3. Minor method / path differences (P2 unless a screen already hits them)

| App | Backend `main` | Recommended |
|---|---|---|
| `PATCH /v1/messaging/quick-replies` | `GET` + `POST` on the collection; `DELETE /v1/messaging/quick-replies/:id` | Accept `PATCH` as a full replace of the list, *or* confirm the app only uses GET/POST/DELETE at runtime and ignore. **Uncertain** which verb the UI actually sends for edits. |
| `POST` / `PUT /v1/me/drafts/:id` | `GET` / `PATCH` / `DELETE`; publish is `POST /v1/me/drafts/:id/publish` | Accept PUT as an alias of PATCH, or no-op if unused. The app also uses PATCH/GET. |
| `GET /v1/profiles/me` | No GET; `PATCH /v1/profiles/me` exists. Primary read is `GET /v1/accounts/me` and `GET /v1/profiles/:handle` | Low risk. Optional alias. |
| `PATCH /v1/stories/:id` | `GET /v1/stories/:id` only | If the editor posts privacy changes here, add PATCH or the edit 404s. **Uncertain** whether the production editor uses this verb. |
| `GET /v1/health` | `GET /v1/health/live`, `/v1/health/ready` | Settings uses `GET /v1/status` (exists). Optional alias. |
| `GET /v1/conversations/modula-route-probe/typing` | not a resource | Client probe only. A 404 is fine. |
| `POST /v1/error` | not a server route | Client decode helper path. Ignore. |
| Story archive `limit=60` | `MAX_PAGE_LIMIT = 50` | Raise the cap for that route or clamp and still return a cursor. P2. |

`POST/DELETE /v1/posts/:id/like\|save\|repost` **do exist** on `main` (registered from a table in `register-routes.ts`). `PUT` and `DELETE /v1/comments/:id/pin` exist.

---

## 5. Missing APIs

These are the only two **visible** shelves that have no server contract at all. Both should fail closed (stay hidden) until advertised.

Capability advertisement can live on the public profile object and, for the owner, on `GET /v1/accounts/me` or a small `GET /v1/profiles/me/capabilities`. The app today hard-codes `repliesAvailable: false` and `publicLikesAvailable: false` in `ProfileShelfTab.visible` (round 4). A later iOS change will read the flags; until that ships, implementing the routes is still the right server work (the tabs stay hidden, then a small client change turns them on).

### 5.1 Profile Replies — Missing (P0)

**Why it’s hidden:** a profile’s post list has no reliable parent/reply field in the client, so the shelf cannot be filled. Empty-state copy on main: “Replies by this profile will show here.”

**Proposed advertisement** (on `GET /v1/profiles/:handle`):

```json
{
  "id": "…",
  "handle": "ada",
  "replies": { "enabled": true, "count": 12 }
}
```

Omit `replies` or send `enabled: false` when the profile has replies disabled or the viewer may not see them.

**Proposed list:**

```http
GET /v1/profiles/:handle/replies?limit=30&cursor=
Authorization: Bearer …
```

```json
{
  "items": [ { "/* same SocialPostDto as the profile posts feed, plus: */": true,
    "parentPostId": "uuid",
    "rootPostId": "uuid",
    "parentPreview": { "id": "uuid", "text": "…", "author": { "id": "", "handle": "", "displayName": "", "avatarUrl": "" } }
  } ],
  "nextCursor": null,
  "hasMore": false
}
```

Rules: only public (or follower-visible) replies the viewer is allowed to see; respect blocks and mutes; newest first; do not leak parent posts the viewer cannot open (return a redacted `parentPreview` or skip the row). Own-profile and other-profile share the route.

**Proposed migration sketch** (new, not on `main`; number after whatever is tip at implement time — do not reuse 113+ if open PRs already claim them):

```sql
-- Replies are posts with a parent. If greenfield_posts already has parent_post_id,
-- add an index and skip the column. Verify before applying.
ALTER TABLE greenfield_posts
  ADD COLUMN IF NOT EXISTS parent_post_id TEXT REFERENCES greenfield_posts(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS greenfield_posts_author_replies_idx
  ON greenfield_posts (author_actor_id, created_at DESC)
  WHERE parent_post_id IS NOT NULL AND deleted_at IS NULL;
```

**Uncertain:** whether `greenfield_posts` already has a parent column (comment threads do). Inspect the live schema before writing the migration. If replies are stored only as comments, the list can be a projection of the author’s comments that start or belong to a thread, returned in the post-card shape the profile shelf already renders.

Errors: `404 NOT_FOUND` for an unknown or blocked handle; `401 UNAUTHENTICATED`; `400 VALIDATION_FAILED` for a bad cursor.

### 5.2 Profile public Likes — Missing (P0)

**Why it’s hidden:** likes are not a public listing. Copy: “Posts this profile likes will show here once Modula supports public likes.”

Likes must default **private**. A people-who-liked-this-post list is a separate, privacy-sensitive feature (`ReactionBackendCapabilities.reactionsListHTTP` is false); it does **not** unblock this tab.

**Proposed privacy flag** (owner only):

```http
PATCH /v1/accounts/me/privacy
Authorization: Bearer …
{ "publicLikes": true }
```

```json
{ "publicLikes": true }
```

Alternatively a field on the existing `PATCH /v1/accounts/me` / privacy object. Default `false`.

**Proposed advertisement** on the public profile, only when the owner opted in and the viewer is allowed to see them:

```json
{ "likes": { "enabled": true, "public": true, "count": 40 } }
```

If the owner has not opted in, omit `likes` or send `{ "enabled": false, "public": false }`. Never announce a count when public is false.

**Proposed list:**

```http
GET /v1/profiles/:handle/likes?limit=30&cursor=
Authorization: Bearer …
```

```json
{
  "items": [ { "/* SocialPostDto */": true, "likedAt": "2026-11-29T18:01:00.000Z" } ],
  "nextCursor": null,
  "hasMore": false
}
```

Rules: newest-first; skip posts the viewer cannot see (private, blocked, deleted); `404` when the handle exists but likes are not public (same as unknown — no enumeration). Rate-limit listing.

**Proposed migration sketch:**

```sql
ALTER TABLE accounts
  ADD COLUMN public_likes BOOLEAN NOT NULL DEFAULT FALSE;

-- If post likes already live in a table (e.g. post_reactions / post_saves-like):
CREATE INDEX IF NOT EXISTS greenfield_post_likes_actor_public_idx
  ON greenfield_post_reactions (actor_id, created_at DESC)
  WHERE type = 'like';
```

**Uncertain:** exact like-store table name (`post_reactions` vs a dedicated likes table). Reuse the existing like write path (`POST /v1/posts/:id/like`); do not create a second source of truth.

Errors: `404 NOT_FOUND`; `401`; `400 VALIDATION_FAILED`; `403 FORBIDDEN` only for write of the privacy flag by a non-owner (the list should 404, not 403, when private).

---


## 6. Shared JSON types

The app’s decoders are resilient (many snake_case aliases). Servers should emit the camelCase forms below.

### Actor / person (messages, calls, receipts, story viewers)

```json
{
  "id": "actor-or-account-id",
  "handle": "ada",
  "displayName": "Ada",
  "avatarUrl": "https://api.modula.digital/v1/attachments/…/content"
}
```

Aliases accepted: `accountId`, `avatarUri`.

### Cursor page

```json
{ "items": [ ], "nextCursor": "opaque-or-null", "hasMore": false }
```

### Attachment (`AttachmentDto`)

```json
{
  "id": "uuid",
  "kind": "image | video | audio | pdf | document",
  "mimeType": "image/jpeg",
  "filename": "photo.jpg",
  "byteSize": 12345,
  "checksum": "sha256-hex-optional",
  "status": "created | uploading | uploaded | processing | ready | failed | expired | rejected",
  "width": 1920,
  "height": 1080,
  "duration": 12.5,
  "pageCount": 3,
  "originalURL": "https://api.modula.digital/v1/attachments/{id}/content",
  "previewURL": "https://…/v1/attachments/{id}/preview",
  "thumbnailURL": "https://…/v1/attachments/{id}/thumbnail"
}
```

`previewURL` / `thumbnailURL` should be omitted until those objects exist. Today the columns exist but are always null and **the preview/thumbnail routes are not registered** — see [Media](#12-media).

### Social post card (`SocialPostDto` as the app decodes it)

```json
{
  "id": "uuid",
  "author": {
    "id": "…", "handle": "ada", "displayName": "Ada",
    "avatarUrl": "…", "verified": false
  },
  "createdAt": "2026-11-29T18:00:00.000Z",
  "editedAt": null,
  "feed": "following | forYou | modules",
  "kind": "text | media | link | module",
  "audience": "public | followers | private",
  "text": "Hello",
  "liked": false,
  "saved": false,
  "reposted": false,
  "viewerReaction": "like | love | laugh | fire | celebrate | insightful | support | curious | null",
  "likeCount": 0,
  "replyCount": 0,
  "repostCount": 0,
  "quoteCount": 0,
  "reactionCount": 0,
  "reactionSummary": { "byType": { "like": 3, "fire": 1 }, "total": 4 },
  "content": [
    {
      "id": "…", "type": "image", "order": 0, "caption": "alt",
      "attachment": { "/* AttachmentDto */": true }
    }
  ],
  "media": [ { "id": "…", "kind": "image", "url": "…", "altText": "…", "aspectRatio": 1.77 } ],
  "link": { "domain": "example.com", "title": "…", "description": "…", "image": "…" },
  "location": { "label": "London", "latitude": 51.5, "longitude": -0.1 },
  "pinned": false
}
```

The app also accepts `like_count`, `created_at`, `viewer_reaction`, `avatarUri`, etc. Prefer the camelCase DTO.

### Message

```json
{
  "id": "message-id",
  "conversationId": "…",
  "sender": { "/* Actor */": true },
  "senderId": "…",
  "body": "text",
  "text": "alias of body",
  "kind": "text | voice | system | …",
  "sentAt": "…",
  "isOwn": false,
  "delivery": "sent | delivered | read",
  "editedAt": null,
  "deleted": false,
  "replyTo": { "messageId": "…", "body": "…", "senderName": "Ada" },
  "reactions": [ { "emoji": "🔥", "count": 2, "mine": true } ],
  "attachments": [ { "/* AttachmentDto + durationMs, waveform */": true } ],
  "mentions": [ { "handle": "ada", "actorId": "…" } ],
  "clientMessageId": "idempotency-or-client-id",
  "forwardedFrom": null,
  "expiresAt": null
}
```

### Conversation (inbox row)

```json
{
  "id": "…",
  "kind": "direct | group",
  "participants": [ { "/* Actor */": true } ],
  "lastMessage": { "/* Message preview */": true },
  "updatedAt": "…",
  "unreadCount": 0,
  "markedUnread": false,
  "muted": false,
  "archived": false,
  "pinnedAt": null,
  "title": "Group title",
  "notificationLevel": "all | mentions | none",
  "disappearingTtlSeconds": null,
  "theme": "default"
}
```

### Profile (`ModulaProfile`)

```json
{
  "id": "…",
  "handle": "ada",
  "displayName": "Ada",
  "kind": "person",
  "avatarUrl": "…",
  "coverUrl": "…",
  "coverColour": "#112233",
  "coverFocalPoint": { "x": 0.5, "y": 0.4 },
  "bio": "…",
  "headline": "…",
  "pronouns": "she/her",
  "location": { "label": "London", "visibility": "public" },
  "website": { "id": "…", "label": "ada.dev", "url": "https://ada.dev", "domain": "ada.dev", "visibility": "public" },
  "languages": ["en"],
  "followerCount": 0,
  "followingCount": 0,
  "moduleCount": 0,
  "postCount": 0,
  "joinedAt": "…",
  "isFollowing": false,
  "followsViewer": false,
  "visibility": "public",
  "version": 1,
  "featuredModuleIds": [],
  "links": [ ],
  "identityClaims": [ { "kind": "verified", "label": "Verified", "verified": true } ],
  "focusStatus": { "id": "focus", "label": "Available", "message": null },
  "presentation": { }
}
```

A wrapper `{ "profile": { … } }` is accepted. Aliases: `avatarUri`, `coverUri`, `follower_count`, `name` (for displayName).

### Session tokens

```json
{
  "accessToken": "…",
  "refreshToken": "…",
  "sessionId": "…",
  "accessExpiresAt": "2026-11-29T22:15:00.000Z",
  "refreshExpiresAt": "2026-12-29T22:00:00.000Z"
}
```

### Account (`GreenfieldAccount`)

```json
{
  "accountId": "…",
  "primaryHandle": "ada",
  "status": "active",
  "email": "ada@example.com",
  "displayName": "Ada"
}
```

---

## 7. HTTP inventory (every route the app calls)

Auth is bearer unless marked **public**. Status is relative to backend `main` `59e53599`. “Flag-off” means the route exists but the capability is false until the env flag is set.

### 7.1 Auth, sessions, account

| Method | Path | Auth | Status | Pri | Request | Response (`data`) |
|---|---|---|---|---|---|---|
| POST | `/v1/sessions` | public | Exists | P0 | `{ email, password }` | `SessionTokens`. Errors: `INVALID_CREDENTIALS`, `EMAIL_VERIFICATION_REQUIRED`, `ACCOUNT_SUSPENDED`, `RATE_LIMITED`. |
| POST | `/v1/sessions/refresh` | public (refresh token in body) | Exists | P0 | `{ refreshToken }` | `SessionTokens`. `UNAUTHENTICATED` / `SESSION_EXPIRED` if the refresh is dead. |
| DELETE | `/v1/sessions/current` | bearer | Exists | P0 | — | empty / ok. |
| GET | `/v1/accounts/me/sessions` | bearer | Exists | P1 | — | `{ items: [ { id, createdAt, lastSeenAt, userAgent, current? } ] }` **Uncertain:** exact session-row fields; the security UI lists devices. |
| DELETE | `/v1/accounts/me/sessions` | bearer + step-up | Exists | P1 | — | Signs out other sessions. |
| GET | `/v1/accounts/me` | bearer | Exists | P0 | — | `GreenfieldAccount` (may include more profile/privacy fields). |
| POST | `/v1/accounts/register` | public | Exists | P0 | `{ email, password, handle? }` | Pending signup / tokens depending on verification policy. |
| POST | `/v1/accounts/verify-email` | public | Exists | P0 | `{ token }` | ok / tokens. |
| POST | `/v1/accounts/resend-verification` | public | Exists | P0 | `{ email }` | ok (no enumeration). |
| POST | `/v1/accounts/forgot-password` | public | Exists | P0 | `{ email }` | `{ accepted: true }` style; no enumeration. |
| POST | `/v1/accounts/reset-password` | public | Exists | P0 | `{ token, password }` | ok. |
| POST | `/v1/auth/step-up/password` | bearer | Exists | P0 | `{ password }` | ok; original request is then retried. |
| POST | `/v1/auth/step-up/totp` | bearer | Exists | P0 | `{ code }` | ok. |
| POST | `/v1/auth/totp/enroll` | bearer | Exists | P1 | — | `{ secret, otpauthUrl, qr? }` **Uncertain:** exact enroll fields. |
| POST | `/v1/auth/totp/verify` | bearer | Exists | P1 | `{ code }` | enables TOTP. |
| POST | `/v1/auth/totp/disable` | bearer + step-up | Exists | P1 | `{ code? }` | ok. |
| GET | `/v1/auth/passkeys` | bearer | Exists | P1 | — | `{ items: [ { id, name, createdAt, lastUsedAt } ] }` |
| POST | `/v1/auth/passkeys/registration/options` | bearer | Exists | P1 | WebAuthn options request | WebAuthn publicKey options. |
| POST | `/v1/auth/passkeys/registration/verify` | bearer | Exists | P1 | WebAuthn credential | `{ passkey }` |
| DELETE | `/v1/auth/passkeys/:id` | bearer + step-up | Exists | P1 | — | ok. |
| GET | `/v1/auth/recovery-codes` | bearer | Exists | P1 | — | `{ remaining: n }` (not the codes). |
| POST | `/v1/auth/recovery-codes/regenerate` | bearer + step-up | Exists | P1 | — | `{ codes: ["…"] }` once. |
| GET | `/v1/auth/apple/status` | bearer | Exists | P1 | — | `{ linked: bool, … }` |
| POST | `/v1/auth/apple/link/options` | bearer | Exists | P1 | — | Apple link options. |
| POST | `/v1/auth/apple/link` | bearer | Exists | P1 | Apple credential | `{ linked: true }` |
| GET / PATCH | `/v1/accounts/me/app-preferences` | bearer | Exists | P1 | PATCH: preference object | same object. |
| GET / PATCH | `/v1/accounts/me/notification-preferences` | bearer | Exists | P1 | category map | same. |
| POST | `/v1/accounts/me/handle` | bearer + step-up | Exists | P1 | `{ handle }` | updated account. `409 CONFLICT` if taken. |
| GET | `/v1/accounts/handles/:handle/availability` | bearer | Exists | P1 | — | `{ available: bool }` |
| GET | `/v1/account/deletion-requests/current` | bearer | Exists | P1 | — | current request or empty. |
| POST | `/v1/account/deletion-requests` | bearer + step-up | Exists | P1 | `{ reason? }` | `{ request }` |
| POST | `/v1/account/data-exports` | bearer + step-up | Exists | P1 | — | `{ requestId, status }`. Open **PR #242** is a second export module; do not assume it replaces this. |
| GET | `/v1/account/data-requests/:id/artifacts` | bearer | Exists | P1 | — | `{ items: [ { id, url, expiresAt } ] }` |
| POST | `/v1/account/data-requests/:id/advance` | bearer | Exists | P2 | — | `{ status }` (test/admin advance). |
| POST | `/v1/account/data-requests/:id/cancel` | bearer | Exists | P1 | — | `{ cancelled: true }` |

Backend also has `POST /v1/sessions/apple`, `/passkey`, `/email-code`, `/recovery-code` — the app may use some of these via Settings auth flows. Treat them as **Exists** if referenced from `SettingsAuthFlows.swift`. Sign-in with Apple and passkey login options live under `/v1/sessions/apple/options` and `/v1/sessions/passkey/options`.

### 7.2 Profiles, graph, activity, discovery

| Method | Path | Status | Pri | Request / response |
|---|---|---|---|---|
| GET | `/v1/profiles/:idOrHandle` | Exists | P0 | Profile object (see shared type). |
| PATCH | `/v1/profiles/me` | Exists | P1 | Partial profile fields. Response: profile. |
| POST / DELETE | `/v1/profiles/me/:mediaKind` | Exists | P1 | Body `{ attachmentId }` for avatar/cover (`mediaKind` is `cover` or `avatar`). See `register-routes.ts` around updateMedia. |
| POST / DELETE | `/v1/profiles/:id/follow` | Exists | P0 | — / `{ isFollowing, followerCount? }` |
| POST / DELETE | `/v1/profiles/:id/block` | Exists | P1 | — |
| POST / DELETE | `/v1/profiles/:id/mute` | Exists | P1 | — |
| GET | `/v1/profiles/:handle/highlights` | Flag-off (highlights) | P1 | Highlight list. |
| GET | `/v1/profiles/:handle/posts` | Exists | P0 | Cursor page of posts (`limit=8` used on Discover). |
| GET | `/v1/profiles/:handle/replies` | **Missing** | P0 | [§5.1](#51-profile-replies--missing-p0) |
| GET | `/v1/profiles/:handle/likes` | **Missing** | P0 | [§5.2](#52-profile-public-likes--missing-p0) |
| POST | `/v1/follow-requests/:id/accept` | Exists | P1 | — |
| POST | `/v1/follow-requests/:id/reject` | Exists | P1 | — |
| GET | `/v1/activity` | Exists | P1 | Cursor page of activity events. |
| GET | `/v1/notifications` | Exists | P1 | Cursor page. |
| POST | `/v1/notifications/:id/read` | Exists | P1 | — |
| POST | `/v1/notifications/read-all` | Exists | P1 | — |
| GET | `/v1/feed/home?mode=&limit=&cursor=` | Exists | P0 | `mode` is `following` / `forYou` / `modules` (`FeedMode`). Page of posts + optional `rankingVersion`. |
| GET | `/v1/discover` | Exists | P0 | Discover payload (posts, people, modules). Round 4 uses cursors for infinite scroll. |
| GET | `/v1/search?q=&cursor=` | Exists | P0 | Mixed results. The app highlights matches client-side (diacritic-insensitive). |
| GET | `/v1/hashtags/suggest?q=` | Exists | P0 | `{ items: [ { tag, count? } ] }` |
| GET | `/v1/link-previews?url=` | Exists | P1 | `{ title, description, image, domain }` |
| GET | `/v1/link-safety?url=` | Exists | P1 | `{ safe / verdict, … }` **Uncertain:** exact field names. |
| POST | `/v1/reports` | Exists | P1 | `{ targetType, targetId, reason, details? }` |
| GET | `/v1/reports/me` | Exists | P2 | The user’s submitted reports. |

### 7.3 Posts, comments, reactions

| Method | Path | Status | Pri | Request / response |
|---|---|---|---|---|
| POST | `/v1/posts` | Exists | P0 | See publish body below. Response `{ post: SocialPostDto }` or the post at the root. |
| GET | `/v1/posts/:id` | Exists | P0 | `{ post }` or post at root. |
| PATCH | `/v1/posts/:id` | Exists | P1 | `{ expectedVersion, text }` (`UpdatePostInput`). Client flag `editOwnPost` still defaults false. |
| DELETE | `/v1/posts/:id` | Exists | P1 | Client flag `deleteOwnPost` still defaults false. |
| POST / DELETE | `/v1/posts/:id/like` | Exists | P0 | Like toggle. Response includes updated counts (`liked`, `likeCount`, `viewerReaction`, `reactionCount`). |
| POST / DELETE | `/v1/posts/:id/save` | Exists | P0 | Save toggle. |
| POST / DELETE | `/v1/posts/:id/repost` | Exists | P0 | Repost toggle. |
| POST | `/v1/posts/:id/share` | Exists | P2 | Share receipt. Client `shareReceipt` defaults false. |
| PUT | `/v1/posts/:id/reaction` | Exists | P1 | `{ type: "fire" }` or similar. Client `multiReactionHTTP` is false — writes may still be like-only until verified. |
| GET | `/v1/posts/:id/reactions` | Exists | P1 | Breakdown: `{ viewerReaction, total, byType: { like: n, … } }`. **No identities.** |
| GET | `/v1/posts/:id/comments?limit=&cursor=` | Exists | P0 | Page of comments. |
| POST | `/v1/posts/:id/comments` | Exists | P0 | `{ text, parentId?, media? }` |
| GET | `/v1/comments/:id/replies` | Exists | P0 | Page of replies. |
| DELETE | `/v1/comments/:id` | Exists | P0 | Own comment. |
| PUT / DELETE | `/v1/comments/:id/pin` | Exists | P2 | Pin/unpin (author/mod). |
| PUT | `/v1/comments/:id/poll/vote` | Exists | P2 | `{ optionIndex: n }` or clear (`null`). |

**Publish body the app sends** (`CreationPayloadEncoder.postBody`):

```json
{
  "text": "Hello",
  "audience": "public | followers | private",
  "idempotencyKey": "uuid",
  "content": [
    { "type": "image | video | audio | pdf | document", "attachmentId": "uuid", "caption": "optional, max 500, omit if empty" }
  ]
}
```

Do **not** send `caption: null` — the server rejects it with `VALIDATION_FAILED` (“Invalid attachment caption”).

Legacy `media: [{ kind: "image", base64, width, height, mimeType, altText }]` still exists on the server (Founder Alpha: **one image**, jpeg/png/webp, capped by `MODULA_MEDIA_UPLOAD_MAX_BYTES`, default **2 MiB**) and is served from `/v1/media/:fileName`. The current app does **not** use this path; it uploads via `/v1/attachments/uploads` first. Prefer the `content` + `attachmentId` path. **Uncertain:** how many `content` items `POST /v1/posts` actually accepts today (client `maxMediaCount = 10`). If the server still caps at 1, carousel/video publishing will fail — **verify and raise the cap** (P0 if that is the case).

### 7.4 Stories

Base rail / create / reply / delete-own: **Exists**. Viewers, reactions, highlights, archive: **flag-off**.

| Method | Path | Flag | Request / response |
|---|---|---|---|
| GET | `/v1/stories/capabilities` | — | [§3](#get-v1storiescapabilities) |
| GET | `/v1/stories/rail` | list | `{ items: [ StoryGroup ] }` (or `groups`). Each group: `groupId`/`id`, `author`, `ringState`, `itemCount`, `isOwner`, items with `itemId`, `mediaUrl`/`url`, `mediaKind`, `createdAt`, `expiresAt`, `caption`, `viewed`, `viewerCount`, `viewerReaction`. |
| POST | `/v1/stories` | create | `{ attachmentId, caption?, background? }` (confirm exact body in `register-phase7f-stories-routes.ts`). |
| GET | `/v1/stories/:id` | — | One group. |
| POST | `/v1/stories/:id/replies` | reply (on by default) | `{ text }` — delivers into the author’s DM. |
| POST | `/v1/stories/items/:id/viewed` | — | marks viewed. |
| DELETE | `/v1/stories/items/:id` | delete own | — |
| GET | `/v1/stories/items/:id/viewers?limit=50&cursor=` | viewers | Page of `{ actorId / author, viewedAt, reaction? }`. |
| PUT | `/v1/stories/items/:id/reaction` | reactions | `{ "emoji": "🔥" }` → `{ itemId, emoji, changed, reactedAt }`. |
| DELETE | `/v1/stories/items/:id/reaction` | reactions | `{ itemId, removed }`. |
| GET | `/v1/stories/items/:id/reactions` | reactions | `{ items / summary }`. |
| GET / POST | `/v1/stories/highlights` | highlights | POST `{ title, itemIds, coverItemId? }`. Title max from capability. |
| GET / PATCH / DELETE | `/v1/stories/highlights/:id` | highlights | PATCH title / items / cover. |
| GET | `/v1/stories/archive?limit=60&cursor=` | archive (= highlights flag) | Page of expired own items. See limit mismatch (50 vs 60). |

Socket: `story.reaction` `{ itemId, groupId, actorId, emoji, at }`.

### 7.5 Messaging (HTTP)

v1 (list, send, read, requests, mute, archive, block) **Exists** (migration 075+). v3 (groups, voice notes, presence, history search, privacy, receipts, reactions) **Exists** (089; client requires `version >= 3`). Mark-unread and features 4 **flag-off**.

| Method | Path | Status | Request / response |
|---|---|---|---|
| GET | `/v1/messaging/capabilities` | Exists | [§3](#get-v1messagingcapabilities) |
| GET | `/v1/conversations?limit=30&cursor=` | Exists | Page of Conversation. |
| POST | `/v1/conversations` | Exists | `{ handle, text? }` — start or reuse 1:1. Response: conversation (and optional first message). |
| GET | `/v1/conversations/unread` | Exists | `{ count }` / unread summary. |
| GET | `/v1/conversations/:id/messages?limit=40&cursor=` | Exists | Page of Message (reverse chronological). |
| POST | `/v1/conversations/:id/messages` | Exists | `{ text?, clientMessageId / idempotency, replyToMessageId?, attachments?, mentions? }`. Voice notes as attachments when `voiceNotes` is on. |
| PATCH | `/v1/conversations/:id/messages/:id` | Exists | `{ text }` edit own. |
| DELETE | `/v1/conversations/:id/messages/:id` | Exists | Delete own. |
| PUT / DELETE | `/v1/conversations/:id/messages/:id/reactions` | Exists | PUT `{ emoji }`. DELETE `?emoji=` (app may append the query). |
| GET | `/v1/conversations/:id/messages/:id/receipts` | Exists | `{ readBy: [{ participant, readAt }], notYet: [Actor], hiddenCount, receiptsDisabled }`. |
| POST | `/v1/conversations/:id/read` | Exists | Marks read; clears `markedUnread`. |
| POST | `/v1/conversations/:id/unread` | Flag-off | Empty body. Does not move receipts. Socket `conversation.unread`. |
| POST | `/v1/conversations/:id/mute` | Exists | `{ muted: bool }` or toggle. **Uncertain:** exact body; confirm in `MessagingRepository`. |
| POST | `/v1/conversations/:id/archive` | Exists | `{ archived: bool }`? |
| GET / POST | `/v1/conversations/:id/typing` | Exists | POST empty or `{ expiresAt }`. Route-probe path `…/modula-route-probe/typing` is client-only. |
| GET | `/v1/message-requests` | Exists | Page of request conversations. |
| POST | `/v1/message-requests/:id/accept` | Exists | — |
| POST | `/v1/message-requests/:id/decline` | Exists | — |
| POST | `/v1/profiles/:id/block` | Exists | Also used from chat. |
| POST | `/v1/groups` | Exists | `{ title, memberHandles / memberIds, description? }` |
| GET | `/v1/groups/:id` | Exists | `{ id, title, description, memberCount, myRole, myState, maxMembers, members: [{ participant, role, state, joinedAt, isMe, blocked }] }` |
| POST | `/v1/groups/:id/members` | Exists | `{ handle / actorId }` |
| DELETE | `/v1/groups/:id/members/:id` | Exists | — |
| POST | `/v1/groups/:id/members/:id/role` | Exists | `{ role }` |
| POST | `/v1/groups/:id/leave` | Exists | — |
| GET | `/v1/messages/search?q=&cursor=` | Exists | `{ items: [ { id, conversationId, conversationKind, groupTitle, sender, isOwn, snippet, kind, sentAt } ], nextCursor, hasMore }` |
| GET | `/v1/presence?actorIds=` | Exists | `{ items: [ { actorId, status: "online\|offline\|hidden", lastActiveAt } ] }` |
| POST | `/v1/presence/heartbeat` | Exists | — |
| GET / PATCH | `/v1/messaging/privacy` | Exists | `{ privacy: { readReceipts, typingIndicators, presenceVisibility, notificationPreview, version } }` |
| GET / POST | `/v1/conversations/:id/pins` | Flag-off | Pinned messages. DELETE `…/messages/:id/pin`. |
| GET | `/v1/messages/saved` | Flag-off | Page of `{ messageId, conversationId, savedAt, message }`. POST/DELETE `…/messages/:id/saved`. |
| GET | `/v1/conversations/:id/messages/:id/edits` | Flag-off | `{ items: [ { text, at, current } ] }` |
| GET / POST | `/v1/conversations/:id/scheduled` | Flag-off | `{ text, sendAt }`. PATCH/DELETE `…/scheduled/:id`. Send-now is a dedicated POST the repository calls `scheduledSendNow`. |
| POST | `/v1/conversations/:id/disappearing` | Flag-off | `{ ttlSeconds }` or 0 to clear. Options from capability. |
| GET / POST / PATCH / DELETE | `/v1/messaging/folders` | Flag-off | `{ name, emoji?, conversationIds, sortOrder }`. |
| POST | `/v1/conversations/:id/pin` | Flag-off (chat pins) | Pin chat in inbox. |
| POST | `/v1/conversations/:id/notifications` | Flag-off | `{ level }` from advertised `levels`. |
| GET / POST / DELETE | `/v1/messaging/quick-replies` | Flag-off | `{ shortcut, text }`. |
| POST | `/v1/conversations/:id/messages/:id/forward` | Flag-off | `{ conversationIds: [] }` → `{ results: [ { conversationId, ok, error? } ] }` |
| POST | `/v1/conversations/:id/theme` | Flag-off | `{ theme }` from advertised `themes`. |

### 7.6 Calls (HTTP)

Lifecycle and history: **Exists, flag-off** until `MODULA_CALLS_ENABLED` and TURN/signalling are configured (`503 CAPABILITY_UNAVAILABLE` otherwise). Call-ID claim is a **contract mismatch**.

| Method | Path | Status | Request / response |
|---|---|---|---|
| POST | `/v1/conversations/:id/calls` | Flag-off | `{ mediaKind: "audio\|video", deviceId? }` + Idempotency-Key. Response `{ call: CallRecord, replay?, glare?, notInvited? }` (201/200). |
| GET | `/v1/calls/:id` | Flag-off | `CallRecord`. |
| POST | `/v1/calls/:id/accept` | Flag-off | `{ deviceId? }` |
| POST | `/v1/calls/:id/decline` | Flag-off | `{ reason? }` |
| POST | `/v1/calls/:id/cancel` | Flag-off | `{ reason? }` |
| POST | `/v1/calls/:id/end` | Flag-off | `{ reason? }` |
| POST | `/v1/calls/:id/signalling-ticket` | Flag-off | → `{ ticket, expiresAt }`. Single use. |
| POST | `/v1/calls/:id/media-credentials` | Flag-off | → ICE config (see [§11](#11-calls-infrastructure-turn--signalling--voip)). Never persist credentials. |
| GET (WS) | `/v1/calls/:id/signalling` | Flag-off | Ticket on the upgrade. [§9](#9-websockets). |
| GET | `/v1/me/calls?cursor=` | Flag-off | Page of `CallRecord`. Recents + stats are derived on-device from this list. There is **no** delete-history API (swipe-to-delete is local). |
| GET / PATCH | `/v1/me/call-settings` | Exists on backend | Confirm iOS wiring. **Uncertain.** |
| GET | `/v1/calls/ids/me` | Flag-off | `{ callId }` |
| PUT | `/v1/calls/ids/me` | **Mismatch** | App claim. Implement as [§4.2](#mismatch-2-modula-call-ids). |
| POST | `/v1/calls/ids` | On backend; app does not call | Mint. Keep as helper. |
| GET | `/v1/calls/ids/:code` | Exists; format rules differ | Lookup. Loosen pattern to `minLength..maxLength` digits if implementing user-chosen IDs. |
| POST | `/v1/calls/ids/:code/calls` | On backend; app does not call | Server-side dial. |

**`CallRecord` as the app decodes it:**

```json
{
  "id": "UUIDv7 (also the CallKit UUID)",
  "conversationId": "…",
  "mediaKind": "audio | video",
  "state": "ringing | connecting | active | reconnecting | declined | cancelled | missed | ended | failed",
  "revision": 1,
  "initiatorActorId": "…",
  "recipientActorId": "…",
  "direction": "outgoing | incoming",
  "other": { "id": "", "handle": "", "displayName": "", "avatarUrl": "" },
  "ringDeadlineAt": "…",
  "stateDeadlineAt": "…",
  "acceptedAt": null,
  "connectedAt": null,
  "endedAt": null,
  "terminalReason": null,
  "durationMs": null,
  "createdAt": "…",
  "answeredHere": false
}
```

States are server-owned. The client never invents a terminal state.

### 7.7 Communities, collections, drafts, saved

Communities (`GET/PATCH /v1/communities`, `GET /v1/communities/:id`, `POST …/join`, `POST …/leave`, `GET …/members|posts|polls|events|settings`, `POST …/posts`, `PUT …/polls/:id/vote` or comment-poll vote, `PUT …/events/:id/response`, `PATCH …/settings`): **Exists**. Some older UI copy still says “no communities routes”; the live `CommunityAPI` paths are the source of truth. Community search and analytics remain client “coming soon”.

Collections: `GET/POST /v1/me/collections`, `GET/PATCH /v1/me/collections/:id` (and item add/remove on the backend). **Exists.**

Drafts: `GET/POST /v1/me/drafts`, `GET/PATCH/DELETE /v1/me/drafts/:id`, `POST /v1/me/drafts/:id/publish`. **Exists.** Optional PUT alias — see mismatches.

Saved posts: `POST/DELETE /v1/posts/:id/save`, `GET /v1/saves`. **Exists.** Open **PR #241** adds a parallel `/v1/me/saved-items` store (migration 114) and does **not** replace `post_saves`. The current Saved tab does not need #241.

### 7.8 Media (HTTP)

See [§12](#12-media) for limits, thumbnails, HLS and CDN. Routes:

| Method | Path | Status | Request / response |
|---|---|---|---|
| POST | `/v1/attachments/uploads` | Exists | `{ filename, mimeType, size, checksum?, metadata: { width, height, duration, pageCount } }` → `{ uploadId, attachmentId, url: "/v1/attachments/uploads/{uploadId}/content" }`. Session TTL 30 minutes. |
| PUT | `/v1/attachments/uploads/:uploadId/content` | Exists | Raw body (the file). Progress is the HTTP upload. Response `{ attachment: AttachmentDto }` with `status: "ready"` on success. |
| GET | `/v1/attachments/:id` | Exists | `{ attachment }` or the DTO at the root. Used to resume: `ready` short-circuits; `created`/`failed` retry the same uploadId; 404 creates a new session. |
| DELETE | `/v1/attachments/:id` | Exists | Orphan delete (e.g. abandoned avatar upload). |
| GET | `/v1/attachments/:id/content` | Exists | Bytes, only if `status=ready` and the caller may see it (owner, or bound to a post/message/story/community the caller can view). |
| GET | `/v1/attachments/:id/thumbnail` and `/preview` | **Advertised in the DTO, routes not registered, keys always null** | Proposed — [§12](#12-media). |

### 7.9 Premium, creator, in-mail

`GET /v1/premium/tiers`, `GET /v1/me/entitlements`, `GET /v1/me/entitlements/:id`, `GET /v1/me/membership`, `POST /v1/me/membership/apple-purchase-context`, `PATCH /v1/me/membership/badge-visibility`, `POST /v1/premium/apple/transactions`, `GET /v1/me/verification`, `GET /v1/creator/insights`, `GET /v1/creator/payouts`, `GET /v1/commerce/invoices`, `GET /v1/commerce/billing-adapters`, `GET/POST /v1/in-mail`, `GET /v1/in-mail/:id`, `POST /v1/in-mail/:id/replies`: **Exists**. In-mail folders: **flag-off** (106). Some insights (profile visitors) and payment method remain “coming soon” in the UI.

### 7.10 Modules, registry, GUBIC, Moliboo, developer

Installed-module lifecycle is **Exists**: `GET /v1/modules/installed`, `GET /v1/registry/products`, `GET /v1/registry/modules/:id`, `GET /v1/registry/modules/:id/versions/:version`, `GET /v1/registry/releases/:id/descriptor`, `GET /v1/registry/artifacts/:sha256`, `POST /v1/modules/:id/install`, `DELETE …/install`, `POST …/enable`, `GET …/installation-descriptor`, `POST …/package-install-plan`, `POST …/permissions/review`, `GET …/versions`, `POST …/version-preview`, `POST …/update`, `GET …/frontend`, `GET …/records/…`, record media, step-up on uninstall. Shapes follow the module contracts; treat 403 `MODULE_PERMISSION_DENIED`, `UNTRUSTED_RELEASE`, `ARTIFACT_DIGEST_MISMATCH`, `HOST_VERSION_TOO_OLD` as already specified in api-contracts.

GUBIC: `GET /v1/gubic/capabilities`, catalogue (`/games`, `/categories`, `/featured`, `/new-releases`, `/games/:id`), `/gubic/library` PUT/DELETE, sessions (create, heartbeat, end, unlock), lobbies (list/create/join/leave/ready/start, `POST /v1/gubic/lobbies/join`), achievements, `/gubic/my-games`, `/gubic/me/achievements`. **Exists**, play gated by capability + `MODULA_GUBIC_PLAY_ENABLED`. Lobby socket: `GET /v1/gubic/lobbies/:id/socket` (nginx location from PR #206). PR #204 (just merged) allows `connect-src 'self'` for per-package isolated origins — no route change.

Moliboo: packs (`GET /v1/moliboos/packs`, manifest, download), `GET /v1/me/moliboos/ownership`, `GET/PUT /v1/me/moliboos/outfit`, game systems `GET /v1/moliboo/catalogue/items|outfits`, `GET /v1/moliboo/inventory`, outfits CRUD, `GET /v1/moliboo/characters/:id/state`, `POST …/care`, `POST …/equip`, `POST …/skills/:id/use`, `GET /v1/moliboo/quests`, `POST …/quests/:id/claim`, `POST /v1/moliboo/activities/complete`. **Exists.** Marketplace listings exist on `main` (112). Open PR #238 (bonding/streaks, 115) is not required by today’s inventory UI.

Developer: `GET /v1/developer/board`, `GET /v1/developer/gubic/submissions`. **Exists.**

### 7.11 Push, support, status, connections

| Method | Path | Status | Request / response |
|---|---|---|---|
| POST | `/v1/push/devices` | Exists | See body below. Response `{ device: { id, … } }` — the `id` is required for VoIP registration. |
| DELETE | `/v1/push/devices/:token` | Exists | Unregister. The path uses the **hex token**, not the device id. |
| POST | `/v1/push/voip-devices` | Exists | See [§10](#10-push-voip-and-callkit). Response `{ registration: { registrationId } }`. |
| DELETE | `/v1/push/voip-devices/:registrationId` | Exists | — |
| GET / PATCH | `/v1/push/preferences` | Exists | `{ enabled, categories: { likes: true, … }, quietHours: { enabled, start, end, timezone }, version }` |
| GET | `/v1/status` | Exists (public or bearer) | Service status for Settings. |
| GET | `/v1/support/contact` | Exists | Contact options. |
| GET / POST | `/v1/support/cases` | Exists | Support cases. |
| GET | `/v1/connections` | Exists | Connected apps. |
| GET | `/v1/connectors` | Exists | Available connectors. |

**APNs device registration body the app sends:**

```json
{
  "token": "hex-apns-token",
  "platform": "ios",
  "environment": "development | production",
  "bundleId": "digital.modula.app.native",
  "appVersion": "1.2.3",
  "locale": "en_GB",
  "timezone": "Europe/London"
}
```

Debug builds use `environment: "development"`; TestFlight/App Store use `"production"`.


## 8. WebSockets

Upgrade is HTTP GET with `Authorization: Bearer <accessToken>` on the request (never put the token in the query string). Nginx must allow the Upgrade headers for both paths (repo config: `ops/nginx/api.modula.digital.greenfield.conf`).

### 8.1 Messaging — `GET /v1/messaging/socket`

**Status:** Exists (deployed-unknown). Path comes from `capabilities.realtime.socketPath` (default `/v1/messaging/socket`). Heartbeat from `realtime.heartbeatMs` (client sends `{ "type": "ping" }`, expects `pong`).

Client → server (in addition to ping):

```json
{ "type": "typing", "conversationId": "…" }
```

Live comments (flag-off), using the advertised frame names:

```json
{ "type": "post.subscribe", "postId": "…" }
{ "type": "post.unsubscribe", "postId": "…" }
```

Server → client frames the app decodes:

| `type` | Fields used | Gate |
|---|---|---|
| `hello` | `actorId`, `heartbeatMs` | always (sets connected + heartbeat) |
| `pong` | — | always |
| `message.created` | `conversationId`, `messageId`, `senderId`, `kind` | always (client then HTTP-fetches the message) |
| `message.updated` / `message.deleted` | `conversationId`, `messageId` | always |
| `reaction.changed` | `conversationId`, `messageId` | always |
| `typing` | `conversationId`, `actorId`, `expiresAt` | always |
| `read` | `conversationId`, `actorId`, `readAt` | always |
| `conversation.updated` | `conversationId`, `reason` | always |
| `presence` | `actorId`, `status`, `lastActiveAt` | always |
| `call.updated` | `callId`, `conversationId`, `state`, `revision`, `mediaKind`, `initiatorActorId`, `event`, `terminalReason` | calls (foreground ring without PushKit) |
| `conversation.unread` | `conversationId`, `markedUnread` | mark-unread flag |
| `post.comment.created` / `.updated` / `.deleted` / `.reactions` | `postId` | live comments |
| `post.engagement` | `postId`, `likeCount`, `reactionCount`, `replyCount` | live comments |
| `post.subscribed` / `post.unsubscribed` | `postId` | live comments (ack; refusals carry no id — the app keeps REST polling) |
| `message.pinned` | `conversationId` | features 4 |
| `message.saved` | `messageId`, `saved` | features 4 |
| `message.expired` | `conversationId`, `messageIds` | disappearing |
| `scheduled.updated` | `conversationId` | scheduled |
| `messaging.folders.updated` | — | folders |
| `messaging.quick-replies.updated` | — | quick replies |
| `story.reaction` | `itemId` (also `groupId`, `actorId`, `emoji`, `at` on the server) | story reactions |
| `error` | message / code | always |

Events carry ids; the store re-fetches bodies over HTTP. Do not put message text in the socket if you can avoid it (the client does not require it for `message.created`).

### 8.2 Call signalling — `GET /v1/calls/:id/signalling`

**Status:** Exists, flag-off. The client first `POST /v1/calls/:id/signalling-ticket`, then upgrades with that ticket (see `GreenfieldClient.callSignallingRequest`). The ticket is single-use and short-lived. Protocol version must be `1`.

Server → client:

| `type` | Meaning |
|---|---|
| `server.ready` | `actorId`, `heartbeatMs`, optional current `call` |
| `call.snapshot` | Full `CallRecord` |
| `call.accepted` | Optional record |
| `call.declined` / `call.cancelled` / `call.missed` / `call.ended` / `call.failed` | Terminal |
| `signal.offer` / `signal.answer` | `sdp`, `negotiationId` |
| `signal.ice_candidate` | ICE candidate (`sdp`, `sdpMid`, `sdpMLineIndex`) + `negotiationId` |
| `server.ack` | `messageId`, `relayed?` (if `relayed == false` the client resends the offer) |
| `media.reconnect_required` | `ownerActorId?` — client ICE-restarts |
| `error` | `code` |

Client → server (high level): `signal.offer` / `signal.answer` / `signal.ice_candidate`, plus media connected/disconnected reports (`audio`, `video`, `relay`, `reason: "ice_failed" | "ice_disconnected"`). Exact outbound frame helper is `CallSignalling.frame(type:callID:negotiationID:payload:)` in `CallModels.swift`.

---

## 9. Push, VoIP and CallKit

### 9.1 Alert / notification pushes (APNs)

Worker builds a payload whose `userInfo` includes a `modula` dictionary. The app decodes only these fields:

```json
{
  "deliveryId": "opaque",
  "category": "likes | comments | replies | mentions | follows | messages | stories | molibooCare | gubicInvites",
  "deepLink": "modula://…",
  "resourceType": "post | conversation | story | …",
  "resourceId": "…",
  "conversationId": "…",
  "messageId": "…",
  "messageType": "text | voice | …",
  "followRequestId": "…",
  "notificationId": "…"
}
```

Rules:

- `deepLink` is followed only when it is a `modula://` URL the route parser accepts. Never put credentials in the payload.
- Categories must match `PushCategoryKey` and the preferences map (`likes`, `comments`, `replies`, `mentions`, `follows`, `messages`, `stories`, `molibooCare`, `gubicInvites`).
- Notification actions the app maps to HTTP: `reply` (send a message in `conversationId`), `markRead` (needs `notificationActions` on messaging capabilities), `like` (like `resourceId`), accept/reject follow when `category == "follows"` and `followRequestId` is set.
- Honour `GET/PATCH /v1/push/preferences` (enabled, per-category, quiet hours with `start`/`end` as `HH:mm` and `timezone`). `version` is an optimistic-concurrency integer.
- Use the registered `environment` (`development` vs `production`) and `bundleId` when talking to APNs.

Open PRs #250–#252 / #251 extend the notifications product (triggers, Activity mirroring). They are **not** required for the current iOS payload contract.

### 9.2 PushKit VoIP

Separate from alert pushes. Required for incoming calls when the app is suspended.

- Register: `POST /v1/push/voip-devices`

```json
{
  "deviceId": "<id returned from POST /v1/push/devices → data.device.id>",
  "token": "hex-voip-token",
  "environment": "development | production",
  "appVersion": "1.2.3"
}
```

```json
{ "registration": { "registrationId": "…" } }
```

The `deviceId` proves this VoIP token belongs to a device that already registered for alert pushes.

- Unregister: `DELETE /v1/push/voip-devices/:registrationId`.
- Advertised only when `calls.voipPush == true` (`MODULA_CALLS_VOIP_TOKEN_KEY` set on API and worker).
- APNs: topic `<bundleId>.voip`, `apns-push-type: voip`, priority 10, `apns-expiration: 0`. The existing APNs .p8 key works. Worker: `services/greenfield-worker/src/push/voip.ts`.
- **Payload** (verified against `buildVoipPayload` in `services/greenfield-worker/src/push/voip.ts` and `CallPayloadDecoder.incomingPush`). No SDP, no TURN credentials, no tickets. The client **requires** `modula.type == "call.incoming"` and a UUID `callId`, or the push is ignored.

```json
{
  "aps": {},
  "modula": {
    "type": "call.incoming",
    "callId": "UUIDv7",
    "conversationId": "…",
    "mediaKind": "audio | video",
    "ringDeadlineAt": "2026-11-29T22:05:00.000Z",
    "caller": {
      "actorId": "…",
      "handle": "ada",
      "displayName": "Ada"
    }
  }
}
```

`displayName` is capped at 80 characters on the worker. The current iOS decoder does not read a caller avatar from the push (it passes `avatarURL: nil`) — including `avatarUrl` later is safe and unused today. The APNs wrapper is `aps: {}` because CallKit is driven by the `modula` block, not an alert.

### 9.3 CallKit expectations (what the server must not break)

The iOS client owns CallKit. The server’s job is to keep call state, IDs and pushes consistent with it.

- The Greenfield call id is a **UUIDv7** and is used as the CallKit UUID. Do not recycle call ids.
- `CXProviderConfiguration`: `supportsVideo = true`, `maximumCallGroups = 1`, `maximumCallsPerCallGroup = 1`, handle type `.generic` (`@handle`), `includesCallsInRecents = false` (Modula calls must not appear in the Phone app or iCloud recents).
- Incoming: **every VoIP push must be reported to CallKit before the push callback returns**, or iOS will terminate the app and stop VoIP delivery. The payload must arrive quickly and already contain caller name/handle/`hasVideo` (`mediaKind`).
- If the call is already terminal when the push arrives, the client still reports the incoming call and immediately ends it (shows as missed). Do not skip the push for missed-while-waking races without a snapshot the client can end.
- Outgoing: client requests `CXStartCallAction` then `POST /v1/conversations/:id/calls`.
- Answered on another device: server moves the call to a terminal/elsewhere state; the client ends CallKit with “Answered on another device”.
- `supportsHolding = false`, `supportsGrouping = false`, `supportsDTMF = true` (in-app keypad only).
- Audio session is prepared for CallKit before reporting. The server must not require a second accept after CallKit answer — `POST /v1/calls/:id/accept` is that accept.
- There is **one live 1:1 call** on this client (`singleInstance`). The server should refuse a second concurrent 1:1 for the same actor or define glare (`glare` in the start response).

---

## 10. Calls infrastructure (TURN / STUN / signalling)

Status of the runbook in `docs/ops/calls-coturn.md`: **documented, not necessarily deployed.** Andy approves every production step. Calls stay hidden until `GET /v1/messaging/capabilities` → `calls.enabled: true`, which on `main` requires `MODULA_CALLS_ENABLED=true` **and** TURN URLs, the TURN secret, and the ticket pepper. With any of those missing, call routes answer `503 CAPABILITY_UNAVAILABLE` (`details.reason = CALLS_UNAVAILABLE`).

### Pieces (already in the backend repo)

| Piece | Where |
|---|---|
| Migration `090_calls_v1` + `101_group_calls_and_call_ids` | `services/greenfield-api/migrations/` |
| HTTP lifecycle, history, settings, TURN credentials, VoIP registration | `src/app/register-calls-routes.ts`, `src/domains/calls/` |
| Signalling WebSocket `/v1/calls/:callId/signalling` | same |
| PushKit VoIP lane | `services/greenfield-worker/src/push/voip.ts` |
| coturn compose + template | `ops/docker/compose.calls.yml`, `ops/coturn/turnserver.conf.template` |
| nginx WebSocket locations | `ops/nginx/api.modula.digital.greenfield.conf` |

### DNS, TLS, env (from the coturn runbook)

1. `turn.modula.digital` → the VPS (A record; AAAA optional).
2. Certificate in `/etc/modula/turn-tls/` (`fullchain.pem` / `privkey.pem`, 0640). Renewal restarts coturn.
3. Secrets (generate once, store with the existing secrets):

```sh
openssl rand -base64 48   # TURN secret (>= 32 chars)
openssl rand -base64 48   # signalling ticket pepper (>= 32 chars)
openssl rand -base64 32   # VoIP token key (exactly 32 bytes, base64)
```

`/etc/modula/greenfield-api.env`:

```sh
MODULA_CALLS_ENABLED=false            # flip to true only after the smoke test
MODULA_CALLS_STUN_URLS=stun:turn.modula.digital:3478
MODULA_CALLS_TURN_URLS=turn:turn.modula.digital:3478?transport=udp,turn:turn.modula.digital:3478?transport=tcp,turns:turn.modula.digital:5349?transport=tcp
MODULA_CALLS_TURN_SECRET=<TURN secret>
MODULA_CALLS_TURN_TTL_SECONDS=600     # 60..3600
MODULA_CALLS_TICKET_PEPPER=<ticket pepper>
MODULA_CALLS_VOIP_TOKEN_KEY=<VoIP token key>   # optional; without it voipPush=false
```

Worker (`/etc/modula/greenfield-worker.env`) needs the same `MODULA_CALLS_VOIP_TOKEN_KEY` plus the existing APNs vars (`APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_KEY_P8`, `APNS_BUNDLE_ID`, `APNS_ENV`). Optional `MODULA_WORKER_VOIP_INTERVAL_MS=500`.

coturn env (`/etc/modula/coturn.env`, 0600): `TURN_REALM`, `TURN_EXTERNAL_IP`, `TURN_STATIC_AUTH_SECRET` (same secret), `TURN_CERT`, `TURN_PKEY`. Render with `ops/coturn/turnserver.conf.template` (strip comments before `envsubst` — already hardened on `main`).

### `POST /v1/calls/:id/media-credentials` (what the app decodes)

```json
{
  "iceServers": [
    { "urls": ["stun:turn.modula.digital:3478"] },
    { "urls": ["turn:turn.modula.digital:3478?transport=udp"], "username": "…", "credential": "…" }
  ],
  "iceTransportPolicy": "relay",
  "expiresAt": "2026-11-29T22:10:00.000Z"
}
```

The app treats `iceTransportPolicy == "relay"` as `relayOnly: true`. Credentials are short-lived (TTL above) and **must never be persisted** (client already does not). Username/credential are time-limited TURN REST credentials derived from the shared secret — not long-lived passwords.

### Smoke (before flipping `MODULA_CALLS_ENABLED`)

- coturn listens on 3478 udp/tcp and 5349 tls.
- A test allocate against TURN succeeds with a freshly minted credential.
- `GET /v1/messaging/capabilities` still shows `calls.enabled: false` until the flag is on.
- After the flag is on: start a 1:1 call between two test accounts, ticket → signalling `server.ready`, ICE relay, accept, end, history row on `GET /v1/me/calls`, VoIP push received on a backgrounded device.
- Then align the [call-ID contract](#mismatch-2-modula-call-ids) before testing keypad dial.

---

## 11. Media

Two pipelines exist. The current app uses **attachments**. The older post `media: [{ base64 }]` path is legacy (Founder Alpha, one jpeg/png/webp, default **2 MiB** via `MODULA_MEDIA_UPLOAD_MAX_BYTES`, files under `mediaRoot/posts`, URL `/v1/media/:fileName`). Do not build new features on the legacy path.

### Upload flow (what the app already does)

1. `POST /v1/attachments/uploads` with filename, mimeType, size, optional sha256 `checksum`, and metadata (`width`, `height`, `duration`, `pageCount`).
2. `PUT /v1/attachments/uploads/:uploadId/content` with the raw bytes (authenticated upload; progress is the HTTP transfer). Session TTL **30 minutes**.
3. Read `attachment.id`, `status`, `originalURL`.
4. Resume: `GET /v1/attachments/:id` — if `status == "ready"`, skip the PUT; if `created`/`failed`, reuse the uploadId; if 404, create a new session.
5. Publish references the id (`content[].attachmentId` on posts; the same id on stories, profile avatar/cover, messages).
6. `DELETE /v1/attachments/:id` for orphans (e.g. cancelled avatar).

### Authoritative mime / size limits (`domains/attachments/policy.ts`)

These are server-authoritative. The absolute cap is **100 MiB**.

| Kind | MIME types | Max |
|---|---|---|
| image | `image/jpeg`, `image/png`, `image/webp`, `image/heic` | 20 MiB |
| video | `video/mp4`, `video/quicktime` | 100 MiB |
| audio | `audio/mpeg`, `audio/mp4`, `audio/wav` | 50 MiB |
| pdf | `application/pdf` | 50 MiB |
| document | txt, rtf, doc, ppt, xls, docx, pptx, xlsx, zip | 25 MiB |

Unknown MIME → `400 VALIDATION_FAILED` “Unsupported attachment type”. Oversize → `VALIDATION_FAILED` “Attachment exceeds the {kind} upload limit” (the app also maps `413 PAYLOAD_TOO_LARGE`). Magic-byte inspection is used for some types; spoofed MIME should fail.

**Watch:** `MODULA_REQUEST_BODY_LIMIT_BYTES` must be greater than `MODULA_MEDIA_UPLOAD_MAX_BYTES` (config refuses to boot otherwise) **and** large enough for the attachment PUT (100 MiB videos). If the global body limit is still near 2 MiB, video uploads will fail — **verify on the running API** (P0 if true).

Messaging cap: `MESSAGE_ATTACHMENTS_MAX = 4`. Comment media cap: 4. Client post `maxMediaCount = 10` — confirm `POST /v1/posts` accepts that many `content` items.

### Thumbnails, previews, transcoding, HLS, CDN — current vs needed

**Current (backend `main`, verified in `attachments/service.ts` and routes):**

- Attachments are stored on the **local filesystem** (not object storage / CDN). The policy file says limits “can move to configuration when object storage is introduced.”
- `originalURL` is `/v1/attachments/:id/content` on the API host (authz checked per request).
- DTO fields `previewURL` and `thumbnailURL` are built only when `preview_key` / `thumbnail_key` are set. On create those keys are **always `null`**. There is **no** image/video thumbnail job, and **`GET /v1/attachments/:id/thumbnail` and `/preview` are not registered**. A client that received such a URL today would 404.
- There is **no** video transcoding pipeline and **no HLS** (no renditions, no `master.m3u8`, no poster-frame job). Playback is the original MP4/MOV bytes.
- Post card decoders already understand `thumbnailURL`, `previewURL`, `posterUrl`, `duration` / `durationMs`. Filling those fields is enough for the existing UI once the URLs work.

**Needed (implement; until then the app still works, but large videos and feed thumbnails will be heavy):**

1. Register `GET /v1/attachments/:id/thumbnail` and `GET /v1/attachments/:id/preview` with the same authz as `/content`.
2. After a ready image or video upload, generate:
   - a **thumbnail** (recommend JPEG or WebP, longest edge 480–720, for rails and post cards);
   - a **preview** (recommend a compressed still or short poster for videos; a reasonably sized still for images);
   - set `thumbnail_key` / `preview_key` and include the URLs on the DTO and on post/story/message attachments.
3. **Video (proposed, P1):** transcode to a single baseline H.264/AAC MP4 for compatibility, plus **HLS** (at least one 720p and one 480p ladder, `master.m3u8`). Advertise `hlsUrl` (and `posterUrl`) on the attachment/post media object. The native video player already plays HLS URLs if given one; today it is handed the original file. Keep the original for download if you offer it.
4. **CDN / object storage (proposed, P1):** store originals and renditions off the API box; sign or cookie-auth the CDN; keep `/v1/attachments/:id/content` as a redirect or a long-lived signed URL so existing clients keep working. Do not put unauthenticated public ACL on private attachments (DMs, private posts).
5. HEIC: either transcode to JPEG on ingest (recommended — many players and the feed will thank you) or keep original plus a JPEG preview. The policy already accepts `image/heic`.

Failure of a derivative job must not fail the original upload (`status` stays `ready`; omit preview/thumbnail until they exist). A `processing` status is already in `AttachmentStatus` if you want to expose it; the uploader today waits for `ready` immediately after the PUT.

---

## 12. Wish list (proposed — the app does not call these yet)

Mark everything in this section **Proposed**. Do not advertise a capability the iOS build cannot consume. Prefer additive capability blocks on `GET /v1/messaging/capabilities` (and stories/posts where relevant), all default off.

### 12.1 Animated emoji — Proposed

Custom or pack-based animated emoji (and stickers that play in-thread), distinct from today’s static Unicode reactions and from `GET /v1/stickers/packs` if that is still static.

Sketch:

- `GET /v1/messaging/capabilities` → `animatedEmoji: { enabled, maxDurationMs, formats: ["apng","webp"], maxBytes }`
- Catalogue: `GET /v1/emoji/packs`, `GET /v1/emoji/packs/:id` (items with `id`, `shortcode`, `staticUrl`, `animatedUrl`, `width`, `height`).
- A message or reaction may reference `{ "type": "emoji", "packId", "emojiId" }` in addition to a Unicode `emoji` string.
- Respect Reduce Motion: always provide a static frame. Never auto-download large packs on cellular without a setting.

### 12.2 Chat wallpaper sync — Proposed

Themes (`POST /v1/conversations/:id/theme`, flag 16) already exist. Wallpapers (custom image or a curated set) are not in the features-4 contract.

Sketch:

- Capability `chatWallpapers: { enabled, maxCustom, maxBytes, curated: ["paper-1", …] }`
- `GET/PUT /v1/conversations/:id/wallpaper` `{ "kind": "curated"|"image"|"none", "curatedId"?, "attachmentId"? }`
- `GET/PUT /v1/messaging/wallpaper-preferences` for a default.
- Socket `conversation.updated` with `reason: "wallpaper"` (already a generic update event).
- Authz: both 1:1 members can set, or a group setting (admin-only). Images go through the attachment pipeline.

### 12.3 Reactions on the corner of bubbles — Proposed

The app already has message reactions (`PUT …/reactions`, socket `reaction.changed`) and can draw them. “On the corner of bubbles” is mostly a client layout concern. Server help that would make a later UI round honest:

- Confirm multi-emoji per actor (today story reactions are `singleEmoji: true`; message reactions should allow several distinct emoji per user, which the client already models as an array).
- `GET …/messages/:id/reactions` already exists for details (`emoji`, `count`, `mine`, `actors`). Keep identities behind existing privacy / receipts rules.
- Optional: advertise `reactions.placement: "corner"` and `maxPerMessage` so the client does not guess.
- Do not send reaction actor lists in pushes.

### 12.4 Server full-history search — Proposed

`GET /v1/messages/search` and capability `historySearch` already exist on v3. Upcoming UI may need more than a snippet over recent rows:

- Search all retained history (including restored from archive, excluding expired disappearing messages and deleted bodies).
- Filters: `conversationId`, `kind` (text, voice), `fromActorId`, `hasAttachment`, date range, `cursor`.
- Response already matches `HistorySearchHit` (`id`, `conversationId`, `conversationKind`, `groupTitle`, `sender`, `isOwn`, `snippet`, `kind`, `sentAt`). Keep snippet highlighting server-side if possible; the app can also highlight.
- Advertise limits: `historySearch: { enabled, maxQueryLength, maxWindowDays }` rather than a bare `true` if you introduce caps.
- Indexing must respect blocks, hidden members, and group membership at query time.

### 12.5 Folders sync — Proposed (mostly already specified)

Chat folders are **already implemented** in features 4 (flag 11, migration 097, socket `messaging.folders.updated`). “Folders sync” for upcoming UI is: **enable the flag** after 097 is on the VPS, then verify multi-device sync (create on A, appear on B via the socket or a GET). If a later UI needs nested folders, shared folders, or inbox smart folders, extend the capability (`maxDepth`, `smart: ["unread","muted"]`) — that extension is proposed, the baseline is not.

### 12.6 Effects sync — Proposed

In-chat effects (e.g. a full-screen 🎉 when a message contains certain emoji, or an explicit “send with effect”) are currently **local** if they play at all. To sync across devices and senders:

- Capability `messageEffects: { enabled, ids: ["confetti","fireworks","hearts"], respectReduceMotion: true }`
- Send: `POST /v1/conversations/:id/messages` may include `{ "effect": "confetti" }` (optional; ignore unknown ids).
- Message DTO: `"effect": "confetti" | null`.
- Socket `message.created` can include `effect` so the receiver plays it without waiting for the HTTP fetch (still keep the HTTP body authoritative).
- Never require an effect to deliver the message. Honour Reduce Motion on the client even if the server sends an effect.

Other proposed items already covered elsewhere: profile Replies/Likes (§5), browser-extension aliases (§4.1), call-ID claim (§4.2), HLS/CDN (§11), public likes privacy.

---

## 13. Deploy checklist

**This document is not permission to deploy.** Production deploys go only through `ops/deploy/greenfield-production.sh`, with a verified backup first, and **only after Andy confirms**.

The script already:

1. Requires root, a clean `main` checkout, `--expected-sha <40-hex>` equal to `origin/main`, and `--expected-migration <nnn_name>` matching `^[0-9]{3}_[a-z0-9_]+$`.
2. Refuses if the target is not a fast-forward of the current production SHA.
3. Runs a **pre-deploy backup** (`ops/backup/greenfield-v1-backup.mjs`) under a lock, and refuses unless a fresh verified marker (`last-success.json`) matches the previous SHA and is ≤ 10 minutes old. That backup path is the supported `pg_dump` (do not invent a one-off dump outside it).
4. Fast-forwards the checkout, builds `greenfield-api` and `greenfield-worker` images labelled with the SHA and expected migration, runs `db-migrate.js`, asserts the ledger’s tip equals `--expected-migration` (no pending, no unknown).
5. Cuts over API, waits for `http://127.0.0.1:4020/v1/health/ready` (90s), cuts over worker, waits for `/v1/status`, installs the backup timer, runs `scripts/greenfield-v1-health.mjs --local` and `scripts/greenfield-v1-smoke.sh --full`.
6. On failure: **do not run a down migration**. Use the documented forward-DB or **backup/restore** recovery path. The script prints `deployment failed phase=… previous_sha=… target_sha=…`.

### Checklist (human)

1. Andy confirms the deploy and the exact SHA.
2. Confirm production’s current SHA and applied migrations (`db-status.js` or the equivalent). Note whether **096, 097, 098, 101, 106** (and 090) are already applied.
3. If this deploy includes those migrations (or anything through **112** `moliboo_marketplace`, the current tip of `main`), pass `--expected-migration 112_moliboo_marketplace` (or whatever the tip is at deploy time). Never skip the ledger check.
4. Run, as root, from the production checkout:

```sh
ops/deploy/greenfield-production.sh \
  --expected-sha <40-hex-of-origin/main> \
  --expected-migration 112_moliboo_marketplace
```

5. Only after the script prints `greenfield_production_deploy_ok`, set flags in `/etc/modula/greenfield-api.env` (and worker/coturn as needed). Restart the API (and worker) so they reload env. Flags can be flipped in batches:

   - Batch A (low risk): mark-unread, story viewers, story reactions, story highlights, live comments.
   - Batch B: messaging features 4 (pins, saved, edit history, disappearing, folders, chat pins, notification levels, quick replies, forwarding, themes). Scheduled messages need the worker/scheduler healthy.
   - Batch C: in-mail folders (106) if the web/in-mail clients are ready.
   - Batch D: calls — only after coturn, DNS, TLS, TURN smoke, ticket pepper, and (optional) VoIP key. Leave `MODULA_CALLS_ENABLED=false` until that smoke passes.

6. **Smoke after flags** (authenticated test user):

   - `GET /v1/messaging/capabilities` — `version >= 3`, expected blocks `enabled: true`, `realtime.socketPath` present.
   - `GET /v1/stories/capabilities` — `version >= 2`, expected flags.
   - Mark a chat unread, reload on a second session, confirm `markedUnread` and socket `conversation.unread`.
   - Story: react, open viewers, create a highlight, list archive.
   - Open a post and confirm live comment frames (or a clean fallback to REST if subscribe is refused).
   - Features 4: pin, save, schedule, folder, theme — one happy path each.
   - Calls (batch D): as in [§10](#10-calls-infrastructure-turn--signalling--voip).
   - Regression: login, home feed, publish a text post, send a DM, like/save, register a push token.

7. **Rollback:** restore from the pre-deploy backup (the `last-success.json` marker and recovery env). Do **not** run `*.down.sql` on production. If only a flag caused pain, set it back to false and restart — no migration rollback required.

8. Contract fixes (browser-extension aliases, call-ID `PUT`, profile replies/likes) are **code changes**. They need their own PR, CI, and a later deploy, not a flag flip.

---

## 14. Prioritised roadmap

| Order | Item | Kind | Pri | Unblocks |
|---|---|---|---|---|
| 1 | Deploy a `main` SHA that includes migrations 096/097/098/101/106 (if production is behind), via the official script, after Andy confirms | Deploy | P0 | Everything flag-gated |
| 2 | Enable Batch A flags (mark-unread, story social, live comments) and smoke | Flag | P0 | Inbox Unread, story viewers/reactions/highlights/archive, live comments |
| 3 | Enable Batch B flags (messaging features 4) and smoke | Flag | P0 | Pins, saved, disappearing, folders, themes, etc. |
| 4 | Server aliases for `/v1/browser-extensions` + global capabilities probe | Code | P0 | In-app browser extensions host |
| 5 | Implement app-shaped call IDs (`PUT /v1/calls/ids/me`, advertise `callIds`) | Code | P0 | Settings ID + keypad, once calls are on |
| 6 | Coturn + TURN/STUN/ticket pepper smoke, then `MODULA_CALLS_ENABLED` | Infra + flag | P0 | Phone tab, CallKit, VoIP |
| 7 | Profile Replies API + advertisement | Code + migration | P0 | Replies shelf (plus a small later iOS change to read the flag) |
| 8 | Public Likes API + privacy flag, default off | Code + migration | P0 | Likes shelf |
| 9 | Verify `POST /v1/posts` `content[]` caps and the request body limit vs 100 MiB video PUTs | Audit + possible code | P0 if broken | Photo/video/carousel publish and uploads |
| 10 | Thumbnails + preview routes and generation | Code + worker | P1 | Feed and rail performance |
| 11 | Video transcode + HLS + poster, then CDN/object storage | Infra | P1 | Reels, in-feed video, chat video |
| 12 | Minor method aliases (quick-replies PATCH, drafts PUT, story PATCH, health) | Code | P2 | Avoid silent 404s |
| 13 | Wish list: effects sync, wallpaper sync, animated emoji, richer history search | Proposed | P2 | Upcoming UI rounds |
| 14 | In-mail folders flag, once the iOS client is wired | Flag | P2 | In-mail folders |

---

## 15. Round-branch notes

No new server endpoints were introduced on the 29 Nov round branches.

| Branch | SHA | Server relevance |
|---|---|---|
| `origin/round/3` | `adbe146d` | None (composer animation / speed). |
| `origin/round/4` | `4979c847` | Hides profile Replies and Likes until APIs exist (`0d0bba8d`). Discover/Search cursors already on the server. |
| `origin/round/5` | `df90f950` | Browser tracker compile is local. |
| `origin/round/6` | `bb2cb506` | Inbox Unread swipe uses `capabilities.markUnread` to choose server `POST …/unread` vs local-only. |
| local `round/7` | `32edfe51` | Layout tokens / even grids only. Not on origin at write time. |
| `origin/round/8` | `560c8b39` | Same as `main`. |
| `origin/integration/29nov` | `96373822` | Includes the round 4 profile-tab hide (and rounds 3–5). Merge of later rounds may still be in progress. |

---

## 16. Open backend PRs (not required by today’s app)

Checked 29 Nov 2026 against `origin/main` `59e53599`. PR **#204** (GUBIC `connect-src 'self'`) is now merged and does not change HTTP routes.

| PR | Title | Why it might matter later |
|---|---|---|
| #237 | Daily digest data endpoint | No iOS digest consumer yet |
| #238 | Moliboo bonding & care streaks (migration 115) | Would extend Care |
| #239 | Module ratings & reviews (migration 113) | Product Hub ratings |
| #240 | Module update feed (migration 120) | “What’s new” for installed modules |
| #241 | Saved items backing store (migration 114) | Parallel `/v1/me/saved-items`; does not replace `POST /v1/posts/:id/save` |
| #242 | Account data export (ACCOUNT-EXPORT-01) | Second export implementation; `POST /v1/account/data-exports` already exists on `main` |
| #250–#252, #251 | Activity mirroring, notification trigger rules (121), admin-send include sender | Notifications product; iOS payload shape is already defined |

PRs **#199** and **#200** are closed; see the historical note under [Counts](#counts-29-nov-2026).

---

## 17. Uncertainties (verify before coding or flipping flags)

- Production SHA and whether 096/097/101/106 are already applied — **unknown from this box**.
- VoIP payload keys were verified (`type`, `callId`, `conversationId`, `mediaKind`, `ringDeadlineAt`, `caller.actorId/handle/displayName`). Keep `type: "call.incoming"` or the iOS decoder returns nil.
- How many `content[]` items `POST /v1/posts` accepts, and whether the running `MODULA_REQUEST_BODY_LIMIT_BYTES` allows a 100 MiB attachment PUT.
- Whether `greenfield_posts` already has `parent_post_id`, and the exact like-store table name, before writing replies/likes migrations.
- Whether the story editor actually `PATCH`es `/v1/stories/:id`, and whether quick-reply edits use `PATCH` on the collection.
- Exact session-list and TOTP-enroll field names (not fully decoded in the inventory pass; follow the existing API responses).
- `GET /v1/me/call-settings` iOS wiring.
- In-mail folder iOS wiring (flag 17).
- Story archive `limit=60` vs `MAX_PAGE_LIMIT=50`.
- `greenfield_call_ids` columns (cooldown / `released_at`) before altering for user-chosen IDs.

When in doubt, fail closed, advertise nothing the client cannot parse, and prefer an additive alias over a breaking rename.

---

## 18. How to use this on the server

1. Confirm the production SHA and applied migrations. Take the official pre-deploy backup and use `ops/deploy/greenfield-production.sh` only after Andy confirms.
2. To reveal already-built iOS surfaces, set the [18 flags](#2-the-18-flags-all-default-off) in batches and smoke-test.
3. Align the two P0 [contract mismatches](#4-contract-mismatches--recommended-resolutions) (browser extensions paths; call IDs) before relying on those features.
4. Add the two [missing profile APIs](#5-missing-apis) when those tabs should come back.
5. Plan media derivatives, HLS and CDN as a follow-up so video in the feed and in chats stays honest at scale.
6. Keep advertising everything through the existing capability probes. The app must not invent a capability the server did not declare.
