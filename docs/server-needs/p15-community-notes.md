# P15 — Community Notes: what the native client expects from Greenfield

**Status:** native built (branch `native/p15-community-notes`); server in progress
in parallel (branch `server/p15-community-notes`, migration **141**).
**Model:** X Community Notes — crowdsourced context on misleading posts; a note is
shown only when raters across viewpoints agree it is helpful (bridging algorithm).

## What the client already does

- Decodes a note tolerantly from the post payload (`communityNote` /
  `community_note` key) and renders it under the post text — in the feed
  (`PostComponents` / `ImmersivePostCard` via `PostExtras`) and in post detail.
  **Only a note the server marks shown is displayed.** A note with any other
  status stays invisible, however many ratings it has.
- Rating UI: the X three-way scale — Helpful / Somewhat helpful / Not helpful —
  optimistic with rollback on failure.
- Composer: "Add a Community Note" in the post menu (other people's posts only),
  1,000-character cap, one optional source link. A fresh note needs more ratings
  before it is shown; the sheet says so plainly.

## Endpoints the client calls (assumed contract — confirm or correct)

| Call | Method + path | Body | Response |
|---|---|---|---|
| List notes on a post | `GET /v1/posts/:postId/community-notes` | — | `{ data: [Note] }` (all statuses; the client picks the shown one) |
| Display (shown note) | `GET /v1/posts/:postId/community-notes/display` | — | `{ data: { postId, note: Note \| null, summary: { total, helpful, needsMoreRatings, notHelpful } } }` |
| Create a note | `POST /v1/posts/:postId/community-notes` | `{ body: string (1–1000 chars), sources: [url] }` | `{ data: Note }` |
| Rate a note | `POST /v1/community-notes/:noteId/ratings` | `{ rating: "helpful" \| "somewhat_helpful" \| "not_helpful" }` | `{ data: Note }` (fresh counts + `viewerRating`) |
| Eligibility | `GET /v1/community-notes/eligibility` | — | `{ data: { canContribute, reasons, accountAgeDays, minimumAccountAgeDays } }` |
| One note | `GET /v1/community-notes/:noteId` | — | `{ data: Note }` |

All responses use the `{ data: … }` envelope. Paths confirmed against the
sibling's tests (`services/greenfield-api/tests/community-notes.test.ts`,
2026-12-04 ~00:05) — no longer assumed.

Auth: list is a plain `GET` (works signed-out, like post reads); create + rate
are authenticated. Re-rating the same note overwrites the previous rating.

Confirmed from the sibling server branch (2026-12-04 ~00:05,
`packages/api-contracts/src/community-notes.ts` +
`domains/community-notes/service.ts` + `tests/community-notes.test.ts`,
migration 141):

- Create input is `{ body, sources? }` — the field is **`body`**, not `text`.
  Body 1–1,000 chars; up to 5 https sources (the native composer sends at most
  one); one live note per author per post (second note → 409); too-new account
  → 403.
- Bridging: a note is shown after **5 ratings** with a bridging score **≥ 0.6**
  (worst-pole prediction over all ratings); split ratings across viewpoints
  keep it unshown. The client never decides shown-ness itself.
- Contributor bar: account active and at least **7 days old**
  (`minimumAccountAgeDays: 7`); reasons `account-not-active` /
  `account-too-new`. The composer checks `GET /v1/community-notes/eligibility`
  on open and explains the bar when it fails; the server still enforces it on
  submit.
- Validation (server 400s): empty body, body over 1,000 chars, non-https
  source, malformed source URL, more than 5 sources, sources not an array.
  The composer caps at 1,000 chars and only accepts https source links.
- Ratings are account-private (`viewerRating` only for the rater); aggregate
  counts are public. A user cannot rate their own note (server rejects).
- Open question left: is the shown note also embedded in the post payload
  (`communityNote` key)? The client already decodes it when present, and
  fetches the display endpoint in post detail when it is not.

## Note payload shape (what the client decodes)

```json
{
  "id": "note_…",
  "text": "…",
  "author": { "displayName": "…" },
  "createdAt": "2026-12-04T23:00:00.000Z",
  "status": "helpful",
  "shown": true,
  "helpfulCount": 12,
  "somewhatHelpfulCount": 3,
  "notHelpfulCount": 1,
  "viewerRating": "helpful",
  "sources": ["https://…"]
}
```

- `status`: `"helpful"` (shown — bridging passed), `"needs_more_ratings"`,
  `"not_helpful"`. The client also accepts `currently_rated_helpful` /
  `currently_rated_not_helpful`.
- `shown`: explicit bridging flag. When present it wins; when absent the client
  treats `status == "helpful"` as shown.
- `viewerRating` may be absent when signed out or unrated.
- The client also tolerates `snake_case` keys (`helpful_count`, `created_at`,
  `viewer_rating`, `note_id`) and a nested `ratings: { helpful, somewhatHelpful,
  notHelpful }` object.
- Embedded in the post payload, the client reads `communityNote` (or
  `community_note`): the single **shown** note for that post, or nothing when no
  note is shown. The list endpoint is for detail/ratings views.

## Rules the server owns (client assumes)

1. **Bridging:** a note becomes `shown` only when raters across viewpoints agree
   it is helpful. The client never promotes a note itself.
2. **One shown note per post** (X behaviour): the embedded `communityNote` is the
   shown one; other notes stay in the list endpoint only.
3. **Limits:** note text 1–1,000 characters; sources are URLs (the client sends
   at most one from the composer; the server may accept more).
4. **Authorship:** a user cannot rate their own note (server rejects); the client
   does not enforce it.

## Flags to flip when the server ships

In `PostBackendCapabilities.swift` (native):

- `communityNotesRate = false` → `true` once `POST /v1/community-notes/:noteId/ratings` is live.
- `communityNotesCreate = false` → `true` once `POST /v1/posts/:postId/community-notes` is live.

`communityNotesRead` is already `true`: notes light up the moment the server
emits a shown note in the post payload. Until the flags flip, the rating buttons
are hidden and the menu entry stays out, with the honest "isn't available yet"
wording — the same pattern as `pollVote`.
