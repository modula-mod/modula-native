# Moliboo equipment — E1 cosmetic, E3 Gubic gear opt-in

Tools and schemas only (2026-12-12). Nothing here is in the app, no item
exists in any catalogue, no game consumes gear, no server stores a profile
or issues a loadout, and no stat may be shown to a person today. Design:
`MOLIBOO_INVENTORY_SCROLLS.md` §10.1/§10.5. Stacked on the A1 rig
(`../rig/`, PR #697) because fit is defined by its family anchors.

## E1 — playful cosmetic equipment, honest anchors, no stats shown

`modula.moliboo.equipment.1`: main hand, off hand, head, body, back, feet,
amulet, waist charm. The anchor is derived from the slot, never declared by
the item, and a family fit holds only where the A1 rig *requires* that
anchor — hands are `groundedBlob`/`cub` only, feet add `objectRigid`, so no
sword floats beside a puff and no wisp grows boots. `fitsRig` additionally
checks the anchor in a specific rig once A2 rigs exist; existing wardrobe
fit rules stay authoritative in the app.

Kinds are a closed playful enum (practice sword, bubble wand, Spoon-shaped
`spoon`, umbrella shield, mushroom-capable helmet, cape, boots…): no
realistic firearm kind exists. Name/art tone remains Forge human review.
Expression attributes only — material, glow, trail, sound/flourish/set
reaction/photo pose refs. Rarity is scarcity, never power. The optional
+1..+5 ladder is the exact deterministic visual ladder, with no chance,
failure or destruction field. Unknown keys are refused at every level, so
stats, price, intelligence, bond, luck, code and certificates have nowhere
to hide. V1 items are bound; trading is Andrei's undecided D2/D3.

`validateLoadout` is one item per slot, all fitting the family. Ownership
is deliberately not checked: that is I1/I2 server truth, not a tools claim.

## E3 — opt-in Gubic gear schema only

`modula.gubic.gear.1`: a game declares `none`, `cosmetic`, or `gear`.
None/cosmetic declarations cannot carry stats, caps or scaling at all —
chess stays chess, a runner shows the cape and ignores Might. Gear names
schema v1, accepted slots, a subset of Might/Guard/Agility/Heart/Spark
(no Luck), a positive cap per stat, a scaling curve with a floor of at
least 0.5 (a gearless companion is never a broken build), and per-mode
treatment. Ranked/leaderboard full gear needs an explicit gear game **and**
a separate ladder; otherwise normalised or cosmetic.

`modula.moliboo.gear-profile.1` is a separate, server-defined document, so
the cosmetic item a creator submits carries no numbers and Forge review
checks the budget like a permission. Provisional tier ceilings (4/6/8/10/12,
set synergy ≤2, enhancement ≤+1 total at +5) are **not live balance** — E2's
real game and balance test must prove or replace them. No rarity field, no
bought source (paid gear is Andrei's decision), `authority` must be
`server` as a shape check; real authentication, storage, ownership
validation and short-lived loadout snapshots are E2 server work, not built.

`displayableStats` is the no-fake-numbers rule as code: it returns `[]`
unless a caller-supplied registry of *live* gear games contains the game
(a game cannot declare itself live), and returns game-named values capped
by that game. Today that registry is empty.

## Not done / gates

E2 Expeditions (after A2 charm and I1/I2), app rendering, inventory,
ownership, crafting, Forge creator gear, paid gear, trading, age-rating and
store declarations before any combat game, signing/publishing/production.
The Expeditions example is labelled proposed and is not a live game.

Run: `node --test Tools/moliboo/equipment/tests/*.test.mjs`
Validate one file: `node Tools/moliboo/equipment/validate.mjs <file.json>`
