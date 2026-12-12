import {test} from 'node:test'
import assert from 'node:assert/strict'
import {readFileSync, readdirSync} from 'node:fs'
import {validateEquipment, validateLoadout, validateGameGear, validateGearProfile,
  validateGearSet, validateGearLoadout, displayableStats, familiesForSlot, fitsRig,
  SLOTS, SLOT_FAMILIES} from '../equipment.mjs'
import {FAMILIES} from '../../rig/rig.mjs'

const ex = n => JSON.parse(readFileSync(new URL(`../examples/${n}`, import.meta.url), 'utf8'))
const helmet = () => ex('mushroom-helmet.equipment.json')
const wand = () => ex('bubble-wand.equipment.json')
const game = () => ex('expeditions-proposed.game-gear.json')
const profile = () => ex('umbrella-shield.gear-profile.json')
const paths = r => r.errors.map(e => e.path)
const umbrella = () => ex('umbrella-shield.equipment.json')

test('every shipped example validates', () => {
  for (const f of readdirSync(new URL('../examples/', import.meta.url))) {
    const doc = ex(f)
    const r = f.includes('.equipment.') ? validateEquipment(doc)
      : f.includes('.game-gear.') ? validateGameGear(doc)
      : f.includes('.gear-set.') ? validateGearSet(doc, game())
      : validateGearProfile(doc, game(), umbrella())
    assert.deepEqual(r.errors, [], f)
  }
})

test('honest anchors: hands and feet only where the A1 rig requires them', () => {
  assert.deepEqual(familiesForSlot('mainHand').sort(), ['cub', 'groundedBlob'])
  assert.deepEqual(familiesForSlot('feet').sort(), ['cub', 'groundedBlob', 'objectRigid'])
  assert.equal(familiesForSlot('head').length, 7)
  assert.deepEqual(familiesForSlot('constructor'), [])
  const puffSword = {...wand(), fits: ['floatingBlob']}
  assert.equal(validateEquipment(puffSword).ok, false) // no sword floating beside a puff
  assert.match(validateEquipment(puffSword).errors[0].message, /no honest handR/)
  assert.equal(validateEquipment({...ex('explorer-boots.equipment.json'), fits: ['wispDrop']}).ok, false)
})

test('E1 has nowhere to put stats, prices or capability', () => {
  for (const bad of [{might: 4}, {stats: {guard: 4}}, {price: 1}, {intelligence: 1},
      {bond: 1}, {luck: 1}, {certificate: 'x'}, {code: 'x'}])
    assert.equal(validateEquipment({...helmet(), ...bad}).ok, false, JSON.stringify(bad))
  assert.equal(validateEquipment({...helmet(), art: {...helmet().art, mesh: 1}}).ok, false)
  assert.equal(validateEquipment({...helmet(), expression: {guard: 2}}).ok, false)
  assert.equal(validateEquipment({...helmet(), kind: 'rifle'}).ok, false)
  assert.equal(validateEquipment({...wand(), slot: 'head'}).ok, false) // kind/slot mismatch
  assert.equal(validateEquipment({...helmet(), boundDefault: 'tradable'}).ok, false)
})

test('art refs, bounds and the deterministic ladder', () => {
  for (const ref of ['https://x/y', '../escape', 'data:text', 'a\\b', 'a%2fb', '/abs'])
    assert.equal(validateEquipment({...helmet(), art: {...helmet().art, ref}}).ok, false, ref)
  assert.equal(validateEquipment({...helmet(), art: {...helmet().art, size: 999}}).ok, false)
  const rng = helmet(); rng.enhancementLadder[2] = {level: 3, effect: 'softGlow', plainSentence: 'x', successChance: 0.5}
  assert.equal(validateEquipment(rng).ok, false)
  const swapped = helmet(); swapped.enhancementLadder[0].effect = 'signatureFlourish'
  assert.equal(validateEquipment(swapped).ok, false)
  assert.equal(validateEquipment({...helmet(), enhancementLadder: helmet().enhancementLadder.slice(0, 4)}).ok, false)
  assert.equal(validateEquipment({...helmet(), plainSentence: 'a\nb'}).ok, false)
})

test('loadout: one per slot, fits this family, ownership not faked', () => {
  assert.equal(validateLoadout([helmet(), wand()], 'cub').ok, true)
  assert.equal(validateLoadout([helmet(), helmet()], 'cub').ok, false)
  assert.equal(validateLoadout([wand()], 'floatingBlob').ok, false)
  assert.equal(validateLoadout([], 'wispDrop').ok, true)
  assert.equal(fitsRig(wand(), {family: 'cub', anchors: [{id: 'handR'}]}), true)
  assert.equal(fitsRig(wand(), {family: 'cub', anchors: [{id: 'headTop'}]}), false)
})

test('E3 opt-in: chess stays chess, a runner shows the cape', () => {
  assert.equal(validateGameGear(ex('chess.game-gear.json')).ok, true)
  assert.equal(validateGameGear({...ex('chess.game-gear.json'), gear: {}}).ok, false)
  assert.equal(validateGameGear({...ex('runner.game-gear.json'), gear: game().gear}).ok, false)
  const luck = game(); luck.gear.stats = ['luck']; luck.gear.statCaps = {luck: 5}
  assert.equal(validateGameGear(luck).ok, false)
  const uncapped = game(); delete uncapped.gear.statCaps.might
  assert.equal(validateGameGear(uncapped).ok, false)
  const cruel = game(); cruel.gear.scaling.floor = 0
  assert.equal(validateGameGear(cruel).ok, false) // gearless is never broken
})

test('ranked full gear needs an explicit gear game AND a separate ladder', () => {
  const m = {id: 'ranked', kind: 'ranked', gear: 'full'}
  const a = game(); a.gear.modes = [m]; assert.equal(validateGameGear(a).ok, false)
  const b = game(); b.gear.explicitGearGame = true; b.gear.modes = [m]
  assert.equal(validateGameGear(b).ok, false)
  const c = game(); c.gear.modes = [{...m, separateLadder: true}]
  assert.equal(validateGameGear(c).ok, false)
  const d = game(); d.gear.explicitGearGame = true; d.gear.modes = [{...m, separateLadder: true}]
  assert.equal(validateGameGear(d).ok, true)
})

test('gear profile: server-only, budget, synergy and enhancement caps', () => {
  assert.equal(validateGearProfile(profile(), game(), umbrella()).ok, true)
  assert.equal(validateGearProfile({...profile(), authority: 'client'}, game(), umbrella()).ok, false)
  assert.equal(validateGearProfile({...profile(), source: 'bought'}, game(), umbrella()).ok, false)
  assert.equal(validateGearProfile({...profile(), stats: {guard: 99}}, game(), umbrella()).ok, false)
  assert.equal(validateGearProfile({...profile(), stats: {guard: 4, heart: 1}}, game(), umbrella()).ok, false) // tier 1 = 4
  assert.equal(validateGearProfile({...profile(), rarity: 'legendary'}, game(), umbrella()).ok, false) // rarity is not power
  assert.equal(validateGearProfile({...profile(), enhancementAtPlus5: {guard: 1, heart: 1}}, game(), umbrella()).ok, false)
  // Set stats no longer live on a per-item profile at all.
  assert.equal(validateGearProfile({...profile(),
    set: {setId: 'rainy-day', piecesRequired: 2, stats: {guard: 2}}}, game(), umbrella()).ok, false)
  assert.equal(validateGearProfile(profile(), ex('runner.game-gear.json'), umbrella()).ok, false)
  const narrow = game(); narrow.acceptedSlots = ['head']
  assert.equal(validateGearProfile(profile(), narrow, umbrella()).ok, false)
})

test('no fake numbers: nothing displayable until a live game makes it true', () => {
  assert.deepEqual(displayableStats(profile(), game(), umbrella(), []), [])
  assert.deepEqual(displayableStats(profile(), game(), umbrella(), undefined), [])
  // A game cannot declare itself live; only the caller registry counts.
  assert.deepEqual(displayableStats(profile(), {...game(), live: true}, umbrella(), []), [])
  // Base stats only: enhancement/synergy are state and loadout facts.
  assert.deepEqual(displayableStats(profile(), game(), umbrella(), ['expeditions-proposed']),
    [{gameId: 'expeditions-proposed', stat: 'guard', value: 2},
     {gameId: 'expeditions-proposed', stat: 'heart', value: 1}])
})

test('total over JSON values, prototype keys included', () => {
  const bad = [null, 5, 'x', [], {slot: 'constructor'}, JSON.parse('{"__proto__":1}'),
    {...helmet(), fits: ['constructor']}, {...helmet(), art: null}, {...helmet(), expression: 5}]
  for (const b of bad) assert.equal(validateEquipment(b).ok, false)
  for (const b of [null, 5, {mode: 'gear', gear: null}, JSON.parse('{"schemaVersion":"modula.gubic.gear.1","gameId":"g","mode":"gear","acceptedSlots":["head"],"gear":{"gearSchemaVersion":1,"stats":["might"],"statCaps":{"constructor":5},"scaling":{"curve":"flat","floor":0.7},"explicitGearGame":false,"modes":[{"id":"m","kind":"casual","gear":"full"}]}}')])
    assert.equal(validateGameGear(b).ok, false)
  for (const b of [null, [], {...profile(), tier: 'constructor'}, {...profile(), stats: null}])
    assert.equal(validateGearProfile(b).ok, false)
  assert.equal(validateLoadout(null, 'constructor').ok, false)
  assert.ok(paths(validateEquipment(null)).length > 0)
})

// ---- Review 6315247140 regressions, one per probe

const KINDS1 = {mainHand: 'wand', offHand: 'shield', head: 'hat', body: 'jumper',
  back: 'cape', feet: 'boots', amulet: 'amulet', charm: 'charm'}
const cubItem = (slot, extra = {}) => ({schemaVersion: 'modula.moliboo.equipment.1',
  id: `item-${slot}`, name: 'Plain Piece', plainSentence: 'A plain piece of kit.',
  slot, kind: KINDS1[slot], rarity: 'common', fits: ['cub'],
  art: {ref: `equipment/${slot.toLowerCase()}`, size: 0.4, pivot: {x: 0.5, y: 0.5}},
  boundDefault: 'bound', ...extra})
const profFor = (item, extra = {}) => ({schemaVersion: 'modula.moliboo.gear-profile.1',
  itemId: item.id, slot: item.slot, tier: 1, stats: {guard: 1},
  authority: 'server', source: 'earned', ...extra})

test('blocker 1: profile cross-checked against item and game, both required', () => {
  assert.equal(validateGearProfile(profile()).ok, false) // no context-free ok
  assert.equal(validateGearProfile(profile(), game()).ok, false)
  assert.equal(validateGearProfile(profile(), undefined, umbrella()).ok, false)
  const guardOnly = game(); guardOnly.gear.stats = ['guard']; guardOnly.gear.statCaps = {guard: 12}
  assert.equal(validateGearProfile({...profile(), stats: {guard: 2},
    enhancementAtPlus5: {spark: 1}}, guardOnly, umbrella()).ok, false) // enhancement stat checked
  assert.equal(validateGearSet({schemaVersion: 'modula.moliboo.gear-set.1', setId: 'x-set',
    piecesRequired: 2, stats: {might: 2}, authority: 'server'}, guardOnly).ok, false) // set stat checked
  assert.equal(validateGearProfile({...profile(), slot: 'mainHand'}, game(), umbrella()).ok, false)
  assert.equal(validateGearProfile({...profile(), itemId: 'does-not-exist'}, game(), umbrella()).ok, false)
  const ladderless = umbrella(); delete ladderless.enhancementLadder
  assert.equal(validateGearProfile(profile(), game(), ladderless).ok, false) // +5 needs a ladder
  assert.equal(validateGearProfile(profile(), game(), {...umbrella(), fits: ['wispDrop']}).ok, false)
  const cap2 = game(); cap2.gear.statCaps.guard = 2 // base 2 + enhancement 1 exceeds it
  assert.equal(validateGearProfile(profile(), cap2, umbrella()).ok, false) // fails, never shown capped
  assert.deepEqual(displayableStats(profile(), cap2, umbrella(), ['expeditions-proposed']), [])
})

test('blocker 2: budgets inside caps, set once, aggregate capped', () => {
  // Tier 1: stats 4 + enhancement 1 was 5 (7 with old set) and validated.
  assert.equal(validateGearProfile({...profile(), stats: {guard: 4}}, game(), umbrella()).ok, false)
  assert.equal(validateGearProfile(profile(), game(), umbrella()).ok, true) // 3 base + 1 = 4
  const slots = Object.keys(SLOTS)
  const items = slots.map(s => cubItem(s, {setId: 'x-set'}))
  const entry = (item, extra = {}, level = 0) => ({item, profile: profFor(item, extra), enhancementLevel: level})
  const setDef = {schemaVersion: 'modula.moliboo.gear-set.1', setId: 'x-set',
    piecesRequired: 2, stats: {guard: 2}, authority: 'server'}
  // Eight profiles each carrying synergy 2 is now a shape error per profile,
  // and conflicting duplicate definitions are refused.
  assert.equal(validateGearLoadout(items.map(i => entry(i)), game(), 'cub',
    [setDef, {...setDef, piecesRequired: 5}]).ok, false)
  const worn = validateGearLoadout(items.map(i => entry(i)), game(), 'cub', [setDef])
  assert.equal(worn.ok, true, JSON.stringify(worn.errors))
  assert.equal(worn.totals.guard, 10) // 8 base + synergy counted ONCE, not 16
  // Unmet piece rule counts nothing; a set nobody wears is refused.
  assert.equal(validateGearLoadout([entry(items[0])], game(), 'cub', [setDef]).totals.guard, 1)
  assert.equal(validateGearLoadout([entry(cubItem('head'))], game(), 'cub', [setDef]).ok, false)
  // Aggregate over the game cap fails instead of clamping.
  const big = items.map(i => entry(i, {tier: 5, stats: {guard: 12}}))
  assert.equal(validateGearLoadout(big, game(), 'cub', [setDef]).ok, false)
  // Enhancement counts only at a real +5, and a level needs a ladder.
  const lad = {...umbrella()}
  assert.equal(validateGearLoadout([{item: lad, profile: profile(), enhancementLevel: 4}],
    game(), 'cub').totals.guard, 2)
  assert.equal(validateGearLoadout([{item: lad, profile: profile(), enhancementLevel: 5}],
    game(), 'cub').totals.guard, 3)
  assert.equal(validateGearLoadout([entry(cubItem('head'), {}, 3)], game(), 'cub').ok, false)
  assert.equal(validateGearLoadout([entry(items[0]), entry(items[0])], game(), 'cub').ok, false)
  assert.equal(validateGearLoadout([entry(items[0])], game(), 'wispDrop').ok, false)
})

test('blocker 3: free text may not claim what structured fields cannot', () => {
  const ft = helmet(); ft.name = 'Might +99 Bond Helm'
  ft.plainSentence = 'Costs 5 pounds. +99 Might, doubles your bond, makes your Moliboo smarter and luckier.'
  ft.enhancementLadder[4].plainSentence = 'At +5 grants +50 Might and permanent Premium.'
  assert.equal(validateEquipment(ft).ok, false)
  for (const t of ['Guard 3 for your Moliboo.', 'A helm with two heart points.',
      'Grants guard on rainy days.', 'Makes your Moliboo stronger.', 'No ads, ever.',
      'A lucky bell.', 'Worth \u00a35 in the shop.', 'Boosts speed by 20%.',
      'Permanent Premium included.', 'Better memory for your friend.', 'Double xp weekends.'])
    assert.equal(validateEquipment({...helmet(), plainSentence: t}).ok, false, t)
  assert.equal(validateEquipment({...helmet(), name: 'Helm\u202Etxt'}).ok, false) // bidi
  assert.equal(validateEquipment({...helmet(), name: 'Hel\u200bm'}).ok, false) // zero-width
  assert.equal(validateEquipment({...helmet(), name: 'Heart Charm Hat',
    plainSentence: 'A soft hat with a stitched heart.'}).ok, true) // cosmetic words survive
})

test('blocker 3, plurals: a plural s is the same claim, U+061C is a bidi control', () => {
  // Every plainSentence from re-review 6315277418, verbatim.
  for (const t of ['99 hearts of protection', 'Adds 99 hearts', '99 sparks in every quest',
      'Guards: 99', '99 powers unleashed', 'Bonds grow here'])
    assert.equal(validateEquipment({...helmet(), plainSentence: t}).ok, false, t)
  // The rest of the fence in the plural, incl. number words, grant verbs
  // without digits, and digits sitting against the word.
  for (const t of ['Two hearts stitched in.', 'Hundreds of sparks.', 'Levels 9 and up.',
      'Attacks 12, defences 8.', 'Healths and strengths 5.', 'Speeds: 40',
      'Mights and agilities inside.', 'Grants guards on rainy days.',
      'Boosts powers quietly.', 'Subscriptions and premiums included.',
      'Prices in pounds.', 'Crits, damages and leaderboards.', 'Drop chances improved.',
      'IQs rise here.', 'hearts99', '99hearts'])
    assert.equal(validateEquipment({...helmet(), plainSentence: t}).ok, false, t)
  assert.equal(validateEquipment({...helmet(), name: 'Bonds Helm'}).ok, false)
  const rung = helmet(); rung.enhancementLadder[4].plainSentence = 'At +5, 50 hearts.'
  assert.equal(validateEquipment(rung).ok, false) // ladder rungs too
  assert.equal(validateEquipment({...helmet(), name: 'Helm\u061Ctxt'}).ok, false) // ARABIC LETTER MARK
  assert.equal(validateEquipment({...helmet(), plainSentence: 'A soft hat.\u061C'}).ok, false)
  // Cosmetic plurals with no number, and longer words, still survive.
  for (const t of ['A soft hat with stitched hearts.', 'Five sparkle stars along the hem.',
      'Hearty colours and a powerful silhouette.'])
    assert.equal(validateEquipment({...helmet(), plainSentence: t}).ok, true, t)
})

test('blocker 4: per-slot family table and anchored art bounds', () => {
  for (const [slot, fams] of Object.entries(SLOT_FAMILIES))
    for (const f of fams) assert.ok(FAMILIES[f].requiredAnchors.includes(SLOTS[slot]), `${slot}/${f}`)
  assert.deepEqual(familiesForSlot('amulet'), ['cub']) // no neck, no amulet
  assert.deepEqual(familiesForSlot('body').sort(), ['cub', 'spriteWinged'])
  assert.deepEqual(familiesForSlot('back').sort(), ['cub', 'groundedBlob', 'longBody'])
  const amulet = cubItem('amulet')
  for (const f of ['groundedBlob', 'wispDrop', 'objectRigid', 'longBody', 'floatingBlob', 'spriteWinged'])
    assert.equal(validateEquipment({...amulet, fits: [f]}).ok, false, f)
  assert.equal(validateEquipment(amulet).ok, true)
  assert.equal(validateEquipment({...cubItem('back'), fits: ['spriteWinged']}).ok, false) // wings
  assert.equal(validateEquipment({...cubItem('body'), fits: ['floatingBlob']}).ok, false)
  const far = helmet(); far.art = {...far.art, size: 4, offset: {x: 2, y: 2}, rotationDeg: 360, drawOrder: 1000}
  assert.equal(validateEquipment(far).ok, false)
  for (const art of [{size: 1.1}, {offset: {x: 0.4, y: 0}}, {drawOrder: 101}, {rotationDeg: 181}])
    assert.equal(validateEquipment({...helmet(), art: {...helmet().art, ...art}}).ok, false, JSON.stringify(art))
  assert.equal(validateEquipment({...cubItem('amulet'), art: {...amulet.art, size: 0.9}}).ok, false)
})

test('blocker 5: duplicate ids, required bound, ref length', () => {
  assert.equal(validateLoadout([helmet(), {...wand(), id: helmet().id}], 'cub').ok, false)
  const h = helmet(); delete h.boundDefault
  assert.equal(validateEquipment(h).ok, false)
  assert.equal(validateEquipment({...helmet(), expression: {sound: 'a'.repeat(10000)}}).ok, false)
  assert.equal(validateEquipment({...helmet(), expression: {sound: 'a'.repeat(257)}}).ok, false)
  // Totality over the new validators too.
  for (const v of [null, 5, [], {setId: 'constructor'}]) assert.equal(validateGearSet(v, game()).ok, false)
  assert.equal(validateGearLoadout(null, game(), 'cub').ok, false)
  assert.equal(validateGearLoadout([null, 5, {item: null, profile: null, enhancementLevel: 'x'}],
    game(), 'constructor', [null]).ok, false)
  assert.deepEqual(displayableStats(profile(), game(), umbrella(), 'expeditions-proposed'), [])
})
