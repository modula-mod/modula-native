# Server requirements for the Modula iOS app

What the native iOS app already calls, probes, or hides until the Greenfield API supports it.

| | |
|---|---|
| Written | 29 Nov 2026, 22:10 GMT (Europe/London) |
| Native repo | [modula-mod/modula-native](https://github.com/modula-mod/modula-native) `origin/main` `560c8b39` |
| Backend repo | [modula-mod/modula-latest](https://github.com/modula-mod/modula-latest) `origin/main` `4f116887` (latest migration on main: **112** `moliboo_marketplace`) |
| Also inventoried | `origin/round/3` `adbe146d`, `origin/round/4` `4979c847`, `origin/round/5` `df90f950`, `origin/round/6` `bb2cb506`, local `round/7` `32edfe51` (layout only; not on origin at write time), `origin/round/8` = main, `origin/integration/29nov` `96373822` |
| Not done | No backend code was changed. Nothing was deployed. |

The app talks only to `api.modula.digital` (or the configured Greenfield base) over HTTPS. Almost every JSON body is wrapped in the standard envelope:

```json
{ "ok": true, "data": { }, "meta": { "requestId": "…", "serverTime": "2026-11-29T22:00:00.000Z" } }
```

Failures use `{ "ok": false, "error": { "code", "message", "details?" }, "meta": { … } }`. The tables below describe the `data` (and request body) shapes, not the envelope.

Production deploy state is **not verified** from this box. “Exists on backend main” means the route is in `modula-latest` `main` today. Whether that commit is on the live VPS, and whether the feature flags below are set, is unknown. Treat live behaviour as unknown until someone confirms a production SHA and the env flags.

---

## Status key

| Status | Meaning |
|---|---|
| **Exists (deployed-unknown)** | Route and contract are on backend `main`. Production may or may not be running that SHA. |
| **Exists, flag-off by default** | Code and migrations are on backend `main`, but the advertised capability stays `false` until a `MODULA_*_ENABLED=true` env flag is set on the running API. The iOS UI stays hidden or local-only until the capability probe succeeds. |
| **Contract mismatch** | Both sides have a feature, but path, method, or body do not agree. The app will behave as if the feature is missing. |
| **Missing** | The app needs this (or hides UI because it does not exist). Not on backend `main` and not in an open PR that implements the same contract. |
| **In open PR #N** | Implemented (or started) in an open backend PR, not merged to `main`. |

Priority: **P0** blocks a visible, already-built surface. **P1** is built and waiting, or a mismatch that will break the surface once flags are on. **P2** is future or client-conservative.

---

## Counts (29 Nov 2026)

These are requirement *items* (an endpoint family, a capability flag, a socket event group, or a hidden surface), not raw string matches.

| Status | Count | Notes |
|---|---|---|
| Exists (deployed-unknown) | **~210** HTTP endpoints the app already calls that also exist on backend `main`, plus the messaging socket, the per-call signalling socket, and the standard push/`modula` payload | Core auth, profiles, feed, posts (like/save/repost/comments), conversations v1–v3, drafts/collections, modules, GUBIC, Moliboo, premium, push device registration, etc. |
| Exists, flag-off by default | **18** capability switches | Social gaps v1 (5) + messaging features 4 (12, including in-mail folders) + `MODULA_CALLS_ENABLED`. Migrations **096**, **097**, **101**, **106**. |
| Contract mismatch | **3** | Browser-extension paths; Modula call-ID claim/advertise; a handful of minor method differences listed under mismatches. |
| Missing | **2** visible surfaces | Profile **Replies** tab; profile **Likes** tab (public likes). |
| In open PR | **0** that the current iOS app already depends on | Several open PRs (#237–#242, #250–#252) add APIs the app does not call yet. Called out in [Open backend PRs](#open-backend-prs-not-required-by-todays-app). |

Historical note: Andy's earlier notes referred to **backend PRs #199** (`andy/backend-gaps-1`, then migration 092) and **#200** (`andy/messaging-features-4`, then migration 093) as open and not deployed. Both PRs are **closed**. The work was carried onto `main` by **PR #213** (`pr205-reconcile`, merged 28 Nov 2026) and **renumbered to migrations 096 and 097** (092/093 were already used by publisher-release work). Feature switches still **default OFF**.

Round branches 3–8 do not add new server endpoints. Round 4 / `integration/29nov` **hide** the Replies and Likes profile shelves until an API exists. Round 6 makes the inbox Unread swipe honour `markUnread` (server vs local). Round 7 is layout-only.

---

## Top 5 server gaps that block visible features

1. **Turn on the social-gaps and messaging-features-4 flags in the deployed API** (P0). The routes already exist on `main` (migrations 096/097). Until the env flags are `true` and the process is running that SHA, the app will not show server mark-unread, story viewers / reactions / highlights / archive, live comment updates, pinned or saved messages, edit history, disappearing messages, chat pins, notification levels, scheduled messages, chat folders, quick replies, forwarding, or chat themes. This is the largest block of already-built iOS UI.

2. **Browser extensions: path mismatch** (P0). The in-app browser probes `GET /v1/browser-extensions/capabilities` and, if `{ "enabled": true, "schemaVersion": 1 }`, loads `GET /v1/browser-extensions`. Backend `main` exposes the catalogue under **`/v1/extensions`** (`/catalogue`, `/installed`, `/:id/install`, …) and has **no** `/v1/browser-extensions` alias and **no** global `/capabilities` on that path. The extensions host stays off, even if the extensions service is deployed.

3. **Profile Replies and Likes have no API** (P0). Those shelves were always empty (posts have no parent/reply field; likes are not public). From round 4 they are hidden behind `ProfileShelfTab.visible(repliesAvailable: false, publicLikesAvailable: false)` until the server advertises and serves them. Needed: a replies listing and a public-likes listing (plus a capability or privacy flag). See [Missing surfaces](#missing-surfaces).

4. **Modula call IDs: contract mismatch** (P0, once calls are on). The app lets the user **choose** a 4–10 digit ID with `PUT /v1/calls/ids/me` `{ "callId" }` and reads `calls.callIds.{ enabled, minLength, maxLength }`. Backend **mints** an 8-digit `XXXX XXXX` ID with `POST /v1/calls/ids` (empty body), advertises `calls.callIDs.{ enabled, codeLength, codeFormat }`, and starts a call with `POST /v1/calls/ids/:code/calls`. Settings → Modula call ID and keypad dial-by-ID will not work against current `main` without a contract alignment (either side).

5. **Calls themselves stay off until `MODULA_CALLS_ENABLED=true`** (P0 for the Phone tab, Favourites / Recents / Contacts / Keypad, VoIP push, and in-chat call buttons). The 1:1 call API (migration 090, group/call-ID additions in 101) is on `main`, but `GET /v1/messaging/capabilities` → `calls.enabled` is false unless that flag (and TURN / VoIP prerequisites) are configured. Recents **stats** are not a server gap: they are computed on-device from `GET /v1/me/calls`.

---

## Flags that must be set on the running API

Every switch is advertised on a capability endpoint. The app fails closed (hides the control) when the flag is missing or false. Defaults on backend `main` are **all false**, except where noted.

### Social gaps v1 (migration 096; originally #199 / 092)

| Env var | Capability the app reads | Surface it unlocks |
|---|---|---|
| `MODULA_MESSAGING_MARK_UNREAD_ENABLED` | `GET /v1/messaging/capabilities` → `markUnread` | `POST /v1/conversations/:id/unread`; inbox Unread swipe can persist on the server (round 6). Socket event `conversation.unread`. |
| `MODULA_STORY_VIEWERS_ENABLED` | `GET /v1/stories/capabilities` (version ≥ 2) → `viewers` | `GET /v1/stories/items/:id/viewers` |
| `MODULA_STORY_REACTIONS_ENABLED` | `stories/capabilities` → `reactions.enabled` | `PUT`/`DELETE` `/v1/stories/items/:id/reaction`, `GET …/reactions`. Socket `story.reaction`. |
| `MODULA_STORY_HIGHLIGHTS_ENABLED` | `highlights.enabled`, `archive` | Highlights CRUD, `GET /v1/stories/archive`, `GET /v1/profiles/:handle/highlights`. Archive is tied to this same flag on the server. |
| `MODULA_LIVE_COMMENTS_ENABLED` | `messaging/capabilities` → `liveComments.enabled` plus `subscribeFrame` / `unsubscribeFrame` | Live comment/engagement frames on `/v1/messaging/socket`. |

### Messaging features 4 (migration 097; originally #200 / 093)

Advertised as additive blocks on `GET /v1/messaging/capabilities`. The app treats a block as on only when `block.enabled === true`.

| Env var | Capability key | Main routes |
|---|---|---|
| `MODULA_MESSAGING_PINNED_MESSAGES_ENABLED` | `pinnedMessages` (`max`, `groupAdminsOnly`) | `GET/POST /v1/conversations/:id/pins`, `DELETE …/messages/:id/pin` |
| `MODULA_MESSAGING_SAVED_MESSAGES_ENABLED` | `savedMessages` | `GET /v1/messages/saved`, `POST/DELETE …/messages/:id/saved` |
| `MODULA_MESSAGING_EDIT_HISTORY_ENABLED` | `editHistory` | `GET …/messages/:id/edits` |
| `MODULA_MESSAGING_SCHEDULED_MESSAGES_ENABLED` | `scheduledMessages` (`minLeadSeconds`, `maxLeadDays`, `maxPending`) | `GET/POST /v1/conversations/:id/scheduled`, `PATCH/DELETE …/scheduled/:id`, send-now |
| `MODULA_MESSAGING_DISAPPEARING_MESSAGES_ENABLED` | `disappearingMessages.ttlOptionsSeconds` | `POST /v1/conversations/:id/disappearing` |
| `MODULA_MESSAGING_CHAT_FOLDERS_ENABLED` | `chatFolders` (`maxFolders`) | `GET/POST /v1/messaging/folders`, `PATCH/DELETE …/folders/:id` |
| `MODULA_MESSAGING_CHAT_PINS_ENABLED` | `chatPins.max` | `POST /v1/conversations/:id/pin` |
| `MODULA_MESSAGING_NOTIFICATION_LEVELS_ENABLED` | `notificationLevels.levels` | `POST /v1/conversations/:id/notifications` |
| `MODULA_MESSAGING_QUICK_REPLIES_ENABLED` | `quickReplies.max` | `GET/POST /v1/messaging/quick-replies`, `DELETE …/:id` (app also sends `PATCH` on the collection — see mismatches) |
| `MODULA_MESSAGING_FORWARDING_ENABLED` | `forwarding` (`maxTargets`, `kinds`) | `POST …/messages/:id/forward` |
| `MODULA_MESSAGING_CHAT_THEMES_ENABLED` | `chatThemes.themes` | `POST /v1/conversations/:id/theme` |
| `MODULA_MESSAGING_INMAIL_FOLDERS_ENABLED` | `inMailFolders` | `/v1/in-mail/folders` (migration **106**). The iOS In-Mail client is not fully wired to this yet. |

### Calls (migrations 090 + 101)

| Env var | Capability | Notes |
|---|---|---|
| `MODULA_CALLS_ENABLED` | `calls.enabled` (and `audio` / `video` follow this flag) | Also requires TURN / signalling config. `voipPush` is true only when a VoIP token key is configured. `maxParticipants` comes from group-call config (101). The app offers call UI only when `enabled && (audio \|\| video) && signallingProtocolVersion == 1 && maxParticipants >= 2`. |

### Other flags the app or neighbouring features care about

| Env var | Effect |
|---|---|
| `MODULA_MESSAGING_MEDIA_ENABLED` | Server may advertise `photoVideo: true`. The **iOS client currently forces `photoVideo = false`** even if the server says on (native photo/video in chats stays off by product choice). |
| `MODULA_GUBIC_PLAY_ENABLED` | GUBIC play routes. The app also probes `GET /v1/gubic/capabilities` and fails closed. |
| `MODULA_PREMIUM_ENTITLEMENTS_ENABLED` | Premium entitlements / Apple transactions. |

---

## Capability probes

The app starts from conservative hard-coded “production” defaults, then **merges** these probes. Missing routes or malformed bodies leave the extra features off.

### `GET /v1/messaging/capabilities` — Exists (deployed-unknown); additive flags default off

Auth: bearer, capability `social:read`.

The client requires `version >= 3` before it trusts v3+ keys (groups, voice notes, socket path, calls, mark-unread, live comments, features 4). Backend `main` returns `version: 3` and a body of the form:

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
  "maxAttachmentsPerMessage": 10,
  "reactionDetails": true,
  "groupReadReceipts": true,
  "historySearch": true,
  "presence": true,
  "presenceOnlineWindowMs": 45000,
  "realtime": { "socketPath": "/v1/messaging/socket", "heartbeatMs": 25000, "singleInstance": true },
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

When a features-4 or live-comments flag is on, the corresponding object is replaced by the enabled shape in [Flags](#flags-that-must-be-set-on-the-running-api). Live comments (enabled) must include non-empty `subscribeFrame` / `unsubscribeFrame` (defaults `post.subscribe` / `post.unsubscribe`) or the client leaves it off.

**Mismatch:** the app decodes custom call IDs as `calls.callIds.enabled` + `minLength` / `maxLength`. The server advertises `calls.callIDs` (capital `ID`) + `codeLength` / `codeFormat`. See [Contract mismatches](#contract-mismatches).

### `GET /v1/stories/capabilities` — Exists (deployed-unknown); viewers/reactions/highlights/archive default off

The client keeps the known-live base (`list`, `create`, `reply`) and, only if `version >= 2`, merges:

```json
{
  "version": 2,
  "viewers": false,
  "reactions": { "enabled": false },
  "highlights": { "enabled": false },
  "archive": false
}
```

Enabled highlights also carry `titleMaxLength` (client default 40) and `maxItems` (client default 100). The server’s enabled highlights object uses `maxPerProfile`, `maxItems`, `titleMaxLength`.

### `GET /v1/gubic/capabilities` — Exists (deployed-unknown)

Fails closed. The app will not offer play / library / lobbies unless this probe says they are enabled (and `MODULA_GUBIC_PLAY_ENABLED` is on).

### `GET /v1/browser-extensions/capabilities` — Contract mismatch (Missing on this path)

What the app expects:

```http
GET /v1/browser-extensions/capabilities
```

```json
{ "enabled": true, "schemaVersion": 1 }
```

`schemaVersion` must be `<= 1`. Then it loads `GET /v1/browser-extensions` as a catalogue of `{ items: [ BrowserExtensionManifest ] }` (or a top-level array). Install state is currently stored **on device**, not posted back.

Backend `main` has no such routes. Closest: `GET /v1/extensions`, `GET /v1/extensions/catalogue`, `GET /v1/extensions/installed`, plus per-extension install/enable/capabilities. A global `GET /v1/extensions/capabilities` also does not exist (only `GET /v1/extensions/:id/capabilities`).

---

## Contract mismatches

### 1. Browser extensions — `/v1/browser-extensions` vs `/v1/extensions` (P0)

| App | Backend `main` |
|---|---|
| `GET /v1/browser-extensions/capabilities` → `{ enabled, schemaVersion }` | no route |
| `GET /v1/browser-extensions` → catalogue | `GET /v1/extensions` and `GET /v1/extensions/catalogue` |
| Install is local `UserDefaults` | `POST/DELETE /v1/extensions/:id/install`, `POST …/enable`, `POST …/disable` |

Fix (either): add aliases + a global capability probe on the path the app already uses, or change the iOS paths and start using the install routes. Until then the feature is invisible.

### 2. Modula call IDs — mint vs user-chosen; key names (P0 once calls are on)

| | App (`CallRepository` / `CallsCapabilities`) | Backend `main` (migration 101, `register-calls-routes.ts`) |
|---|---|---|
| Advertise | `calls.callIds.enabled`, `minLength` (default 4), `maxLength` (default 10) | `calls.callIDs.enabled`, `codeLength` (8), `codeFormat`: `"XXXX XXXX"` |
| Read mine | `GET /v1/calls/ids/me` → `{ callId }` | Same. **Exists.** |
| Claim | `PUT /v1/calls/ids/me`  `{ "callId": "4821" }` + `Idempotency-Key` | **No PUT.** `POST /v1/calls/ids` with **empty body** + `Idempotency-Key` **mints** an 8-digit id. 201 if new, 200 if replay. |
| Release | not used yet | `DELETE /v1/calls/ids/me` → `{ revoked: true }` |
| Lookup | `GET /v1/calls/ids/{callId}` → `{ callId, owner: { id, handle, displayName, avatarUrl }, conversationId }` | `GET /v1/calls/ids/:code` (pattern `^[0-9]{4}[ -]?[0-9]{4}$`) |
| Dial | app starts a 1:1 call through the existing conversation call API after lookup | `POST /v1/calls/ids/:code/calls` starts the call (only in an existing accepted DM; never creates one) |

The two sides will not interoperate without a change. The older client-facing sketch is in `/workspace/CALLS-BACKEND.md` (user-chosen IDs); backend `main` implemented a mint model instead.

### 3. Minor method / path differences (P2 unless a screen already hits them)

| App | Backend `main` | Notes |
|---|---|---|
| `PATCH /v1/messaging/quick-replies` | `GET` + `POST` on the collection; item delete is `DELETE /v1/messaging/quick-replies/:id` | Confirm whether batch-replace is `POST` or a missing `PATCH`. |
| `POST` / `PUT /v1/me/drafts/:id` | `GET` / `PATCH` / `DELETE`; publish is `POST /v1/me/drafts/:id/publish` | The app also uses `PATCH` and `GET`. Extra verbs should be treated as aliases or removed. |
| `GET /v1/profiles/me` | No GET; `PATCH /v1/profiles/me` exists. The app’s primary read is `GET /v1/accounts/me` | Low risk if the GET is unused at runtime. |
| `PATCH /v1/stories/:id` | `GET /v1/stories/:id` only on `main` | Privacy edits may 404. |
| `GET /v1/health` | `GET /v1/health/live`, `GET /v1/health/ready` | Settings status uses `GET /v1/status` (exists). |
| `GET /v1/conversations/modula-route-probe/typing` | not a real resource | Client route probe only. |
| `POST /v1/error` | not a server route | Client decode helper path. |

`POST/DELETE /v1/posts/:id/like|save|repost` **do exist** on backend `main` (registered from a table in `register-routes.ts`; easy to miss in a naïve route scan). `PUT` and `DELETE /v1/comments/:id/pin` exist; the app’s unpin is `DELETE`.

---

## Missing surfaces

### Profile Replies tab — Missing (P0)

**Why it’s hidden:** a profile’s post list has no parent / reply-to field, so the shelf cannot be filled. From `origin/round/4` (`0d0bba8d`) and `integration/29nov`, the tab is omitted unless `repliesAvailable` is true. That flag is hard-coded `false` today; there is no capability key yet.

**What the app needs (proposal — not implemented on either side):**

- Advertise, e.g. on `GET /v1/profiles/:handle` or a small profile-capabilities object: `replies: { "enabled": true }`.
- `GET /v1/profiles/:handle/replies?cursor=&limit=` returning the same post-card shape as the profile posts feed, each with a parent/root post id and preview so a row can open the original thread.
- Respect blocks, mutes, and the author’s reply privacy. Own-profile vs other-profile can share the route.
- Migration: new (not on `main`; no open PR).

Until this exists, do not show the tab — an empty “Replies by this profile will show here.” shelf is worse than hiding it.

### Profile Likes (public likes) tab — Missing (P0)

**Why it’s hidden:** same commit. Empty state copy on main is “Posts this profile likes will show here once Modula supports public likes.” Round 4 hides the tab unless `publicLikesAvailable` is true.

**What the app needs:**

- A per-account privacy setting, default **off** (likes are private): e.g. `PATCH /v1/accounts/me` or a dedicated privacy field `publicLikes: boolean`.
- Advertise on the public profile: `likes: { "enabled": true, "public": true }` only when the owner opted in (and the viewer is allowed to see them).
- `GET /v1/profiles/:handle/likes?cursor=&limit=` — post-card list, newest first, same feed item shape.
- `likesList` / people-who-liked a *single post* is a separate gap (`ReactionBackendCapabilities.reactionsListHTTP` is false; `GET /v1/posts/:id/reactions` today is a **breakdown** of counts by type, no identities). That does not unblock the profile tab.
- Migration: new (not on `main`; no open PR).

### Related client-conservative flags (not missing routes)

These are off in the iOS capability maps even though some routes exist. They are product/honesty gates, not “the server has no path”:

| Client flag | Default | Notes |
|---|---|---|
| `PostBackendCapabilities.editOwnPost` / `deleteOwnPost` | false | App still contains `PATCH` / `DELETE /v1/posts/:id`. Re-audit before turning on. |
| `shareReceipt`, `sharesList`, `reportPost`, `reportComment`, `notInterested` | false | `POST /v1/reports` exists and is used from several screens. Report *from a post/comment context menu* may still be gated. |
| `ReactionBackendCapabilities.multiReactionHTTP` | false | Breakdown GET is live; write is still like-toggle until a verified multi-emoji write is accepted. |
| `CreationCapabilities.linkPost`, `pollPost`, `reelPost`, `locationAttach`, `scheduledPublish` | false | Link preview GET exists (`/v1/link-previews`). Polls exist as comment polls (`PUT /v1/comments/:id/poll/vote`). Reels list is `GET /v1/reels` (a public video post, not a separate create kind). Character limit is intentionally unset (restore of #272). |
| `MessagingBackendCapabilities.photoVideo` | always false | Even if the server advertises it. |

---

## HTTP inventory by domain

Status is relative to backend `main` `4f116887`. “Flag-off” means the route exists but the capability is false until the env flag is set. Shapes are the `data` object (or request body) the app already decodes or sends.

### Auth, sessions, account

| Method | Path | Status | Priority | Notes |
|---|---|---|---|---|
| POST | `/v1/sessions` | Exists (deployed-unknown) | P0 | Email/password login. Body `{ email, password }`. |
| POST | `/v1/sessions/refresh` | Exists | P0 | Refresh-token rotation. |
| DELETE | `/v1/sessions/current` | Exists | P0 | Sign out this session. |
| GET / DELETE | `/v1/accounts/me/sessions` | Exists | P1 | Session list; delete-all. |
| GET | `/v1/accounts/me` | Exists | P0 | Account record used across the app. |
| POST | `/v1/accounts/register` | Exists | P0 | |
| POST | `/v1/accounts/verify-email`, `/resend-verification` | Exists | P0 | |
| POST | `/v1/accounts/forgot-password`, `/reset-password` | Exists | P0 | |
| POST | `/v1/auth/step-up/password`, `/v1/auth/step-up/totp` | Exists | P0 | Sensitive actions (handle change, module uninstall, …). |
| POST | `/v1/auth/totp/enroll`, `/verify`, `/disable` | Exists | P1 | |
| GET / DELETE | `/v1/auth/passkeys`, registration options/verify | Exists | P1 | |
| GET / POST | `/v1/auth/recovery-codes`, `/regenerate` | Exists | P1 | |
| GET / POST | `/v1/auth/apple/status`, `/link`, `/link/options` | Exists | P1 | |
| GET / PATCH | `/v1/accounts/me/app-preferences` | Exists | P1 | |
| GET / PATCH | `/v1/accounts/me/notification-preferences` | Exists | P1 | |
| POST | `/v1/accounts/me/handle` | Exists | P1 | |
| GET | `/v1/accounts/handles/:handle/availability` | Exists | P1 | |
| POST | `/v1/account/deletion-requests` ; GET `…/current` | Exists | P1 | |
| POST | `/v1/account/data-exports` ; GET artifacts; POST advance/cancel | Exists (deployed-unknown) | P1 | Already on `main` (`account-data/routes.ts`). Open **PR #242** adds a *second* export module (`/register-account-export-routes.ts`); do not assume it replaces this. |

### Profiles, social graph, activity

| Method | Path | Status | Priority | Notes |
|---|---|---|---|---|
| GET | `/v1/profiles/:id` | Exists | P0 | Public profile. |
| PATCH | `/v1/profiles/me` | Exists | P1 | Profile fields. Avatar/cover go through attachments, then a me-subpath. |
| POST / DELETE | `/v1/profiles/:id/follow` | Exists | P0 | |
| POST / DELETE | `/v1/profiles/:id/block`, `/mute` | Exists | P1 | |
| POST | `/v1/follow-requests/:id/accept`, `/reject` | Exists | P1 | |
| GET | `/v1/activity`, `/v1/notifications` ; POST `…/:id/read`, `/read-all` | Exists | P1 | |
| GET | `/v1/feed/home?mode=&limit=&cursor=` | Exists | P0 | Home feed. |
| GET | `/v1/discover`, `/v1/search`, `/v1/hashtags/suggest` | Exists | P0 | Round 4 adds infinite scroll; same routes, cursor already supported. |
| GET | `/v1/profiles/:handle/replies` | **Missing** | P0 | See [Missing surfaces](#missing-surfaces). |
| GET | `/v1/profiles/:handle/likes` | **Missing** | P0 | Plus a public-likes privacy flag. |

### Posts, comments, reactions

| Method | Path | Status | Priority | Notes |
|---|---|---|---|---|
| POST | `/v1/posts` | Exists | P0 | Publish. |
| GET / PATCH / DELETE | `/v1/posts/:id` | Exists | P1 | Client still gates edit/delete behind flags defaulting false. |
| POST / DELETE | `/v1/posts/:id/like`, `/save`, `/repost` | Exists | P0 | |
| PUT | `/v1/posts/:id/reaction` ; GET `…/reactions` | Exists | P1 | GET is counts-by-type (`viewerReaction`, `total`, `byType`). People list is not advertised. Multi-emoji write is client-gated off. |
| GET / POST | `/v1/posts/:id/comments` | Exists | P0 | |
| GET | `/v1/comments/:id/replies` ; DELETE `/v1/comments/:id` | Exists | P0 | |
| PUT / DELETE | `/v1/comments/:id/pin` | Exists | P2 | |
| PUT | `/v1/comments/:id/poll/vote` | Exists | P2 | `{ optionIndex }` or clear. Used by community poll shell. |
| POST | `/v1/posts/:id/share` | Exists | P2 | Share receipt flag still false on the client. |
| POST | `/v1/reports` ; GET `/v1/reports/me` | Exists | P1 | |

### Stories

Base rail / create / reply / delete-own: **Exists (deployed-unknown)** (replies into DMs are live). Viewers, reactions, highlights, archive: **Exists, flag-off**.

| Method | Path | Flag |
|---|---|---|
| GET | `/v1/stories/rail` | always (list) |
| POST | `/v1/stories` | create |
| GET | `/v1/stories/:id` | |
| POST | `/v1/stories/:id/replies` | reply (production default on) |
| POST | `/v1/stories/items/:id/viewed` | |
| DELETE | `/v1/stories/items/:id` | delete own |
| GET | `/v1/stories/items/:id/viewers` | `MODULA_STORY_VIEWERS_ENABLED` |
| PUT / DELETE / GET | `/v1/stories/items/:id/reaction(s)` | `MODULA_STORY_REACTIONS_ENABLED`. Body `{ "emoji": "🔥" }`. |
| GET / POST / PATCH / DELETE | `/v1/stories/highlights`, `/v1/stories/highlights/:id` | `MODULA_STORY_HIGHLIGHTS_ENABLED` |
| GET | `/v1/profiles/:handle/highlights` | same |
| GET | `/v1/stories/archive` | same flag as highlights on the server |

### Messaging (HTTP)

v1 messaging (list, send, read, requests, mute, archive, block) is **Exists (deployed-unknown)** (migration 075+). v3 (groups, voice notes, presence, history search, privacy, receipts, reactions) is **Exists** (migration 089; client probes `version >= 3`). Mark-unread and features 4 are **flag-off** (096/097).

| Method | Path | Status | Notes |
|---|---|---|---|
| GET / POST | `/v1/conversations` | Exists | POST `{ handle, text? }` starts or reuses a 1:1. |
| GET | `/v1/conversations/unread` | Exists | Unread summary. |
| GET / POST | `/v1/conversations/:id/messages` | Exists | List / send. Idempotent send when advertised. |
| PATCH / DELETE | `/v1/conversations/:id/messages/:id` | Exists | Edit / delete own. |
| PUT / DELETE | `/v1/conversations/:id/messages/:id/reactions` | Exists | |
| GET | `/v1/conversations/:id/messages/:id/receipts` | Exists | |
| POST | `/v1/conversations/:id/read` | Exists | |
| POST | `/v1/conversations/:id/unread` | Flag-off | Body empty or `{}`. Socket `conversation.unread` `{ conversationId, markedUnread }`. |
| POST | `/v1/conversations/:id/mute`, `/archive`, `/typing` | Exists | |
| GET | `/v1/message-requests` ; POST `…/:id/accept`, `/decline` | Exists | |
| POST | `/v1/groups` ; member/role/leave ; GET `/v1/groups/:id` | Exists | |
| GET | `/v1/messages/search` | Exists | History search. |
| GET | `/v1/presence` ; POST `/v1/presence/heartbeat` | Exists | |
| GET / PATCH | `/v1/messaging/privacy` | Exists | |
| GET / POST / DELETE | pins, saved, edits, scheduled, disappearing, folders, chat pin, notification level, quick replies, forward, theme | Flag-off | See flags table. |

### Calls

Lifecycle HTTP + `GET /v1/me/calls` history: **Exists (deployed-unknown)** once `MODULA_CALLS_ENABLED` is on (otherwise capability stays disabled and the Phone tab / call buttons stay hidden).

| Method | Path | Status | Notes |
|---|---|---|---|
| POST | `/v1/conversations/:id/calls` | Exists, flag-off | Start a 1:1 (or group, 101) call in a conversation. |
| GET | `/v1/calls/:id` | Exists, flag-off | |
| POST | `/v1/calls/:id/{accept,decline,cancel,end}` | Exists, flag-off | |
| POST | `/v1/calls/:id/signalling-ticket` | Exists, flag-off | `{ ticket, expiresAt }` for the signalling WS. |
| POST | `/v1/calls/:id/media-credentials` | Exists, flag-off | Short-lived TURN: `{ servers: [{ urls, username?, credential? }], relayOnly, expiresAt }`. Never persist. |
| GET (WS) | `/v1/calls/:id/signalling` | Exists, flag-off | See [WebSockets](#websockets). |
| GET | `/v1/me/calls?cursor=` | Exists, flag-off | Account-wide history; Recents and the **stats card** are derived on-device from this list (calls this week, talk time, missed, most called). No extra stats endpoint is required. |
| GET / PATCH | `/v1/me/call-settings` | Exists on backend; confirm iOS wiring | |
| GET | `/v1/calls/ids/me` | Exists, flag-off | |
| PUT | `/v1/calls/ids/me` | **Contract mismatch** | App claim. |
| POST | `/v1/calls/ids` | On backend; app does not call | Server mint. |
| GET | `/v1/calls/ids/:code` | Exists; format rules differ | |
| POST | `/v1/calls/ids/:code/calls` | On backend; app does not call | |

PushKit incoming-call payload (`modula` block, no SDP, no credentials): `{ callID, conversationID, mediaKind, ringDeadlineAt, caller: { id, handle, displayName, avatarUrl } }`. Requires `calls.voipPush`.

### Communities

`GET/PATCH /v1/communities`, `GET /v1/communities/:id`, join/leave, members, posts, settings, polls, events, vote, event response: **Exists (deployed-unknown)** (communities work was merged earlier; PR #150). Some UI copy still talks about “no communities routes” in older preview shells — treat the live `CommunityAPI` paths as the source of truth. Community search and analytics are still “coming soon” in the client.

### Collections, drafts, saved posts

| Method | Path | Status | Notes |
|---|---|---|---|
| GET / POST / PATCH | `/v1/me/collections`, `/v1/me/collections/:id` | Exists | |
| GET / POST / PATCH / DELETE | `/v1/me/drafts`, `/v1/me/drafts/:id` | Exists | Publish: `POST /v1/me/drafts/:id/publish`. |
| POST / DELETE | `/v1/posts/:id/save` | Exists | |
| GET | `/v1/saves` | Exists | Saved posts list. Open **PR #241** (migration 114) adds a *parallel* generic `/v1/me/saved-items` store; it does not replace `post_saves`. The current Saved tab does not need #241. |

### Media, composer helpers

| Method | Path | Status | Notes |
|---|---|---|---|
| POST | `/v1/attachments/uploads` ; GET / DELETE `/v1/attachments/:id` ; content is `/v1/attachments/:id/content` | Exists | |
| GET | `/v1/link-previews`, `/v1/link-safety` | Exists | |
| GET | `/v1/gifs/search`, `/v1/gifs/trending`, `/v1/stickers/packs` | Exists on backend; used if those composer tools are on | |

### Premium, creator, in-mail

| Method | Path | Status | Notes |
|---|---|---|---|
| GET | `/v1/premium/tiers`, `/v1/me/entitlements`, `/v1/me/membership` | Exists | |
| POST | `/v1/premium/apple/transactions` ; POST `/v1/me/membership/apple-purchase-context` ; PATCH badge visibility | Exists | |
| GET | `/v1/me/verification` | Exists | |
| GET | `/v1/creator/insights`, `/v1/creator/payouts`, `/v1/commerce/invoices`, `/v1/commerce/billing-adapters` | Exists | Some insights stay “coming soon” in UI (e.g. profile visitors). |
| GET / POST | `/v1/in-mail`, `/v1/in-mail/:id`, `…/replies` | Exists | Folders: **flag-off** + migration 106. |

### Modules, registry, developer

Installed-module lifecycle (`/v1/modules/installed`, install, enable, update, version-preview, frontend, installation-descriptor, package-install-plan, permissions/review, records, registry products/modules/versions/releases/artifacts) : **Exists (deployed-unknown)**. Step-up is required for uninstall. GUBIC developer submissions: `GET /v1/developer/gubic/submissions`. Developer board: `GET /v1/developer/board`.

Open PRs that would extend this later (app does not call them yet): **#239** module ratings (`PUT /v1/registry/modules/:id/rating` already appears on `main` in some form — confirm before depending), **#240** module update feed (migration 120).

### GUBIC

`GET /v1/gubic/capabilities`, catalogue (`games`, `categories`, `featured`, `new-releases`, `games/:id`), library PUT/DELETE, sessions (create, heartbeat, end, unlock), lobbies (create, join, leave, ready, start), achievements, my-games: **Exists (deployed-unknown)**, play gated by capability + `MODULA_GUBIC_PLAY_ENABLED`. Lobby signalling socket: `GET /v1/gubic/lobbies/:id/socket` exists on the backend (nginx location was landed via PR #206).

### Moliboo

Packs (`/v1/moliboos/packs`, manifest, download), ownership, outfit GET/PUT, game systems (`/v1/moliboo/catalogue/*`, inventory, outfits, character state/care/equip/skills, quests, activities): **Exists (deployed-unknown)**. Marketplace listing routes exist on `main` (migration 112). Open **PR #238** adds bonding & care streaks (migration 115) — not required by today’s inventory/care UI.

### Push preferences and devices

| Method | Path | Status | Notes |
|---|---|---|---|
| POST / DELETE | `/v1/push/devices`, `/v1/push/devices/:id` | Exists | APNs registration. Body includes `bundleId`. |
| POST / DELETE | `/v1/push/voip-devices`, `…/:id` | Exists | VoIP token; only useful when `calls.voipPush`. |
| GET / PATCH | `/v1/push/preferences` | Exists | See [Push](#push-payloads). |

### Settings service / support / status

`GET /v1/status`, `GET /v1/support/contact`, `GET/POST /v1/support/cases`, `GET /v1/connections`, `GET /v1/connectors`: **Exists (deployed-unknown)**.

---

## WebSockets

### Messaging — `GET /v1/messaging/socket`

**Exists (deployed-unknown).** The path is taken from `capabilities.realtime.socketPath` (default `/v1/messaging/socket`). The bearer is on the HTTP upgrade request (not in the query string). Client sends `{ "type": "ping" }` on the advertised heartbeat, and `{ "type": "typing", "conversationId" }`.

For live comments (flag-off), the client also sends `{ "type": "<subscribeFrame>", "postId" }` / unsubscribe frame.

Frames the app decodes (server → client):

| `type` | Fields used | Gate |
|---|---|---|
| `hello` | `actorId`, `heartbeatMs` | always |
| `pong` | — | always |
| `message.created` | `conversationId`, `messageId`, `senderId`, `kind` | always |
| `message.updated` / `message.deleted` | `conversationId`, `messageId` | always |
| `reaction.changed` | `conversationId`, `messageId` | always |
| `typing` | `conversationId`, `actorId`, `expiresAt` | always |
| `read` | `conversationId`, `actorId`, `readAt` | always |
| `conversation.updated` | `conversationId`, `reason` | always |
| `presence` | `actorId`, `status`, `lastActiveAt` | always |
| `call.updated` | call snapshot fields (`callId`, `conversationId`, `state`, `revision`, `mediaKind`, `initiatorActorId`, `event`, `terminalReason`) | calls |
| `conversation.unread` | `conversationId`, `markedUnread` | mark-unread flag |
| `post.comment.created` / `.updated` / `.deleted` / `.reactions` | `postId` | live comments |
| `post.engagement` | `postId`, `likeCount`, `reactionCount`, `replyCount` | live comments |
| `post.subscribed` / `post.unsubscribed` | `postId` | live comments (ack; refusals carry no id and the app keeps REST polling) |
| `message.pinned` | `conversationId` | features 4 |
| `message.saved` | `messageId`, `saved` | features 4 |
| `message.expired` | `conversationId`, `messageIds` | disappearing |
| `scheduled.updated` | `conversationId` | scheduled |
| `messaging.folders.updated` | — | folders |
| `messaging.quick-replies.updated` | — | quick replies |
| `story.reaction` | `itemId` (also `groupId`, `actorId`, `emoji`, `at` on the server) | story reactions |
| `error` | message | always |

### Call signalling — `GET /v1/calls/:id/signalling`

**Exists, flag-off.** Upgrade uses the short-lived ticket from `POST /v1/calls/:id/signalling-ticket`. Frames the app decodes:

`server.ready` (`actorId`, `heartbeatMs`, optional `call`), `call.snapshot`, `call.accepted`, `call.declined` / `cancelled` / `missed` / `ended` / `failed`, `signal.offer` / `signal.answer` (SDP + `negotiationId`), `signal.ice_candidate`, `server.ack` (`messageId`, `relayed?`), `media.reconnect_required`, `error`.

---

## Push payloads

APNs `userInfo` includes a `modula` dictionary the app decodes as:

```json
{
  "deliveryId": "…",
  "category": "likes | comments | replies | mentions | follows | messages | stories | molibooCare | gubicInvites",
  "deepLink": "modula://…",
  "resourceType": "…",
  "resourceId": "…",
  "conversationId": "…",
  "messageId": "…",
  "messageType": "…",
  "followRequestId": "…",
  "notificationId": "…"
}
```

`deepLink` is followed only when it is a `modula://` URL the route parser accepts. Notification actions map to existing HTTP (`reply` and `markRead` on a conversation, `like` on a post, accept/reject follow request when `category == "follows"` and `followRequestId` is set). These need `notificationActions` on messaging capabilities and the usual social routes.

Preferences: `GET/PATCH /v1/push/preferences` with `{ enabled, categories: { [key]: bool }, quietHours: { enabled, start, end, timezone }, version }`. Category keys match the list above (`likes`, `comments`, `replies`, `mentions`, `follows`, `messages`, `stories`, `molibooCare`, `gubicInvites`).

VoIP (PushKit) is described under [Calls](#calls).

Open PRs **#250–#252** and **#251** (notification triggers, migration 121; admin-send into Activity; admin send includes sender) extend the *notifications product* but are not required for the current iOS registration/preferences/payload contract.

---

## Hidden or stubbed client features (server-related)

| Surface | Why it’s hidden / stubbed | What unblocks it |
|---|---|---|
| Profile Replies shelf | No replies listing API | New route + capability; see [Missing](#missing-surfaces) |
| Profile Likes shelf | Likes are not public | New route + privacy flag |
| Inbox “Unread” persisting across devices | `markUnread` false | `MODULA_MESSAGING_MARK_UNREAD_ENABLED` (round 6 already falls back to on-device) |
| Story viewers, emoji reactions, highlights, archive | stories capabilities v2 flags | The four `MODULA_STORY_*` / highlights flags |
| Live comments on a post | `liveComments.enabled` | `MODULA_LIVE_COMMENTS_ENABLED` |
| Pins, saved messages, edit history, disappearing, chat pins, notification levels, scheduled, folders, quick replies, forward, themes | features 4 blocks | The `MODULA_MESSAGING_*` flags |
| Phone tab, in-chat call buttons, VoIP | `calls.enabled` (and protocol / participant checks) | `MODULA_CALLS_ENABLED` + TURN + signalling; then fix call-ID contract for keypad / Settings ID |
| Modula call ID row, keypad numeric calling | `calls.callIds.enabled` never decodes from `callIDs` | Contract alignment |
| In-app browser extensions | Probe path 404s | Alias or client path change |
| Native photo/video in chats | Client forces `photoVideo = false` | Product decision, then `MODULA_MESSAGING_MEDIA_ENABLED` |
| Link / poll / scheduled / location composer tools | `CreationCapabilities` conservative defaults | Re-audit live publish routes; not all are missing on the server |
| Multi-emoji reactions and “liked by” people lists | `multiReactionHTTP` / `reactionsListHTTP` false | Verified write + a identities-safe list (privacy!) |
| Community search, community analytics, some board widgets (weather, now playing, photos) | Client “coming soon” | New APIs, or local-only by design |
| Premium billing method, some creator insights (profile visitors) | UI copy | Billing adapter / insights fields |

---

## Open backend PRs (not required by today’s app)

Checked 29 Nov 2026. Useful later, but the current iOS binary does not depend on them.

| PR | Title | Why it might matter later |
|---|---|---|
| #237 | Daily digest data endpoint | No iOS digest consumer yet |
| #238 | Moliboo bonding & care streaks (migration 115) | Would extend Care, not inventory/search |
| #239 | Module ratings & reviews (migration 113) | Product Hub ratings |
| #240 | Module update feed (migration 120) | “What’s new” for installed modules |
| #241 | Saved items backing store (migration 114) | Parallel `/v1/me/saved-items`; does **not** replace `POST /v1/posts/:id/save` or `GET /v1/saves` |
| #242 | Account data export (ACCOUNT-EXPORT-01) | Second export implementation; `POST /v1/account/data-exports` already exists on `main` |
| #250–#252, #251 | Activity mirroring, notification trigger rules (121), admin-send include sender | Notifications product; iOS payload shape is already defined |
| #204, #191, #187, #170, #169, #236, #243–#246, #249 | Ops, auth hardening, docs, notifications web | Not iOS API gaps |

PRs **#199** and **#200** are closed; see the historical note in [Counts](#counts-29-nov-2026).

---

## Round-branch notes

No new server endpoints were introduced on the 29 Nov round branches. Server-relevant behaviour only:

| Branch | SHA | Server relevance |
|---|---|---|
| `origin/round/3` | `adbe146d` | None (composer animation / speed). |
| `origin/round/4` | `4979c847` | Hides profile Replies and Likes until APIs exist (`0d0bba8d`). Discover/Search cursors already on the server. |
| `origin/round/5` | `df90f950` | Browser tracker compile is local. Includes a flaky Moliboo *web game* test fix, not a new API. |
| `origin/round/6` | `bb2cb506` | Inbox Unread swipe uses `capabilities.markUnread` to choose server `POST …/unread` vs local-only. Accent-insensitive chat search is local. |
| local `round/7` | `32edfe51` | Layout tokens / even grids only. Not on origin at write time. |
| `origin/round/8` | `560c8b39` | Same as `main`. |
| `origin/integration/29nov` | `96373822` | Includes the round 4 profile-tab hide (and round 3–5). Merge of later rounds may still be in progress. |

---

## How to use this on the server

1. Confirm the production SHA and whether migrations **096, 097, 101, 106** (and 090) have been applied. Take a `pg_dump` and use `ops/deploy/greenfield-production.sh` only after Andy confirms — this document is not a deploy request.
2. To reveal the already-built iOS surfaces, set the [env flags](#flags-that-must-be-set-on-the-running-api) to `true` on that environment (start with mark-unread, story social, live comments, then features 4 and calls).
3. Align the two [contract mismatches](#contract-mismatches) (browser extensions paths; call IDs) before turning those features on, or the UI will still look broken.
4. Add the two [missing profile APIs](#missing-surfaces) (replies + public likes) when those tabs should come back.
5. Keep advertising everything through the existing capability probes. The app must not invent a capability the server did not declare.
