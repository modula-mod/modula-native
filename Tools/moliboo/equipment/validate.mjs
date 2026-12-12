#!/usr/bin/env node
// Usage: node validate.mjs <file.json> [game-gear.json]
import {readFileSync} from 'node:fs'
import {validateEquipment, validateGameGear, validateGearProfile,
  EQUIPMENT_SCHEMA, GAME_GEAR_SCHEMA, GEAR_PROFILE_SCHEMA} from './equipment.mjs'

const [file, gameFile] = process.argv.slice(2)
if (!file) { console.error('usage: validate.mjs <file.json> [game-gear.json]'); process.exit(2) }
let doc, game
try {
  doc = JSON.parse(readFileSync(file, 'utf8'))
  if (gameFile) game = JSON.parse(readFileSync(gameFile, 'utf8'))
} catch (e) { console.error(`unreadable JSON: ${e.message}`); process.exit(2) }
const table = {[EQUIPMENT_SCHEMA]: () => validateEquipment(doc),
  [GAME_GEAR_SCHEMA]: () => validateGameGear(doc),
  [GEAR_PROFILE_SCHEMA]: () => validateGearProfile(doc, game)}
const v = typeof doc?.schemaVersion === 'string' && Object.hasOwn(table, doc.schemaVersion) ? table[doc.schemaVersion] : undefined
if (!v) { console.error('unknown schemaVersion'); process.exit(1) }
const r = v()
for (const e of r.errors) console.error(`${e.path}: ${e.message}`)
console.log(r.ok ? `valid: ${file}` : `invalid: ${file} (${r.errors.length} errors)`)
process.exit(r.ok ? 0 : 1)
