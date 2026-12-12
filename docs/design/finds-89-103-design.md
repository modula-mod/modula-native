# Finds 89–103 — what was built, what is parked (12 Dec 2026)

Native main verified live `86089860`. Open at start #621/#622; #631/#632
appeared mid-work and were rechecked — no file overlap except #622's one
hunk in `SettingsCategoryViews.swift` at line 176 (this PR edits ~1472).

## Built (real gaps only)

### 91 — Media-description reminder: was real, three holes closed
The contract exists: a description rides `POST /v1/posts` as the
attachment's `caption`, reads back as alt text, and the composer already
asked before posting. Holes: (1) images only — a video's description is
sent the same way and spoken by the player, so it was silently skipped;
now photos and videos, with the real count, audio/documents not nagged.
(2) "Don't Ask Again" was irreversible in the UI; Settings › Accessibility
now has the switch, one shared storage key, labelled as staying on this
iPhone (device preference, like dock sort; it does not sync). (3) the wire
capped the caption at 500 characters silently; one
`CreationMedia.descriptionLimit` for wire and editor, the editor shows the
count and Save waits over the limit instead of the post truncating.
**Not built:** "Mark decorative" (no decorative state on the server —
offering it would store nothing), synced preference, automated
descriptions, post-edit alt text. Those need the server fields first.

### 92 — Saved tombstone: the honesty bug fixed, the rest parked
Collections are real (server-backed, multi-collection, tombstone row).
But *any* fetch failure became "This post is no longer available" —
offline or a 5xx told people their saved post was gone. Now only an
envelope 404 for the post earns the tombstone (which retains no text or
author); everything else is "Couldn't load this post. Pull to try again."
**Parked:** Saved search, private notes, saved/published sorting. The
collection model carries only item IDs — no saved-at per item, no notes,
and client search over fetched posts would silently miss unfetched ones
and could index content after access is revoked. Needs server item
records (saved-at, note) and permission-aware search that re-checks
visibility, in that order.

### 95 — Accessibility: honest "Not declared yet"
No accessibility declaration is published in the listing contract
(manifest accessibility is `DECLARATIVE_ONLY` metadata the listing does
not expose; the frontend artifact's mandatory baseline is a publisher
declaration the client cannot see pre-install and is not common-task
tested). Information now says "Not declared yet" with why, only once the
listing has really loaded — never on a failed load, never "certified".
**Foundation for the real thing:** declarations by product/version/
platform from a Forge common-task matrix (claim a label only when all
common tasks complete), checklist history, attestation, search filters,
user correction reports, version drift (a new version does not inherit
the old declaration silently).

### 96 — Changelog: timeline was real, your version could vanish
Versions already show registry releases, dates, notes, trust, upgrade/
downgrade, no forced migration. Holes: the collapsed four rows could hide
the version you are on; nothing said what changed since yours. Now the
collapsed timeline always includes your version (server order kept),
tagged "Your version", plus "N newer versions since yours. Their notes
are below — staying on yours is fine." — counted from the registry's own
`direction`, revoked/quarantined excluded, never version-string maths.
Notes trimmed. **Parked:** structured Added/Changed/Fixed/Security
entries, permanent per-version deep links, changelog media, localisation,
in-module timeline, "security on older versions" lines — all need
structured immutable server records; today's `releaseNotes` is one
string, and parsing headings out of it would invent structure.

## Parked with exact foundations

- **89 Exclusive feed lists.** Custom feeds are real (`POST /v1/feeds`,
  identities/following/hashtag/topic/keyword rules, chrono, per-feed
  excluded authors, 20/20/20 limits). Missing is server work: an
  exclusive flag removing members from Home, a reply policy
  (followed/list/none) needing reply-parent data in feed queries, and
  proof safety/account notices are never excluded. A client-only filter
  would leak through pagination and other surfaces. Do not build a second
  list system beside custom feeds.
- **90 Inner Circle posts.** Post audience is exactly public/followers/
  private, fail-closed to Only Me; Stories have a capability-gated Close
  Friends. A post audience is a server visibility programme: audience on
  every post, checks across feeds, search, notifications, media URLs,
  likes, comments, shares, quotes and collections, private membership,
  removal semantics for already-seen content. One missed check leaks.
  Never market as encrypted; screenshots remain possible.
- **93 Teen safety alert — DESIGN REVIEW ONLY, nothing built or
  activated.** Family/teen settings routes exist; no verified teen status
  usable for DM safety was found in native, and the Live birthdate is a
  self-declared age gate for going live, not a safeguarding signal to
  reuse. Before any code: specialist safeguarding and privacy review
  (child-safety practitioner + data-protection), lawful basis and age-data
  minimisation, documented risk criteria with false-positive/false-
  reassurance analysis, first-conversation and route state (direct vs
  accepted from requests/spam), one-alert records, working block/mute/
  report with staffed moderation queues and escalation, sender never
  notified, no profiling beyond the defined criteria, regional law
  (UK Online Safety Act duties among them), and a decision on parental
  involvement that does not endanger the teen. Release or activation is
  Andrei's plus the specialists', never an overnight slice.
- **94 Forge Preview Circles.** No tester-group code. Needs membership/
  invitation/expiry/revocation, entitlement checks that cannot become an
  alternative distribution route around review and publishing gates,
  version assignment, consented screenshot feedback (sensitive by
  default), issue state/audit, link-abuse controls. Signer-dependent in
  practice: preview builds must be real signed releases.
- **97 Privacy-scrubbed crash reporting.** No MetricKit/crash code in
  native. Needs a consent design first, an allow-list payload with a
  readable on-device preview, client scrubbing *and* server scrubbing,
  fingerprinting without linkable IDs, retention/deletion, rate limits,
  creator access controls. Never call it anonymous unless it truly is;
  free logs, URLs, paths and content never leave the device.
- **98 Community localisation.** One `Localizable.xcstrings`; module
  localisation is declarative-only. Needs a string catalogue with context
  and versioning, glossaries, review roles/states, placeholder/plural/
  length checks, approved-only export, contributor credit and licence,
  vandalism moderation, no unreleased-string leakage. AI drafts labelled,
  never auto-published.

## 99–103 — module ideas, collected post-signer, not built

No dummy modules. In suggested order once real signed publishing exists,
each as a Forge contribution (React Native), manual entry first:
**103 Renewals** (smallest; bookkeeping-only, user-entered totals,
cancel-by, export; possibly inside Finance; no bank linking, no
auto-cancel, AGPL source is a lesson only), **100 Plants** (user-set
intervals, needs-water queue, undo; weather/identification only when
really connected), **101 Vehicle Log** (date-or-distance due, private
documents, estimates labelled), **99 Pet Record** (confirmed dates,
expiring revocable sitter handover of selected fields; no diagnosis),
**102 Gift Planner** (last: surprise leakage through notifications,
widgets and Moliboo context is the hard problem, not the lists).
Shared foundations they should not each reinvent: reminders, private
attachments, export, widgets, expiring grants.
