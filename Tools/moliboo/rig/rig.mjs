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
export const BUDGETS = {familyJsonBytes: 200_000, skinBytes: 600_000, maxBones: 64, maxClips: 96,
  maxParts: 128, maxSlots: 128, maxAnchors: 64, maxHitRegions: 64, maxSprings: 64,
  maxStates: 96, maxTransitions: 384, maxTracksPerClip: 256, maxKeysPerTrack: 256}
export const PALETTE_ROLES = ['light', 'mid', 'dark', 'accent', 'iris', 'outline']

// Finite ranges for every numeric field a package can carry. Coordinates are
// figure-size fractions on a 2.0 x 1.9 canvas, so +-2 already leaves generous
// room for a tail or aura; nothing in a rig needs 999. The JSON Schema carries
// the same numbers where a static schema can express them; this validator is
// normative for the channel-dependent ones (clip keys, spring travel).
export const RIG_BOUNDS = {
  coordinate: [-2, 2], rotationDeg: [-360, 360], scale: [0.1, 3], opacity: [0, 1],
  drawOrder: [-1000, 1000], priority: [-1000, 1000], partSize: [0, 4], // size low end exclusive
  springStiffness: [0, 1000], springDamping: [0, 100], // both low ends exclusive
  gazeTravel: [0, 0.2], gazeFaceDeg: [0, 45], proportions: [0.5, 1.5],
}
const CHANNEL_BOUNDS = {x: RIG_BOUNDS.coordinate, y: RIG_BOUNDS.coordinate,
  rotationDeg: RIG_BOUNDS.rotationDeg, scaleX: RIG_BOUNDS.scale, scaleY: RIG_BOUNDS.scale,
  opacity: RIG_BOUNDS.opacity}
// Additive clip values and spring travel are deltas, not absolute local values.
const DELTA_BOUNDS = {x: [-2, 2], y: [-2, 2], rotationDeg: [-360, 360],
  scaleX: [-2, 2], scaleY: [-2, 2], opacity: [-1, 1]}
const SPRING_MAX = {x: 1, y: 1, rotationDeg: 180, scaleX: 1, scaleY: 1, opacity: 1}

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
// Own keys only for any lookup keyed by untrusted data: a plain table[key]
// finds inherited Object.prototype members, so family "constructor" or a
// personality "__proto__" key (both ordinary parsed JSON) used to come back
// truthy and crash the validator instead of being refused with a path.
const own = (table, key) =>
  typeof key === 'string' && Object.hasOwn(table, key) ? table[key] : undefined
const ID = /^[a-z][a-zA-Z0-9_-]{0,63}$/
// A part ref is a package-relative name or a native: shape id. Never a URL,
// never data:, never a path that leaves the package.
// Segment-wise, so no empty, dot or dot-dot segment can hide in it: a URL,
// an absolute path, a backslash, a percent-escape and ../ all fail outright.
const SAFE_REF = /^(native:[a-z][a-zA-Z0-9_-]*(\/[a-z][a-zA-Z0-9_-]*)*|[a-z0-9][a-z0-9_-]*(\.[a-z0-9_-]+)*(\/[a-z0-9][a-z0-9_-]*(\.[a-z0-9_-]+)*)*)$/
const isSafeRef = v => typeof v === 'string' && v.length <= 256 && SAFE_REF.test(v)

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
  const humour = own({playful: 0.85, witty: 0.65, dry: 0.35, gentle: 0.2}, dna.humour) ?? 0.4
  const patience = own({low: 0.2, medium: 0.5, high: 0.85}, dna.patience) ?? 0.5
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
  const proportions = own({
    round: {scaleX: 1, scaleY: 1}, tall: {scaleX: 0.88, scaleY: 1.12},
    wide: {scaleX: 1.14, scaleY: 0.9}, small: {scaleX: 0.86, scaleY: 0.86},
  }, dna.silhouette) ?? {scaleX: 1, scaleY: 1}
  // puff and orb share a skeleton; the skin (cloud vs orb shape, palette,
  // springs) is what makes them different beings, said plainly in the audit.
  return {family, proportions, eyeSet: ['round', 'sparkle', 'sleepy', 'bright'].includes(dna.eyes) ? dna.eyes : 'round'}
}

// ---------------------------------------------------------------- validator

const TOP_KEYS = new Set(['schemaVersion', 'rigVersion', 'id', 'family', 'modules', 'bones',
  'slots', 'parts', 'anchors', 'hitRegions', 'springs', 'clips', 'stateGraph', 'gaze', 'blink',
  'expressions', 'personality', 'skin', 'provenance'])

// Allowed keys at every level, not just the top: bones[0].mesh, clips[0].code
// and provenance.price/certificate are the same creep one level down, and a
// validator that only guards the top door guards nothing.
const KEYS = {
  bone: ['id', 'parent', 'rest', 'limits'],
  part: ['id', 'kind', 'ref', 'size', 'pivot', 'paletteRole'],
  slot: ['id', 'bone', 'drawOrder', 'defaultPart'],
  anchor: ['id', 'bone', 'x', 'y', 'rotationDeg', 'drawOrder', 'inheritSpring'],
  hitRegion: ['id', 'bone', 'priority', 'shape'],
  shape: ['type', 'x', 'y', 'w', 'h'],
  spring: ['id', 'bone', 'channel', 'stiffness', 'damping', 'max'],
  clip: ['id', 'layer', 'blend', 'duration', 'loop', 'tempoScaled', 'personalityScaled', 'tracks', 'slotTracks'],
  track: ['bone', 'channel', 'keys'],
  key: ['t', 'v', 'ease'],
  slotTrack: ['slot', 'keys'],
  slotKey: ['t', 'part'],
  stateGraph: ['states', 'transitions'],
  state: ['id', 'clip'],
  transition: ['from', 'to', 'crossFade', 'condition'],
  gaze: ['pupilBones', 'faceBone', 'maxPupil', 'maxFace', 'maxFaceDeg'],
  blink: ['bones', 'closedScaleY'],
  skin: ['id', 'palette', 'proportions', 'partRefs', 'expressions'],
  proportions: ['scaleX', 'scaleY'],
  provenance: ['source', 'artStatus'],
}

/// Total over JSON values: rig data comes from a package, so a null bone,
/// modules=5 or clips[0].tracks=5 must come back as {ok: false, errors} with
/// paths, never as a TypeError out of the validator.
export function validateRig(rig, {bytes} = {}) {
  const errors = [], warnings = []
  const err = (path, message) => errors.push({path, message})
  const isObj = v => v !== null && typeof v === 'object' && !Array.isArray(v)
  if (!isObj(rig)) {
    return {ok: false, errors: [{path: '$', message: 'rig must be a JSON object'}], warnings}
  }
  const unknownKeys = (obj, allowed, path) => {
    for (const k of Object.keys(obj)) {
      if (!allowed.includes(k)) err(`${path}.${k}`, 'unknown field (Rig v1 has no mesh, editor, code, price or certificate fields)')
    }
  }
  // Bounded number; returns the value when usable, undefined otherwise.
  const num = (v, path, [lo, hi], {required = false, exclusiveLo = false} = {}) => {
    if (v === undefined) { if (required) err(path, 'is required'); return undefined }
    if (!isNum(v) || (exclusiveLo ? v <= lo : v < lo) || v > hi) {
      err(path, `must be a finite number in ${exclusiveLo ? '(' : '['}${lo}, ${hi}]`); return undefined
    }
    return v
  }
  const bool = (v, path) => { if (v !== undefined && typeof v !== 'boolean') err(path, 'must be a boolean') }
  const idRef = (v, path, known, what, {required = true} = {}) => {
    if (v === undefined) { if (required) err(path, 'is required'); return undefined }
    if (typeof v !== 'string' || !ID.test(v)) { err(path, 'must be a plain id'); return undefined }
    if (known && !known.has(v)) { err(path, `unknown ${what} ${v}`); return undefined }
    return v
  }
  const array = (v, path, {required = false, nonEmpty = false, max} = {}) => {
    if (v === undefined) { if (required) err(path, 'is required'); return [] }
    if (!Array.isArray(v)) { err(path, 'must be an array'); return [] }
    if (nonEmpty && !v.length) err(path, 'must not be empty')
    if (max && v.length > max) err(path, `${v.length} exceeds budget ${max}`)
    return v
  }
  const object = (v, path, {required = false} = {}) => {
    if (v === undefined) { if (required) err(path, 'is required'); return undefined }
    if (!isObj(v)) { err(path, 'must be a JSON object'); return undefined }
    return v
  }
  // Unique enum/id list (modules, expressions, gaze/blink bones).
  const stringList = (v, path, allowed, what) => {
    const out = [], seen = new Set()
    array(v, path).forEach((item, i) => {
      if (typeof item !== 'string' || !allowed.includes(item)) err(`${path}[${i}]`, `unknown ${what} ${JSON.stringify(item)}`)
      else if (seen.has(item)) err(`${path}[${i}]`, `duplicate ${what} ${item}`)
      else { seen.add(item); out.push(item) }
    })
    return out
  }

  for (const k of Object.keys(rig)) if (!TOP_KEYS.has(k)) {
    err(`$.${k}`, 'unknown field (Rig v1 has no mesh, editor or code fields)')
  }
  if (rig.schemaVersion !== SCHEMA_VERSION) err('$.schemaVersion', `must be ${SCHEMA_VERSION}`)
  if (typeof rig.rigVersion !== 'string' || !/^\d+\.\d+\.\d+$/.test(rig.rigVersion)) err('$.rigVersion', 'must be SemVer (motion versions like features)')
  idRef(rig.id, '$.id')
  const family = own(FAMILIES, rig.family)
  if (!family) err('$.family', `must be one of ${Object.keys(FAMILIES).join(', ')}`)
  stringList(rig.modules, '$.modules', APPENDAGE_MODULES, 'appendage module')
  if (isNum(bytes) && bytes > BUDGETS.familyJsonBytes) err('$', `family JSON ${bytes} bytes exceeds ${BUDGETS.familyJsonBytes}`)

  // Id-bearing lists. Returns [item, path] for the entries that are objects;
  // a null or numeric entry is an error at its own path, not a crash.
  const list = (name, max, {required = false} = {}) => {
    const seen = new Set(), out = []
    array(rig[name], `$.${name}`, {required, nonEmpty: required, max}).forEach((item, i) => {
      const path = `$.${name}[${i}]`
      if (!isObj(item)) { err(path, 'must be a JSON object'); return }
      if (typeof item.id !== 'string' || !ID.test(item.id)) err(`${path}.id`, 'must be a plain id')
      else if (seen.has(item.id)) err(`${path}.id`, `duplicate id ${item.id}`)
      else seen.add(item.id)
      out.push([item, path])
    })
    return out
  }
  const bones = list('bones', BUDGETS.maxBones, {required: true})
  const parts = list('parts', BUDGETS.maxParts, {required: true})
  const slots = list('slots', BUDGETS.maxSlots, {required: true})
  const anchors = list('anchors', BUDGETS.maxAnchors, {required: true})
  const clips = list('clips', BUDGETS.maxClips, {required: true})
  const hitRegions = list('hitRegions', BUDGETS.maxHitRegions)
  const springs = list('springs', BUDGETS.maxSprings)
  const idsOf = entries => new Set(entries.map(([x]) => x.id).filter(x => typeof x === 'string' && ID.test(x)))
  const boneIds = idsOf(bones), partIds = idsOf(parts), slotIds = idsOf(slots), clipIds = idsOf(clips)

  // Bones: exactly one parentless bone and it is root — an extra parentless
  // bone is a second skeleton floating in the same rig.
  const boneById = new Map()
  for (const [b] of bones) if (boneIds.has(b.id) && !boneById.has(b.id)) boneById.set(b.id, b)
  if (!boneById.has('root')) err('$.bones', 'needs a root bone')
  for (const [b, path] of bones) {
    unknownKeys(b, KEYS.bone, path)
    if (b.id === 'root') { if (b.parent !== undefined) err(`${path}.parent`, 'root is parentless') }
    else idRef(b.parent, `${path}.parent`, boneIds, 'bone')
    const rest = object(b.rest, `${path}.rest`) ?? {}
    if (b.rest !== undefined && isObj(b.rest)) unknownKeys(rest, CHANNELS, `${path}.rest`)
    for (const c of CHANNELS) num(rest[c], `${path}.rest.${c}`, CHANNEL_BOUNDS[c])
    const limits = object(b.limits, `${path}.limits`) ?? {}
    if (b.limits !== undefined && isObj(b.limits)) unknownKeys(limits, CHANNELS, `${path}.limits`)
    for (const c of CHANNELS) {
      if (limits[c] === undefined) continue
      const range = limits[c], [lo, hi] = CHANNEL_BOUNDS[c]
      if (!Array.isArray(range) || range.length !== 2 || !range.every(isNum) ||
          range[0] > range[1] || range[0] < lo || range[1] > hi) {
        err(`${path}.limits.${c}`, `must be [min, max] inside [${lo}, ${hi}]`); continue
      }
      const restValue = isNum(rest[c]) ? rest[c] : (c.startsWith('scale') || c === 'opacity' ? 1 : 0)
      if (restValue < range[0] || restValue > range[1]) err(`${path}.limits.${c}`, 'the rest pose must satisfy its own joint limits')
    }
    const seen = new Set([b.id]); let cur = b
    while (typeof cur?.parent === 'string') {
      if (seen.has(cur.parent)) { err(path, 'bone parent cycle'); break }
      seen.add(cur.parent); cur = boneById.get(cur.parent)
    }
  }
  if (family) {
    for (const b of family.requiredBones) if (!boneIds.has(b)) err('$.bones', `${rig.family} requires bone ${b}`)
    const have = idsOf(anchors)
    for (const a of family.requiredAnchors) if (!have.has(a)) err('$.anchors', `${rig.family} requires anchor ${a}`)
  }
  for (const [p, path] of parts) {
    unknownKeys(p, KEYS.part, path)
    if (!PART_KINDS.includes(p.kind)) err(`${path}.kind`, `must be ${PART_KINDS.join('|')}`)
    if (!isSafeRef(p.ref)) err(`${path}.ref`, 'must be native: or a package-relative path, never a URL or escape')
    if (!Array.isArray(p.size) || p.size.length !== 2) err(`${path}.size`, 'must be [width, height] in figure-size fractions')
    else p.size.forEach((v, i) => num(v, `${path}.size[${i}]`, RIG_BOUNDS.partSize, {required: true, exclusiveLo: true}))
    if (p.pivot !== undefined) {
      if (!Array.isArray(p.pivot) || p.pivot.length !== 2) err(`${path}.pivot`, 'must be [x, y]')
      else p.pivot.forEach((v, i) => num(v, `${path}.pivot[${i}]`, RIG_BOUNDS.coordinate, {required: true}))
    }
    if (p.paletteRole !== undefined && !PALETTE_ROLES.includes(p.paletteRole)) err(`${path}.paletteRole`, `must be ${PALETTE_ROLES.join('|')}`)
  }
  for (const [s, path] of slots) {
    unknownKeys(s, KEYS.slot, path)
    idRef(s.bone, `${path}.bone`, boneIds, 'bone')
    idRef(s.defaultPart, `${path}.defaultPart`, partIds, 'part', {required: false})
    num(s.drawOrder, `${path}.drawOrder`, RIG_BOUNDS.drawOrder, {required: true})
  }
  for (const [a, path] of anchors) {
    unknownKeys(a, KEYS.anchor, path)
    idRef(a.bone, `${path}.bone`, boneIds, 'bone')
    num(a.x, `${path}.x`, RIG_BOUNDS.coordinate); num(a.y, `${path}.y`, RIG_BOUNDS.coordinate)
    num(a.rotationDeg, `${path}.rotationDeg`, RIG_BOUNDS.rotationDeg)
    num(a.drawOrder, `${path}.drawOrder`, RIG_BOUNDS.drawOrder)
    bool(a.inheritSpring, `${path}.inheritSpring`)
  }
  for (const [h, path] of hitRegions) {
    unknownKeys(h, KEYS.hitRegion, path)
    idRef(h.bone, `${path}.bone`, boneIds, 'bone')
    num(h.priority, `${path}.priority`, RIG_BOUNDS.priority)
    const shape = object(h.shape, `${path}.shape`, {required: true})
    if (!shape) continue
    unknownKeys(shape, KEYS.shape, `${path}.shape`)
    if (!['ellipse', 'rect'].includes(shape.type)) err(`${path}.shape.type`, 'ellipse or rect only')
    num(shape.x, `${path}.shape.x`, RIG_BOUNDS.coordinate); num(shape.y, `${path}.shape.y`, RIG_BOUNDS.coordinate)
    num(shape.w, `${path}.shape.w`, RIG_BOUNDS.partSize, {required: true, exclusiveLo: true})
    num(shape.h, `${path}.shape.h`, RIG_BOUNDS.partSize, {required: true, exclusiveLo: true})
  }
  for (const [s, path] of springs) {
    unknownKeys(s, KEYS.spring, path)
    idRef(s.bone, `${path}.bone`, boneIds, 'bone')
    const channel = CHANNELS.includes(s.channel) ? s.channel : undefined
    if (!channel) err(`${path}.channel`, 'unknown channel')
    num(s.stiffness, `${path}.stiffness`, RIG_BOUNDS.springStiffness, {required: true, exclusiveLo: true})
    num(s.damping, `${path}.damping`, RIG_BOUNDS.springDamping, {required: true, exclusiveLo: true})
    // Travel is channel-shaped: 180 degrees of rotation is a lot, 180
    // figure-sizes of squash is nonsense. An unbounded spring breaks joints.
    num(s.max, `${path}.max`, [0, channel ? SPRING_MAX[channel] : 180], {required: true, exclusiveLo: true})
  }

  const keysOf = (v, path, duration, check) => {
    let last = -Infinity
    array(v, path, {required: true, nonEmpty: true, max: BUDGETS.maxKeysPerTrack}).forEach((k, i) => {
      const kp = `${path}[${i}]`
      if (!isObj(k)) { err(kp, 'must be a JSON object'); return }
      const t = num(k.t, `${kp}.t`, [0, duration ?? 30], {required: true})
      if (t !== undefined) {
        // Strictly ascending for slot keys too: two keys at one instant, or
        // keys out of order, make the winner an accident of array order.
        if (t <= last) err(kp, 'key times must strictly ascend inside the clip')
        last = Math.max(last, t)
      }
      check(k, kp)
    })
  }
  for (const [c, path] of clips) {
    unknownKeys(c, KEYS.clip, path)
    if (!LAYERS.includes(c.layer)) err(`${path}.layer`, `must be one of ${LAYERS.join(', ')}`)
    if (!['additive', 'override'].includes(c.blend)) err(`${path}.blend`, 'additive or override')
    const duration = num(c.duration, `${path}.duration`, [0, 30], {required: true, exclusiveLo: true})
    for (const f of ['loop', 'tempoScaled', 'personalityScaled']) bool(c[f], `${path}.${f}`)
    const tracks = array(c.tracks, `${path}.tracks`, {max: BUDGETS.maxTracksPerClip})
    const slotTracks = array(c.slotTracks, `${path}.slotTracks`, {max: BUDGETS.maxTracksPerClip})
    if (!tracks.length && !slotTracks.length) err(path, 'a clip needs at least one track or slot track')
    const seenTracks = new Set()
    tracks.forEach((t, i) => {
      const tp = `${path}.tracks[${i}]`
      if (!isObj(t)) { err(tp, 'must be a JSON object'); return }
      unknownKeys(t, KEYS.track, tp)
      const bone = idRef(t.bone, `${tp}.bone`, boneIds, 'bone')
      const channel = CHANNELS.includes(t.channel) ? t.channel : undefined
      if (!channel) err(`${tp}.channel`, 'unknown channel')
      if (bone && channel) {
        if (seenTracks.has(`${bone}.${channel}`)) err(tp, `duplicate track for ${bone}.${channel}`)
        seenTracks.add(`${bone}.${channel}`)
      }
      const bounds = channel ? (c.blend === 'override' ? CHANNEL_BOUNDS[channel] : DELTA_BOUNDS[channel]) : [-360, 360]
      keysOf(t.keys, `${tp}.keys`, duration, (k, kp) => {
        unknownKeys(k, KEYS.key, kp)
        num(k.v, `${kp}.v`, bounds, {required: true})
        if (k.ease !== undefined && !EASES.includes(k.ease)) err(`${kp}.ease`, 'unknown ease')
      })
    })
    const seenSlots = new Set()
    slotTracks.forEach((t, i) => {
      const tp = `${path}.slotTracks[${i}]`
      if (!isObj(t)) { err(tp, 'must be a JSON object'); return }
      unknownKeys(t, KEYS.slotTrack, tp)
      const slot = idRef(t.slot, `${tp}.slot`, slotIds, 'slot')
      if (slot) { if (seenSlots.has(slot)) err(tp, `duplicate slot track for ${slot}`); seenSlots.add(slot) }
      keysOf(t.keys, `${tp}.keys`, duration, (k, kp) => {
        unknownKeys(k, KEYS.slotKey, kp)
        if (k.part !== undefined && k.part !== null) idRef(k.part, `${kp}.part`, partIds, 'part')
      })
    })
  }

  const graph = object(rig.stateGraph, '$.stateGraph')
  if (graph) {
    unknownKeys(graph, KEYS.stateGraph, '$.stateGraph')
    const stateIds = new Set()
    array(graph.states, '$.stateGraph.states', {nonEmpty: true, max: BUDGETS.maxStates}).forEach((s, i) => {
      const path = `$.stateGraph.states[${i}]`
      if (!isObj(s)) { err(path, 'must be a JSON object'); return }
      unknownKeys(s, KEYS.state, path)
      if (typeof s.id !== 'string' || !ID.test(s.id)) err(`${path}.id`, 'must be a plain id')
      else if (stateIds.has(s.id)) err(`${path}.id`, `duplicate state id ${s.id}`)
      else stateIds.add(s.id)
      idRef(s.clip, `${path}.clip`, clipIds, 'clip')
    })
    array(graph.transitions, '$.stateGraph.transitions', {max: BUDGETS.maxTransitions}).forEach((t, i) => {
      const path = `$.stateGraph.transitions[${i}]`
      if (!isObj(t)) { err(path, 'must be a JSON object'); return }
      unknownKeys(t, KEYS.transition, path)
      idRef(t.from, `${path}.from`, stateIds, 'state'); idRef(t.to, `${path}.to`, stateIds, 'state')
      num(t.crossFade, `${path}.crossFade`, [0, 2], {required: true})
      if (t.condition !== undefined && (typeof t.condition !== 'string' || !ID.test(t.condition))) {
        err(`${path}.condition`, 'condition is a named signal, never code')
      }
    })
  }
  const gaze = object(rig.gaze, '$.gaze')
  if (gaze) {
    unknownKeys(gaze, KEYS.gaze, '$.gaze')
    stringList(gaze.pupilBones, '$.gaze.pupilBones', [...boneIds], 'bone')
    idRef(gaze.faceBone, '$.gaze.faceBone', boneIds, 'bone', {required: false})
    num(gaze.maxPupil, '$.gaze.maxPupil', RIG_BOUNDS.gazeTravel)
    num(gaze.maxFace, '$.gaze.maxFace', RIG_BOUNDS.gazeTravel)
    num(gaze.maxFaceDeg, '$.gaze.maxFaceDeg', RIG_BOUNDS.gazeFaceDeg)
  }
  const blink = object(rig.blink, '$.blink')
  if (blink) {
    unknownKeys(blink, KEYS.blink, '$.blink')
    stringList(blink.bones, '$.blink.bones', [...boneIds], 'bone')
    num(blink.closedScaleY, '$.blink.closedScaleY', [0, 1])
  }

  // A declared expression must be playable: in Rig v1 that means a clip with
  // the expression's own id on the expression layer (neutral is the rest
  // pose and default parts, so it needs none). A grin mouth inside tease is
  // not a grin expression, and 13 declarations with no clips is a fake face.
  const expressionClips = new Set(clips.filter(([c]) => c.layer === 'expression').map(([c]) => c.id))
  const declared = stringList(rig.expressions, '$.expressions', EXPRESSIONS, 'expression (no sad-face punishment)')
  for (const e of declared) {
    if (e !== 'neutral' && !expressionClips.has(e)) err('$.expressions', `declared expression ${e} has no expression-layer clip with that id`)
  }
  const missing = EXPRESSIONS.filter(e => !declared.includes(e))
  if (missing.length) warnings.push({path: '$.expressions', message: `face set incomplete: ${missing.join(', ')}`})

  const skin = object(rig.skin, '$.skin')
  if (skin) {
    // A skin recolours and re-proportions a family; it cannot smuggle in a
    // skeleton, a price, an owner or a certificate. Identity is Genesis.
    unknownKeys(skin, KEYS.skin, '$.skin')
    idRef(skin.id, '$.skin.id', null, 'id', {required: false})
    const palette = object(skin.palette, '$.skin.palette')
    if (palette) for (const [role, hex] of Object.entries(palette)) {
      if (!PALETTE_ROLES.includes(role)) err(`$.skin.palette.${role}`, `unknown palette role (must be ${PALETTE_ROLES.join('|')})`)
      else if (typeof hex !== 'string' || !/^#[0-9a-fA-F]{6}$/.test(hex)) err(`$.skin.palette.${role}`, 'must be #RRGGBB')
    }
    const proportions = object(skin.proportions, '$.skin.proportions')
    if (proportions) {
      unknownKeys(proportions, KEYS.proportions, '$.skin.proportions')
      num(proportions.scaleX, '$.skin.proportions.scaleX', RIG_BOUNDS.proportions)
      num(proportions.scaleY, '$.skin.proportions.scaleY', RIG_BOUNDS.proportions)
    }
    const partRefs = object(skin.partRefs, '$.skin.partRefs')
    if (partRefs) for (const [part, ref] of Object.entries(partRefs)) {
      if (!partIds.has(part)) err(`$.skin.partRefs.${part}`, 'unknown part')
      else if (!isSafeRef(ref)) err(`$.skin.partRefs.${part}`, 'must be native: or a package-relative path, never a URL or escape')
    }
    for (const e of stringList(skin.expressions, '$.skin.expressions', EXPRESSIONS, 'expression (no sad-face punishment)')) {
      if (!declared.includes(e)) err('$.skin.expressions', `skin expression ${e} is not declared by the rig`)
    }
  }
  const personality = object(rig.personality, '$.personality')
  if (personality) for (const [k, v] of Object.entries(personality)) {
    const b = own(PERSONALITY_BOUNDS, k)
    if (!b) err(`$.personality.${k}`, 'unknown parameter')
    else num(v, `$.personality.${k}`, b, {required: true})
  }
  const provenance = object(rig.provenance, '$.provenance')
  if (provenance) {
    unknownKeys(provenance, KEYS.provenance, '$.provenance')
    for (const f of KEYS.provenance) {
      if (provenance[f] !== undefined && (typeof provenance[f] !== 'string' || provenance[f].length > 500)) {
        err(`$.provenance.${f}`, 'must be a string of at most 500 characters')
      }
    }
  }
  if (!clips.some(([c]) => c.layer === 'locomotion')) warnings.push({path: '$.clips', message: 'no locomotion clip yet'})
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
      return span === 0 ? b.v : a.v + (b.v - a.v) * (own(EASE_FN, a.ease) ?? EASE_FN.easeInOut)((t - a.t) / span)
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
    const slotCandidates = new Map() // slot -> {weight, clip, part}
    for (const item of playing) {
      const clip = own(byId, item.clip)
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
      // Slot swaps are discrete, so they are not blended and not decided by
      // caller order: collect every clip in this layer at weight >= 0.5 that
      // has reached a key for the slot, then the strongest weight wins below.
      // A half-faded wink is a wink, not a blur.
      if (weight >= 0.5) for (const track of clip.slotTracks ?? []) {
        const key = [...(track.keys ?? [])].filter(k => k.t <= t).pop()
        if (!key) continue
        const held = slotCandidates.get(track.slot)
        // Tie break, pinned for Swift/Kotlin/TypeScript: at equal weight the
        // lexicographically smallest clip id wins, in either playing order.
        if (!held || weight > held.weight || (weight === held.weight && clip.id < held.clip)) {
          slotCandidates.set(track.slot, {weight, clip: clip.id, part: key.part ?? null})
        }
      }
    }
    // Later layers still override earlier ones: the contest is inside a layer.
    for (const [slot, winner] of slotCandidates) slots[slot] = winner.part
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
    // Bone ids are plain ids, so "constructor" is a legal one; only an own
    // key means this bone was already resolved.
    if (Object.hasOwn(out, id)) return out[id]
    const b = own(byId, id), l = own(pose, id)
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
    const cur = own(next, s.id) ?? {value: 0, velocity: 0}
    const impulse = own(impulses, s.id)
    if (isNum(impulse)) cur.velocity += impulse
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
