# Round 11 — what the iOS app needs from the server

Every item below is already wired in the app and gated on a capability flag, so it stays hidden
or read-only until the endpoint exists. Turn the flag on (or advertise it) once the route is live.

| Feature | Capability flag (iOS) | What the server needs |
|---|---|---|
| Post polls: show | none (renders when present) | `poll` object on post payloads: `{ id, question?, options: [{ id, text, votes }], viewerVotes: [optionId], multiple: bool, closesAt?: ISO8601, closed?: bool }` |
| Post polls: vote | `PostBackendCapabilities.pollVote` | `PUT /v1/posts/:id/poll/vote` body `{ optionIds: [String] }` → `{ post }` with fresh tallies and `viewerVotes`; 409 when closed |
| Quote posts: show | none (renders when present) | `quotedPost` on post payloads: `{ id, author, text?, createdAt, media: [{ thumbnailUrl }], deleted?/unavailable? }` (send a tombstone, never omit, when the original is deleted or hidden) |
| Quote posts: create | `PostBackendCapabilities.quotePostCreate` | `quotedPostId` accepted on `POST /v1/posts`; `quoteCount` kept on the original |
