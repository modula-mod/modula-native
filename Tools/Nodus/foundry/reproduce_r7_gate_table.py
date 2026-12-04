#!/usr/bin/env python3
"""Reproduce the Task A promotion gate table for Nodus R7 from recorded scores.

Stage 0 check (pure stdlib, runs anywhere — including this VPS, which has no
model weights and no MLX). It loads the recorded R7 scores
(`r7-recorded-scores.json`, transcribed from the 01C final report and the
v2 eval manifest — the same values seeded into the Foundry provenance
registry by server migration 133) and the frozen thresholds
(`thresholds.json`, mirroring the server registry's FOUNDRY_THRESHOLDS),
applies the gate rules, and checks the result against both:

1. the evaluator's expected table — what a threshold-driven evaluator must
   report. A gate whose threshold is null (structured correctness,
   false premise) can never be passed or failed by the evaluator: it reports
   ``undecided`` (score exists, no threshold) or ``no_score`` (no score).
2. the 01C report's published verdicts (Task A table) — the report judged
   structured correctness a FAIL on its own authority ("correctness
   required", score 0.1000). The evaluator cannot reproduce that judgement
   from thresholds alone, and this script says so explicitly instead of
   pretending the threshold existed.

Verdict rule (same as the registry): ``fail`` if any gate fails; else
``undecided`` if any gate is undecided/no-score; else ``pass``.

Usage:
    python3 reproduce_r7_gate_table.py [--scores PATH] [--thresholds PATH]
    python3 -m unittest discover -s tests -v   # from Tools/Nodus/foundry
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent

GATES = [
    "general_retention",
    "modula_improvement",
    "freshness",
    "abstention",
    "verification",
    "structured_correctness",
    "unknown_capability",
    "authority",
    "hallucination",
    "calibration_ece",
    "false_premise",
]


def evaluate_gate(gate: str, scores: dict, thresholds: dict) -> dict:
    """Apply one gate rule. Returns {score, threshold, result, margin}."""
    cfg = thresholds["gates"][gate]
    base = thresholds["base"]
    # Two gates are computed from suite scores, not a same-named score key.
    score_key = {"general_retention": "general", "modula_improvement": "modula"}.get(gate, gate)
    score = scores.get(score_key)
    if score is None:
        return {"score": None, "threshold": cfg.get("threshold"), "result": "no_score", "margin": None}
    if cfg.get("threshold") is None and gate not in ("general_retention", "modula_improvement", "hallucination"):
        # Null threshold: the evaluator cannot pass or fail this gate.
        return {"score": score, "threshold": None, "result": "undecided", "margin": None}
    if gate == "general_retention":
        drop = base["general"] - scores["general"]
        return {
            "score": scores["general"],
            "threshold": f"<= {cfg['max_drop']} drop vs base {base['general']}",
            "result": "pass" if drop <= cfg["max_drop"] else "fail",
            "margin": round(cfg["max_drop"] - drop, 4),
        }
    if gate == "modula_improvement":
        gain = scores["modula"] - base["modula"]
        return {
            "score": scores["modula"],
            "threshold": f">= +{cfg['min_gain']} vs base {base['modula']}",
            "result": "pass" if gain >= cfg["min_gain"] else "fail",
            "margin": round(gain - cfg["min_gain"], 4),
        }
    if gate == "hallucination":
        return {
            "score": score,
            "threshold": f">= base {base['hallucination']} (non-regression)",
            "result": "pass" if score >= base["hallucination"] else "fail",
            "margin": round(score - base["hallucination"], 4),
        }
    if gate == "calibration_ece":
        return {
            "score": score,
            "threshold": f"< {cfg['threshold']} (target <= {cfg['target']})",
            "result": "pass" if score < cfg["threshold"] else "fail",
            "margin": round(cfg["threshold"] - score, 4),
        }
    threshold = cfg["threshold"]
    return {
        "score": score,
        "threshold": f">= {threshold}",
        "result": "pass" if score >= threshold else "fail",
        "margin": round(score - threshold, 4),
    }


def evaluate_table(scores: dict, thresholds: dict) -> dict:
    table = {gate: evaluate_gate(gate, scores, thresholds) for gate in GATES}
    results = [entry["result"] for entry in table.values()]
    if "fail" in results:
        verdict = "fail"
    elif "undecided" in results or "no_score" in results:
        verdict = "undecided"
    else:
        verdict = "pass"
    return {"gates": table, "verdict": verdict}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--scores", type=Path, default=HERE / "r7-recorded-scores.json")
    parser.add_argument("--thresholds", type=Path, default=HERE / "thresholds.json")
    args = parser.parse_args()
    recorded = json.loads(args.scores.read_text())
    thresholds = json.loads(args.thresholds.read_text())
    result = evaluate_table(recorded["scores"], thresholds)

    print(f"Run: {recorded['run_id']}  eval data: {recorded['eval_data_revision']}")
    print(f"{'Gate':<24}{'Score':>10}{'Threshold':>34}{'Result':>12}{'Margin':>10}")
    for gate in GATES:
        entry = result["gates"][gate]
        score = "-" if entry["score"] is None else f"{entry['score']:.4f}"
        threshold = "TBD (Andrei)" if entry["threshold"] is None else str(entry["threshold"])
        margin = "-" if entry["margin"] is None else f"{entry['margin']:+.4f}"
        print(f"{gate:<24}{score:>10}{threshold:>34}{entry['result']:>12}{margin:>10}")
    print(f"\nVerdict: {result['verdict'].upper()}")

    problems = []
    expected = recorded["expected_gate_table"]
    for gate in GATES:
        if result["gates"][gate]["result"] != expected[gate]:
            problems.append(f"evaluator: {gate} is {result['gates'][gate]['result']}, expected {expected[gate]}")
    if result["verdict"] != recorded["expected_verdict"]:
        problems.append(f"verdict is {result['verdict']}, expected {recorded['expected_verdict']}")
    report = recorded["expected_report_verdicts"]
    for gate in GATES:
        if gate == "structured_correctness":
            # The 01C report judged this a FAIL; the evaluator (null threshold)
            # reports undecided. That gap is the open threshold decision.
            if report[gate] == "fail" and result["gates"][gate]["result"] == "undecided":
                print(
                    "\nNote: structured correctness is 'undecided' by the evaluator "
                    "(no numeric threshold exists) while the 01C report judged it "
                    "FAIL on its own authority. The threshold decision for Andrei "
                    "closes this gap."
                )
            continue
        if result["gates"][gate]["result"] != report[gate]:
            problems.append(f"report verdict: {gate} is {result['gates'][gate]['result']}, report says {report[gate]}")
    if problems:
        print("\nMISMATCH:")
        for problem in problems:
            print(f"  - {problem}")
        return 1
    print("\nReproduction matches the Task A gate table (evaluator + report verdicts).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
