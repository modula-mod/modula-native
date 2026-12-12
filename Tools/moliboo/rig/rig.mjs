// Moliboo Rig v1 — Modula-owned skeletal JSON: reference validator + evaluator.
//
// A1 (Alive Moliboo, 2026-12-12). One diffable JSON source for a body-family
// skeleton, slots/parts, clips, anchors, hit regions, springs and personality
// parameters. This module is the *reference* semantics: the Swift evaluator
// (A2) and Kotlin/TypeScript evaluators (A3) conform to the golden frames in
// tests/, they do not invent their own. No dependencies, so the same file runs
// in Node (validator, tests) and in the browser preview (preview.html).
//
// Deliberately narrow v1: 2D cut-out bones, translation/rotation/scale,
// easing, slot swaps (eyes/mouths/hands), draw order, additive layers,
// weighted cross-fades, gaze/blink, procedural springs. NO mesh skinning, NO
// shaders, NO text/audio, NO general-purpose editor, NO embedded code: a rig
// is data a package can carry and a validator can refuse.
//
// Coordinates reuse the shipped registry convention
// (ios/Modula/Resources/Moliboo/moliboo_registry.json `coordinateConvention`
// and MascotRig.swift): fractions of figure size s from the centre of the
// 2.0s x 1.9s canvas, x right, y DOWN, rotation degrees clockwise.
// Bone rest transforms are relative to the parent bone; the root is relative
// to the canvas centre. Clip `additive` values are deltas from rest;
// `override` values are absolute local values.

export const SCHEMA_VERSION = 'modula.moliboo.rig.1'

// Evaluation order is fixed by the format, not by a rig: a blink must never
// fight a wink by reordering, and wardrobe always rides the finished body.
export const LAYERS = ['locomotion', 'expression', 'gaze', 'blink', 'springs', 'wardrobe', 'effects']
export const CHANNELS = ['x', 'y', 'rotationDeg', 'scaleX', 'scaleY', 'opacity']
export const EASES = ['linear', 'easeIn', 'easeOut', 'easeInOut', 'step']
export const PART_KINDS = ['nativeShape', 'vectorPath', 'raster']

// Face vocabulary Alive needs. Today's renderer has eye styles
// normal/happy/spiral only (MascotEyeStyle); a rig names the sets it actually
// ships and the validator warns about the rest — never a silent fake face.
// `sad` is deliberately absent: no sad-face punishment (ALIVE_MOLIBOO §1).
export const EXPRESSIONS = ['neutral', 'smile', 'grin', 'laugh', 'wink', 'tease', 'shy',
  'proud', 'curious', 'surprised', 'thinking', 'focused', 'sleepy']

const COMMON_ANCHORS = ['ground', 'headTop', 'face', 'neck', 'chest', 'back', 'aura']

// Seven body families from the A1 art audit (docs/moliboo/ALIVE-A1-ART-AUDIT.md).
// A family is a locomotion + skeleton decision, not a silhouette: ears, wings,
// tails and antennae are appendage modules on named bones, so 215 characters
// do not become 215 rigs or a combinatorial family list.
export const FAMILIES = {
  groundedBlob: {
    locomotion: 'walk/run/hop on two feet, no neck, face bone inside the body',
    requiredBones: ['root', 'body', 'face', 'eyeL', 'eyeR', 'mouth', 'armL', 'armR', 'footL', 'footR'],
    requiredAnchors: [...COMMON_ANCHORS, 'handL', 'handR', 'feet', 'waist'],
    dnaBodies: [],
  },
  floatingBlob: {
    locomotion: 'hover/drift, no ground contact, shadow scales with height',
    requiredBones: ['root', 'body', 'face', 'eyeL', 'eyeR', 'mouth'],
    requiredAnchors: [...COMMON_ANCHORS],
    dnaBodies: ['puff', 'orb'],
  },
  wispDrop: {
    locomotion: 'hover with a tapered tail tip that lags; never grows legs',
    requiredBones: ['root', 'body', 'face', 'eyeL', 'eyeR', 'mouth', 'tailTip'],
    requiredAnchors: [...COMMON_ANCHORS, 'tailTip'],
    dnaBodies: ['wisp'],
  },
  cub: {
    locomotion: 'upright eared cub: paws, ears and tail as real bones',
    requiredBones: ['root', 'body', 'face', 'eyeL', 'eyeR', 'mouth', 'armL', 'armR', 'footL', 'footR', 'earL', 'earR', 'tail'],
    requiredAnchors: [...COMMON_ANCHORS, 'handL', 'handR', 'feet', 'waist', 'tailTip'],
    dnaBodies: ['cub'],
  },
  spriteWinged: {
    locomotion: 'wing bones drive travel; may perch, never pretends to run',
    requiredBones: ['root', 'body', 'face', 'eyeL', 'eyeR', 'mouth', 'wingL', 'wingR'],
    requiredAnchors: [...COMMON_ANCHORS],
    dnaBodies: ['sprite'],
  },
  objectRigid: {
    locomotion: 'rigid object: roll/waddle/tip, squash is a family choice, not a default',
    requiredBones: ['root', 'body', 'face', 'eyeL', 'eyeR', 'mouth'],
    requiredAnchors: [...COMMON_ANCHORS, 'feet'],
    dnaBodies: [],
  },
  longBody: {
    locomotion: 'horizontal body (whale/wyrm): head and tail segments, swim/slither',
    requiredBones: ['root', 'body', 'face', 'eyeL', 'eyeR', 'mouth', 'tail'],
    requiredAnchors: [...COMMON_ANCHORS, 'tailTip'],
    dnaBodies: [],
  },
}

export const APPENDAGE_MODULES = ['ears', 'wings', 'tail', 'antennae', 'crest', 'fins', 'tentacles', 'wheels']

// Size budgets from ALIVE_MOLIBOO §3 (estimates to validate on the A2 hero).
export const BUDGETS = {familyJsonBytes: 200_000, skinBytes: 600_000, maxBones: 64, maxClips: 96, maxParts: 128}

// Personality parameters: bounded, because extreme values break joints.
// Same clip, different creature — this is where DNA becomes motion.
export const PERSONALITY_BOUNDS = {
  tempo: [0.7, 1.4], amplitude: [0.5, 1.3], bounce: [0, 1], blinkInterval: [2.2, 6.5],
  gazeLag: [0.04, 0.35], curiosity: [0, 1], shyness: [0, 1], mischief: [0, 1],
  recovery: [0.5, 1.5], // spring stiffness multiplier
}
export const NEUTRAL_PERSONALITY = Object.freeze({
  tempo: 1, amplitude: 1, bounce: 0.5, blinkInterval: 3.7, gazeLag: 0.14,
  curiosity: 0.5, shyness: 0.3, mischief: 0.3, recovery: 1,
})

const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v))
const isNum = v => typeof v === 'number' && Number.isFinite(v)
const ID = /^[a-z][a-zA-Z0-9_-]{0,63}$/
// A part ref is a package-relative name or a native: shape id. Never a URL,
// never data:, never a path that leaves the package.
const SAFE_REF = /^(native:[a-z][a-zA-Z0-9/_-]*|[a-z0-9][a-z0-9/_.-]*)$/

export function clampPersonality(p = {}) {
  const out = {}
  for (const [k, [lo, hi]] of Object.entries(PERSONALITY_BOUNDS)) {
    out[k] = clamp(isNum(p[k]) ? p[k] : NEUTRAL_PERSONALITY[k], lo, hi)
  }
  return out
}

/// DNA -> motion parameters. Input is the server DNA the app already decodes
/// (MolibooGenesisDNA: curiosity/energy/sociability 0-100, humour
/// playful|dry|gentle|witty, patience low|medium|high). Unknown or missing
/// fields stay neutral; this derives *motion*, it never invents an identity,
/// and teasing on/off is a user option, not a DNA verdict.
export function personalityFromDNA(dna = {}) {
  const score = v => (isNum(v) ? clamp(v, 0, 100) / 100 : 0.5)
  const energy = score(dna.energy), curiosity = score(dna.curiosity), sociability = score(dna.sociability)
  const humour = {playful: 0.85, witty: 0.65, dry: 0.35, gentle: 0.2}[dna.humour] ?? 0.4
  const patience = {low: 0.2, medium: 0.5, high: 0.85}[dna.patience] ?? 0.5
  return clampPersonality({
    tempo: 0.82 + energy * 0.42,
    amplitude: 0.72 + energy * 0.38 + sociability * 0.12,
    bounce: 0.15 + energy * 0.75,
    blinkInterval: 5.6 - energy * 2.4,
    gazeLag: 0.26 - curiosity * 0.16,
    curiosity,
    shyness: clamp(1 - sociability, 0, 1) * 0.8,
    // Affectionate mischief needs humour AND sociability; a dry, shy being
    // teases rarely. Patience lengthens recovery, it does not add nagging.
    mischief: humour * (0.35 + sociability * 0.65),
    recovery: 1.35 - patience * 0.6,
  })
}

/// Genesis DNA body -> rig family, silhouette -> proportions. Returns null for
/// an unknown body: A0/A2 must show an honest state, never a substitute being.
export function familyForDNA(dna = {}) {
  const family = Object.keys(FAMILIES).find(f => FAMILIES[f].dnaBodies.includes(dna.body))
  if (!family) return null
  const proportions = {
    round: {scaleX: 1, scaleY: 1}, tall: {scaleX: 0.88, scaleY: 1.12},
    wide: {scaleX: 1.14, scaleY: 0.9}, small: {scaleX: 0.86, scaleY: 0.86},
  }[dna.silhouette] ?? {scaleX: 1, scaleY: 1}
  // puff and orb share a skeleton; the skin (cloud vs orb shape, palette,
  // springs) is what makes them different beings, said plainly in the audit.
  return {family, proportions, eyeSet: ['round', 'sparkle', 'sleepy', 'bright'].includes(dna.eyes) ? dna.eyes : 'round'}
}

// ---------------------------------------------------------------- validator

const TOP_KEYS = new Set(['schemaVersion', 'rigVersion', 'id', 'family', 'modules', 'bones',
  'slots', 'parts', 'anchors', 'hitRegions', 'springs', 'clips', 'stateGraph', 'gaze', 'blink',
  'expressions', 'personality', 'skin', 'provenance'])

export function validateRig(rig, {bytes} = {}) {
  const errors = [], warnings = []
  const err = (path, message) => errors.push({path, message})
  if (!rig || typeof rig !== 'object' || Array.isArray(rig)) {
    return {ok: false, errors: [{path: '$', message: 'rig must be a JSON object'}], warnings}
  }
  for (const k of Object.keys(rig)) {
    // Unknown top-level keys are how mesh/editor/code creep in. Refuse.
    if (!TOP_KEYS.has(k)) err(`$.${k}`, `unknown field (Rig v1 has no mesh, editor or code fields)`)
  }
  if (rig.schemaVersion !== SCHEMA_VERSION) err('$.schemaVersion', `must be ${SCHEMA_VERSION}`)
  if (!/^\d+\.\d+\.\d+$/.test(rig.rigVersion ?? '')) err('$.rigVersion', 'must be SemVer (motion versions like features)')
  if (!ID.test(rig.id ?? '')) err('$.id', 'must be a plain id')
  const family = FAMILIES[rig.family]
  if (!family) err('$.family', `must be one of ${Object.keys(FAMILIES).join(', ')}`)
  for (const m of rig.modules ?? []) if (!APPENDAGE_MODULES.includes(m)) err('$.modules', `unknown appendage module ${m}`)
  if (isNum(bytes) && bytes > BUDGETS.familyJsonBytes) err('$', `family JSON ${bytes} bytes exceeds ${BUDGETS.familyJsonBytes}`)

  const list = (name, max) => {
    const v = rig[name] ?? []
    if (!Array.isArray(v)) { err(`$.${name}`, 'must be an array'); return [] }
    if (max && v.length > max) err(`$.${name}`, `${v.length} exceeds budget ${max}`)
    const seen = new Set()
    v.forEach((item, i) => {
      if (!ID.test(item?.id ?? '')) err(`$.${name}[${i}].id`, 'must be a plain id')
      else if (seen.has(item.id)) err(`$.${name}[${i}].id`, `duplicate id ${item.id}`)
      seen.add(item?.id)
    })
    return v
  }
  const bones = list('bones', BUDGETS.maxBones), parts = list('parts', BUDGETS.maxParts)
  const slots = list('slots'), anchors = list('anchors'), clips = list('clips', BUDGETS.maxClips)
  const hitRegions = list('hitRegions'), springs = list('springs')
  const boneIds = new Set(bones.map(b => b.id)), partIds = new Set(parts.map(p => p.id))
  const slotIds = new Set(slots.map(s => s.id)), clipIds = new Set(clips.map(c => c.id))

  if (!bones.some(b => b.id === 'root' && !b.parent)) err('$.bones', 'needs a parentless root bone')
  for (const b of bones) {
    if (b.parent && !boneIds.has(b.parent)) err(`$.bones.${b.id}.parent`, `unknown bone ${b.parent}`)
    for (const c of CHANNELS) if (b.rest?.[c] !== undefined && !isNum(b.rest[c])) err(`$.bones.${b.id}.rest.${c}`, 'must be a finite number')
    for (const [c, range] of Object.entries(b.limits ?? {})) {
      if (!CHANNELS.includes(c) || !Array.isArray(range) || range.length !== 2 || !range.every(isNum) || range[0] > range[1]) {
        err(`$.bones.${b.id}.limits.${c}`, 'must be [min, max] on a known channel')
      }
    }
    // Cycle check by walking parents.
    const seen = new Set([b.id]); let cur = b
    while (cur?.parent) {
      if (seen.has(cur.parent)) { err(`$.bones.${b.id}`, 'bone parent cycle'); break }
      seen.add(cur.parent); cur = bones.find(x => x.id === cur.parent)
    }
  }
  if (family) {
    for (const b of family.requiredBones) if (!boneIds.has(b)) err('$.bones', `${rig.family} requires bone ${b}`)
    const have = new Set(anchors.map(a => a.id))
    for (const a of family.requiredAnchors) if (!have.has(a)) err('$.anchors', `${rig.family} requires anchor ${a}`)
  }
  for (const p of parts) {
    if (!PART_KINDS.includes(p.kind)) err(`$.parts.${p.id}.kind`, `must be ${PART_KINDS.join('|')}`)
    if (!SAFE_REF.test(p.ref ?? '') || (p.ref ?? '').includes('..')) err(`$.parts.${p.id}.ref`, 'must be native: or a package-relative path, never a URL or escape')
    if (!Array.isArray(p.size) || p.size.length !== 2 || !p.size.every(v => isNum(v) && v > 0)) err(`$.parts.${p.id}.size`, 'must be [width, height] in figure-size fractions')
  }
  for (const s of slots) {
    if (!boneIds.has(s.bone)) err(`$.slots.${s.id}.bone`, `unknown bone ${s.bone}`)
    if (s.defaultPart && !partIds.has(s.defaultPart)) err(`$.slots.${s.id}.defaultPart`, `unknown part ${s.defaultPart}`)
    if (!isNum(s.drawOrder)) err(`$.slots.${s.id}.drawOrder`, 'must be a number (back < body < face < front)')
  }
  for (const a of anchors) if (!boneIds.has(a.bone)) err(`$.anchors.${a.id}.bone`, `unknown bone ${a.bone}`)
  for (const h of hitRegions) {
    if (!boneIds.has(h.bone)) err(`$.hitRegions.${h.id}.bone`, `unknown bone ${h.bone}`)
    if (!['ellipse', 'rect'].includes(h.shape?.type)) err(`$.hitRegions.${h.id}.shape`, 'ellipse or rect only')
    if (![h.shape?.w, h.shape?.h].every(v => isNum(v) && v > 0)) err(`$.hitRegions.${h.id}.shape`, 'needs positive w/h')
  }
  for (const s of springs) {
    if (!boneIds.has(s.bone)) err(`$.springs.${s.id}.bone`, `unknown bone ${s.bone}`)
    if (!CHANNELS.includes(s.channel)) err(`$.springs.${s.id}.channel`, 'unknown channel')
    if (![s.stiffness, s.damping].every(v => isNum(v) && v > 0) || !isNum(s.max) || s.max <= 0) {
      err(`$.springs.${s.id}`, 'needs positive stiffness/damping/max (an unbounded spring breaks joints)')
    }
  }
  for (const c of clips) {
    if (!LAYERS.includes(c.layer)) err(`$.clips.${c.id}.layer`, `must be one of ${LAYERS.join(', ')}`)
    if (!['additive', 'override'].includes(c.blend)) err(`$.clips.${c.id}.blend`, 'additive or override')
    if (!isNum(c.duration) || c.duration <= 0 || c.duration > 30) err(`$.clips.${c.id}.duration`, 'seconds, 0-30')
    for (const t of c.tracks ?? []) {
      if (!boneIds.has(t.bone)) err(`$.clips.${c.id}.tracks`, `unknown bone ${t.bone}`)
      if (!CHANNELS.includes(t.channel)) err(`$.clips.${c.id}.tracks`, `unknown channel ${t.channel}`)
      let last = -Infinity
      for (const k of t.keys ?? []) {
        if (!isNum(k.t) || k.t < 0 || k.t > c.duration || k.t < last) err(`$.clips.${c.id}.tracks.${t.bone}.${t.channel}`, 'key times must ascend inside the clip')
        if (!isNum(k.v)) err(`$.clips.${c.id}.tracks.${t.bone}.${t.channel}`, 'key value must be finite')
        if (k.ease && !EASES.includes(k.ease)) err(`$.clips.${c.id}.tracks`, `unknown ease ${k.ease}`)
        last = k.t
      }
      if (!(t.keys ?? []).length) err(`$.clips.${c.id}.tracks`, 'a track needs keys')
    }
    for (const t of c.slotTracks ?? []) {
      if (!slotIds.has(t.slot)) err(`$.clips.${c.id}.slotTracks`, `unknown slot ${t.slot}`)
      for (const k of t.keys ?? []) {
        if (k.part && !partIds.has(k.part)) err(`$.clips.${c.id}.slotTracks.${t.slot}`, `unknown part ${k.part}`)
        if (!isNum(k.t) || k.t < 0 || k.t > c.duration) err(`$.clips.${c.id}.slotTracks.${t.slot}`, 'key time outside the clip')
      }
    }
  }
  const states = rig.stateGraph?.states ?? []
  const stateIds = new Set(states.map(s => s.id))
  for (const s of states) if (!clipIds.has(s.clip)) err(`$.stateGraph.${s.id}.clip`, `unknown clip ${s.clip}`)
  for (const t of rig.stateGraph?.transitions ?? []) {
    if (!stateIds.has(t.from) || !stateIds.has(t.to)) err('$.stateGraph.transitions', `unknown state in ${t.from} -> ${t.to}`)
    if (!isNum(t.crossFade) || t.crossFade < 0 || t.crossFade > 2) err('$.stateGraph.transitions', 'crossFade seconds, 0-2')
    if (t.condition !== undefined && !ID.test(t.condition)) err('$.stateGraph.transitions', 'condition is a named signal, never code')
  }
  for (const id of [...(rig.gaze?.pupilBones ?? []), rig.gaze?.faceBone, ...(rig.blink?.bones ?? [])].filter(Boolean)) {
    if (!boneIds.has(id)) err('$.gaze/$.blink', `unknown bone ${id}`)
  }
  if (rig.skin) {
    // A skin recolours and re-proportions a family; it cannot smuggle in a
    // skeleton, a price, an owner or a certificate. Identity is Genesis.
    for (const k of Object.keys(rig.skin)) {
      if (!['id', 'palette', 'proportions', 'partRefs', 'expressions'].includes(k)) err(`$.skin.${k}`, 'skin field not allowed in Rig v1')
    }
    for (const [role, hex] of Object.entries(rig.skin.palette ?? {})) {
      if (!/^#[0-9a-fA-F]{6}$/.test(hex)) err(`$.skin.palette.${role}`, 'must be #RRGGBB')
    }
  }
  for (const e of rig.expressions ?? []) if (!EXPRESSIONS.includes(e)) err('$.expressions', `unknown expression ${e} (no sad-face punishment)`)
  const missing = EXPRESSIONS.filter(e => !(rig.expressions ?? []).includes(e))
  if (missing.length) warnings.push({path: '$.expressions', message: `face set incomplete: ${missing.join(', ')}`})
  if (rig.personality) {
    for (const [k, v] of Object.entries(rig.personality)) {
      const b = PERSONALITY_BOUNDS[k]
      if (!b || !isNum(v) || v < b[0] || v > b[1]) err(`$.personality.${k}`, b ? `must be ${b[0]}-${b[1]}` : 'unknown parameter')
    }
  }
  if (!clips.some(c => c.layer === 'locomotion')) warnings.push({path: '$.clips', message: 'no locomotion clip yet'})
  if (!hitRegions.length) warnings.push({path: '$.hitRegions', message: 'no hit regions: poke/tickle cannot be honest'})
  return {ok: errors.length === 0, errors, warnings}
}

// ---------------------------------------------------------------- evaluator

const EASE_FN = {
  linear: t => t, easeIn: t => t * t, easeOut: t => 1 - (1 - t) ** 2,
  easeInOut: t => (t < 0.5 ? 2 * t * t : 1 - (-2 * t + 2) ** 2 / 2), step: () => 0,
}
export const restPose = rig => Object.fromEntries(rig.bones.map(b => [b.id, {
  x: 0, y: 0, rotationDeg: 0, scaleX: 1, scaleY: 1, opacity: 1, ...(b.rest ?? {}),
}]))

function sampleTrack(keys, t) {
  if (t <= keys[0].t) return keys[0].v
  for (let i = 1; i < keys.length; i++) {
    if (t <= keys[i].t) {
      const a = keys[i - 1], b = keys[i], span = b.t - a.t
      // Ease belongs to the key being left, as in every timeline an animator knows.
      return span === 0 ? b.v : a.v + (b.v - a.v) * EASE_FN[a.ease ?? 'easeInOut']((t - a.t) / span)
    }
  }
  return keys[keys.length - 1].v
}

/// Pure evaluation. `playing` is [{clip, time, weight}] in any order; layers
/// apply in LAYERS order and, inside a layer, in the order given — a cross-fade
/// is the caller ramping two weights, which is exactly what golden frames pin.
/// `gaze` is a clamped look target in [-1,1]², `blink` 0-1, `springOffsets`
/// comes from stepSprings. Reduce Motion is the caller's pose choice (still
/// clips / cross-fades); the evaluator never silently changes meaning.
export function evaluateRig(rig, {playing = [], personality, gaze, blink = 0, springOffsets = {}} = {}) {
  const p = clampPersonality({...rig.personality, ...personality})
  const rest = restPose(rig), pose = structuredClone(rest)
  const slots = Object.fromEntries((rig.slots ?? []).map(s => [s.id, s.defaultPart ?? null]))
  const byId = Object.fromEntries((rig.clips ?? []).map(c => [c.id, c]))

  for (const layer of LAYERS) {
    for (const item of playing) {
      const clip = byId[item.clip]
      if (!clip || clip.layer !== layer) continue
      const weight = clamp(item.weight ?? 1, 0, 1)
      if (weight === 0) continue
      let t = item.time ?? 0
      if (clip.tempoScaled) t *= p.tempo
      t = clip.loop ? ((t % clip.duration) + clip.duration) % clip.duration : clamp(t, 0, clip.duration)
      const amp = clip.personalityScaled ? p.amplitude : 1
      for (const track of clip.tracks ?? []) {
        const v = sampleTrack(track.keys, t), bone = pose[track.bone]
        if (!bone) continue
        if (clip.blend === 'additive') bone[track.channel] += v * weight * amp
        else {
          const target = rest[track.bone][track.channel] + (v - rest[track.bone][track.channel]) * amp
          bone[track.channel] += (target - bone[track.channel]) * weight
        }
      }
      // Slot swaps are discrete: the strongest clip in the layer that has
      // reached a key wins; a half-faded wink is a wink, not a blur.
      if (weight >= 0.5) for (const track of clip.slotTracks ?? []) {
        const key = [...(track.keys ?? [])].filter(k => k.t <= t).pop()
        if (key) slots[track.slot] = key.part ?? null
      }
    }
    if (layer === 'gaze' && gaze && rig.gaze) {
      const gx = clamp(gaze.x ?? 0, -1, 1), gy = clamp(gaze.y ?? 0, -1, 1)
      // A shy being looks less directly; pupils travel further than the face.
      const direct = 1 - p.shyness * 0.35
      for (const id of rig.gaze.pupilBones ?? []) if (pose[id]) {
        pose[id].x += gx * (rig.gaze.maxPupil ?? 0.035) * direct
        pose[id].y += gy * (rig.gaze.maxPupil ?? 0.035) * 0.8 * direct
      }
      if (pose[rig.gaze.faceBone]) {
        pose[rig.gaze.faceBone].x += gx * (rig.gaze.maxFace ?? 0.02) * direct
        pose[rig.gaze.faceBone].rotationDeg += gx * (rig.gaze.maxFaceDeg ?? 4) * direct
      }
    }
    if (layer === 'blink' && blink > 0 && rig.blink) {
      for (const id of rig.blink.bones ?? []) if (pose[id]) {
        pose[id].scaleY *= 1 - clamp(blink, 0, 1) * (1 - (rig.blink.closedScaleY ?? 0.08))
      }
    }
    if (layer === 'springs') {
      for (const s of rig.springs ?? []) {
        const v = springOffsets[s.id]
        if (isNum(v) && pose[s.bone]) pose[s.bone][s.channel] += clamp(v, -s.max, s.max)
      }
    }
  }
  // Joint limits last, always: no clip, spring or personality breaks a joint.
  for (const b of rig.bones) for (const [c, [lo, hi]] of Object.entries(b.limits ?? {})) {
    pose[b.id][c] = clamp(pose[b.id][c], lo, hi)
  }
  return {pose, slots, world: worldTransforms(rig, pose), personality: p}
}

/// 2D affine world transforms (canvas-centre fractions). Renderers draw a part
/// at its slot bone's world transform; golden frames compare these numbers.
export function worldTransforms(rig, pose) {
  const out = {}, byId = Object.fromEntries(rig.bones.map(b => [b.id, b]))
  const resolve = id => {
    if (out[id]) return out[id]
    const b = byId[id], l = pose[id]
    if (!b.parent) return (out[id] = {...l})
    const par = resolve(b.parent), rad = par.rotationDeg * Math.PI / 180
    const x = l.x * par.scaleX, y = l.y * par.scaleY
    return (out[id] = {
      x: par.x + x * Math.cos(rad) - y * Math.sin(rad),
      y: par.y + x * Math.sin(rad) + y * Math.cos(rad),
      rotationDeg: par.rotationDeg + l.rotationDeg,
      scaleX: par.scaleX * l.scaleX, scaleY: par.scaleY * l.scaleY,
      opacity: par.opacity * l.opacity,
    })
  }
  rig.bones.forEach(b => resolve(b.id))
  return out
}

/// Semi-implicit spring step with a fixed sub-step, so a 30 Hz and a 60 Hz
/// surface settle the same way. State is the caller's; impulses are poke /
/// landing / drag events by spring id.
export function stepSprings(rig, state = {}, dt, impulses = {}, personality) {
  const p = clampPersonality({...rig.personality, ...personality})
  const next = structuredClone(state), offsets = {}
  const steps = Math.max(1, Math.ceil(clamp(dt, 0, 0.25) / (1 / 240)))
  const h = clamp(dt, 0, 0.25) / steps
  for (const s of rig.springs ?? []) {
    const cur = next[s.id] ?? {value: 0, velocity: 0}
    if (isNum(impulses[s.id])) cur.velocity += impulses[s.id]
    for (let i = 0; i < steps; i++) {
      cur.velocity += (-s.stiffness * p.recovery * cur.value - s.damping * cur.velocity) * h
      cur.value = clamp(cur.value + cur.velocity * h, -s.max, s.max)
    }
    next[s.id] = cur; offsets[s.id] = cur.value
  }
  return {state: next, offsets}
}

/// Which hit region a point (canvas-centre fractions) touches, highest
/// priority first. Rotation is ignored in v1 — regions are generous ellipses,
/// and saying so beats pretending to pixel-perfect touch.
export function hitTest(rig, world, point) {
  return [...(rig.hitRegions ?? [])].sort((a, b) => (b.priority ?? 0) - (a.priority ?? 0)).find(h => {
    const w = world[h.bone]; if (!w) return false
    const dx = (point.x - (w.x + (h.shape.x ?? 0))) / (h.shape.w / 2)
    const dy = (point.y - (w.y + (h.shape.y ?? 0))) / (h.shape.h / 2)
    return h.shape.type === 'rect' ? Math.abs(dx) <= 1 && Math.abs(dy) <= 1 : dx * dx + dy * dy <= 1
  })?.id ?? null
}

/// Stable, rounded frame for golden conformance across Swift/Kotlin/TS.
export function goldenFrame(rig, input) {
  const {world, slots} = evaluateRig(rig, input)
  const round = v => Math.round(v * 1e6) / 1e6 + 0 // +0 kills -0
  return {
    rig: rig.id, rigVersion: rig.rigVersion, slots,
    world: Object.fromEntries(Object.keys(world).sort().map(id =>
      [id, Object.fromEntries(CHANNELS.map(c => [c, round(world[id][c])]))])),
  }
}
