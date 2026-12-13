# Alive Moliboo A0 — Genesis-only resident (PR only)

Live at start (2026-12-12 ~20:11 GMT): native main `5cb3d67e`; #660, #674,
#676 and #683 all still OPEN, none merged. #676/#683 touch
`ModulaMascotHost.swift` / Settings / Wardrobe / Presence — this slice
deliberately touches none of those files, so it can land before or after
them; the composer/Home mascot surfaces they own still need the resident
reroute in a follow-up once they merge (listed below, not claimed done).

## Verified server truth (code read, no production data)

Genesis births one Personal with `character_id: null`, `name: null`, DNA
bodies `puff/sprite/orb/wisp/cub`, unique lineage and a certificate in the
birth transaction. There is no catalogue character key — so the resident
figure is drawn from DNA, never a catalogue kind. Fresh-account proof here
is fixtures/code only; no account was created and no production data read.
Nebbi: no read-only production check was done (not safe/needed for a PR);
records still do not prove Andrei's Genesis is mapped to #072.

## Built

- Resident authority (`MolibooResidentState`): signed-out / loading /
  not-born / failed / Genesis resident. Care + Personal-memory ids are the
  Genesis registry id only. `MolibooCataloguePreview` cannot carry care,
  memory or resident dressing.
- Born unnamed: `displayName` never falls back to form/catalogue name;
  "Your Moliboo" / "Not named yet"; first naming free and skippable in the
  existing birth reveal (server birth → DNA reveal → name-or-skip →
  certificate → home, honest retry, no local fabrication). Persona never
  invents a name.
- Onboarding starter picker deleted; birth promise + finale say the
  Moliboo will be born with the account. Nothing writes the kind key there.
- World: stage is the DNA resident (or honest placeholder), identity is
  "Yours · bonded", all care/life/game/feeling/check-in records key to the
  registry id, unresolved records nothing, catalogue is "Meet Moliboos" /
  preview-only, preview changes touch no care or stage.
- Nodus: `composer.mascot.kind` (and its old Pip default) can no longer
  become the Personal persona/memory; Genesis persona applied explicitly.
- Catalogue states: Yours · bonded (Personal only), Meet, Earnable only
  with a real rule, Unlockable Specialist only with bench+entitlement
  (neither exists — Ember/Sprout not consultable), Collectible only with
  ownership, drafts Not yet available. Collection tiles preview only.
- Account purge: outfit/presets/progress-coins/customs/celebration/
  profile/modes/greeting/onboarded + greeting/genesis-completion prefixes,
  with care/wardrobe/progress/customs singletons reset in memory first.
- `MolibooLegacyMigrationInventory`: read-only device inventory (preview
  kind, outfit, presets, progress/coins, customs, legacy care ids).
  Migrates/grants/deletes nothing.

## Not done / decisions for Andrei (merge blockers, plainly)

1. **Nebbi / existing accounts**: merging this flips World to the DNA
   resident. Before merge, Andrei decides: grandfather a one-time
   form/collectible for legacy kind (e.g. his Nebbi), or DNA for everyone.
   Never silently rewrite certificate/DNA. Legacy care keyed by kind is
   inventoried, not moved.
2. Local wardrobe/customs/coins migration and currency ledger.
3. OD-007 certificate status; canon 100 vs 215 mapping (no renumbering).
4. Remaining kind surfaces to reroute after #676/#683: composer mascot
   host, Home/Board companion art, Studio/Wardrobe dressing (still
   preview-kind wardrobe), Settings Moliboo, profile showcase, stickers,
   celebrations art, assistant kind. They must not be described as the
   resident until rerouted; care/memory authority is already Genesis-only
   in World/Nodus.
5. Name Change Scroll / inventory is I1, not this slice; rename in Studio
   is still the existing free Genesis rename until Andrei decides the
   correction allowance and scroll source.
6. DNA figure is the honest A0 drawing; A2 rig + human charm test decide
   the alive art. No phone check claimed.

## Review fix (6315236991, main 41a277c7 merged in; #660/#674/#676/#683 merged)

`MolibooResidentState` is now the actual input: World reads it alone, and
`MolibooResidentCenter` shares one server read with Home, Board, Quick
Access, Moliboo settings and empty art (reset on account change).
Signed-out/loading/not-born/failed have distinct honest copy, a failed
retry, no bonded claim, no care/composer/stats. Empty-id care blocks at
entry (perform/photo/check-in/game/interact report failure, nothing
written). Preview is local `@State` in World/Collection/Settings/Welcome:
taps open a read-only catalogue detail, write no kind key, and no resident
surface reads it; crowns/In Studio/canUse filters gone, state labels shown.
Header, accent, mode, celebration, stickers, Studio and photo are DNA
resident (wardrobe dressing said not-ready, never catalogue clothes).
Nodus replaces automatic kind/stale Genesis personas, preserves user
personas, and applies Genesis to new/duplicated/selected chats. Banner
unnamed fixed; Home/Board care+names by registry id; `composer.mascot.ootd.`
purged; Pip defaults removed from composer/wardrobe/shell/sidebar and
unknown mascot selection is off.

Still flagged, NOT claimed: Nebbi/existing accounts, legacy
wardrobe/customs/coins, OD-007, canon 100 vs 215. A pre-existing legacy
kind value can still show the old composer/Home-companion mascot and the
classic kind wardrobe/assistant/profile showcase remain legacy surfaces
pending that decision — previews can no longer create or change it, and a
fresh account gets no Pip. **Named regression:** the DNA figure is static
(no bounce/gaze/breath/care-profile motion); hints and Studio now say so.
A2 owns the rig. Draft only.

## Accepted recommendations applied (2026-12-12 22:38)

Main b248335e merged in cleanly. Decisions 2, 16 and 17: device coins are
retired in code, not just hidden — comments, reactions and achievements mint
none, the random daily chest returns nothing and is never available, the
device coin shop sells nothing, and the Board shows no coin balance or chest.
The legacy balance field still decodes and stays in the read-only inventory;
it is never converted to server money. Wardrobe returns as server inventory;
the classic kind Studio remains DEBUG-only and server character equip is
collectible/preview only in this slice. Any future coins are an earned-only
server ledger, or none; no RNG rewards.

Decision 3, verified against moliboo_registry.json: 215 unique numbers,
001-100 the First 100 canon (100), 101-115 Legends (15), 116-215 Series 2
(100). That is the mapping; nothing is renumbered. Note the registry header
calls 001-100 Originals while the master-doc families name only 001-025 The
Originals — labels to reconcile in copy, numbers unchanged.

Decisions 19: sealed chapters hidden even from greetings and never simulate
the dead are recorded doctrine; no sealed-chapter or deceased-simulation
surface exists in this slice, so nothing here implements or violates them.

STILL BLOCKED, plainly: question 1 was marked personal (star) in
QUESTIONS-FOR-ANDREI.md, and that file says accept-all covers everything
except the starred personal ones, including Nebbi. The read-only Nebbi
mapping check was not done: it would need Andrei account credentials or a
production database query for his data, neither of which this work may use.
Nothing was rewritten. Merging this PR would flip existing accounts to the
DNA resident, so it stays draft until Andrei answers question 1 himself
and the mapping is checked by a route he authorises. OD-007 also remains
unresolved by number only.

## Resolved (2026-12-12 22:50, A3 note)

The STILL BLOCKED paragraph above is history, not current state. Andrei
answered question 1 himself at 22:50 — "DNA resident for everyone" — a
fresh independent review (6316032470) was MERGE-READY on 6d790c28, and
#698 merged as main 8b76fd59. The read-only Nebbi mapping check was still
not performed (it needs Andrei's own route); nothing was rewritten, and
his resident is whatever his server Genesis record already says. OD-007
remains unresolved by number only. A3 wires the alive family rigs to this
resident in World; small surfaces (composer, Home, Studio, Settings)
still show the static DNA figure and say so.
