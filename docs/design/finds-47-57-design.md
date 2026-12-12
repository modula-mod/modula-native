# Finds 47–57 — what was built, what is parked and exactly why

12 Dec 2026. Built in this PR: 49 (chats badge), 54 (Yours dynamic
shelves), 57 (reschedule + retry backoff + honest timing copy). The rest
is recorded here rather than faked. Sources are in the living inspiration
file; everything below is an original Modula adaptation.

## 49 — Focus filters: mostly already real, remainder blocked by file ownership

Already on main: an iOS Focus filter intent (`ModulaFocusFilter`, no
entitlement needed), Settings → Focus (hide badges, dim Activity, allow
mentions), Activity dimming with a mentions exception, and the active
state shown as the Do Not Disturb dot with reachability (Online Focus /
Idle / Invisible) checked independently. This PR closes the one gap in
free files: Hide Badges quietened Activity only, so the unread-chats
count interrupted through the Focus.

Not built, and why:

- **Filtering chats, modules or Home widgets by Focus.** Every surface is
  owned by an open PR tonight (Chats #615, Home #623, Activity and
  Settings #622, shell #618), and there is no per-identity rule store to
  filter *by* — which conversations or modules belong to a Focus is a
  user choice Modula does not yet ask. Inventing the rule (muted = hidden,
  say) would hide things nobody asked to hide. Design when built: opt-in
  per-Focus lists, active Focus always named on the filtered surface with
  a one-tap "show everything", urgent paths (calls, message requests)
  never filtered, nothing deleted or marked read by filtering.
- **The system TabView badge in `RootView`** still computes chats
  unquietened; Modula's own bar is fixed here. `RootView` is #618's file —
  one line to align after it lands, for the configuration where the system
  bar shows.
- Per-Focus *different* rules: iOS runs the same intent per Focus, so
  distinct parameters per Focus are possible, but Settings holds one
  quiet profile today. A second profile is a product decision, not a fix.

## 54 — Dynamic shelves: real state only

Gubic's own home is #621 (Continue playing, Friends) and its Discover
already shelves server-named Featured / New releases with empties omitted.
This PR shelves Hub **Yours** from state the Hub verifiably holds: offered
updates, then kinds once the library is large. Parked shelves and their
exact missing contracts: **unplayed** (play counts live on Gubic library
items, not Hub items; absence from this iPhone's recents does not mean
never opened), **multiplayer** (no player-count field on a game),
**recently updated** (no release date in the catalogue list),
**user-made filter collections** (needs a saved-rule store, sync and an
editor — a feature, not a shelf), **low-performance mode** (Reduce Motion
and data-saver already exist; a Hub-specific mode needs a measured problem
first).

## 57 — Scheduled messages: already local, two gaps closed

Already on main: on-device queue, visible per-chat list, cancel, retry,
send now, account-switch purge, and encrypted chats refused outright
(including items scheduled before a chat became encrypted — flagged, never
sent as plaintext). This PR adds reschedule, a retry backoff (a 45-second
outage used to burn all three attempts), and copy that admits the
dispatcher runs while Chats is open, not "while Modula is open".

Parked: **app-wide dispatch** (the modifier hangs on the messages root,
#615's file; the shell is #618's — move it once either lands, it is one
line and the store is already a singleton), **a see-all queue across
chats** (same files), **In-Mail schedule** (In-Mail has drafts and
idempotent send is server #439, unmerged; scheduling on top of a send path
still being made idempotent risks double mail), **background exact-time
send** (iOS does not offer it; a server-held queue would put message text
on the server and is a privacy decision, and E2EE content must never go
there), **encrypted-at-rest queue** (the queue is plain UserDefaults for
non-encrypted chats, like drafts; moving both behind the app-lock key is
one persistence programme, not a drive-by).

## 47 — Stackable moderation labels: parked, server programme

What exists: muted words (Home), community blocked words, blocking and
reporting paths. What a label service needs before any native UI is
honest: a registry of label providers with identity and accountability,
signed label records, subscription state, per-label hide/blur/show
resolved server-side or shipped with content, report queues routed to the
provider, appeals, an audit trail, and abuse controls against malicious
or defamatory labelling — plus Andrei's decision on the platform baseline
that no subscription may go below, and whether third parties may run
providers at launch at all. A native "filter packs" screen over none of
that would be theatre.

## 48 — Photo stacks and document shelves: parked, needs a media library

Modula has pickers and attachments, not a photo library of its own: no
PHAsset browsing surface, no similarity/OCR pipeline, no reversible
metadata store. Building stacks means a Photos-permission surface first,
on-device similarity (Vision feature prints), and careful rules for
sensitive documents (IDs, receipts) — never auto-delete, never upload for
classification, unstack always. That is a module-wave candidate (a Photos
module exists as a repo) after the signer, not a native drive-by.

## 50 — Builder remix with licence: parked, and one live warning

No contribution fork exists natively (profile-arrangement fork and reel
remix are different things), and the catalogue list carries no licence or
source-availability field, so nothing can yet say "this may be remixed".
Prerequisites: licence + source visibility in the product standard and
catalogue contract, a server fork that copies only what the licence
permits (never secrets, never closed contributions), provenance and
attribution carried into the draft, namespace rules for the fork, and
review treating a fork as a new submission.

**Warning found while auditing:** the native module project generator
writes `licence: MIT, declaredByPublisher: true` into every generated
product document, with no licence choice anywhere in Developer Studio and
no LICENSE file emitted. A publisher has declared nothing. Not changed
here because the schema may require the field and the right default is
Andrei's call — but it should be a real choice (including closed) before
any remix work trusts that field.

## 52 — Shared activity in calls: parked, realtime programme

Calls exist (signalling, media engine, PiP); there is no screen share, no
synced playback, no shared-state channel, and no rights model for co-play
or co-browse. Needs: a data channel with consent and a visible sharing
state, per-product "may be shared" rights, E2EE boundary decisions (what
the call encrypts versus what a game server sees), bandwidth adaptation,
and leak controls (notifications, other identities) during share.

## 55 — Collectible slots: partly real, commerce parked

Identity avatar frames and badges already exist with a preview, and
Moliboo cosmetics have stable wardrobe IDs. What does not exist is a
cosmetic entitlement store: distinct slots (frame, card effect, nameplate)
as owned items, permanent versus time-limited terms, refunds and consumer
rules, original art, and moderation of third-party cosmetics. Selling
slots before entitlements, payments and terms are real would be fake
commerce; the design rule worth keeping is small-size and light/dark
preview on your own identity, and terms labelled before purchase, never
after.
