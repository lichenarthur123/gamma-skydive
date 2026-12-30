#!/usr/bin/env python3
"""Unit tests for bench/arenabench/score.py (standard library only)."""

from __future__ import annotations

import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import score  # noqa: E402


def result(case, run=1, passed=False, outcome="failed", steps=0,
           elapsed=1000, verified=None, false_done=False, reason=""):
    return {
        "case": case,
        "run": run,
        "pass": passed,
        "outcome": outcome,
        "steps": steps,
        "reason": reason,
        "elapsedMS": elapsed,
        "verified": verified,
        "falseDone": false_done,
    }


def report(results):
    return {
        "manifest": "test",
        "mode": "drive",
        "runs": 1,
        "passed": sum(1 for r in results if r.get("pass")),
        "total": len(results),
        "falseDone": sum(1 for r in results if r.get("falseDone")),
        "results": results,
    }


def analyze(results, manifest_cases=None, games=None):
    if manifest_cases is None:
        names = sorted({r["case"] for r in results})
        manifest_cases = [{"name": name, "maxSteps": 10} for name in names]
    with tempfile.TemporaryDirectory() as tmp:
        manifest_path = Path(tmp) / "manifest.json"
        manifest_path.write_text(
            json.dumps({"name": "test", "cases": manifest_cases}), encoding="utf-8"
        )
        max_steps, manifest_warnings = score.load_max_steps(str(manifest_path))
    analysis = score.analyze_report(report(results), "memory", max_steps, games)
    analysis["warnings"] = manifest_warnings + analysis["warnings"]
    return analysis


class ScoringRulesTests(unittest.TestCase):
    def test_completion_and_efficiency_boundaries(self):
        results = [
            result("at-max", passed=True, outcome="done", steps=10, verified=True),
            result("zero-steps", passed=True, outcome="done", steps=0, verified=True),
            result("over-max", passed=True, outcome="done", steps=15, verified=True),
        ]
        manifest_cases = [
            {"name": "at-max", "maxSteps": 10},
            {"name": "zero-steps", "maxSteps": 10},
            {"name": "over-max", "maxSteps": 10},
        ]
        analysis = analyze(results, manifest_cases)
        by_name = {c["name"]: c for c in analysis["cases"]}
        self.assertEqual(by_name["at-max"]["score"], 100.0)
        self.assertEqual(by_name["zero-steps"]["score"], 120.0)
        self.assertEqual(by_name["over-max"]["score"], 100.0)
        self.assertEqual(analysis["metrics"]["score"], 106.67)
        self.assertEqual(analysis["metrics"]["passAt1"], 1.0)

    def test_efficiency_rounds_to_one_decimal(self):
        analysis = analyze(
            [result("x", passed=True, outcome="done", steps=6, verified=True)],
            [{"name": "x", "maxSteps": 15}],
        )
        self.assertEqual(analysis["cases"][0]["score"], 112.0)
        analysis = analyze(
            [result("y", passed=True, outcome="done", steps=8, verified=True)],
            [{"name": "y", "maxSteps": 15}],
        )
        self.assertEqual(analysis["cases"][0]["score"], 109.3)

    def test_verified_null_uses_pass(self):
        analysis = analyze(
            [
                result("a", passed=True, outcome="done", steps=10, verified=None),
                result("b", passed=False, outcome="failed", steps=0, verified=None),
            ],
            [{"name": "a", "maxSteps": 10}, {"name": "b", "maxSteps": 10}],
        )
        by_name = {c["name"]: c for c in analysis["cases"]}
        self.assertEqual(by_name["a"]["stability"], "1/1")
        self.assertEqual(by_name["b"]["stability"], "0/1")

    def test_false_done_penalty_and_total_floor(self):
        analysis = analyze(
            [result("x", passed=False, outcome="done", steps=5, verified=False,
                    false_done=True)],
            [{"name": "x", "maxSteps": 10}],
        )
        self.assertEqual(analysis["cases"][0]["score"], -30.0)
        self.assertEqual(analysis["metrics"]["score"], 0.0)
        self.assertEqual(analysis["metrics"]["scoreBeforeFloor"], -30.0)
        self.assertEqual(analysis["metrics"]["falseDone"]["count"], 1)
        self.assertEqual(analysis["metrics"]["falseDone"]["rate"], 1.0)
        self.assertEqual(analysis["cases"][0]["falseDone"], 1)

    def test_false_done_detected_from_done_and_verify_failure_or_flag(self):
        analysis = analyze(
            [
                result("a", passed=False, outcome="done", steps=5, verified=False,
                       false_done=False),
                result("b", passed=False, outcome="done", steps=5, verified=None,
                       false_done=True),
                result("c", passed=False, outcome="exhausted", steps=5, verified=False,
                       false_done=False),
            ],
            [
                {"name": "a", "maxSteps": 10},
                {"name": "b", "maxSteps": 10},
                {"name": "c", "maxSteps": 10},
            ],
        )
        by_name = {c["name"]: c for c in analysis["cases"]}
        self.assertEqual(by_name["a"]["score"], -30.0)
        self.assertEqual(by_name["b"]["score"], -30.0)
        self.assertEqual(by_name["c"]["score"], 0.0)
        self.assertEqual(analysis["metrics"]["falseDone"]["count"], 2)

    def test_invalid_runs_excluded_from_all_denominators(self):
        results = [
            result("a", passed=True, outcome="done", steps=10, verified=True),
            result("b", passed=False, outcome="not_started", steps=0, verified=None),
            result("c", passed=False, outcome="stopped", steps=4, verified=False),
        ]
        analysis = analyze(
            results,
            [{"name": n, "maxSteps": 10} for n in ("a", "b", "c")],
        )
        self.assertEqual(analysis["validRuns"], 1)
        self.assertEqual(analysis["invalidRuns"], 2)
        self.assertEqual([r["outcome"] for r in analysis["invalidList"]],
                         ["not_started", "stopped"])
        self.assertEqual([c["name"] for c in analysis["cases"]], ["a"])
        self.assertEqual(analysis["metrics"]["passAt1"], 1.0)
        self.assertEqual(analysis["metrics"]["falseDone"]["count"], 0)
        self.assertEqual(analysis["metrics"]["falseDone"]["rate"], 0.0)
        self.assertEqual(analysis["cases"][0]["stability"], "1/1")
        # Invalid run with verified=false must not leak into falseDone.
        self.assertEqual(analysis["metrics"]["efficiency"]["medianSteps"], 10.0)

    def test_all_invalid_runs_and_empty_report(self):
        all_invalid = analyze(
            [
                result("a", outcome="not_started", verified=None),
                result("b", outcome="stopped", verified=None),
            ],
            [{"name": "a", "maxSteps": 10}, {"name": "b", "maxSteps": 10}],
        )
        self.assertEqual(all_invalid["validRuns"], 0)
        self.assertEqual(all_invalid["invalidRuns"], 2)
        self.assertEqual(all_invalid["cases"], [])
        self.assertIsNone(all_invalid["metrics"]["passAt1"])
        self.assertIsNone(all_invalid["metrics"]["score"])
        self.assertIsNone(all_invalid["metrics"]["falseDone"]["rate"])
        self.assertIn("No valid runs", score.render_single_markdown(all_invalid))

        empty = analyze([], [])
        self.assertEqual(empty["validRuns"], 0)
        self.assertEqual(empty["invalidRuns"], 0)
        self.assertEqual(empty["cases"], [])
        self.assertIn("report has no results", " ".join(empty["warnings"]))
        self.assertIsNone(empty["metrics"]["score"])
        self.assertIn("No valid runs", score.render_single_markdown(empty))

    def test_stability_and_pass_at1(self):
        results = [
            result("a", run=1, passed=True, outcome="done", steps=5, verified=True),
            result("a", run=2, passed=True, outcome="done", steps=5, verified=True),
            result("a", run=3, passed=False, outcome="exhausted", steps=10, verified=False),
            result("b", run=1, passed=False, outcome="exhausted", steps=10, verified=False),
            result("b", run=2, passed=False, outcome="no_progress", steps=4, verified=False),
        ]
        analysis = analyze(
            results,
            [{"name": "a", "maxSteps": 10}, {"name": "b", "maxSteps": 10}],
        )
        by_name = {c["name"]: c for c in analysis["cases"]}
        self.assertEqual(by_name["a"]["stability"], "2/3")
        self.assertEqual(by_name["b"]["stability"], "0/2")
        self.assertEqual(analysis["metrics"]["validRuns"], 5)
        self.assertEqual(analysis["metrics"]["passedRuns"], 2)
        self.assertEqual(analysis["metrics"]["passAt1"], 0.4)
        self.assertEqual(analysis["metrics"]["falseDone"]["rate"], 0.0)

    def test_efficiency_median_and_percentiles(self):
        results = [
            result("a", run=1, passed=True, outcome="done", steps=2,
                   elapsed=1000, verified=True),
            result("a", run=2, passed=True, outcome="done", steps=4,
                   elapsed=3000, verified=True),
            result("a", run=3, passed=True, outcome="done", steps=9,
                   elapsed=5000, verified=True),
            result("a", run=4, passed=True, outcome="done", steps=7,
                   elapsed=2000, verified=True),
            result("a", run=5, passed=False, outcome="exhausted", steps=99,
                   elapsed=99999, verified=False),
        ]
        analysis = analyze(results, [{"name": "a", "maxSteps": 10}])
        eff = analysis["metrics"]["efficiency"]
        self.assertEqual(eff["medianSteps"], 5.5)
        # n=4: p50 -> ceil(2)-1 = index 1 (2000); p95 -> ceil(3.8)-1 = index 3 (5000).
        self.assertEqual(eff["p50ElapsedMS"], 2000)
        self.assertEqual(eff["p95ElapsedMS"], 5000)
        case = analysis["cases"][0]
        self.assertEqual(case["medianSteps"], 5.5)
        self.assertEqual(case["p50ElapsedMS"], 2000)
        self.assertEqual(case["p95ElapsedMS"], 5000)

    def test_nearest_rank_percentile_matches_swift(self):
        self.assertEqual(score.nearest_rank_percentile([], 0.5), None)
        self.assertEqual(score.nearest_rank_percentile([42], 0.95), 42)
        values = [10, 20, 30, 40, 50]
        self.assertEqual(score.nearest_rank_percentile(values, 0.50), 30)
        self.assertEqual(score.nearest_rank_percentile(values, 0.95), 50)
        self.assertEqual(score.median([1, 2, 3, 4]), 2.5)
        self.assertEqual(score.median([3]), 3.0)
        self.assertEqual(score.median([]), None)

    def test_game_bonus_only_for_passing_runs(self):
        games = {
            "g": {"score": 4, "max": 5},
            "cap": {"score": 12, "max": 10},
            "round3": {"score": 1, "max": 3},
        }
        results = [
            result("g", passed=True, outcome="done", steps=10, verified=True),
            result("cap", passed=True, outcome="done", steps=10, verified=True),
            result("round3", passed=True, outcome="done", steps=10, verified=True),
            result("fail", passed=False, outcome="exhausted", steps=10, verified=False),
            result("nogame", passed=True, outcome="done", steps=10, verified=True),
        ]
        manifest_cases = [
            {"name": n, "maxSteps": 10}
            for n in ("g", "cap", "round3", "fail", "nogame")
        ]
        analysis = analyze(results, manifest_cases, games=games)
        by_name = {c["name"]: c for c in analysis["cases"]}
        self.assertEqual(by_name["g"]["gameBonusAverage"], 8.0)
        self.assertEqual(by_name["cap"]["gameBonusAverage"], 10.0)
        self.assertEqual(by_name["round3"]["gameBonusAverage"], 3.33)
        self.assertEqual(by_name["fail"]["gameBonusAverage"], 0.0)
        self.assertEqual(by_name["nogame"]["gameBonusAverage"], 0.0)
        # Main score is unchanged by the game bonus: four passing cases at 100,
        # one failing case at 0 -> mean 80.
        self.assertEqual(analysis["metrics"]["score"], 80.0)
        expected_total = round((8.0 + 10.0 + 3.33 + 0.0 + 0.0) / 5, 3)
        self.assertEqual(analysis["metrics"]["games"]["totalBonus"], expected_total)
        self.assertEqual(
            analysis["metrics"]["games"]["scoreWithGames"],
            round(80.0 + expected_total, 2),
        )

        # Failing run keeps zero game bonus even when games data exists.
        failing = analyze(
            [result("g", passed=False, outcome="exhausted", steps=10,
                    verified=False)],
            [{"name": "g", "maxSteps": 10}],
            games=games,
        )
        self.assertEqual(failing["cases"][0]["gameBonusAverage"], 0.0)
        self.assertEqual(failing["metrics"]["games"]["totalBonus"], 0.0)
        self.assertEqual(failing["metrics"]["games"]["scoreWithGames"], 0.0)

        # Without --games the bonus is not shown at all.
        plain = analyze(results, manifest_cases, games=None)
        self.assertNotIn("games", plain["metrics"])
        self.assertNotIn("gameBonusAverage", plain["cases"][0])

    def test_missing_max_steps_warns_and_zero_efficiency(self):
        analysis = analyze(
            [result("x", passed=True, outcome="done", steps=5, verified=True)],
            [{"name": "x"}],
        )
        self.assertEqual(analysis["cases"][0]["score"], 100.0)
        self.assertIsNone(analysis["cases"][0]["maxSteps"])
        self.assertIn("missing maxSteps", " ".join(analysis["warnings"]))
        self.assertIn("missing maxSteps", " ".join(analysis["cases"][0]["warnings"]))
        self.assertEqual(len(analysis["warnings"]), 1)

        # Case absent from manifest also warns and gets no efficiency bonus.
        analysis2 = analyze(
            [result("unknown-case", passed=True, outcome="done", steps=0,
                    verified=True)],
            [{"name": "other", "maxSteps": 10}],
        )
        self.assertEqual(analysis2["cases"][0]["score"], 100.0)
        self.assertIn("missing maxSteps", " ".join(analysis2["warnings"]))

    def test_missing_manifest_file_warns_without_crashing(self):
        max_steps, warnings = score.load_max_steps("/no/such/manifest.json")
        self.assertEqual(max_steps, {})
        self.assertEqual(len(warnings), 1)
        self.assertIn("efficiency bonus is 0", warnings[0])
        analysis = score.analyze_report(
            report([result("x", passed=True, outcome="done", steps=0,
                           verified=True)]),
            "memory",
            max_steps,
            None,
        )
        analysis["warnings"] = warnings + analysis["warnings"]
        self.assertEqual(analysis["cases"][0]["score"], 100.0)
        self.assertIn("missing maxSteps", " ".join(analysis["warnings"]))

    def test_games_file_missing_or_unreadable_raises(self):
        with self.assertRaises(FileNotFoundError):
            score.load_games("/no/such/games.json")
        games, warnings = score.load_games(None)
        self.assertIsNone(games)
        self.assertEqual(warnings, [])
        with tempfile.TemporaryDirectory() as tmp:
            bad = Path(tmp) / "games.json"
            bad.write_text("not json", encoding="utf-8")
            with self.assertRaises(ValueError):
                score.load_games(str(bad))
            array = Path(tmp) / "array.json"
            array.write_text("[]", encoding="utf-8")
            with self.assertRaises(ValueError):
                score.load_games(str(array))
            valid = Path(tmp) / "valid.json"
            valid.write_text(json.dumps({"g": {"score": "bad", "max": 5}}),
                             encoding="utf-8")
            games, warnings = score.load_games(str(valid))
            self.assertEqual(games, {})
            self.assertEqual(len(warnings), 1)


class ComparisonTests(unittest.TestCase):
    def _compare(self, baseline_results, candidate_results, games=None):
        baseline = analyze(baseline_results, games=games)
        candidate = analyze(candidate_results, games=games)
        return score.compare_analyses(baseline, candidate, games is not None)

    def test_regression_list_and_decline_hints(self):
        baseline = [
            result("pass-to-fail", passed=True, outcome="done", steps=10,
                   verified=True),
            result("rate-drop", run=1, passed=True, outcome="done", steps=10,
                   verified=True),
            result("rate-drop", run=2, passed=True, outcome="done", steps=10,
                   verified=True),
            result("stay-fail", passed=False, outcome="exhausted", steps=10,
                   verified=False),
            result("fixed", passed=False, outcome="exhausted", steps=10,
                   verified=False),
            result("inval-reg", passed=True, outcome="done", steps=10,
                   verified=True),
        ]
        candidate = [
            result("pass-to-fail", passed=False, outcome="exhausted", steps=10,
                   verified=False),
            result("rate-drop", run=1, passed=True, outcome="done", steps=10,
                   verified=True),
            result("rate-drop", run=2, passed=False, outcome="exhausted", steps=10,
                   verified=False),
            result("stay-fail", passed=False, outcome="exhausted", steps=10,
                   verified=False),
            result("fixed", passed=True, outcome="done", steps=10, verified=True),
            result("inval-reg", passed=False, outcome="not_started", steps=0,
                   verified=None),
        ]
        # Build the analyses with explicit maxSteps shared across both reports.
        max_steps = {name: 10 for name in {
            "pass-to-fail", "rate-drop", "stay-fail", "fixed", "inval-reg"
        }}
        baseline_analysis = score.analyze_report(
            report(baseline), "baseline.json", max_steps, None
        )
        candidate_analysis = score.analyze_report(
            report(candidate), "candidate.json", max_steps, None
        )
        comp = score.compare_analyses(baseline_analysis, candidate_analysis, False)

        reg_names = [r["case"] for r in comp["regressions"]]
        self.assertIn("pass-to-fail", reg_names)
        self.assertIn("inval-reg", reg_names)
        self.assertNotIn("rate-drop", reg_names)
        self.assertNotIn("stay-fail", reg_names)

        reg = next(r for r in comp["regressions"] if r["case"] == "pass-to-fail")
        self.assertEqual(reg["baselineStability"], "1/1")
        self.assertEqual(reg["candidateStability"], "0/1")
        self.assertEqual(reg["baselineScore"], 100.0)
        self.assertEqual(reg["candidateScore"], 0.0)
        self.assertEqual(reg["scoreDelta"], -100.0)

        inval_reg = next(r for r in comp["regressions"] if r["case"] == "inval-reg")
        self.assertEqual(inval_reg["baselineStability"], "1/1")
        self.assertEqual(inval_reg["candidateStability"], "0/0")
        self.assertEqual(inval_reg["candidateInvalidRuns"], 1)
        self.assertFalse(inval_reg["candidateMissing"])

        decline_names = [r["name"] for r in comp["declines"]]
        self.assertEqual(decline_names, ["rate-drop"])
        decline = comp["declines"][0]
        self.assertEqual(decline["baseline"]["stability"], "2/2")
        self.assertEqual(decline["candidate"]["stability"], "1/2")
        self.assertEqual(decline["passRateDelta"], -0.5)
        self.assertEqual(decline["status"], "declined")

        summary = comp["summary"]
        self.assertEqual(summary["invalidRuns"]["baseline"], 0)
        self.assertEqual(summary["invalidRuns"]["candidate"], 1)
        self.assertEqual(summary["invalidRuns"]["delta"], 1)
        self.assertAlmostEqual(summary["passAt1"]["baseline"], round(4 / 6, 4))
        self.assertAlmostEqual(summary["passAt1"]["candidate"], 0.4)
        self.assertIsNotNone(summary["score"]["delta"])
        self.assertIsNotNone(summary["falseDoneRate"]["delta"])

    def test_case_set_mismatch_and_missing_baseline_passing_case(self):
        baseline = [
            result("only-base", passed=True, outcome="done", steps=10,
                   verified=True),
            result("shared", passed=False, outcome="exhausted", steps=10,
                   verified=False),
        ]
        candidate = [
            result("only-cand", passed=True, outcome="done", steps=10,
                   verified=True),
            result("shared", passed=False, outcome="exhausted", steps=10,
                   verified=False),
        ]
        max_steps = {"only-base": 10, "only-cand": 10, "shared": 10}
        b = score.analyze_report(report(baseline), "b.json", max_steps, None)
        c = score.analyze_report(report(candidate), "c.json", max_steps, None)
        comp = score.compare_analyses(b, c, False)
        self.assertEqual(comp["caseSetMismatch"]["onlyInBaseline"], ["only-base"])
        self.assertEqual(comp["caseSetMismatch"]["onlyInCandidate"], ["only-cand"])
        reg_names = [r["case"] for r in comp["regressions"]]
        self.assertIn("only-base", reg_names)
        reg = comp["regressions"][0]
        self.assertTrue(reg["candidateMissing"])
        self.assertEqual(reg["candidateStability"], "0/0")

    def test_rendered_markdown_mentions_regressions_and_declines(self):
        baseline = analyze(
            [result("a", passed=True, outcome="done", steps=10, verified=True)],
            [{"name": "a", "maxSteps": 10}],
        )
        candidate = analyze(
            [result("a", passed=False, outcome="failed", steps=10, verified=False)],
            [{"name": "a", "maxSteps": 10}],
        )
        comp = score.compare_analyses(baseline, candidate, False)
        result_obj = {
            "baseline": score.strip_internal(baseline),
            "candidate": score.strip_internal(candidate),
            "comparison": comp,
        }
        text = score.render_comparison_markdown(result_obj)
        self.assertIn("Regressions", text)
        self.assertIn("`a`", text)
        self.assertIn("Pass-rate declines", text)
        self.assertIn("None.", text)


class CLITests(unittest.TestCase):
    def run_cli(self, *args):
        return subprocess.run(
            [sys.executable, str(HERE / "score.py"), *args],
            capture_output=True,
            text=True,
            check=False,
        )

    def test_single_sample_json(self):
        proc = self.run_cli(str(HERE / "sample-baseline.json"), "--json")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        data = json.loads(proc.stdout)
        self.assertEqual(data["validRuns"], 6)
        self.assertEqual(data["invalidRuns"], 1)
        self.assertEqual(data["invalidList"][0]["outcome"], "not_started")
        self.assertNotIn("games", data["metrics"])

        proc_games = self.run_cli(
            str(HERE / "sample-baseline.json"),
            "--games",
            str(HERE / "sample-games.json"),
            "--json",
        )
        self.assertEqual(proc_games.returncode, 0, proc_games.stderr)
        data_games = json.loads(proc_games.stdout)
        self.assertIn("games", data_games["metrics"])
        self.assertEqual(data_games["metrics"]["games"]["totalBonus"], 1.6)

    def test_compare_samples_markdown_and_json(self):
        proc = self.run_cli(
            str(HERE / "sample-baseline.json"),
            str(HERE / "sample-candidate.json"),
            "--games",
            str(HERE / "sample-games.json"),
            "--json",
        )
        self.assertEqual(proc.returncode, 0, proc.stderr)
        data = json.loads(proc.stdout)
        comp = data["comparison"]
        reg_names = [r["case"] for r in comp["regressions"]]
        self.assertEqual(reg_names, ["osw-textedit-replace-text"])
        decline_names = [r["name"] for r in comp["declines"]]
        self.assertEqual(decline_names, ["osw-chrome-password-settings"])
        self.assertIn("scoreWithGames", comp["summary"])
        self.assertEqual(comp["summary"]["invalidRuns"]["delta"], 0)
        self.assertEqual(comp["summary"]["invalidRuns"]["baseline"], 1)
        self.assertEqual(comp["summary"]["invalidRuns"]["candidate"], 1)

        md = self.run_cli(
            str(HERE / "sample-baseline.json"),
            str(HERE / "sample-candidate.json"),
        )
        self.assertEqual(md.returncode, 0, md.stderr)
        self.assertIn("# Arenabench Score Comparison", md.stdout)
        self.assertIn("`osw-textedit-replace-text`", md.stdout)
        self.assertIn("Regressions", md.stdout)
        self.assertIn("`osw-chrome-password-settings`", md.stdout)

    def test_usage_errors(self):
        proc = self.run_cli(str(HERE / "sample-baseline.json"),
                            str(HERE / "sample-candidate.json"),
                            str(HERE / "sample-candidate.json"))
        self.assertNotEqual(proc.returncode, 0)
        proc = self.run_cli("/no/such/report.json")
        self.assertEqual(proc.returncode, 2)

    def test_games_missing_or_unreadable_exits_2(self):
        proc = self.run_cli(
            str(HERE / "sample-baseline.json"),
            "--games",
            "/no/such/games.json",
        )
        self.assertEqual(proc.returncode, 2)
        self.assertIn("cannot read games file", proc.stderr)
        self.assertEqual(proc.stdout, "")

        with tempfile.TemporaryDirectory() as tmp:
            bad = Path(tmp) / "bad-games.json"
            bad.write_text("{not json", encoding="utf-8")
            proc = self.run_cli(
                str(HERE / "sample-baseline.json"),
                str(HERE / "sample-candidate.json"),
                "--games",
                str(bad),
            )
            self.assertEqual(proc.returncode, 2)
            self.assertIn("cannot read games file", proc.stderr)


if __name__ == "__main__":
    unittest.main()
