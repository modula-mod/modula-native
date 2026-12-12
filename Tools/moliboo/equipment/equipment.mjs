// Moliboo equipment E1 + Gubic gear E3 — reference validators (2026-12-12).
//
// E1 is playful COSMETIC equipment on the A1 rig's honest anchors
// (../rig/rig.mjs, PR #697): a family without hands cannot be given a sword.
// Structured fields give a stat, price or capability nowhere to hide; free
// text is a display field, so reserved claim terms are refused there too --
// a floor, not a proof: Forge human review still judges claims and art.
// E3 is the opt-in gear contract a Gubic game may one day declare,
// plus the server-defined gear profile shape. Schema and validation only:
// no game consumes this, no server issues a loadout, nothing is in the app,
// and no number here may be shown to a person until a real, live game makes
// it true (MOLIBOO_INVENTORY_SCROLLS.md section 10.1, "no fake numbers").
//
// Three attribute classes, never mixed:
//   1. expression (E1) — material/glow/trail/sound/flourish/pose, always real
//      because the rig renders them;
//   2. game (E3) — Might/Guard/Agility/Heart/Spark, only inside a game that
//      opted in, capped, server-defined, never client-declared. No Luck v1;
//   3. never — intelligence, model quality, memory, permissions, bond, care,
//      verification, reach, moderation, agent capability. Unknown-key
//      refusal at every level is what keeps class 3 out, not a denylist.
//
// Every validator is total over JSON values: bad input returns
// {ok:false, errors:[{path,message}]}, never a throw (the A1 lesson —
// inherited Object.prototype keys included).

import {FAMILIES} from '../rig/rig.mjs'

export const EQUIPMENT_SCHEMA = 'modula.moliboo.equipment.1'
export const GAME_GEAR_SCHEMA = 'modula.gubic.gear.1'
export const GEAR_PROFILE_SCHEMA = 'modula.moliboo.gear-profile.1'
export const GEAR_SET_SCHEMA = 'modula.moliboo.gear-set.1'

// One slot, one anchor. The anchor is derived, never declared by an item, so
// an item cannot re-anchor a helmet to the aura to dodge a fit rule. Charm
// rides the waist (a belt charm); there is deliberately no ring slot until a
// family ships a real finger/hand anchor for it.
export const SLOTS = Object.freeze({
  mainHand: 'handR', offHand: 'handL', head: 'headTop', body: 'chest',
  back: 'back', feet: 'feet', amulet: 'neck', charm: 'waist',
})

// Equipment's OWN per-slot family table (review 6315247140). A1's common
// anchors are rig landmarks, not anatomy: every family has a neck LANDMARK,
// but a grounded blob explicitly has no neck, so common-anchor inheritance
// would hang an amulet on a wisp. Conservative v1, each entry also requiring
// the A1 anchor (a test asserts the subset); A2 rigs and the app's wardrobe
// fit rules -- which stay authoritative -- may widen a slot only with a real
// rig proving the body part, never by anchor inheritance alone.
//   hands/charm: arms and a waist exist only on groundedBlob/cub.
//   head: all seven have a face bone and a headTop; a hat is honest on each.
//   body: an upright torso to dress (cub, sprite); blobs are face-in-body,
//     a rigid object and a horizontal whale do not wear a jumper.
//   back: groundedBlob/cub/longBody have a back plane; a sprite's back is
//     its wings, floating/wisp bodies have no back plane, objects vary.
//   feet: groundedBlob/cub, plus objectRigid -- A1 requires its feet anchor
//     (the base it stands/waddles on) though it has no foot bones, so object
//     boots are base shoes, not animated feet.
//   amulet: cub only, the one family with an upright neck to hang it on.
export const SLOT_FAMILIES = Object.freeze({
  mainHand: ['groundedBlob', 'cub'], offHand: ['groundedBlob', 'cub'],
  head: ['groundedBlob', 'floatingBlob', 'wispDrop', 'cub', 'spriteWinged', 'objectRigid', 'longBody'],
  body: ['cub', 'spriteWinged'], back: ['groundedBlob', 'cub', 'longBody'],
  feet: ['groundedBlob', 'cub', 'objectRigid'], amulet: ['cub'],
  charm: ['groundedBlob', 'cub'],
})
// Anchored in fact, not only in name: per-slot size ceilings (figure-size
// fractions), a small anchor-relative offset, half-turn rotation and a
// wardrobe-scale draw order. A helmet four figures wide floating two
// figures away at drawOrder 1000 is not headgear. Provisional until A2
// wardrobe rendering proves them, but bounded now.
export const ART_SIZE_MAX = Object.freeze({mainHand: 1.2, offHand: 1.2, head: 1,
  body: 1.2, back: 1.5, feet: 0.7, amulet: 0.5, charm: 0.5})
export const ART_OFFSET_MAX = 0.35
export const ART_DRAW_ORDER_MAX = 100

// Playful fantasy, closed enum: no realistic firearms, gore or intimidation
// kind exists to declare. Name/art tone is still Forge human review — a
// validator can refuse a kind, it cannot judge a drawing.
export const KINDS = Object.freeze({
  mainHand: ['practiceSword', 'bubbleWand', 'wand', 'spoon', 'tool', 'lantern', 'flag'],
  offHand: ['umbrellaShield', 'shield', 'focus', 'basket', 'book', 'mug'],
  head: ['helmet', 'hat', 'hood', 'crown', 'earmuffs'],
  body: ['armour', 'outfit', 'jumper', 'apron', 'coat'],
  back: ['cape', 'pack', 'wingsCosmetic', 'scarf'],
  feet: ['boots', 'shoes', 'socks', 'skates'],
  amulet: ['amulet', 'pendant', 'bell'],
  charm: ['charm', 'keyring', 'badge'],
})
// Scarcity facts, never power (inventory section 4): rarity appears in E1
// only, and the E3 profile has no rarity field to scale a budget from.
export const RARITIES = ['common', 'uncommon', 'rare', 'epic', 'legendary']
export const MATERIALS = ['wood', 'cloth', 'wool', 'leather', 'brass', 'tin', 'glass',
  'ceramic', 'mushroom', 'paper', 'crystal', 'starlight']
export const GLOWS = ['none', 'soft', 'warm', 'cool', 'sparkle']
export const TRAILS = ['none', 'bubbles', 'leaves', 'stars', 'ribbons', 'motes']
// Deterministic visual ladder (section 5): exact rungs, in order, shown
// before anything is spent. No chance, failure, destruction or downgrade
// field exists.
export const ENHANCEMENT_RUNGS = ['sheen', 'richerMaterial', 'softGlow', 'trail', 'signatureFlourish']

export const GAME_STATS = ['might', 'guard', 'agility', 'heart', 'spark']
// PROVISIONAL platform ceilings, not live balance: E2 (a real game, charm
// and balance test) must prove or replace these before any game ships.
// Tier is a game-progression fact, independent of rarity.
export const TIER_BUDGETS = Object.freeze({1: 4, 2: 6, 3: 8, 4: 10, 5: 12})
export const MAX_SET_SYNERGY = 2 // per set definition AND across active sets in a loadout
export const MAX_ENHANCEMENT_POWER = 1 // total, at +5 only, earned materials
export const MAX_STAT_CAP = 30
export const SCALING_CURVES = ['flat', 'cappedLinear', 'diminishing']

const ID = /^[a-z][a-zA-Z0-9_-]{0,63}$/
// Same package-relative rule as the rig: no URL, data:, backslash,
// percent-escape, absolute path or dot segment.
const SAFE_REF = /^(native:[a-z][a-zA-Z0-9_-]*(\/[a-z][a-zA-Z0-9_-]*)*|[a-z0-9][a-z0-9_-]*(\.[a-z0-9_-]+)*(\/[a-z0-9][a-z0-9_-]*(\.[a-z0-9_-]+)*)*)$/
const isObj = v => typeof v === 'object' && v !== null && !Array.isArray(v)
const isNum = v => typeof v === 'number' && Number.isFinite(v)
const isInt = v => Number.isInteger(v)
const own = (t, k) => typeof k === 'string' && Object.hasOwn(t, k) ? t[k] : undefined
// Controls, C1, bidi overrides/isolates/marks (incl. U+061C ARABIC LETTER
// MARK), zero-width and soft hyphen: a name must read as what it is, in the
// direction it was written.
const text = (v, max) => typeof v === 'string' && v.trim().length > 0 && v.length <= max &&
  !/[\u0000-\u001f\u007f-\u009f\u00ad\u061c\u200b-\u200f\u202a-\u202e\u2060-\u2064\u2066-\u206f\ufeff]/.test(v)
const isSafeRef = v => typeof v === 'string' && v.length <= 256 && SAFE_REF.test(v)

// Reserved claims in DISPLAY text (name, plainSentence, ladder rungs).
// Section 10.1: no stats shown until a real game makes them true, and never
// bond/intelligence -- so the sentence item detail shows may not promise
// them either. Deliberately a floor: paraphrase, other languages and
// homoglyphs are Forge human review, which covers CLAIMS, not only tone.
// Plurals are the same claim as the singular ("99 hearts", "Guards: 99",
// "Bonds grow here"), so every noun carries its optional plural. Boundaries
// are letter lookarounds, not \b: digits may sit against the word
// ("hearts99") while a longer cosmetic word still survives ("sparkle").
const STAT_WORD = /(?<![\p{L}])(mights?|guards?|agilit(?:y|ies)|hearts?|sparks?|stats?|attacks?|defen[cs]es?|healths?|hps?|strengths?|powers?|speeds?|levels?)(?![\p{L}])/iu
const NUMBER_WORD = /(?<![\p{L}])(one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundreds?|thousands?)(?![\p{L}])/iu
const RESERVED_CLAIMS = [
  /(?<![\p{L}])(mights?|agilit(?:y|ies))(?![\p{L}])/iu, // game stat names with no cosmetic need
  /(?<![\p{L}])(bonds?|bonding|intelligences?|intelligent|smarter|cleverer|iqs?|lucks?|lucky|luckier|premiums?|subscriptions?|verified|verifications?|moderations?|permissions?|stronger|faster|tougher|healthier|more powerful|better memory|model quality)(?![\p{L}])/iu,
  /(?<![\p{L}])(prices?|priced|costs?|buys?|bought|paid|pounds?|dollars?|euros?|pence|cents?|coins?|gems?|no ads|ad-free|adverts?)(?![\p{L}])|[\u00a3$\u20ac]/iu,
  /(?<![\p{L}])(drop chances?|drop rates?|criticals?|crits?|damages?|dps|xps?|experience points?|leaderboards?|ranked|win rates?|guaranteed)(?![\p{L}])/iu,
  /\+\s*([6-9]|\d{2,})/, // +1..+5 is the visual ladder; +99 is a fake stat
  /\d+\s*(%|percent|x\b|times\b|points?\b)/i,
  /(?<![\p{L}])(doubles|triples|quadruples|multiplies|twice|heals?|revives?)(?![\p{L}])/iu,
  /(?<![\p{L}])(grants?|gives?|adds?|boosts?|increases?|raises?)(?![\p{L}])[^.]{0,30}(?<![\p{L}])(mights?|guards?|agilit(?:y|ies)|hearts?|sparks?|stats?|powers?|attacks?|defen[cs]es?|healths?|speeds?|strengths?)(?![\p{L}])/iu,
]
function claimFree(c, v, path) {
  if (typeof v !== 'string') return
  const t = v.normalize('NFKC')
  if (RESERVED_CLAIMS.some(r => r.test(t)) ||
      (STAT_WORD.test(t) && (/\d/.test(t) || NUMBER_WORD.test(t))))
    c.err(path, 'display text may not claim stats, bond, intelligence, luck, price or Premium; describe only what is real')
}

function checker() {
  const errors = []
  const err = (path, message) => errors.push({path, message})
  const keys = (obj, allowed, path) => {
    if (!isObj(obj)) { err(path, 'must be an object'); return false }
    for (const k of Object.keys(obj)) if (!allowed.includes(k)) err(`${path}.${k}`, 'unknown field')
    return true
  }
  const id = (v, path) => { if (typeof v !== 'string' || !ID.test(v)) err(path, 'must be a plain id') }
  const oneOf = (v, list, path) => { if (!list.includes(v)) err(path, `must be one of ${list.join(', ')}`) }
  const bounded = (v, lo, hi, path) => {
    if (!isNum(v) || v < lo || v > hi) err(path, `must be a finite number in [${lo}, ${hi}]`)
  }
  // A duplicate-free subset of a closed enum; returns [] on any bad shape.
  const subset = (v, list, path, {required = true} = {}) => {
    if (v === undefined && !required) return []
    if (!Array.isArray(v) || v.length === 0 || v.length > list.length) {
      err(path, 'must be a non-empty list'); return []
    }
    const seen = new Set()
    v.forEach((x, i) => {
      if (!list.includes(x)) err(`${path}[${i}]`, `must be one of ${list.join(', ')}`)
      else if (seen.has(x)) err(`${path}[${i}]`, 'duplicate')
      seen.add(x)
    })
    return v.filter(x => list.includes(x))
  }
  return {errors, err, keys, id, oneOf, bounded, subset,
    done: () => ({ok: errors.length === 0, errors})}
}

/// Families an item in this slot can honestly fit: equipment's own
/// SLOT_FAMILIES table, never A1 common-anchor inheritance (see above).
/// Existing wardrobe fit rules stay authoritative in the app.
export function familiesForSlot(slot) {
  const f = own(SLOT_FAMILIES, slot)
  return f ? [...f] : []
}

// ------------------------------------------------------------------ E1 item

export function validateEquipment(item) {
  const c = checker()
  if (!c.keys(item, ['schemaVersion', 'id', 'name', 'plainSentence', 'slot', 'kind', 'rarity',
    'fits', 'art', 'expression', 'setId', 'enhancementLadder', 'boundDefault'], '$')) return c.done()
  if (item.schemaVersion !== EQUIPMENT_SCHEMA) c.err('$.schemaVersion', `must be ${EQUIPMENT_SCHEMA}`)
  c.id(item.id, '$.id')
  if (!text(item.name, 60)) c.err('$.name', 'must be 1-60 characters of plain text')
  // Studio ledger rule: if an effect cannot be explained in one line, it
  // does not ship. One line, so no newline (control chars already refused).
  if (!text(item.plainSentence, 140)) c.err('$.plainSentence', 'must explain the item in one plain sentence (<=140 chars)')
  claimFree(c, item.name, '$.name'); claimFree(c, item.plainSentence, '$.plainSentence')
  const anchor = own(SLOTS, item.slot)
  if (!anchor) c.err('$.slot', `must be one of ${Object.keys(SLOTS).join(', ')}`)
  else c.oneOf(item.kind, KINDS[item.slot], '$.kind')
  c.oneOf(item.rarity, RARITIES, '$.rarity')
  // Earned/bound first; tradable classes are Andrei's D2/D3, not an item's
  // own declaration, so v1 items can only say bound.
  if (item.boundDefault !== 'bound')
    c.err('$.boundDefault', 'required, and v1 equipment is bound; trading is an undecided platform decision')
  if (item.setId !== undefined) c.id(item.setId, '$.setId')

  const fits = c.subset(item.fits, Object.keys(FAMILIES), '$.fits')
  if (anchor) for (const f of fits)
    if (!SLOT_FAMILIES[item.slot].includes(f) || !FAMILIES[f].requiredAnchors.includes(anchor))
      c.err('$.fits', `${f} has no honest ${anchor} anchor for this slot, so it cannot wear a ${item.slot} item`)

  if (c.keys(item.art, ['ref', 'size', 'pivot', 'offset', 'rotationDeg', 'drawOrder'], '$.art')) {
    if (!isSafeRef(item.art.ref))
      c.err('$.art.ref', 'must be a package-relative or native: ref, never a URL or path escape')
    const sizeMax = own(ART_SIZE_MAX, item.slot) ?? 1.5
    if (!isNum(item.art.size) || item.art.size <= 0 || item.art.size > sizeMax)
      c.err('$.art.size', `must be in (0, ${sizeMax}] figure-size fractions for this slot`)
    for (const [k, lo, hi] of [['pivot', 0, 1], ['offset', -ART_OFFSET_MAX, ART_OFFSET_MAX]]) {
      const p = item.art[k]
      if (p === undefined) { if (k === 'pivot') c.err('$.art.pivot', 'required'); continue }
      if (c.keys(p, ['x', 'y'], `$.art.${k}`)) { c.bounded(p.x, lo, hi, `$.art.${k}.x`); c.bounded(p.y, lo, hi, `$.art.${k}.y`) }
    }
    if (item.art.rotationDeg !== undefined) c.bounded(item.art.rotationDeg, -180, 180, '$.art.rotationDeg')
    if (item.art.drawOrder !== undefined && (!isInt(item.art.drawOrder) || Math.abs(item.art.drawOrder) > ART_DRAW_ORDER_MAX))
      c.err('$.art.drawOrder', `must be an integer in [-${ART_DRAW_ORDER_MAX}, ${ART_DRAW_ORDER_MAX}]`)
  }

  if (item.expression !== undefined &&
      c.keys(item.expression, ['material', 'glow', 'trail', 'sound', 'idleFlourish', 'setReaction', 'photoPose'], '$.expression')) {
    const e = item.expression
    if (e.material !== undefined) c.oneOf(e.material, MATERIALS, '$.expression.material')
    if (e.glow !== undefined) c.oneOf(e.glow, GLOWS, '$.expression.glow')
    if (e.trail !== undefined) c.oneOf(e.trail, TRAILS, '$.expression.trail')
    // Sound/flourish/pose name rig clips or package refs, never embedded
    // audio or code. SHAPE only here: no check in this PR proves a native
    // art/clip/pose ref exists -- A2 (real rigs) / E2 (package ingestion)
    // owe existence, and an item must not ship on this validator alone.
    for (const k of ['sound', 'idleFlourish', 'setReaction', 'photoPose'])
      if (e[k] !== undefined && !isSafeRef(e[k]))
        c.err(`$.expression.${k}`, 'must be a plain clip/ref name')
    if (e.setReaction !== undefined && item.setId === undefined)
      c.err('$.expression.setReaction', 'a set reaction needs a setId')
  }

  if (item.enhancementLadder !== undefined) {
    const l = item.enhancementLadder
    if (!Array.isArray(l) || l.length !== 5) c.err('$.enhancementLadder', 'must declare exactly +1..+5, or be absent')
    else l.forEach((rung, i) => {
      if (!c.keys(rung, ['level', 'effect', 'plainSentence'], `$.enhancementLadder[${i}]`)) return
      if (rung.level !== i + 1) c.err(`$.enhancementLadder[${i}].level`, `must be ${i + 1}`)
      if (rung.effect !== ENHANCEMENT_RUNGS[i])
        c.err(`$.enhancementLadder[${i}].effect`, `+${i + 1} is ${ENHANCEMENT_RUNGS[i]} (visual only, deterministic)`)
      if (!text(rung.plainSentence, 140)) c.err(`$.enhancementLadder[${i}].plainSentence`, 'must say plainly what changes')
      claimFree(c, rung.plainSentence, `$.enhancementLadder[${i}].plainSentence`)
    })
  }
  return c.done()
}

/// A loadout is what the person chose to show: at most one item per slot,
/// every item valid and honestly fitting this family. Ownership is NOT
/// checked here — that is server truth (I1/I2), and a tools validator
/// claiming it would be a fake.
export function validateLoadout(items, family) {
  const c = checker()
  if (!own(FAMILIES, family)) c.err('$.family', `must be one of ${Object.keys(FAMILIES).join(', ')}`)
  if (!Array.isArray(items) || items.length > Object.keys(SLOTS).length) {
    c.err('$.items', `must be a list of at most ${Object.keys(SLOTS).length} items`); return c.done()
  }
  const seen = new Map(), ids = new Set()
  items.forEach((item, i) => {
    for (const e of validateEquipment(item).errors)
      c.err(e.path.replace('$', `$.items[${i}]`), e.message)
    if (!isObj(item)) return
    if (typeof item.id === 'string') {
      if (ids.has(item.id)) c.err(`$.items[${i}].id`, 'duplicate item id in one loadout')
      ids.add(item.id)
    }
    if (own(SLOTS, item.slot)) {
      if (seen.has(item.slot)) c.err(`$.items[${i}].slot`, `${item.slot} already filled by ${seen.get(item.slot)}`)
      seen.set(item.slot, item.id)
    }
    if (own(FAMILIES, family) && Array.isArray(item.fits) && !item.fits.includes(family))
      c.err(`$.items[${i}].fits`, `does not fit ${family}`)
  })
  return c.done()
}

/// Rig-level honesty, for when a real A2 rig exists: the item's anchor must
/// be present in THAT rig, not just promised by its family.
export function fitsRig(item, rig) {
  if (!validateEquipment(item).ok || !isObj(rig) || !Array.isArray(rig.anchors)) return false
  return item.fits.includes(rig.family) && rig.anchors.some(a => isObj(a) && a.id === SLOTS[item.slot])
}

// ------------------------------------------------------- E3 game declaration

function statBlock(c, v, path, {max, allowEmpty = false}) {
  if (!c.keys(v, GAME_STATS, path)) return {}
  const out = {}
  for (const [k, n] of Object.entries(v)) {
    if (!GAME_STATS.includes(k)) continue // already an unknown-field error
    if (!isInt(n) || n < 0 || n > max) c.err(`${path}.${k}`, `must be an integer in [0, ${max}]`)
    else out[k] = n
  }
  if (!allowEmpty && Object.values(out).every(n => n === 0))
    c.err(path, 'must carry at least one positive stat, or be absent')
  return out
}
const sum = o => Object.values(o).reduce((a, b) => a + b, 0)

/// A game's gear opt-in. `none` and `cosmetic` cannot carry stats, caps or
/// scaling at all — chess stays chess because the format gives it nowhere
/// to put Might. Only `gear` names a schema version, accepted slots/stats,
/// caps, a scaling curve and per-mode treatment.
export function validateGameGear(game) {
  const c = checker()
  if (!c.keys(game, ['schemaVersion', 'gameId', 'mode', 'acceptedSlots', 'gear'], '$')) return c.done()
  if (game.schemaVersion !== GAME_GEAR_SCHEMA) c.err('$.schemaVersion', `must be ${GAME_GEAR_SCHEMA}`)
  c.id(game.gameId, '$.gameId')
  c.oneOf(game.mode, ['none', 'cosmetic', 'gear'], '$.mode')
  if (game.mode === 'none') {
    if (game.acceptedSlots !== undefined) c.err('$.acceptedSlots', 'a no-gear game accepts no slots')
    if (game.gear !== undefined) c.err('$.gear', 'a no-gear game declares no gear contract')
    return c.done()
  }
  c.subset(game.acceptedSlots, Object.keys(SLOTS), '$.acceptedSlots')
  if (game.mode === 'cosmetic') {
    if (game.gear !== undefined) c.err('$.gear', 'cosmetic gear is shown, never statted')
    return c.done()
  }
  if (game.mode !== 'gear') return c.done()

  const g = game.gear
  if (!c.keys(g, ['gearSchemaVersion', 'stats', 'statCaps', 'scaling', 'explicitGearGame', 'modes'], '$.gear'))
    return c.done()
  if (g.gearSchemaVersion !== 1) c.err('$.gear.gearSchemaVersion', 'must be 1')
  const stats = c.subset(g.stats, GAME_STATS, '$.gear.stats')
  const caps = statBlock(c, g.statCaps, '$.gear.statCaps', {max: MAX_STAT_CAP})
  for (const s of stats) if (!(s in caps) || caps[s] === 0)
    c.err(`$.gear.statCaps.${s}`, 'every accepted stat needs a positive cap')
  for (const s of Object.keys(caps)) if (!stats.includes(s))
    c.err(`$.gear.statCaps.${s}`, 'cap for a stat this game does not accept')
  if (c.keys(g.scaling, ['curve', 'floor'], '$.gear.scaling')) {
    // Curve NAMES only: flat/cappedLinear/diminishing and normalised have
    // no formulas or golden cases yet and are undefined-until-E2. No game
    // may ship on a name each platform would invent differently.
    c.oneOf(g.scaling.curve, SCALING_CURVES, '$.gear.scaling.curve')
    // Floor = what a gearless Moliboo still gets, as a fraction of cap.
    // Gear changes options at the margins; choices matter more, and a
    // beloved bare companion is never a broken build.
    c.bounded(g.scaling.floor, 0.5, 1, '$.gear.scaling.floor')
  }
  // Self-declared by shape: explicitGearGame is a manifest declaration
  // Forge review must approve, never a validator proof of a gear game.
  if (typeof g.explicitGearGame !== 'boolean')
    c.err('$.gear.explicitGearGame', 'must say plainly whether this is a gear game')
  if (!Array.isArray(g.modes) || g.modes.length === 0 || g.modes.length > 16)
    c.err('$.gear.modes', 'must declare 1-16 modes')
  else {
    const ids = new Set()
    g.modes.forEach((m, i) => {
      const p = `$.gear.modes[${i}]`
      if (!c.keys(m, ['id', 'kind', 'gear', 'separateLadder'], p)) return
      c.id(m.id, `${p}.id`)
      if (ids.has(m.id)) c.err(`${p}.id`, 'duplicate mode'); ids.add(m.id)
      c.oneOf(m.kind, ['casual', 'ranked', 'leaderboard'], `${p}.kind`)
      c.oneOf(m.gear, ['full', 'normalised', 'cosmetic'], `${p}.gear`)
      if (m.separateLadder !== undefined && typeof m.separateLadder !== 'boolean')
        c.err(`${p}.separateLadder`, 'must be a boolean')
      // Ranked/leaderboard gear is normalised or cosmetic, unless this is
      // explicitly a gear game AND the ladder is separate. Both, not either.
      if (m.kind !== 'casual' && m.gear === 'full' && !(g.explicitGearGame === true && m.separateLadder === true))
        c.err(`${p}.gear`, 'ranked/leaderboard full gear needs an explicit gear game with a separate ladder')
    })
  }
  return c.done()
}

// ------------------------------------------------------ E3 server gear profile

// A gear game that is itself valid, or an error on the caller. Context is
// REQUIRED everywhere below (review 6315247140): a profile validated alone
// could name a nonexistent item, re-slot an umbrella into the main hand, or
// carry stats its game never accepted, so there is no context-free ok.
function gearGame(c, game, path = '$.game') {
  if (game === undefined) { c.err(path, 'required: a profile has no meaning without its game'); return null }
  if (!validateGameGear(game).ok) { c.err(path, 'the game gear declaration is itself invalid'); return null }
  if (game.mode !== 'gear') { c.err(path, 'this game did not opt in to gear stats'); return null }
  return game
}
function accepted(c, game, blocks) {
  for (const [path, block] of blocks)
    for (const s of Object.keys(block)) if (!game.gear.stats.includes(s))
      c.err(`${path}.${s}`, 'stat not accepted by this game')
}

/// The server-defined stats for one E1 item in one game schema. Separate
/// document from the item on purpose: the cosmetic item a creator submits
/// carries no numbers, Forge review checks this budget like a permission,
/// and a client can never declare it (`authority` must be "server" — a
/// shape check, not authentication; the real gate is that only the server
/// stores and serves profiles, which is E2 server work, not built here).
///
/// Cross-checked against BOTH its game and its item, both required: item id
/// and slot must match, enhancement power needs the item's visual ladder,
/// main and enhancement stats must be game-accepted, enhancement is INSIDE
/// the tier budget (section 10.1: same cap, never stacked outside it), and
/// no stat may exceed the game's cap even at +5 — an over-cap profile fails,
/// it is never silently shown capped. Set synergy is deliberately NOT here:
/// a set is defined once (validateGearSet), so eight profiles cannot each
/// carry it, conflict on its rules, or multiply it in an aggregate.
export function validateGearProfile(profile, game, item) {
  const c = checker()
  if (!c.keys(profile, ['schemaVersion', 'itemId', 'slot', 'tier', 'stats',
    'enhancementAtPlus5', 'authority', 'source'], '$')) return c.done()
  if (profile.schemaVersion !== GEAR_PROFILE_SCHEMA) c.err('$.schemaVersion', `must be ${GEAR_PROFILE_SCHEMA}`)
  c.id(profile.itemId, '$.itemId')
  if (!own(SLOTS, profile.slot)) c.err('$.slot', `must be one of ${Object.keys(SLOTS).join(', ')}`)
  if (profile.authority !== 'server') c.err('$.authority', 'stats are server-defined; clients never declare them')
  // Bought gear, if Andrei ever allows it, is cosmetic or capped side-grade
  // — that decision is his, so v1 profiles are earned/crafted/seasonal only.
  c.oneOf(profile.source, ['earned', 'crafted', 'seasonal'], '$.source')
  const budget = isInt(profile.tier) ? own(TIER_BUDGETS, String(profile.tier)) : undefined
  if (budget === undefined) c.err('$.tier', 'must be an integer tier 1-5')
  const stats = statBlock(c, profile.stats, '$.stats', {max: MAX_STAT_CAP})
  let enh = {}
  if (profile.enhancementAtPlus5 !== undefined) {
    enh = statBlock(c, profile.enhancementAtPlus5, '$.enhancementAtPlus5', {max: MAX_ENHANCEMENT_POWER})
    if (sum(enh) > MAX_ENHANCEMENT_POWER)
      c.err('$.enhancementAtPlus5', 'enhancement is visual first: at most +1 point total, at +5')
  }
  if (budget !== undefined && sum(stats) + sum(enh) > budget)
    c.err('$.stats', `tier ${profile.tier} budget is ${budget} points including enhancement, this carries ${sum(stats) + sum(enh)}`)

  if (item === undefined) c.err('$.item', 'required: a profile must be checked against its item')
  else if (!validateEquipment(item).ok) c.err('$.item', 'the item is itself invalid')
  else {
    if (profile.itemId !== item.id) c.err('$.itemId', 'does not name this item')
    if (profile.slot !== item.slot) c.err('$.slot', `this item is a ${item.slot} item`)
    if (profile.enhancementAtPlus5 !== undefined && item.enhancementLadder === undefined)
      c.err('$.enhancementAtPlus5', 'this item has no enhancement ladder, so it has no +5')
  }
  const g = gearGame(c, game)
  if (g) {
    if (!g.acceptedSlots.includes(profile.slot)) c.err('$.slot', 'slot not accepted by this game')
    accepted(c, g, [['$.stats', stats], ['$.enhancementAtPlus5', enh]])
    for (const s of GAME_STATS)
      if (g.gear.stats.includes(s) && (stats[s] ?? 0) + (enh[s] ?? 0) > g.gear.statCaps[s])
        c.err(`$.stats.${s}`, `exceeds this game's ${s} cap of ${g.gear.statCaps[s]}, enhancement included`)
  }
  return c.done()
}

/// A set, defined ONCE, server-side: membership is the item's setId, the
/// synergy and its piece rule live only here, and a loadout may carry at
/// most one definition per setId (validateGearLoadout). Synergy stats are
/// game-accepted and inside the game's caps like every other stat.
export function validateGearSet(set, game) {
  const c = checker()
  if (!c.keys(set, ['schemaVersion', 'setId', 'piecesRequired', 'stats', 'authority'], '$'))
    return c.done()
  if (set.schemaVersion !== GEAR_SET_SCHEMA) c.err('$.schemaVersion', `must be ${GEAR_SET_SCHEMA}`)
  c.id(set.setId, '$.setId')
  if (set.authority !== 'server') c.err('$.authority', 'sets are server-defined; clients never declare them')
  if (!isInt(set.piecesRequired) || set.piecesRequired < 2 ||
      set.piecesRequired > Object.keys(SLOTS).length)
    c.err('$.piecesRequired', 'must be 2-8')
  const stats = statBlock(c, set.stats, '$.stats', {max: MAX_SET_SYNERGY})
  if (sum(stats) > MAX_SET_SYNERGY) c.err('$.stats', `set synergy is capped at ${MAX_SET_SYNERGY} points total`)
  const g = gearGame(c, game)
  if (g) {
    accepted(c, g, [['$.stats', stats]])
    for (const s of Object.keys(stats))
      if (g.gear.stats.includes(s) && stats[s] > g.gear.statCaps[s])
        c.err(`$.stats.${s}`, `exceeds this game's ${s} cap`)
  }
  return c.done()
}

/// The aggregate contract, defined now so no E2 server invents it by summing
/// profiles: one entry per slot and item id, every item fitting this family,
/// every profile cross-checked against its item and the game, enhancement
/// counted only at a real +5 on an item with a ladder, each set defined at
/// most once and counted at most once (only when its piece rule is met),
/// active synergy capped across sets, and the TOTAL per stat inside the
/// game's cap — over-cap is an error, never a silent clamp. Ownership and
/// the person's real enhancement levels are server truth (I1/I2/E2); this
/// checks the shape and arithmetic of a claimed loadout, nothing more.
/// Returns {ok, errors, totals} with totals the counted stats.
export function validateGearLoadout(entries, game, family, sets = []) {
  const c = checker(), totals = {}
  const done = () => ({...c.done(), totals})
  const g = gearGame(c, game)
  if (!own(FAMILIES, family)) c.err('$.family', `must be one of ${Object.keys(FAMILIES).join(', ')}`)
  if (!Array.isArray(entries) || entries.length > Object.keys(SLOTS).length) {
    c.err('$.entries', `must be a list of at most ${Object.keys(SLOTS).length} entries`); return done()
  }
  if (!Array.isArray(sets) || sets.length > Object.keys(SLOTS).length) {
    c.err('$.sets', 'must be a list of set definitions'); return done()
  }
  const add = block => { if (isObj(block)) for (const s of GAME_STATS)
    if (isInt(block[s]) && block[s] > 0) totals[s] = (totals[s] ?? 0) + block[s] }
  const slots = new Set(), ids = new Set(), pieces = new Map()
  entries.forEach((e, i) => {
    const p = `$.entries[${i}]`
    if (!c.keys(e, ['item', 'profile', 'enhancementLevel'], p)) return
    for (const x of validateGearProfile(e.profile, game, e.item).errors)
      c.err(x.path.replace('$', `${p}.profile`), x.message)
    if (!isInt(e.enhancementLevel) || e.enhancementLevel < 0 || e.enhancementLevel > 5)
      c.err(`${p}.enhancementLevel`, 'must be an integer 0-5')
    if (!isObj(e.item)) return
    if (e.enhancementLevel > 0 && e.item.enhancementLadder === undefined)
      c.err(`${p}.enhancementLevel`, 'this item has no enhancement ladder')
    if (own(FAMILIES, family) && Array.isArray(e.item.fits) && !e.item.fits.includes(family))
      c.err(`${p}.item.fits`, `does not fit ${family}`)
    if (typeof e.item.slot === 'string') {
      if (slots.has(e.item.slot)) c.err(`${p}.item.slot`, `${e.item.slot} already filled`)
      slots.add(e.item.slot)
    }
    if (typeof e.item.id === 'string') {
      if (ids.has(e.item.id)) c.err(`${p}.item.id`, 'duplicate item id in one loadout')
      ids.add(e.item.id)
    }
    if (typeof e.item.setId === 'string') pieces.set(e.item.setId, (pieces.get(e.item.setId) ?? 0) + 1)
    if (isObj(e.profile)) {
      add(e.profile.stats)
      if (e.enhancementLevel === 5) add(e.profile.enhancementAtPlus5)
    }
  })
  const defined = new Set()
  let synergy = 0
  sets.forEach((set, i) => {
    const p = `$.sets[${i}]`
    for (const x of validateGearSet(set, game).errors) c.err(x.path.replace('$', p), x.message)
    if (!isObj(set) || typeof set.setId !== 'string') return
    if (defined.has(set.setId)) { c.err(`${p}.setId`, 'a set is defined once; conflicting definitions are refused'); return }
    defined.add(set.setId)
    if (!pieces.has(set.setId)) { c.err(`${p}.setId`, 'no worn item belongs to this set'); return }
    if (isInt(set.piecesRequired) && pieces.get(set.setId) >= set.piecesRequired) {
      synergy += isObj(set.stats) ? sum(Object.fromEntries(Object.entries(set.stats)
        .filter(([k, v]) => GAME_STATS.includes(k) && isInt(v) && v > 0))) : 0
      add(set.stats)
    }
  })
  if (synergy > MAX_SET_SYNERGY)
    c.err('$.sets', `active set synergy is capped at ${MAX_SET_SYNERGY} points across sets, this counts ${synergy}`)
  if (g) for (const s of GAME_STATS)
    if (g.gear.stats.includes(s) && (totals[s] ?? 0) > g.gear.statCaps[s])
      c.err('$.totals', `${s} total ${totals[s]} exceeds this game's cap of ${g.gear.statCaps[s]}`)
  return done()
}

/// The no-fake-numbers rule as code. Stats are displayable only when a
/// caller-supplied registry of LIVE gear games contains this game, the game
/// opted in, and the profile validates against game AND item. That registry
/// must be sourced by E2 only from server truth, never client or manifest
/// data — a game cannot declare itself live, and this function trusts its
/// caller exactly that far. BASE stats only, game-named: enhancement is a
/// state fact (a real +5) and synergy a loadout fact, so both belong to
/// validateGearLoadout totals, not an item line; nothing is silently capped
/// because an over-cap profile already failed. Today the live registry is
/// empty, so this returns [] for everything — honest.
export function displayableStats(profile, game, item, liveGearGameIds) {
  const live = liveGearGameIds instanceof Set ? liveGearGameIds
    : new Set(Array.isArray(liveGearGameIds) ? liveGearGameIds : [])
  if (!isObj(game) || !live.has(game.gameId) || !validateGearProfile(profile, game, item).ok) return []
  return GAME_STATS.filter(s => profile.stats[s] > 0)
    .map(s => ({gameId: game.gameId, stat: s, value: profile.stats[s]}))
}
