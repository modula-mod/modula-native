// Moliboo equipment E1 + Gubic gear E3 — reference validators (2026-12-12).
//
// E1 is playful COSMETIC equipment on the A1 rig's honest anchors
// (../rig/rig.mjs, PR #697): a family without hands cannot be given a sword,
// and the format has no field in which a stat, price or capability could
// hide. E3 is the opt-in gear contract a Gubic game may one day declare,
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

// One slot, one anchor. The anchor is derived, never declared by an item, so
// an item cannot re-anchor a helmet to the aura to dodge a fit rule. Charm
// rides the waist (a belt charm); there is deliberately no ring slot until a
// family ships a real finger/hand anchor for it.
export const SLOTS = Object.freeze({
  mainHand: 'handR', offHand: 'handL', head: 'headTop', body: 'chest',
  back: 'back', feet: 'feet', amulet: 'neck', charm: 'waist',
})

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
export const MAX_SET_SYNERGY = 2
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
const text = (v, max) => typeof v === 'string' && v.trim().length > 0 && v.length <= max &&
  !/[\u0000-\u001f\u007f]/.test(v)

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

/// Families an item in this slot can honestly fit: those whose A1 rig
/// REQUIRES the slot's anchor. A specific rig may carry extra anchors, but a
/// family-level fit claim must hold for every rig of that family, so only
/// required anchors count. Existing wardrobe fit rules stay authoritative
/// in the app; an anchor does not grant a fit those rules refuse.
export function familiesForSlot(slot) {
  const anchor = own(SLOTS, slot)
  if (!anchor) return []
  return Object.keys(FAMILIES).filter(f => FAMILIES[f].requiredAnchors.includes(anchor))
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
  const anchor = own(SLOTS, item.slot)
  if (!anchor) c.err('$.slot', `must be one of ${Object.keys(SLOTS).join(', ')}`)
  else c.oneOf(item.kind, KINDS[item.slot], '$.kind')
  c.oneOf(item.rarity, RARITIES, '$.rarity')
  // Earned/bound first; tradable classes are Andrei's D2/D3, not an item's
  // own declaration, so v1 items can only say bound.
  if (item.boundDefault !== undefined && item.boundDefault !== 'bound')
    c.err('$.boundDefault', 'v1 equipment is bound; trading is an undecided platform decision')
  if (item.setId !== undefined) c.id(item.setId, '$.setId')

  const fits = c.subset(item.fits, Object.keys(FAMILIES), '$.fits')
  if (anchor) for (const f of fits)
    if (!FAMILIES[f].requiredAnchors.includes(anchor))
      c.err('$.fits', `${f} has no honest ${anchor} anchor, so it cannot wear a ${item.slot} item`)

  if (c.keys(item.art, ['ref', 'size', 'pivot', 'offset', 'rotationDeg', 'drawOrder'], '$.art')) {
    if (typeof item.art.ref !== 'string' || item.art.ref.length > 256 || !SAFE_REF.test(item.art.ref))
      c.err('$.art.ref', 'must be a package-relative or native: ref, never a URL or path escape')
    if (!isNum(item.art.size) || item.art.size <= 0 || item.art.size > 4)
      c.err('$.art.size', 'must be in (0, 4] figure-size fractions')
    for (const [k, lo, hi] of [['pivot', 0, 1], ['offset', -2, 2]]) {
      const p = item.art[k]
      if (p === undefined) { if (k === 'pivot') c.err('$.art.pivot', 'required'); continue }
      if (c.keys(p, ['x', 'y'], `$.art.${k}`)) { c.bounded(p.x, lo, hi, `$.art.${k}.x`); c.bounded(p.y, lo, hi, `$.art.${k}.y`) }
    }
    if (item.art.rotationDeg !== undefined) c.bounded(item.art.rotationDeg, -360, 360, '$.art.rotationDeg')
    if (item.art.drawOrder !== undefined && (!isInt(item.art.drawOrder) || Math.abs(item.art.drawOrder) > 1000))
      c.err('$.art.drawOrder', 'must be an integer in [-1000, 1000]')
  }

  if (item.expression !== undefined &&
      c.keys(item.expression, ['material', 'glow', 'trail', 'sound', 'idleFlourish', 'setReaction', 'photoPose'], '$.expression')) {
    const e = item.expression
    if (e.material !== undefined) c.oneOf(e.material, MATERIALS, '$.expression.material')
    if (e.glow !== undefined) c.oneOf(e.glow, GLOWS, '$.expression.glow')
    if (e.trail !== undefined) c.oneOf(e.trail, TRAILS, '$.expression.trail')
    // Sound/flourish/pose name rig clips or package refs, never embedded
    // audio or code; the rig/package validator proves they exist.
    for (const k of ['sound', 'idleFlourish', 'setReaction', 'photoPose'])
      if (e[k] !== undefined && (typeof e[k] !== 'string' || !SAFE_REF.test(e[k])))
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
  const seen = new Map()
  items.forEach((item, i) => {
    for (const e of validateEquipment(item).errors)
      c.err(e.path.replace('$', `$.items[${i}]`), e.message)
    if (!isObj(item)) return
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
    c.oneOf(g.scaling.curve, SCALING_CURVES, '$.gear.scaling.curve')
    // Floor = what a gearless Moliboo still gets, as a fraction of cap.
    // Gear changes options at the margins; choices matter more, and a
    // beloved bare companion is never a broken build.
    c.bounded(g.scaling.floor, 0.5, 1, '$.gear.scaling.floor')
  }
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

/// The server-defined stats for one E1 item in one game schema. Separate
/// document from the item on purpose: the cosmetic item a creator submits
/// carries no numbers, Forge review checks this budget like a permission,
/// and a client can never declare it (`authority` must be "server" — a
/// shape check, not authentication; the real gate is that only the server
/// stores and serves profiles, which is E2 server work, not built here).
export function validateGearProfile(profile, game) {
  const c = checker()
  if (!c.keys(profile, ['schemaVersion', 'itemId', 'slot', 'tier', 'stats', 'set',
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
  if (budget !== undefined && sum(stats) > budget)
    c.err('$.stats', `tier ${profile.tier} budget is ${budget} points, this carries ${sum(stats)}`)
  if (profile.set !== undefined &&
      c.keys(profile.set, ['setId', 'piecesRequired', 'stats'], '$.set')) {
    c.id(profile.set.setId, '$.set.setId')
    if (!isInt(profile.set.piecesRequired) || profile.set.piecesRequired < 2 ||
        profile.set.piecesRequired > Object.keys(SLOTS).length)
      c.err('$.set.piecesRequired', 'must be 2-8')
    const syn = statBlock(c, profile.set.stats, '$.set.stats', {max: MAX_SET_SYNERGY})
    if (sum(syn) > MAX_SET_SYNERGY) c.err('$.set.stats', `set synergy is capped at ${MAX_SET_SYNERGY} points total`)
  }
  if (profile.enhancementAtPlus5 !== undefined) {
    const e = statBlock(c, profile.enhancementAtPlus5, '$.enhancementAtPlus5', {max: MAX_ENHANCEMENT_POWER})
    if (sum(e) > MAX_ENHANCEMENT_POWER)
      c.err('$.enhancementAtPlus5', 'enhancement is visual first: at most +1 point total, at +5')
  }
  if (game !== undefined) {
    const gv = validateGameGear(game)
    if (!gv.ok) c.err('$.game', 'the game gear declaration is itself invalid')
    else if (game.mode !== 'gear') c.err('$.game', 'this game did not opt in to gear stats')
    else {
      if (!game.acceptedSlots.includes(profile.slot)) c.err('$.slot', 'slot not accepted by this game')
      for (const s of Object.keys(stats)) if (!game.gear.stats.includes(s))
        c.err(`$.stats.${s}`, 'stat not accepted by this game')
    }
  }
  return c.done()
}

/// The no-fake-numbers rule as code. Stats are displayable only when a
/// caller-supplied registry of LIVE gear games (server truth, never the
/// game's own declaration) contains this game, the game opted in, and the
/// profile validates against it. Returns named lines ("expeditions: guard
/// 4" data), because a stat without its game is a lie of omission. Today
/// the live registry is empty, so this returns [] for everything — honest.
export function displayableStats(profile, game, liveGearGameIds) {
  const live = liveGearGameIds instanceof Set ? liveGearGameIds
    : new Set(Array.isArray(liveGearGameIds) ? liveGearGameIds : [])
  if (!isObj(game) || !live.has(game.gameId) || !validateGearProfile(profile, game).ok) return []
  return GAME_STATS.filter(s => profile.stats[s] > 0)
    .map(s => ({gameId: game.gameId, stat: s, value: Math.min(profile.stats[s], game.gear.statCaps[s])}))
}
