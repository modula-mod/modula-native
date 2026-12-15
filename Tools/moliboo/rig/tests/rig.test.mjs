// Moliboo Rig v1 reference tests. Run: node --test Tools/moliboo/rig/tests/*.test.mjs
// No dependencies. The golden frames are the conformance contract for the
// Swift (A2) and Kotlin/TypeScript (A3) evaluators.
import {test} from 'node:test'
import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {validateRig, evaluateRig, stepSprings, hitTest, goldenFrame,
  personalityFromDNA, familyForDNA, FAMILIES, PERSONALITY_BOUNDS} from '../rig.mjs'

const load = p => JSON.parse(readFileSync(new URL(p, import.meta.url)))
const grounded = load('../examples/grounded-blob.rig.json')
const wisp = load('../examples/wisp-drop.rig.json')
const golden = load('./golden-frames.json')
const floating = load('../examples/floating-blob.rig.json')
const sprite = load('../examples/sprite-winged.rig.json')
const cub = load('../examples/cub.rig.json')
const clone = o => structuredClone(o)

test('both example rigs validate, with the incomplete face set said plainly', () => {
  for (const rig of [grounded, wisp, floating, sprite, cub]) {
    const r = validateRig(rig)
    assert.deepEqual(r.errors, [])
    assert.match(r.warnings[0].message, /face set incomplete/)
  }
})

test('golden frames match exactly', () => {
  const rigs = {grounded, wisp}
  for (const [name, c] of Object.entries(golden.cases)) {
    assert.deepEqual(goldenFrame(rigs[c.rig], c.input), c.frame, name)
  }
})

test('a wisp glides and never grows legs; a blob runs with alternating feet', () => {
  assert.equal(wisp.bones.some(b => b.id.startsWith('foot')), false)
  const a = evaluateRig(grounded, {playing: [{clip: 'run', time: 0}]})
  const b = evaluateRig(grounded, {playing: [{clip: 'run', time: 0.22}]})
  assert.ok(a.world.footL.x < a.world.footR.x && b.world.footL.x > b.world.footR.x - 0.4)
  assert.notEqual(a.world.footL.x, b.world.footL.x)
})

test('layers compose: tease face over a walk, gaze clamped, blink closes eyes', () => {
  const r = evaluateRig(grounded, {playing: [{clip: 'tease', time: 0.3}, {clip: 'walk', time: 0.18}],
    gaze: {x: 9, y: -9}, blink: 1})
  assert.equal(r.slots.eyeL, 'eyeNarrow')
  assert.equal(r.slots.mouth, 'mouthGrin')
  assert.ok(Math.abs(r.pose.eyeL.x - (-0.18)) <= 0.036, 'pupil travel is clamped, not caller-controlled')
  assert.ok(r.pose.eyeL.scaleY < 0.1)
})

test('joint limits win over clips, springs and personality', () => {
  const rig = clone(grounded)
  rig.clips.push({id: 'wild', layer: 'locomotion', blend: 'additive', duration: 1,
    tracks: [{bone: 'body', channel: 'rotationDeg', keys: [{t: 0, v: 400}]}]})
  const r = evaluateRig(rig, {playing: [{clip: 'wild', time: 0}], springOffsets: {bodySquash: 9},
    personality: {amplitude: 99}})
  assert.equal(r.pose.body.rotationDeg, 24)
  assert.ok(r.pose.body.scaleY <= 1.22)
  assert.equal(r.personality.amplitude, PERSONALITY_BOUNDS.amplitude[1])
})

test('override clips cross-fade by weight; loops wrap, one-shots clamp', () => {
  const rig = clone(grounded)
  rig.clips.push({id: 'lean', layer: 'locomotion', blend: 'override', duration: 1, loop: false,
    tracks: [{bone: 'body', channel: 'rotationDeg', keys: [{t: 0, v: 20}, {t: 1, v: 20}]}]})
  assert.equal(evaluateRig(rig, {playing: [{clip: 'lean', time: 5, weight: 0.5}]}).pose.body.rotationDeg, 10)
  const looped = evaluateRig(grounded, {playing: [{clip: 'idle', time: 2.8 + 1.4}]})
  const plain = evaluateRig(grounded, {playing: [{clip: 'idle', time: 1.4}]})
  assert.deepEqual(looped.world, plain.world)
})

test('springs settle, stay bounded, and frame rate does not change the being', () => {
  let s = {}, offsets
  ;({state: s, offsets} = stepSprings(grounded, s, 1 / 60, {bodySquash: 4}))
  assert.ok(Math.abs(offsets.bodySquash) <= 0.16)
  for (let i = 0; i < 240; i++) ({state: s, offsets} = stepSprings(grounded, s, 1 / 60))
  assert.ok(Math.abs(offsets.bodySquash) < 0.002, 'a poke settles; it does not oscillate forever')
  const fast = stepSprings(grounded, {}, 1 / 30, {bodySquash: 2}).offsets.bodySquash
  let slow = stepSprings(grounded, {}, 1 / 60, {bodySquash: 2})
  slow = stepSprings(grounded, slow.state, 1 / 60)
  assert.ok(Math.abs(fast - slow.offsets.bodySquash) < 1e-9)
})

test('hit regions name the part touched, head before belly', () => {
  const {world} = evaluateRig(grounded)
  assert.equal(hitTest(grounded, world, {x: 0, y: -0.05}), 'head')
  assert.equal(hitTest(grounded, world, {x: 0, y: 0.34}), 'belly')
  assert.equal(hitTest(grounded, world, {x: 0.9, y: 0.9}), null)
})

test('DNA becomes bounded motion; shy+dry teases less than playful+social', () => {
  const playful = personalityFromDNA({curiosity: 90, energy: 90, sociability: 90, humour: 'playful', patience: 'low'})
  const gentle = personalityFromDNA({curiosity: 20, energy: 15, sociability: 10, humour: 'gentle', patience: 'high'})
  for (const p of [playful, gentle, personalityFromDNA({energy: 999, humour: '???'})]) {
    for (const [k, [lo, hi]] of Object.entries(PERSONALITY_BOUNDS)) assert.ok(p[k] >= lo && p[k] <= hi, k)
  }
  assert.ok(playful.tempo > gentle.tempo && playful.mischief > gentle.mischief * 3)
  assert.ok(gentle.shyness > playful.shyness && gentle.blinkInterval > playful.blinkInterval)
  assert.deepEqual(personalityFromDNA({curiosity: 72, energy: 41, sociability: 58, humour: 'playful', patience: 'high'}),
    personalityFromDNA({curiosity: 72, energy: 41, sociability: 58, humour: 'playful', patience: 'high'}))
})

test('every Genesis DNA body maps to a family; unknown body is null, never a substitute', () => {
  for (const body of ['puff', 'sprite', 'orb', 'wisp', 'cub']) assert.ok(FAMILIES[familyForDNA({body}).family], body)
  assert.equal(familyForDNA({body: 'dragon'}), null)
  assert.equal(familyForDNA({}), null)
  assert.deepEqual(familyForDNA({body: 'cub', silhouette: 'tall', eyes: 'sparkle'}),
    {family: 'cub', proportions: {scaleX: 0.88, scaleY: 1.12}, eyeSet: 'sparkle'})
  assert.equal(Object.keys(FAMILIES).length, 7)
})

test('validator refuses mesh/code creep, escapes, cycles and fake identity', () => {
  const cases = [
    r => { r.mesh = {} },
    r => { r.parts[0].ref = 'https://example.com/x.png' },
    r => { r.parts[0].ref = '../outside.png' },
    r => { r.bones.find(b => b.id === 'body').parent = 'face' },
    r => { r.skin = {id: 'x', certificate: 'MLB-CERT-fake'} },
    r => { r.expressions.push('sad') },
    r => { r.stateGraph.transitions[0].condition = 'runCode()' },
    r => { r.anchors = r.anchors.filter(a => a.id !== 'headTop') },
    r => { r.clips[0].tracks[0].keys.reverse() },
    r => { r.springs[0].max = 0 },
    r => { r.personality = {tempo: 9} },
    r => { r.family = 'dragon' },
  ]
  for (const mutate of cases) {
    const rig = clone(grounded); mutate(rig)
    assert.equal(validateRig(rig).ok, false, String(mutate))
  }
  assert.equal(validateRig(grounded, {bytes: 999_999}).ok, false, 'family size budget')
  assert.equal(validateRig(null).ok, false)
})

// Review 6315143887 probes, each as a regression. A mutation helper so a
// failure names the hole that reopened, not an anonymous index.
const refused = (name, mutate) => {
  const rig = clone(grounded); mutate(rig)
  const r = validateRig(rig)
  assert.equal(r.ok, false, name)
  assert.ok(r.errors.every(e => e.path && e.message), `${name}: errors carry paths`)
  return r
}
const validSkin = () => ({id: 'testSkin', palette: {mid: '#112233'},
  proportions: {scaleX: 1, scaleY: 1}, partRefs: {bodyMain: 'native:ellipse'}, expressions: ['smile']})

test('skin refs, expressions and nested fields get no bypass', () => {
  const skinned = clone(grounded); skinned.skin = validSkin()
  assert.deepEqual(validateRig(skinned).errors, [], 'the honest skin still validates')
  refused('skin URL ref', r => { r.skin = {...validSkin(), partRefs: {bodyMain: 'https://example.com/x.png'}} })
  refused('skin escape ref', r => { r.skin = {...validSkin(), partRefs: {bodyMain: '../outside.png'}} })
  refused('skin dot-segment ref', r => { r.skin = {...validSkin(), partRefs: {bodyMain: 'art/../outside.png'}} })
  refused('skin unknown part', r => { r.skin = {...validSkin(), partRefs: {nope: 'native:ellipse'}} })
  refused('skin sad', r => { r.skin = {...validSkin(), expressions: ['sad']} })
  refused('skin undeclared expression', r => { r.skin = {...validSkin(), expressions: ['wink']} })
  refused('skin proportions -99/999', r => { r.skin = {...validSkin(), proportions: {scaleX: -99, scaleY: 999}} })
  refused('skin palette role', r => { r.skin = {...validSkin(), palette: {price: '#112233'}} })
  refused('bone mesh', r => { r.bones[0].mesh = {} })
  refused('clip code', r => { r.clips[0].code = 'run()' })
  refused('provenance price', r => { r.provenance.price = 9 })
  refused('provenance certificate', r => { r.provenance.certificate = 'MLB-CERT-fake' })
  refused('provenance script', r => { r.provenance.script = 'run()' })
  refused('part shader', r => { r.parts[0].shader = 'x' })
  refused('slot code', r => { r.slots[0].code = 'x' })
  refused('anchor mesh', r => { r.anchors[0].mesh = {} })
  refused('spring code', r => { r.springs[0].code = 'x' })
  refused('hit shape code', r => { r.hitRegions[0].shape.code = 'x' })
  refused('track code', r => { r.clips[0].tracks[0].code = 'x' })
  refused('key code', r => { r.clips[0].tracks[0].keys[0].code = 'x' })
  refused('state graph code', r => { r.stateGraph.code = 'x' })
  refused('state price', r => { r.stateGraph.states[0].price = 1 })
  refused('transition code', r => { r.stateGraph.transitions[0].code = 'x' })
  refused('gaze code', r => { r.gaze.code = 'x' })
  refused('blink code', r => { r.blink.code = 'x' })
  refused('rest unknown channel', r => { r.bones[0].rest.z = 1 })
  refused('limits unknown channel', r => { r.bones[1].limits.z = [0, 1] })
})

test('validator is total over malformed JSON: errors with paths, never a throw', () => {
  for (const bad of [null, 5, 'rig', [], true]) assert.equal(validateRig(bad).ok, false)
  refused('null bone', r => { r.bones[0] = null })
  refused('modules=5', r => { r.modules = 5 })
  refused('clips[0].tracks=5', r => { r.clips[0].tracks = 5 })
  refused('bones=null', r => { r.bones = null })
  refused('numeric part', r => { r.parts[0] = 7 })
  refused('string rest', r => { r.bones[0].rest = 'here' })
  refused('array limits', r => { r.bones[1].limits = [0, 1] })
  refused('null track', r => { r.clips[0].tracks[0] = null })
  refused('null key', r => { r.clips[0].tracks[0].keys[0] = null })
  refused('keys=5', r => { r.clips[0].tracks[0].keys = 5 })
  refused('slotTracks=5', r => { r.clips.find(c => c.id === 'smile').slotTracks = 5 })
  refused('stateGraph=5', r => { r.stateGraph = 5 })
  refused('states=null entry', r => { r.stateGraph.states[0] = null })
  refused('gaze=5', r => { r.gaze = 5 })
  refused('pupilBones=5', r => { r.gaze.pupilBones = 5 })
  refused('blink bones string', r => { r.blink.bones = 'eyeL' })
  refused('skin array', r => { r.skin = [] })
  refused('partRefs=5', r => { r.skin = {partRefs: 5} })
  refused('expressions=5', r => { r.expressions = 5 })
  refused('personality=5', r => { r.personality = 5 })
  refused('provenance=5', r => { r.provenance = 5 })
  refused('hit shape null', r => { r.hitRegions[0].shape = null })
  refused('size string', r => { r.parts[0].size = 'big' })
  refused('id number', r => { r.id = 5 })
  refused('family object', r => { r.family = {} })
})

test('finite bounds and structural rules, not just positive numbers', () => {
  refused('spring stiffness 1e12', r => { r.springs[0].stiffness = 1e12 })
  refused('spring max 999', r => { r.springs[0].max = 999 })
  refused('spring damping 9999', r => { r.springs[0].damping = 9999 })
  refused('rotation spring max 999', r => { r.springs.find(s => s.channel === 'rotationDeg').max = 999 })
  refused('gaze maxPupil 999', r => { r.gaze.maxPupil = 999 })
  refused('gaze maxFace 999', r => { r.gaze.maxFace = 999 })
  refused('gaze maxFaceDeg 9999', r => { r.gaze.maxFaceDeg = 9999 })
  refused('blink closedScaleY 5', r => { r.blink.closedScaleY = 5 })
  refused('anchor x 99999', r => { r.anchors[0].x = 99999 })
  refused('anchor y string', r => { r.anchors[0].y = 'up' })
  refused('rest x 999', r => { r.bones[1].rest.x = 999 })
  refused('rest scale -1', r => { r.bones[1].rest.scaleX = -1 })
  refused('limits outside channel', r => { r.bones[1].limits.rotationDeg = [-9999, 9999] })
  refused('rest outside limits', r => { r.bones[1].limits.rotationDeg = [10, 20] })
  refused('part size 999', r => { r.parts[0].size = [999, 1] })
  refused('drawOrder 99999', r => { r.slots[0].drawOrder = 99999 })
  refused('hit w 999', r => { r.hitRegions[0].shape.w = 999 })
  refused('clip key y 999', r => { r.clips[0].tracks[0].keys[0].v = 999 })
  refused('extra parentless bone', r => { r.bones.push({id: 'extra'}) })
  refused('root with parent', r => { r.bones[0].parent = 'body' })
  refused('duplicate state id', r => { r.stateGraph.states.push({...r.stateGraph.states[0]}) })
  refused('duplicate module', r => { r.modules = ['ears', 'ears'] })
  refused('duplicate expression', r => { r.expressions.push('smile') })
  refused('duplicate track', r => { r.clips[0].tracks.push(clone(r.clips[0].tracks[0])) })
  refused('duplicate slot track', r => {
    const c = r.clips.find(x => x.id === 'smile'); c.slotTracks.push(clone(c.slotTracks[0])) })
  refused('unsorted slot keys', r => {
    r.clips.find(c => c.id === 'smile').slotTracks[2].keys =
      [{t: 0.2, part: 'mouthGrin'}, {t: 0.1, part: 'mouthSmile'}] })
  refused('slot keys at one instant', r => {
    r.clips.find(c => c.id === 'smile').slotTracks[2].keys =
      [{t: 0.1, part: 'mouthGrin'}, {t: 0.1, part: 'mouthSmile'}] })
  refused('empty clip', r => { r.clips[0].tracks = []; delete r.clips[0].slotTracks })
  refused('empty slots', r => { r.slots = [] })
  refused('empty parts', r => { r.parts = [] })
  refused('empty bones', r => { r.bones = [] })
  refused('empty clips', r => { r.clips = [] })
  refused('empty anchors', r => { r.anchors = [] })
})

test('a declared expression must resolve to its own expression clip', () => {
  refused('all 13 declared, every expression clip deleted', r => {
    r.expressions = ['neutral', 'smile', 'grin', 'laugh', 'wink', 'tease', 'shy',
      'proud', 'curious', 'surprised', 'thinking', 'focused', 'sleepy']
    r.clips = r.clips.filter(c => c.layer !== 'expression')
  })
  refused('grin declared, grin clip deleted (a grin mouth in tease is not grin)', r => {
    r.clips = r.clips.filter(c => c.id !== 'grin')
  })
  refused('grin clip on the wrong layer', r => { r.clips.find(c => c.id === 'grin').layer = 'effects' })
  for (const rig of [grounded, wisp]) {
    assert.ok(rig.clips.some(c => c.id === 'grin' && c.layer === 'expression'), rig.id)
  }
})

test('slot winner is the strongest clip in the layer, in either playing order', () => {
  const tease = {clip: 'tease', time: 0.3, weight: 0.9}
  const sleepy = {clip: 'sleepy', time: 0.3, weight: 0.5}
  assert.equal(evaluateRig(grounded, {playing: [tease, sleepy]}).slots.mouth, 'mouthGrin')
  assert.equal(evaluateRig(grounded, {playing: [sleepy, tease]}).slots.mouth, 'mouthGrin')
  // Equal weight: lexicographically smallest clip id (sleepy < tease), either order.
  const tie = [{clip: 'tease', time: 0.3, weight: 0.5}, {clip: 'sleepy', time: 0.3, weight: 0.5}]
  assert.equal(evaluateRig(grounded, {playing: tie}).slots.mouth, 'mouthSmall')
  assert.equal(evaluateRig(grounded, {playing: [...tie].reverse()}).slots.mouth, 'mouthSmall')
  // Under half weight no clip swaps a slot at all.
  assert.equal(evaluateRig(grounded, {playing: [{...tease, weight: 0.49}]}).slots.mouth, 'mouthSmile')
  assert.equal(golden.cases.groundedSlotStrongestWins.frame.slots.mouth, 'mouthGrin',
    'the golden frames pin competing slot weights for A2/A3')
})

test('JSON Schema carries the same contract where a static schema can', () => {
  const schema = load('../moliboo-rig-v1.schema.json')
  const skin = schema.properties.skin.properties
  assert.deepEqual(skin.expressions.items, {$ref: '#/$defs/expression'})
  assert.equal(schema.$defs.expression.enum.includes('sad'), false)
  assert.equal(skin.partRefs.additionalProperties.$ref, '#/$defs/safeRef')
  assert.equal(schema.properties.parts.items.properties.ref.$ref, '#/$defs/safeRef')
  const safe = new RegExp(schema.$defs.safeRef.pattern)
  for (const bad of ['https://example.com/x.png', '../outside.png', 'art/../x.png', '/abs.png', 'data:x'])
    assert.equal(safe.test(bad), false, bad)
  for (const good of ['native:eye/bead', 'art/body-main.png']) assert.ok(safe.test(good), good)
  assert.equal(skin.proportions.properties.scaleX.maximum, 1.5)
  assert.equal(schema.properties.springs.items.properties.stiffness.maximum, 1000)
  assert.equal(schema.properties.gaze.properties.maxPupil.maximum, 0.2)
  assert.equal(schema.properties.gaze.properties.maxFaceDeg.maximum, 45)
  assert.equal(schema.properties.blink.properties.closedScaleY.maximum, 1)
  for (const k of ['bones', 'slots', 'parts', 'anchors', 'clips'])
    assert.equal(schema.properties[k].minItems, 1, k)
  // No nested object in the schema is open-ended.
  const walk = node => {
    if (Array.isArray(node)) return node.forEach(walk)
    if (!node || typeof node !== 'object') return
    if (node.type === 'object' && node.properties) assert.equal(node.additionalProperties, false)
    Object.values(node).forEach(walk)
  }
  walk(schema)
})

// Re-review 6315176348: inherited Object.prototype members are ordinary
// parsed JSON, so they must be refused with paths, never found in a table.
test('prototype keys are refused with paths, never a throw or an inherited member', () => {
  for (const key of ['constructor', '__proto__', 'toString']) {
    // JSON.parse on purpose: an object literal would swallow __proto__ as a
    // prototype setter, while a package file carries it as a real own key.
    const badFamily = JSON.parse(JSON.stringify({...grounded, family: key}))
    let familyResult
    assert.doesNotThrow(() => { familyResult = validateRig(badFamily) }, `family ${key}`)
    assert.equal(familyResult.ok, false, `family ${key}`)
    assert.ok(familyResult.errors.some(e => e.path === '$.family'), `family ${key} names $.family`)

    const badPersonality = JSON.parse(JSON.stringify(grounded))
    badPersonality.personality = JSON.parse(`{"${key}": 1}`)
    assert.ok(Object.hasOwn(badPersonality.personality, key), `${key} is a real own key`)
    let personalityResult
    assert.doesNotThrow(() => { personalityResult = validateRig(badPersonality) }, `personality ${key}`)
    assert.equal(personalityResult.ok, false, `personality ${key}`)
    assert.ok(personalityResult.errors.some(e => e.path === `$.personality.${key}`),
      `personality ${key} names its own path`)

    // The other tables keyed by untrusted strings stay neutral, not inherited.
    assert.deepEqual(familyForDNA({body: 'cub', silhouette: key}).proportions,
      {scaleX: 1, scaleY: 1}, `silhouette ${key}`)
    assert.deepEqual(personalityFromDNA({humour: key, patience: key}),
      personalityFromDNA({}), `DNA ${key}`)
  }
  // An unknown ease falls back to easeInOut instead of calling a prototype member.
  const badEase = clone(grounded)
  badEase.clips[0].tracks.forEach(t => t.keys.forEach(k => { k.ease = '__proto__' }))
  assert.deepEqual(evaluateRig(badEase, {playing: [{clip: 'idle', time: 0.7}]}).world,
    evaluateRig(grounded, {playing: [{clip: 'idle', time: 0.7}]}).world)
  // And a legal plain id that happens to shadow a prototype member still
  // resolves as itself: the world cache and spring state key on own keys.
  for (const id of ['constructor', 'toString']) {
    const rig = clone(grounded)
    rig.bones.push({id, parent: 'body', rest: {x: 0.1, y: 0.1}})
    rig.springs[0].id = id
    assert.deepEqual(validateRig(rig).errors, [], `${id} is a plain id`)
    const {world} = evaluateRig(rig)
    assert.ok(Object.hasOwn(world, id), `${id} bone resolves`)
    assert.ok(Number.isFinite(world[id].x) && Number.isFinite(world[id].y), `${id} world is numbers`)
    const stepped = stepSprings(rig, {}, 1 / 60, JSON.parse(`{"${id}": 2}`))
    assert.ok(Number.isFinite(stepped.offsets[id]) && stepped.offsets[id] !== 0, `${id} spring steps`)
  }
})

test('A3: every DNA body has a real family rig, and bodies stay themselves', () => {
  const byFamily = Object.fromEntries([floating, wisp, sprite, cub].map(r => [r.family, r]))
  for (const body of ['puff', 'sprite', 'orb', 'wisp', 'cub']) {
    assert.ok(byFamily[familyForDNA({body}).family], body)
  }
  assert.equal(floating.bones.some(b => b.id.startsWith('foot')), false)
  assert.ok(sprite.bones.some(b => b.id === 'wingL') && !sprite.clips.some(c => c.id === 'run'))
  assert.ok(['earL', 'earR', 'tail', 'footL'].every(id => cub.bones.some(b => b.id === id)))
  for (const rig of [floating, wisp, sprite, cub]) {
    assert.equal(rig.expressions.includes('sad'), false, rig.id)
    assert.ok(evaluateRig(rig, {playing: [{clip: 'idle', time: 0.5}]}).world.body, rig.id)
  }
})
