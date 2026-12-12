# Alive Moliboo A1 — art audit and Rig v1

2026-12-12, audited live at native `main` **5cb3d67e** (not from records).
Programme: ALIVE_MOLIBOO §1/§5 A1. This slice is schema, validator, preview
and evidence only — no resident/Genesis change (A0), no surface, no package,
signing, publishing or production work.

## What the art actually is today

One SwiftUI vector renderer, `ModulaMascotFigure`
(`ios/Modula/DesignSystem/Mascot/ModulaMascot.swift`, 3,058 lines): a ZStack of
back parts → shaded body shape → front parts → wardrobe body pass → face →
accessories → wardrobe front pass, rasterised with `drawingGroup`, then
**whole-figure** squash/sway/hop anchored at `footFraction`. There are no
per-limb bones, no clips, and no locomotion: `MascotPose` is one flat struct
(look, blink, mood, eyes, mouthOpen, breathe, sway, hop, squash, shiver) driven
by `MascotBrain` springs, and `MolibooMotionEngine` adds registry sine
primitives (translate/rotate/scale/squash/opacity/glow) applied to the whole
figure at 30 fps, one active renderer. That is good idle life and honest
reactions; it cannot walk, run, turn, or tease with a body.

215 kinds, counted in source:

| Group | Count | Source | Decomposes? |
|---|---|---|---|
| Originals #001–025 | 25 | hand-drawn `switch kind` branches in behind/front/accessories + `originalsBodyShape` | **Partly, by hand.** Parts exist as code but are positioned by absolute offsets and `sin(t)` inside view code, not named parts. Each needs a manual part extraction; expect the slowest 25. |
| Families 002–006 | 75 | `MolibooSpec` (body, size, palette, `[MolibooPart]`, floats/feet, hat fit) | **Yes.** Body shape, parts kit and palette are already data. |
| Legends #101–115 | 15 | `MolibooSpec`, own-look (no wardrobe) | Yes, same path; signature parts are the character, so clip overrides are likelier. |
| Series 2 #116–215 | 100 | `MolibooSpec` in `MolibooSeries2.swift` | **Yes — correction to older records.** Series 2 is no longer flat poster art in-app: `Tools/moliboo/packages/series2_v2/README.md` says the native rig draws it and `portrait.png` (100 posters, 14 MB in Tools) is a package thumbnail/fallback only. The posters themselves still cannot be rigged and must never become the figure. |

Spec bodies across the 190 data-driven characters: round 115, tall 15, cloud
11, drop 10, pear 9, wide 9, square 8, dome 6, pebble 3, star 2, bell 1,
tooth 1 (17 `MolibooSpecBody` cases exist; heart/crystal/ink/wisp/origami are
drawn shapes with no current spec user found by this count). 45 float, 48 have
`feet: false`, 142 are grounded with the feet flag — but **45 of those draw no
`.feet` part**, and drawn feet are two static ellipses in the back layer.
Arms are mostly absent too: `.nubs` 94 (almost all Series 2), `.arms` 3,
`.legs` 1, `.paws` 3. Wings 34 (22 floating, 12 grounded), ears 41, tails 24,
antennae 12, fins 6, tentacles 2, wheels 1.

Plainly, then:

- **What decomposes for free:** body silhouette + shading, palette, the parts
  kit (ears/wings/tails/crests/props/marks), wardrobe anchors and fit
  (`MascotRig`: headTop, hatSink, neck, torso, hip, hand, back, pet, chord
  widths; 15 wardrobe slots, back/body/front passes), blink/gaze behaviour,
  the registry coordinate convention, motion profiles and reaction names.
- **What must be drawn new, not converted:** legs and feet that can step
  (today: flag, static ellipses, or nothing), arms with hands for most
  characters, brows, and most of the face set. Eye styles are
  `normal/happy/spiral` only; mouths are smile/open-smile/small/squiggle/
  surprised/sad/cat/beak. There is no narrow/wink eye, no brow, no grin
  asymmetry — teasing is impossible with today's face, which is an art gap,
  not a code gap. Occluded paint (arm behind body, foot lifted, wing folded)
  does not exist because nothing has ever moved independently.
- **What must not be faked:** a wisp, cloud, star or whale given legs to reuse
  a run clip; poster cut-outs stretched as if rigged; 215 recolours of one
  clip set with no personality data; a `sad` expression in the new vocabulary
  (no guilt theatre — the validator refuses it).

DNA (server fields the app decodes in `MolibooGenesisDNA`): body
puff/sprite/orb/wisp/cub, silhouette round/tall/wide/small, eyes
round/sparkle/sleepy/bright, curiosity/energy/sociability 0–100, humour and
patience as words. Whether the resident figure renders DNA at all is A0's
question; A1 only guarantees every DNA body has a family and every temperament
becomes bounded motion.

## Seven families, appendages as modules

A family is a locomotion and skeleton decision, not a silhouette or a bible
family (Angels and Dreamers share skeletons; a winged blob and a winged wisp do
not need separate families per ear). Ears, wings, tail, antennae, crest, fins,
tentacles and wheels are modules on named bones.

| Family | Who | Locomotion | DNA |
|---|---|---|---|
| `groundedBlob` | the great majority: round/wide/dome/pebble, grounded | walk/run/hop/jump, no neck, face bone in body, feet parented to root so the body can bob over planted feet | — |
| `floatingBlob` | clouds, orbs, suns, moons | hover/drift, shadow scales with height | puff, orb |
| `wispDrop` | drop/bell/pear-tapered | glide, tail tip lags, never legs | wisp |
| `cub` | eared grounded characters that earn paws | upright cub, ears/tail as bones | cub |
| `spriteWinged` | wing-led floaters | wing bones drive travel; may perch | sprite |
| `objectRigid` | square/box/tooth/crystal/battery | roll/waddle/tip; squash is a choice, not a default | — |
| `longBody` | whales, wyrm, horizontal bodies | swim/slither, head–tail segments | — |

puff and orb share a skeleton on purpose; skin, springs and personality make
them different beings. If the A2 charm test says otherwise, splitting a family
is a rigVersion change, not a schema change.

Anchors every family must carry (validator-enforced): `ground, headTop, face,
neck, chest, back, aura`, plus `handL/handR/feet/waist` where hands and feet
exist and `tailTip` where a tail does. These are `MascotRig`'s proven wardrobe
anchors, now bone-attached so a hat lags behind a jump instead of being glued
to a static figure. Wardrobe fit rules (`MascotNeed`/`fit`, Legends own-look)
stay the authority; a rig anchor never grants a fit the fit rules refuse.

## Rig v1 (`Tools/moliboo/rig/`)

Modula-owned skeletal JSON, `modula.moliboo.rig.1`, in the shipped coordinate
convention (figure-size fractions, canvas centre, y down, degrees clockwise),
so existing anchors and fit profiles carry over without conversion.

- `moliboo-rig-v1.schema.json` — shape for other shells/editors.
- `rig.mjs` — normative validator + reference evaluator, zero dependencies,
  runs in Node and the browser. Bones with rest transforms and joint limits,
  slots/parts (`nativeShape`/`vectorPath`/`raster`, package-relative refs
  only), anchors, hit regions, springs, clips (fixed layers locomotion →
  expression → gaze → blink → springs → wardrobe → effects; additive/override;
  weighted cross-fades; slot swaps; easing; loop/one-shot), a state graph
  whose conditions are named signals, gaze/blink, bounded personality,
  DNA → personality and DNA → family.
- `validate.mjs` — CLI over a validator total over JSON values (malformed
  package data returns errors with paths, never a throw). Refuses unknown
  fields at every level (mesh/editor/code/price/certificate creep), URLs and
  path escapes in part and skin refs alike, bone cycles and extra parentless
  bones, unknown or duplicate references, missing family bones/anchors,
  numbers outside the finite ranges in `RIG_BOUNDS` (springs, gaze, blink,
  anchors, rest/limits/keys, skin proportions), unsorted or out-of-clip keys,
  empty required lists and clips, size budgets (family JSON ≤200 KB, ≤64
  bones), a declared expression with no expression-layer clip of its own id,
  and `sad` anywhere an expression can appear. Warns, plainly, when the face
  set is incomplete. Slot swaps are decided inside a layer by the strongest
  clip weight (≥0.5; equal weight, smallest clip id), never caller order.
- `examples/` — `grounded-blob` (idle/walk/run/jump + smile/grin/laugh/tease/shy/
  sleepy, 14 bones, 33 KB pretty-printed) and `wisp-drop` (hover/glide).
  Schematic parts, **not final art**; `native:eye/narrow` and `native:brow`
  are named because A2 must draw them, and the provenance field says so.
- `preview.html` — tuning tool beside the existing Python/Node Moliboo tools:
  clip and expression pickers, scrub, personality sliders, pointer gaze,
  click-to-poke hit regions with springs, bones/anchors/hit overlay, calm
  still pose, load-your-own rig with validation. It judges timing and
  skeleton; charm is judged on Andrei's phone in A2, not here.
- `tests/` — 17 Node tests and seven golden frames (the seventh pins competing slot weights). Swift (A2) and
  Kotlin/TypeScript (A3) evaluators conform to those numbers; regenerating
  goldens needs a rigVersion bump and a reviewed reason.

Why a tool, not native code, in A1: `Tools/moliboo/` is where Moliboo
generators and fit sheets already live, the format must be shell-neutral
before any shell owns it, and unused Swift in the app would be dead code until
A2. No app file, project file or resident surface is touched, so this cannot
collide with A0, the finds 376–387 train or running native merges, and no Mac
build is owed for it. That is also its limit: **nothing here is visible in the
app yet**, and no fps, battery or charm claim is made.

## What A2 inherits

1. Draw the missing face (narrow/wink eyes, brows, grin) and real feet/arms
   for one resident; prove run/smile/tease on the phone before scaling.
2. Swift evaluator against `tests/golden-frames.json`, rendering existing
   SwiftUI shapes as `nativeShape` parts; one full rig per screen, 60 fps cap,
   Reduce Motion pose cross-fades.
3. Teasing options (Off/Gentle/Playful) above `mischief` — DNA suggests
   frequency, the person decides. Real signals only; care without guilt.
4. A human judges charm. If the hero fails, the Rive-hero fallback in
   ALIVE_MOLIBOO §1 is the gate, not more clips.
