# Round 12: what the iOS app needs from the server

Calls UI in round 12 is client-side only. Nothing places a call on its own: every call goes through
`CallsActions.call`, which checks `CallsCapabilities.allows(kind)` (from `GET /v1/messaging/capabilities`)
and shows "Calling is coming soon" otherwise.

| Feature | Capability flag (iOS) | What the server needs |
|---|---|---|
| Reconnecting banner countdown | `calls.reconnectGraceMs` (already parsed, default 30 000) | Send the real grace window in the `calls` capability block so the countdown matches when the server ends a dropped call. Optional: a `reconnectingSince` timestamp on `call.updated` so a banner opened mid-reconnect starts from the right second. |
| Call Details outcome | none (uses `CallDto`) | Keep `terminalReason` and `durationMs` on history items; a stable `terminalReason` vocabulary (`no_answer`, `busy`, `declined`, `network`, `cancelled`) would let the app say *why* a call failed instead of "Failed". |
| Decline & Message | none | Nothing needed: it ends the ring through CallKit and opens the existing 1:1 chat; no message is sent. Optional: `declineReason: "message"` on the end request so the caller sees "Sophia will message you". |
| Call back from Recents / Details | `calls.enabled` + `audio`/`video` | Nothing new; uses `POST /v1/calls` as today. |
| Video captions | none | Captions show only when the media has a legible track. For uploads, the media pipeline would need to keep or generate WebVTT/CEA-608 tracks in the HLS output (`#EXT-X-MEDIA:TYPE=SUBTITLES`). |
| Scrubbing preview | none | Live scrubbing seeks the stream itself. For a thumbnail strip on slow links: an I-frame playlist (`#EXT-X-I-FRAME-STREAM-INF`) or a sprite sheet + VTT per video. |
