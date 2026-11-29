# Round 11 — what the iOS app needs from the server

Every item below is already wired in the app and gated on a capability flag, so it stays hidden
or read-only until the endpoint exists. Turn the flag on (or advertise it) once the route is live.

| Feature | Capability flag (iOS) | What the server needs |
|---|---|---|
| Post polls: show | none (renders when present) | `poll` object on post payloads: `{ id, question?, options: [{ id, text, votes }], viewerVotes: [optionId], multiple: bool, closesAt?: ISO8601, closed?: bool }` |
| Post polls: vote | `PostBackendCapabilities.pollVote` | `PUT /v1/posts/:id/poll/vote` body `{ optionIds: [String] }` → `{ post }` with fresh tallies and `viewerVotes`; 409 when closed |
| Quote posts: show | none (renders when present) | `quotedPost` on post payloads: `{ id, author, text?, createdAt, media: [{ thumbnailUrl }], deleted?/unavailable? }` (send a tombstone, never omit, when the original is deleted or hidden) |
| Quote posts: create | `PostBackendCapabilities.quotePostCreate` | `quotedPostId` accepted on `POST /v1/posts`; `quoteCount` kept on the original |
| Story music: real tracks | none yet (sticker picker shows a placeholder list and a "coming soon" flash) | A licensed track search `GET /v1/music/search?q=` → `[{ id, title, artist, artworkUrl, previewUrl, durationMs }]`, and `music: { trackId, startMs }` accepted on story create so viewers can play the clip |
| Story stickers: interactive | none yet (stickers are baked into the image) | Poll/question/quiz/slider stickers need `stickers: [{ kind, x, y, payload }]` on story create plus `POST /v1/stories/:id/stickers/:stickerId/respond` and per-sticker tallies for the author |
| Trending tags | uses existing `discover topics` | Already live; when it returns nothing the app falls back to hashtag counts from posts on the device (labelled "Seen in your feed" / "From posts you've seen") |
| Grouped notifications | none (grouped on device) | Optional: `groupKey` and `actorCount` on activity items so "Alex and 12 others liked your post" stays exact when older events aren't paged in |
| Follow suggestions | uses existing `discover people` | Optional: a `reason` string per suggestion ("Followed by Sam", "In Swift Builders") to show under the name |
