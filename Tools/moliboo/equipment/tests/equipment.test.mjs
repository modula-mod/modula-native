import {test} from 'node:test'
import assert from 'node:assert/strict'
import {readFileSync, readdirSync} from 'node:fs'
import {validateEquipment, validateLoadout, validateGameGear, validateGearProfile,
  displayableStats, familiesForSlot, fitsRig} from '../equipment.mjs'

const ex = n => JSON.parse(readFileSync(new URL(`../examples/${n}`, import.meta.url), 'utf8'))
const helmet = () => ex('mushroom-helmet.equipment.json')
const wand = () => ex('bubble-wand.equipment.json')
const game = () => ex('expeditions-proposed.game-gear.json')
const profile = () => ex('umbrella-shield.gear-profile.json')
const paths = r => r.errors.map(e => e.path)

test('every shipped example validates', () => {
  for (const f of readdirSync(new URL('../examples/', import.meta.url))) {
    const doc = ex(f)
    const r = f.includes('.equipment.') ? validateEquipment(doc)
      : f.includes('.game-gear.') ? validateGameGear(doc) : validateGearProfile(doc, game())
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
  assert.equal(validateGearProfile(profile(), game()).ok, true)
  assert.equal(validateGearProfile({...profile(), authority: 'client'}).ok, false)
  assert.equal(validateGearProfile({...profile(), source: 'bought'}).ok, false)
  assert.equal(validateGearProfile({...profile(), stats: {guard: 99}}).ok, false)
  assert.equal(validateGearProfile({...profile(), stats: {guard: 4, heart: 1}}).ok, false) // tier 1 = 4
  assert.equal(validateGearProfile({...profile(), rarity: 'legendary'}).ok, false) // rarity is not power
  assert.equal(validateGearProfile({...profile(), enhancementAtPlus5: {guard: 1, heart: 1}}).ok, false)
  assert.equal(validateGearProfile({...profile(),
    set: {setId: 'rainy-day', piecesRequired: 2, stats: {guard: 2, heart: 1}}}).ok, false)
  assert.equal(validateGearProfile(profile(), ex('runner.game-gear.json')).ok, false)
  const narrow = game(); narrow.acceptedSlots = ['head']
  assert.equal(validateGearProfile(profile(), narrow).ok, false)
})

test('no fake numbers: nothing displayable until a live game makes it true', () => {
  assert.deepEqual(displayableStats(profile(), game(), []), [])
  assert.deepEqual(displayableStats(profile(), game(), undefined), [])
  // A game cannot declare itself live; only the caller registry counts.
  assert.deepEqual(displayableStats(profile(), {...game(), live: true}, []), [])
  assert.deepEqual(displayableStats(profile(), game(), ['expeditions-proposed']),
    [{gameId: 'expeditions-proposed', stat: 'guard', value: 3},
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
