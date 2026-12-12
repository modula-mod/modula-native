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
