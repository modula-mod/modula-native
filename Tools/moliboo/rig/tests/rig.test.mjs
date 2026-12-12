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
const clone = o => structuredClone(o)

test('both example rigs validate, with the incomplete face set said plainly', () => {
  for (const rig of [grounded, wisp]) {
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
