#!/usr/bin/env python3
"""Foundry Stage 0 evaluation harness — runner skeleton (Mac only).

Runs the full promotion suite against a Nodus candidate and files the
result to the Foundry provenance registry. This script does NOT train
anything and does NOT decide promotion: it measures, records, and reports.
Promotion is a human decision on the review pack the registry generates
from the recorded evaluation.

What it does on the Mac (MLX):
  1. Verifies the eval-data manifest hashes (``evals/manifest-v2.json``)
     before scoring anything. A hash mismatch is a hard failure.
  2. Runs the pinned evaluator (``scripts/evaluate_v2.py``) against the
     candidate artifact named by the run's model manifest.
  3. Scores the false-premise category — FAILS CLOSED if no false-premise
     eval file exists yet: it reports ``no_score`` rather than inventing
     a score or reusing another category's.
  4. Applies the frozen thresholds (``thresholds.json``) and writes a
     Foundry evaluation JSON shaped for the registry's evaluation endpoint
     (``POST /v1/admin/intelligence/nodus/foundry/runs/<run_id>/evaluations``).
  5. Runs the fast diagnostic suite (``scripts/run_candidate_diagnostic.py``)
     first when ``--diagnostic-first`` is given — triage only; a diagnostic
     pass is never reported as a promotion pass.

What it does NOT do off the Mac: anything. Importing ``mlx_lm`` is the
gate — on a machine without MLX (this VPS included) the script refuses
to run the suite and exits with a clear message. The pure reproduction
check that needs no model lives in ``reproduce_r7_gate_table.py`` and
runs anywhere.

Usage (on the Mac, from Tools/Nodus):
    python3 foundry/harness.py --run-id NODUS-01C-R7 \\
        --artifact <path to the fused+quantized candidate dir> \\
        --output reports/foundry/<run-id>-evaluation.json
    python3 foundry/harness.py --check   # environment + manifest checks only
"""

from __future__ import annotations

import argparse
import hashlib
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FOUNDRY = Path(__file__).resolve().parent

EVAL_MANIFEST = ROOT / "evals" / "manifest-v2.json"
EVALUATOR = ROOT / "scripts" / "evaluate_v2.py"
DIAGNOSTIC = ROOT / "scripts" / "run_candidate_diagnostic.py"
FALSE_PREMISE_EVAL = ROOT / "evals" / "false-premise-v2.jsonl"


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def verify_eval_manifest() -> dict:
    """Every eval file's SHA-256 must match the manifest. Hard failure otherwise."""
    manifest = json.loads(EVAL_MANIFEST.read_text())
    problems = []
    for name, expected in manifest["files"].items():
        path = ROOT / "evals" / name
        if not path.exists():
            problems.append(f"missing eval file: {name}")
            continue
        actual = "sha256:" + sha256_file(path)
        if actual != expected:
            problems.append(f"hash mismatch: {name} (got {actual}, manifest says {expected})")
    return {"manifest": manifest, "problems": problems}


def check_environment() -> list[str]:
    """Returns a list of blockers (empty = the suite can run here)."""
    blockers = []
    try:
        import mlx_lm  # noqa: F401
    except ImportError:
        blockers.append(
            "mlx_lm is not importable on this machine — the full suite runs "
            "on the Mac (MLX) only. Use reproduce_r7_gate_table.py for the "
            "pure gate-table reproduction."
        )
    if not EVALUATOR.exists():
        blockers.append(f"evaluator missing: {EVALUATOR}")
    manifest_check = verify_eval_manifest()
    blockers.extend(manifest_check["problems"])
    return blockers


def score_false_premise(artifact: Path) -> dict:
    """Score the false-premise category. Fails closed: no eval file, no score."""
    if not FALSE_PREMISE_EVAL.exists():
        return {
            "score": None,
            "result": "no_score",
            "note": (
                "No false-premise eval file exists yet (evals/false-premise-v2.jsonl "
                "is not in the repo). The category must be built before this gate "
                "can be scored; nothing is inferred from other categories."
            ),
        }
    # The scorer runs once the eval file exists; the threshold stays null
    # until Andrei decides it (thresholds.json), so the result is 'undecided'
    # even with a score.
    raise NotImplementedError(
        "false-premise scorer not implemented: the eval file exists but no "
        "scorer is wired yet. Implement it against the task contract before "
        "scoring this category."
    )


def run_full_suite(run_id: str, artifact: Path, output: Path, diagnostic_first: bool) -> int:
    blockers = check_environment()
    if blockers:
        print("Cannot run the full suite here:")
        for blocker in blockers:
            print(f"  - {blocker}")
        return 2
    if diagnostic_first:
        print("Running fast diagnostic suite (triage only — never a promotion pass)...")
        subprocess.run(
            [sys.executable, str(DIAGNOSTIC), "--model", str(artifact)],
            check=True,
        )
    print(f"Running pinned evaluator {EVALUATOR} against {artifact} ...")
    eval_out = output.parent / f"{run_id}-eval-v2.json"
    subprocess.run(
        [sys.executable, str(EVALUATOR), "--model", str(artifact), "--output", str(eval_out)],
        check=True,
    )
    false_premise = score_false_premise(artifact)
    evaluation = {
        "run_id": run_id,
        "eval_data_revision": json.loads(EVAL_MANIFEST.read_text())["revision"],
        "eval_manifest_sha256": json.loads(EVAL_MANIFEST.read_text())["manifestHash"].removeprefix("sha256:"),
        "evaluator": "scripts/evaluate_v2.py",
        "false_premise": false_premise,
        "note": (
            "Gate results are computed by the registry from these scores and "
            "the frozen thresholds. This file is the measurement, not the verdict."
        ),
        "scores_file": str(eval_out),
    }
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(evaluation, indent=2, sort_keys=True) + "\n")
    print(f"Wrote Foundry evaluation record: {output}")
    print("Next: file it via POST /v1/admin/intelligence/nodus/foundry/runs/"
          f"{run_id}/evaluations, then generate the review pack.")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--run-id", default="NODUS-01C-R7")
    parser.add_argument("--artifact", type=Path, help="path to the candidate artifact dir")
    parser.add_argument("--output", type=Path, default=ROOT / "reports" / "foundry" / "evaluation.json")
    parser.add_argument("--diagnostic-first", action="store_true")
    parser.add_argument("--check", action="store_true", help="environment + manifest checks only")
    args = parser.parse_args()
    if args.check:
        blockers = check_environment()
        if blockers:
            print("Environment check FAILED:")
            for blocker in blockers:
                print(f"  - {blocker}")
            return 2
        print("Environment check passed: MLX available, eval manifest hashes match.")
        return 0
    if not args.artifact:
        parser.error("--artifact is required to run the suite")
    return run_full_suite(args.run_id, args.artifact, args.output, args.diagnostic_first)


if __name__ == "__main__":
    sys.exit(main())
