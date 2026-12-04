# Foundry Stage 0 — evaluation harness (`Tools/Nodus/foundry/`)

Stage 0 gates, Mac side. The server side (provenance registry, review-pack
generator, gate evaluator) lives in the server repo:
`services/greenfield-api/src/intelligence/foundry/` (migration 133) and is
documented in `docs/nodus/FOUNDRY.md`.

**Nothing here trains a model.** The governing rule is unchanged: Foundry
does not train models until provenance, review packs, and evaluation gates
exist. This directory is the evaluation-gate half of that rule.

## Files

| File | What it is |
| --- | --- |
| `thresholds.json` | The frozen promotion thresholds, mirroring the server registry's `FOUNDRY_THRESHOLDS`. Two thresholds are null — structured correctness and false premise — because they are **decisions for Andrei** (PLAN §11 decision 4). A null threshold means the gate can never be reported passed or failed; change it only by reviewed code change after he decides. |
| `r7-recorded-scores.json` | The R7 (NODUS-01C step 1200) scores as recorded in the 01C final report — the same values seeded into the registry. Evidence, not a re-measurement. |
| `reproduce_r7_gate_table.py` | Pure-stdlib check: applies `thresholds.json` to the recorded R7 scores and verifies the Task A gate table is reproduced. Runs anywhere (including a machine with no model and no MLX). |
| `harness.py` | The full-suite runner skeleton (Mac only). Verifies eval-manifest hashes, runs the pinned evaluator (`scripts/evaluate_v2.py`), scores false premise (fails closed — no eval file, no score), and writes a Foundry evaluation JSON for the registry endpoint. Refuses to run off-Mac. |
| `behaviour-rubric.md` | The behavioural rubric (PLAN §9.4): scripted checks + human-judged dimensions. No model judge. |
| `tests/test_reproduce_r7_gate_table.py` | Unit tests for the reproducer. |

## What is done, what is pending

- [x] Gate evaluator reproduces the Task A table from the recorded R7
  scores — here (`reproduce_r7_gate_table.py`) and in the registry
  (`tests/nodus-foundry.test.ts` on the server). R7 verdict: FAIL (8 fail,
  2 pass, structured correctness undecided by the evaluator / FAIL by the
  report's own judgement, false premise no score).
- [ ] Full-suite run against the R7 candidate on the Mac, reproducing the
  Task A table **within tolerance** from live measurements. **Blocked on
  the Mac (offline since 2026-12-03 ~17:52).** Run `harness.py` there.
- [ ] False-premise eval category built (`evals/false-premise-v2.jsonl`)
  and scored. The harness fails closed until it exists.
- [ ] Thresholds frozen including the two open ones. **Blocked on Andrei.**

## Known discrepancy — reconcile before any promotion decision

`scripts/promotion_gate_v2.py` (pre-existing) and the registry/PLAN
Appendix A table do not agree on two points:

1. **Hallucination:** `promotion_gate_v2.py` passes a candidate at
   `>= base - 0.05` (a 5 pt tolerance); the registry requires
   non-regression (`>= base`). Both rules fail R7 (0.38 vs base 0.52),
   so the reproduction is unaffected — but a future candidate scoring
   between `base - 0.05` and `base` would pass one and fail the other.
2. **Structured correctness:** `promotion_gate_v2.py` gates on schema
   validity (`>= 0.95`); the registry gates on **correctness** (R7 schema
   validity was 1.0000 while correctness was 0.1000 — validity alone
   would have passed a model that gets the answers wrong).

This PR deliberately does **not** change `promotion_gate_v2.py` — it is
existing, tested behaviour, and the discrepancy is recorded here so the
reconciliation is a named decision, not a silent edit. The reconciled
rule must be the registry table (Appendix A); `promotion_gate_v2.py`
needs a follow-up change + test update before any candidate is promoted
on its output.
