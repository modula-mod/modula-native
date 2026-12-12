# Finds 60 + 63 + 65 — built, and what is parked (12 Dec 2026)

Entries: X_UI_INSPIRATION.md 04:00 run. Inspiration only; no code or
text copied from any source.

## 60 Eligibility-ruled tips (built, two tips)

No TipKit existed. Built: one-a-day budget (`displayFrequency .daily`),
three displays maximum each, real-behaviour eligibility, action retires
the tip, Help → Replay tips, and account-change suppression plus a
queued datastore wipe (TipKit has one app-wide store and
`resetDatastore()` only takes effect before `configure()`, so a fresh
identity sees no tips until the next launch — stated in code, not
hidden). Tips: search Settings by task (three visits, never searched);
Saved folders (five saved posts, no folder).

Parked: more tips only with a real signal and a quiet surface each —
never calls, composers, security flows, or a thread being read. A tip
for a feature behind a flag or a module not installed needs that state
as a parameter first. TipKit appearance on Modula's glass needs a phone
check; no custom tip style was invented unbuilt.

## 63 Settings search scope and value (built, verified subset)

Already real: registry, synonyms, breadcrumbs, eligibility, exact
anchor, did-you-mean, recents. Added scope only where the write path was
verified (UserDefaults = This phone; server record = Your identity;
mixed roots and information pages claim nothing) and current values only
from truth this phone holds (appearance, Data Saver, feed open mode,
video quality, autoplay, creator audience, tab count).

Parked, exactly: server values in results (Quiet Hours, social
notifications) need the preferences loaded for this identity before
search states them — mirrors can be absent or stale; a Module scope and
"Available to install" results need the dynamic per-module route to
become a registry destination with install state, which eligibility
deliberately fails closed today; permission-required labels need a
permission field in the registry; saving/saved/failed belongs on the
server pages where writes happen (local writes are synchronous).
Appearance note: Settings writes it on this phone; applying a profile
assembly can overwrite it from a server snapshot — "This phone" is the
write the person is about to make, not a promise nothing can replace it.

## 65 Stable threaded reading (gaps closed)

Already real: one reply level (replies to replies flatten to the root),
capped indent, jump-to-parent with flash, cursor pagination, search and
filters, top-level "N new comments" pill. Block/mute filtering was not
audited in this slice. Gaps closed: live updates no longer
insert replies into a thread being read (edits/deletions apply, arrivals
wait behind that thread's pill); the poll path does the same; showing new
comments merges page one instead of dropping threads and older pages; an
explicit refresh reopens open threads.

Parked: permalinks to a comment (needs a route that lands on a comment
id, and the server to resolve its post/page); tombstones for a deleted
root with live replies (server shape decision — today the root simply
stops arriving); a focused-branch view (one reply level makes it a
sheet, not a tree — worth doing only if nesting ever deepens); preserving
the exact scroll anchor when new roots merge above the reader (SwiftUI
list identity keeps rows, but the offset behaviour needs a phone check
before claiming it).
