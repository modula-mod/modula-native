# Find 494 - SwiftUI Cause & Effect profiling runbook (no measurements yet)

Status 2026-12-15, native main 0f426a32: NOTHING here has been measured.
No Mac or device build was run for this change (combined build owns the
Mac), and a simulator result would not be phone proof anyway. This is the
harness and the rules so the first real session produces evidence instead
of guesswork. Existing signposts (`ModulaSignpost`, subsystem
digital.modula.app.native: Launch, LaunchToFeed, Bootstrap, FeedFirstPaint,
ChatOpen, Request, ImageDecode) and PERF_PLAN.md are the timeline anchors;
this adds the SwiftUI cause-and-effect layer on top, not a second system.

## Hard rules

- Physical iPhone only, Release configuration, same phone/account/data for
  before and after. Record iOS, Xcode, app SHA, thermal and Low Power state.
- `ios/scripts/profile-swiftui.sh` refuses a missing or simulator-looking
  device id, refuses a template xctrace does not list, and never builds or
  installs: the app must already be installed by the normal combined loop.
- One interaction per trace. Launch hierarchy noise is its own trace.
- Mode comes from the label (review 6343195820). `home` is the cold launch
  and the script records it with xctrace --launch of the installed app by
  bundle id (digital.modula.app.native, MODULA_BUNDLE_ID to override):
  swipe Modula away first, phone unlocked, do not tap the icon. Every other
  label attaches, so Modula must already be running in the foreground,
  stopped just before the interaction. --attach can never record a cold
  launch, which is why the first version of this harness was blocked.
- UNPROVEN ON A MAC, stated plainly: no Mac run has happened, so the default
  template name "SwiftUI", the exact shape of "xctrace list templates" and
  the --launch bundle-id form are unverified. The script trims each listed
  line before an exact match and, on a miss or a list failure, records
  nothing and prints xctrace's own output; pass the exact template name as
  argument 3 and write what this Mac actually listed here, in the first
  session, before trusting a trace. `ios/scripts/profile-swiftui.test.sh`
  (fake xcrun, runs anywhere) proves only the launch/attach branching,
  trimming, loud template failure and simulator refusal.
- A fix is called done only with before/after counts from the same script:
  long view-body updates, representable updates, other updates, and the
  invalidated bodies the gesture or state change caused. No counts, no claim.

## Scripts (six traces, in this order)

1. Home (`home`, launch): cold launch to first feed row, touch nothing
   else. Launch only; scrolling is the next trace, not this one.
2. Home scroll (`home-scroll`, attach, app already on Home): a 10 second
   scroll and one tab switch away and back.
3. Chats (`chats`, attach): open the longest chat, scroll to top and back,
   type one sentence (composer invalidation), open and close chat info.
4. Product Hub (`product-hub`, attach): open, scroll the catalogue, open
   one module page, back.
5. Board (`board`, attach): open, one jiggle-mode drag, one wallpaper
   change.
6. Moliboo (`moliboo`, attach): open World, idle 10 seconds (animation
   invalidation), one tap interaction.

For each: note the state or gesture the Instruments SwiftUI track blames,
the bodies it invalidated, and whether a row read a whole array or built a
formatter or string in body. Granular per-item state and cached strings are
the expected fix shapes; anything else needs its trace attached.

## Static audit done without a trace (2026-12-15)

- Already cached: ActivityRelativeTime, ModulaTimeFormat.relative,
  MessagesViews relativeFormatter, ProfileCountFormatter, Home date chip.
- Fixed here, evidence in code: `InstalledModulesPanel.recentOpenedLabel`
  built a RelativeDateTimeFormatter inside the recents ForEach on every
  body pass; now one MainActor cached formatter, same locale and style.
- Deliberately not touched without a trace: export/legal/repository
  formatters (not row bodies), lazy Nodus stores (PR 765, separate files,
  no overlap), and every "granular state" refactor - the trace names the
  invalidated bodies first.

## Results table (fill only from traces)

| Surface | SHA | Device/iOS | Long bodies | Representable | Other | Blamed cause |
|---|---|---|---|---|---|---|
| Home (cold launch) | - | - | - | - | - | not measured |
| Home scroll | - | - | - | - | - | not measured |
| Chats | - | - | - | - | - | not measured |
| Product Hub | - | - | - | - | - | not measured |
| Board | - | - | - | - | - | not measured |
| Moliboo | - | - | - | - | - | not measured |
