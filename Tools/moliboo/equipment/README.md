# Moliboo equipment — E1 cosmetic, E3 Gubic gear opt-in

Tools and schemas only (2026-12-12). Nothing here is in the app, no item
exists in any catalogue, no game consumes gear, no server stores a profile
or issues a loadout, and no stat may be shown to a person today. Design:
`MOLIBOO_INVENTORY_SCROLLS.md` §10.1/§10.5. Stacked on the A1 rig
(`../rig/`, PR #697) because fit is defined by its family anchors.

## E1 — playful cosmetic equipment, honest anchors, no stats shown

`modula.moliboo.equipment.1`: main hand, off hand, head, body, back, feet,
amulet, waist charm. The anchor is derived from the slot, never declared by
the item. Fit is equipment's **own per-slot family table**, never A1
common-anchor inheritance — a neck landmark is not a neck (a grounded blob
has none), so an amulet is `cub` only, body is `cub`/`spriteWinged`, back
excludes the winged sprite, hands/charm are `groundedBlob`/`cub`, head is all
seven (every family has a face and a headTop), and `objectRigid` feet are
base shoes on its required feet anchor, not animated foot bones it lacks. No
sword floats beside a puff, no wisp grows boots. Art is anchored in fact:
per-slot size ceilings, offset at most 0.35 figure-sizes, draw order within
100. `fitsRig` additionally checks the anchor in a specific rig once A2 rigs
exist; existing wardrobe fit rules stay authoritative in the app and may
widen a slot only with a real rig proving the body part.

Kinds are a closed playful enum (practice sword, bubble wand, Spoon-shaped
`spoon`, umbrella shield, mushroom-capable helmet, cape, boots…): no
realistic firearm kind exists. Forge human review covers **claims as well as
tone and art**.
Expression attributes only — material, glow, trail, sound/flourish/set
reaction/photo pose refs. Rarity is scarcity, never power. The optional
+1..+5 ladder is the exact deterministic visual ladder, with no chance,
failure or destruction field. Unknown keys are refused at every level, so
*structured* stats, price, intelligence, bond, luck, code and certificates
have nowhere to hide; free text is a display field, so reserved claim terms
(stat names with numbers, bond, intelligence/smarter, luck, price/currency,
Premium, no-ads, multipliers — singular or plural) and bidi/zero-width
controls (U+061C included) are refused in
name/plainSentence/ladder text too. That is a floor, not a proof —
paraphrase and other languages are Forge review. Ref *existence* (native
art/clip/pose) is not checked here: A2/E2 owe it. `boundDefault` is required
and v1 items are bound; trading is Andrei's undecided D2/D3.

`validateLoadout` is one item per slot and per item id, all fitting the family. Ownership
is deliberately not checked: that is I1/I2 server truth, not a tools claim.

## E3 — opt-in Gubic gear schema only

`modula.gubic.gear.1`: a game declares `none`, `cosmetic`, or `gear`.
None/cosmetic declarations cannot carry stats, caps or scaling at all —
chess stays chess, a runner shows the cape and ignores Might. Gear names
schema v1, accepted slots, a subset of Might/Guard/Agility/Heart/Spark
(no Luck), a positive cap per stat, a scaling curve with a floor of at
least 0.5 (a gearless companion is never a broken build), and per-mode
treatment. Ranked/leaderboard full gear needs an explicit gear game **and**
a separate ladder; otherwise normalised or cosmetic. `explicitGearGame` is a
self-declared manifest declaration Forge review must approve, not a validator
proof, and the scaling/normalised names have no formulas or golden cases yet:
**undefined-until-E2**, not shippable.

`modula.moliboo.gear-profile.1` is a separate, server-defined document, so
the cosmetic item a creator submits carries no numbers and Forge review
checks the budget like a permission. A profile validates **only against both
its game and its item** (both required): id/slot match, enhancement needs the
item's ladder, main and enhancement stats are game-accepted, enhancement is
*inside* the tier budget and the game's caps, and an over-cap profile fails
rather than being shown clamped. Set synergy is not on the profile at all:
`modula.moliboo.gear-set.1` defines a set **once**, and `validateGearLoadout`
is the aggregate contract — one per slot/id, family fit, enhancement only at
a real +5, each set counted at most once when its piece rule is met, active
synergy ≤2 across sets, totals inside the game's caps. Provisional tier
ceilings (4/6/8/10/12, set synergy ≤2, enhancement ≤+1 total at +5) are **not
live balance** — E2's real game and balance test must prove or replace them.
No rarity field, no
bought source (paid gear is Andrei's decision), `authority` must be
`server` as a shape check; real authentication, storage, ownership
validation and short-lived loadout snapshots are E2 server work, not built.

`displayableStats` is the no-fake-numbers rule as code: it returns `[]`
unless a caller-supplied registry of *live* gear games contains the game
(a game cannot declare itself live; E2 must source that list **only from
server truth, never client or manifest data**). Base stats only, game-named:
enhancement is a state fact and synergy a loadout fact, both in
`validateGearLoadout` totals. Today that registry is empty.

## Not done / gates

E2 Expeditions (after A2 charm and I1/I2), app rendering, inventory,
ownership, crafting, Forge creator gear, paid gear, trading, age-rating and
store declarations before any combat game, signing/publishing/production.
The Expeditions example is labelled proposed and is not a live game.

Run: `node --test Tools/moliboo/equipment/tests/*.test.mjs`
Validate one file: `node Tools/moliboo/equipment/validate.mjs <file.json> [game-gear.json] [item.json]` (a profile needs both)
