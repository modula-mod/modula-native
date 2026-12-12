#!/usr/bin/env node
// Usage: node validate.mjs <rig.json> [...]   (exit 1 on any error; warnings print)
import {readFileSync} from 'node:fs'
import {validateRig} from './rig.mjs'
let failed = false
for (const file of process.argv.slice(2)) {
  const bytes = readFileSync(file)
  let rig
  try { rig = JSON.parse(bytes) } catch (e) { console.error(`${file}: not JSON (${e.message})`); failed = true; continue }
  const {ok, errors, warnings} = validateRig(rig, {bytes: bytes.length})
  for (const w of warnings) console.log(`${file} warning ${w.path}: ${w.message}`)
  for (const e of errors) console.error(`${file} error ${e.path}: ${e.message}`)
  console.log(`${file}: ${ok ? 'valid' : 'INVALID'} (${bytes.length} bytes, ${Array.isArray(rig?.bones) ? rig.bones.length : 0} bones, ${Array.isArray(rig?.clips) ? rig.clips.length : 0} clips)`)
  if (!ok) failed = true
}
if (process.argv.length < 3) { console.error('give at least one rig file'); process.exit(2) }
process.exit(failed ? 1 : 0)
