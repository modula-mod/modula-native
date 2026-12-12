# Moliboo Rig v1

Modula-owned skeletal JSON for Alive Moliboo (A1). Audit, families and limits:
`docs/moliboo/ALIVE-A1-ART-AUDIT.md`. No dependencies, no mesh, no editor.

```sh
node Tools/moliboo/rig/validate.mjs Tools/moliboo/rig/examples/*.rig.json
node --test Tools/moliboo/rig/tests/*.test.mjs
python3 -m http.server   # then open /Tools/moliboo/rig/preview.html
```

`rig.mjs` is the normative validator and reference evaluator;
`tests/golden-frames.json` is the conformance contract for the Swift, Kotlin
and TypeScript evaluators. Examples are schematic skeletons, not final art,
and nothing here is wired into the app, a package or production.
