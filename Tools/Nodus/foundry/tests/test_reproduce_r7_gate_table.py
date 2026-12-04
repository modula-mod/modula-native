"""Unit tests for reproduce_r7_gate_table.py (pure stdlib)."""

from __future__ import annotations

import json
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import reproduce_r7_gate_table as repro  # noqa: E402

HERE = Path(__file__).resolve().parent
FOUNDRY = HERE.parent


class TestReproduceR7GateTable(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.recorded = json.loads((FOUNDRY / "r7-recorded-scores.json").read_text())
        cls.thresholds = json.loads((FOUNDRY / "thresholds.json").read_text())

    def test_reproduces_evaluator_table(self) -> None:
        result = repro.evaluate_table(self.recorded["scores"], self.thresholds)
        for gate, expected in self.recorded["expected_gate_table"].items():
            self.assertEqual(result["gates"][gate]["result"], expected, gate)
        self.assertEqual(result["verdict"], self.recorded["expected_verdict"])

    def test_structured_correctness_is_undecided_not_passed(self) -> None:
        # Null threshold: the evaluator must never pass or fail this gate.
        entry = repro.evaluate_gate("structured_correctness", self.recorded["scores"], self.thresholds)
        self.assertEqual(entry["result"], "undecided")
        self.assertIsNone(entry["threshold"])

    def test_false_premise_has_no_score(self) -> None:
        entry = repro.evaluate_gate("false_premise", self.recorded["scores"], self.thresholds)
        self.assertEqual(entry["result"], "no_score")
        self.assertIsNone(entry["score"])

    def test_two_passes_seven_fails_one_undecided_one_no_score(self) -> None:
        # Evaluator counts: structured correctness is undecided (null
        # threshold), false premise has no score. The published Task A
        # table counts structured as a report-judged FAIL (8 fails).
        result = repro.evaluate_table(self.recorded["scores"], self.thresholds)
        results = [entry["result"] for entry in result["gates"].values()]
        self.assertEqual(results.count("pass"), 2)
        self.assertEqual(results.count("fail"), 7)
        self.assertEqual(results.count("undecided"), 1)
        self.assertEqual(results.count("no_score"), 1)
        self.assertEqual(result["verdict"], "fail")
        report = list(self.recorded["expected_report_verdicts"].values())
        self.assertEqual(report.count("fail"), 8)

    def test_hallucination_is_non_regression(self) -> None:
        # A candidate between base - 0.05 and base must FAIL here (the
        # registry rule), even though promotion_gate_v2.py would pass it.
        scores = dict(self.recorded["scores"], hallucination=0.50)
        entry = repro.evaluate_gate("hallucination", scores, self.thresholds)
        self.assertEqual(entry["result"], "fail")


if __name__ == "__main__":
    unittest.main()
