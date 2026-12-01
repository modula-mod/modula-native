# Server needs: backgrounds and effects (round 8)

Everything in round 8 works **on this device only**. Nothing calls the server or needs a new route.
This doc lists what the backend (modula-mod/modula-latest) would have to add to make these features sync,
show up for other people, or be turned on per account.

Rule for every item: the app shows the synced or shared version **only when** `/v1/capabilities` (or the
matching capability block) advertises it. Until then it keeps today's local behaviour.

## 1. Chat wallpaper sync (per chat + default)
- **Now:** `messages.wallpapers.v1` (chat id → theme raw value), `messages.wallpaper.default.v2`,
  dim/blur in `messages.wallpaper.styles.v2`, photos under Application Support/ChatWallpapers. All in UserDefaults or files.
- **Needed:** a per-user, per-conversation preference store, for example:
  - `GET /v1/me/chat-preferences` returns `{ default: {theme, dim, blur, photoAssetId?}, chats: { <conversationId>: {...} } }`
  - `PUT /v1/me/chat-preferences/{conversationId}` (and `.../default`) with the same shape.
  - Photo wallpapers: an upload slot in the existing media upload flow, returning `photoAssetId`. Private to the owner, never shown to the other person.
- **Capability:** `messaging.wallpaperSync: true`.
- **Theme values** the server must accept as opaque strings: `none, graphite, dusk, ocean, meadow, sand, ember, spectral, photo,
  aurora, waves, forest, rain, snow, starry, sunset, fireflies, sakura, timeOfDay, lagoon, nebula, lava, sorbet, midnight, citrus`.
  Unknown values must be stored and returned as-is, so newer clients can add themes.

## 2. Shared chat backgrounds (both people see it)
- Optional, later. The conversation would get `background: {theme, setBy, setAt}` and send a system message
  "Andy changed the chat background" over the existing realtime channel.
- **Capability:** `messaging.sharedBackground: true`. This is separate from item 1, which is private.

## 3. Message effects (sender picks an effect)
- **Now:** effects are computed on the receiving device from the text. Words like "congrats", "happy birthday", 🎉 and
  ❤️ trigger confetti, hearts or stars, so both sides see them without any server change.
- **Needed for an explicit "Send with effect":** an optional `effect` field on the message payload
  (`confetti | hearts | stars | sparkles`, max 16 chars). It is stored, echoed in history and pushed in realtime events.
  Old clients ignore it.
- **Capability:** `messaging.messageEffects: true`.
- **Push:** no change. Effects never play from a notification.

## 4. Effects intensity (Off / Subtle / Full)
- **Now:** `display.effectsIntensity.v1` in UserDefaults. It's included in the device settings backup through the `display.` prefix.
- **Optional sync:** add `effectsIntensity` to the user preferences document if one is ever synced. It isn't required,
  and is arguably per-device (an old phone may want Subtle).

## 5. Milestones and celebrations
- **Now:** the Board streak milestone confetti (3, 7, 14, 30, 50, 100, 200, 365 days) uses the local streak and
  `board.streak.celebrated`.
- **Needed for cross-device streaks:** `GET /v1/me/streak` → `{ days, lastActiveDate, celebratedMilestone }` and
  `POST /v1/me/streak/celebrated {milestone}`, so a milestone celebrates once across devices.
- **Capability:** `engagement.streaks: true`.

## 6. Profile backdrop (no cover photo)
- **Now:** profiles without a cover draw the aurora fallback. The cover photo gets a small motion parallax (local, visual only).
- **Needed for a chosen animated backdrop that others see:** a profile field `backdrop` (palette id such as
  `lagoon | nebula | lava | sorbet | midnight | citrus`, or null), editable in Edit Profile and returned on profile reads.
- **Capability:** `profile.backdrop: true`. The client only offers the picker when this is on.

## 7. Story backgrounds
- **Now:** text-story backgrounds (including the new Lagoon, Nebula, Lava Lamp, Sorbet, Midnight, Citrus and Holo) are baked
  into the uploaded image, so no server change is needed.
- **Optional:** accept `backgroundId` in story metadata for analytics or re-editing. It isn't required.

## 8. Moliboo (2D)
- **Now:** petting Moliboo on the Board floats 2D hearts. It's purely local.
- **Optional:** count pets toward Moliboo care or XP. That needs a `POST /v1/moliboo/interactions {kind: "pet"}` with
  rate limiting, behind `moliboo.interactions: true`.
