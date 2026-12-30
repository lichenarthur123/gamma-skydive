#!/usr/bin/env python3
"""Score ArenaBenchReport JSON, or compare a baseline report with a candidate.

Contract: `docs/bench.md` §5.4. Python 3 standard library only.
"""

from __future__ import annotations

import argparse
import json
import math
import sys
from decimal import Decimal, ROUND_HALF_UP
from pathlib import Path

INVALID_OUTCOMES = {"not_started", "stopped"}
PASS_SCORE = 100.0
EFFICIENCY_MAX = 20.0
FALSE_DONE_PENALTY = 30.0
GAME_BONUS_MAX = 10.0


def round_half_up(value: float, digits: int) -> float:
    quant = Decimal(1).scaleb(-digits)
    return float(Decimal(str(value)).quantize(quant, rounding=ROUND_HALF_UP))


def nearest_rank_percentile(values: list[int], p: float):
    """Nearest-rank percentile, matching `BenchStats.percentile` in Bench.swift."""
    if not values:
        return None
    ordered = sorted(values)
    rank = math.ceil(p * len(ordered)) - 1
    rank = min(max(rank, 0), len(ordered) - 1)
    return ordered[rank]


def median(values: list[int]):
    if not values:
        return None
    ordered = sorted(values)
    n = len(ordered)
    mid = n // 2
    if n % 2:
        return float(ordered[mid])
    return (ordered[mid - 1] + ordered[mid]) / 2.0


def load_max_steps(manifest_path: str):
    """Return (case -> maxSteps or None, global_warnings).

    A case present in the manifest without a positive integer `maxSteps` maps to
    None. When the manifest itself cannot be read the map is empty; callers still
    emit per-case missing-`maxSteps` warnings.
    """
    warnings: list[str] = []
    max_steps: dict[str, int | None] = {}
    try:
        data = json.loads(Path(manifest_path).read_text(encoding="utf-8"))
        if not isinstance(data, dict) or not isinstance(data.get("cases"), list):
            raise ValueError("manifest must be an object with a cases array")
        for case in data["cases"]:
            if not isinstance(case, dict) or not isinstance(case.get("name"), str):
                continue
            raw = case.get("maxSteps")
            if isinstance(raw, int) and not isinstance(raw, bool) and raw > 0:
                max_steps[case["name"]] = raw
            else:
                max_steps[case["name"]] = None
    except FileNotFoundError:
        warnings.append(
            f"manifest not found: {manifest_path}; efficiency bonus is 0 for all runs"
        )
    except Exception as exc:  # malformed JSON or unreadable file
        warnings.append(
            f"cannot read manifest {manifest_path}: {exc}; efficiency bonus is 0 for all runs"
        )
    return max_steps, warnings


def load_games(games_path: str | None):
    """Return (games map or None, warnings). None means the bonus is disabled."""
    if not games_path:
        return None, []
    warnings: list[str] = []
    try:
        data = json.loads(Path(games_path).read_text(encoding="utf-8"))
        if not isinstance(data, dict):
            raise ValueError("games file must be a JSON object")
        games: dict[str, dict[str, float]] = {}
        for name, entry in data.items():
            if not isinstance(entry, dict):
                warnings.append(f"games entry for {name} is not an object; ignored")
                continue
            score = entry.get("score")
            maximum = entry.get("max")
            if (
                not isinstance(score, (int, float))
                or isinstance(score, bool)
                or not isinstance(maximum, (int, float))
                or isinstance(maximum, bool)
                or maximum <= 0
            ):
                warnings.append(
                    f"games entry for {name} needs numeric score and max > 0; ignored"
                )
                continue
            games[name] = {"score": float(score), "max": float(maximum)}
        return games, warnings
    except FileNotFoundError:
        warnings.append(
            f"games file not found: {games_path}; game bonus omitted"
        )
        return None, warnings
    except Exception as exc:
        warnings.append(
            f"cannot read games file {games_path}: {exc}; game bonus omitted"
        )
        return None, warnings


def load_report(path: str) -> dict:
    data = json.loads(Path(path).read_text(encoding="utf-8"))
    if not isinstance(data, dict):
        raise ValueError("report must be a JSON object")
    results = data.get("results", [])
    if results is None:
        results = []
    if not isinstance(results, list):
        raise ValueError("report.results must be an array")
    return data


def game_bonus_for(games, case_name: str):
    """Return (normalized ratio 0..1 rounded to 3 decimals, bonus 0..10)."""
    entry = games.get(case_name)
    if not entry:
        return 0.0, 0.0
    ratio = entry["score"] / entry["max"]
    ratio = min(max(ratio, 0.0), 1.0)
    ratio = round_half_up(ratio, 3)
    bonus = round_half_up(ratio * GAME_BONUS_MAX, 3)
    return ratio, bonus


def analyze_report(
    report: dict,
    report_path: str,
    max_steps: dict[str, int | None],
    games,
) -> dict:
    games_enabled = games is not None
    warnings: list[str] = []
    raw_results = report.get("results") or []
    if not raw_results:
        warnings.append("report has no results")

    invalid_runs = []
    valid_by_case: dict[str, list[dict]] = {}
    case_warnings: dict[str, list[str]] = {}
    seen_cases: set[str] = set()
    invalid_by_case: dict[str, int] = {}
    warned_missing_max: set[str] = set()

    for raw in raw_results:
        if not isinstance(raw, dict):
            warnings.append("skipped a non-object entry in results")
            continue
        case_name = raw.get("case")
        if not isinstance(case_name, str) or not case_name:
            case_name = "<unknown>"
        seen_cases.add(case_name)
        run_no = raw.get("run")
        outcome = raw.get("outcome")
        steps = raw.get("steps")
        try:
            steps = int(steps)
        except (TypeError, ValueError):
            steps = 0
        steps = max(0, steps)
        elapsed = raw.get("elapsedMS")
        try:
            elapsed = int(elapsed)
        except (TypeError, ValueError):
            elapsed = 0
        reason = raw.get("reason", "")
        if not isinstance(reason, str):
            reason = str(reason)

        if outcome in INVALID_OUTCOMES:
            invalid_by_case[case_name] = invalid_by_case.get(case_name, 0) + 1
            invalid_runs.append(
                {
                    "case": case_name,
                    "run": run_no,
                    "outcome": outcome,
                    "reason": reason,
                    "steps": steps,
                    "elapsedMS": elapsed,
                }
            )
            continue

        verified = raw.get("verified")
        if verified not in (True, False, None):
            verified = None
        passed = bool(raw.get("pass")) and verified is not False

        if case_name not in max_steps or max_steps.get(case_name) is None:
            if case_name not in warned_missing_max:
                warned_missing_max.add(case_name)
                message = (
                    f"case {case_name}: missing maxSteps; efficiency bonus set to 0"
                )
                case_warnings.setdefault(case_name, []).append(message)
                warnings.append(message)
            case_max_steps = None
        else:
            case_max_steps = max_steps[case_name]

        efficiency = 0.0
        if passed and case_max_steps:
            ratio = min(steps, case_max_steps) / case_max_steps
            efficiency = round_half_up(EFFICIENCY_MAX * (1.0 - ratio), 1)

        completion = PASS_SCORE if passed else 0.0
        false_done = (
            outcome == "done" and verified is False
        ) or bool(raw.get("falseDone"))
        penalty = -FALSE_DONE_PENALTY if false_done else 0.0
        score = round_half_up(completion + efficiency + penalty, 1)

        game_ratio = 0.0
        game_bonus = 0.0
        if games_enabled and passed:
            game_ratio, game_bonus = game_bonus_for(games, case_name)

        valid_by_case.setdefault(case_name, []).append(
            {
                "run": run_no,
                "pass": passed,
                "outcome": outcome,
                "steps": steps,
                "elapsedMS": elapsed,
                "falseDone": false_done,
                "score": score,
                "efficiencyBonus": efficiency,
                "gameRatio": game_ratio,
                "gameBonus": game_bonus,
            }
        )

    cases = []
    all_valid = []
    all_passing = []
    for case_name in sorted(valid_by_case):
        runs = valid_by_case[case_name]
        all_valid.extend(runs)
        passing = [r for r in runs if r["pass"]]
        all_passing.extend(passing)
        passed_n = len(passing)
        valid_n = len(runs)
        case_score_raw = sum(r["score"] for r in runs) / valid_n
        case_entry = {
            "name": case_name,
            "validRuns": valid_n,
            "passedRuns": passed_n,
            "stability": f"{passed_n}/{valid_n}",
            "passRate": round_half_up(passed_n / valid_n, 4),
            "score": round_half_up(case_score_raw, 2),
            "scoreRaw": case_score_raw,
            "falseDone": sum(1 for r in runs if r["falseDone"]),
            "maxSteps": max_steps.get(case_name),
            "medianSteps": median([r["steps"] for r in passing]),
            "p50ElapsedMS": nearest_rank_percentile(
                [r["elapsedMS"] for r in passing], 0.50
            ),
            "p95ElapsedMS": nearest_rank_percentile(
                [r["elapsedMS"] for r in passing], 0.95
            ),
            "warnings": case_warnings.get(case_name, []),
        }
        if games_enabled:
            case_entry["gameBonusAverage"] = round_half_up(
                sum(r["gameBonus"] for r in runs) / valid_n, 3
            )
        cases.append(case_entry)

    valid_n = len(all_valid)
    passed_n = len(all_passing)
    false_done_n = sum(1 for r in all_valid if r["falseDone"])

    if cases:
        raw_total = sum(c["scoreRaw"] for c in cases) / len(cases)
        score = round_half_up(max(0.0, raw_total), 2)
    else:
        raw_total = None
        score = None

    metrics = {
        "validRuns": valid_n,
        "passedRuns": passed_n,
        "passAt1": round_half_up(passed_n / valid_n, 4) if valid_n else None,
        "score": score,
        "scoreBeforeFloor": round_half_up(raw_total, 2) if raw_total is not None else None,
        "falseDone": {
            "count": false_done_n,
            "rate": round_half_up(false_done_n / valid_n, 4) if valid_n else None,
        },
        "efficiency": {
            "medianSteps": median([r["steps"] for r in all_passing]),
            "p50ElapsedMS": nearest_rank_percentile(
                [r["elapsedMS"] for r in all_passing], 0.50
            ),
            "p95ElapsedMS": nearest_rank_percentile(
                [r["elapsedMS"] for r in all_passing], 0.95
            ),
        },
    }
    if games_enabled:
        game_total = (
            sum(c["gameBonusAverage"] for c in cases) / len(cases) if cases else 0.0
        )
        game_total = round_half_up(game_total, 3)
        base_score = score if score is not None else 0.0
        metrics["games"] = {
            "totalBonus": game_total,
            "scoreWithGames": round_half_up(base_score + game_total, 2),
        }

    report_meta = {
        "path": report_path,
        "manifest": report.get("manifest"),
        "mode": report.get("mode"),
        "runs": report.get("runs"),
    }

    analysis = {
        "report": report_meta,
        "validRuns": valid_n,
        "invalidRuns": len(invalid_runs),
        "invalidList": invalid_runs,
        "metrics": metrics,
        "cases": [
            {k: v for k, v in c.items() if k != "scoreRaw"} for c in cases
        ],
        "warnings": warnings,
    }
    # Keep raw case scores private for comparison; stripped before JSON output.
    analysis["_caseRawScores"] = {c["name"]: c["scoreRaw"] for c in cases}
    analysis["_allCaseNames"] = sorted(seen_cases | set(case_warnings))
    analysis["_invalidByCase"] = invalid_by_case
    return analysis


def strip_internal(analysis: dict) -> dict:
    return {
        k: v
        for k, v in analysis.items()
        if not k.startswith("_")
    }


def compare_analyses(baseline: dict, candidate: dict, games_enabled: bool) -> dict:
    base_cases = {c["name"]: c for c in baseline["cases"]}
    cand_cases = {c["name"]: c for c in candidate["cases"]}
    all_names = sorted(set(base_cases) | set(cand_cases) | set(baseline.get("_allCaseNames", [])) | set(candidate.get("_allCaseNames", [])))

    def raw_rate(case_entry):
        if case_entry is None or case_entry["validRuns"] == 0:
            return None
        return case_entry["passedRuns"] / case_entry["validRuns"]

    base_invalid = baseline.get("_invalidByCase", {})
    cand_invalid = candidate.get("_invalidByCase", {})
    base_names = set(baseline.get("_allCaseNames", [])) | set(base_cases)
    cand_names = set(candidate.get("_allCaseNames", [])) | set(cand_cases)

    regressions = []
    declines = []
    case_rows = []
    for name in all_names:
        b = base_cases.get(name)
        c = cand_cases.get(name)
        b_present = name in base_names
        c_present = name in cand_names
        b_valid = b["validRuns"] if b else 0
        c_valid = c["validRuns"] if c else 0
        b_passed = b["passedRuns"] if b else 0
        c_passed = c["passedRuns"] if c else 0
        b_score = b["score"] if b else None
        c_score = c["score"] if c else None
        b_rate = raw_rate(b)
        c_rate = raw_rate(c)
        score_delta = (
            round_half_up(c_score - b_score, 2)
            if b_score is not None and c_score is not None
            else None
        )
        pass_rate_delta = (
            round_half_up(c_rate - b_rate, 4)
            if b_rate is not None and c_rate is not None
            else None
        )
        status = "unchanged"
        if not b_present:
            status = "only-candidate"
        elif not c_present:
            status = "only-baseline"
        elif b_rate is not None and c_rate is not None:
            if c_rate > b_rate:
                status = "improved"
            elif c_rate < b_rate:
                status = "declined"
        elif b_rate is not None and c_rate is None:
            status = "declined"
        elif b_rate is None and c_rate is not None:
            status = "improved"

        row = {
            "name": name,
            "baseline": {
                "present": b_present,
                "validRuns": b_valid,
                "invalidRuns": base_invalid.get(name, 0),
                "passedRuns": b_passed,
                "stability": b["stability"] if b else "0/0",
                "passRate": b["passRate"] if b else None,
                "score": b_score,
            },
            "candidate": {
                "present": c_present,
                "validRuns": c_valid,
                "invalidRuns": cand_invalid.get(name, 0),
                "passedRuns": c_passed,
                "stability": c["stability"] if c else "0/0",
                "passRate": c["passRate"] if c else None,
                "score": c_score,
            },
            "passRateDelta": pass_rate_delta,
            "scoreDelta": score_delta,
            "status": status,
        }
        case_rows.append(row)

        if b_passed >= 1 and c_passed == 0:
            regressions.append(
                {
                    "case": name,
                    "baselineStability": row["baseline"]["stability"],
                    "candidateStability": row["candidate"]["stability"],
                    "baselineScore": b_score,
                    "candidateScore": c_score,
                    "scoreDelta": score_delta,
                    "candidateMissing": not c_present,
                    "candidateInvalidRuns": cand_invalid.get(name, 0),
                }
            )
        elif (
            b_rate is not None
            and c_rate is not None
            and c_rate < b_rate
            and c_passed > 0
        ):
            declines.append(row)

    only_baseline = sorted(base_names - cand_names)
    only_candidate = sorted(cand_names - base_names)

    def delta(metric_path):
        b_val = baseline["metrics"]
        c_val = candidate["metrics"]
        for key in metric_path:
            b_val = b_val.get(key) if isinstance(b_val, dict) else None
            c_val = c_val.get(key) if isinstance(c_val, dict) else None
        if b_val is None or c_val is None:
            return {
                "baseline": b_val,
                "candidate": c_val,
                "delta": None,
            }
        return {
            "baseline": b_val,
            "candidate": c_val,
            "delta": round_half_up(c_val - b_val, 4),
        }

    summary = {
        "passAt1": delta(["passAt1"]),
        "score": delta(["score"]),
        "falseDoneRate": delta(["falseDone", "rate"]),
        "invalidRuns": {
            "baseline": baseline["invalidRuns"],
            "candidate": candidate["invalidRuns"],
            "delta": candidate["invalidRuns"] - baseline["invalidRuns"],
        },
    }
    if games_enabled:
        summary["scoreWithGames"] = delta(["games", "scoreWithGames"])

    return {
        "summary": summary,
        "regressions": regressions,
        "declines": declines,
        "caseComparisons": case_rows,
        "caseSetMismatch": {
            "onlyInBaseline": only_baseline,
            "onlyInCandidate": only_candidate,
        },
    }


def fmt_ratio(value) -> str:
    if value is None:
        return "N/A"
    return f"{value * 100:.1f}%"


def fmt_number(value, digits: int = 2) -> str:
    if value is None:
        return "N/A"
    if isinstance(value, float) and value.is_integer():
        return str(int(value))
    return f"{value:.{digits}f}"


def fmt_signed(value, digits: int = 2) -> str:
    if value is None:
        return "N/A"
    if isinstance(value, int) and not isinstance(value, bool):
        return f"{value:+d}"
    if isinstance(value, float) and value.is_integer():
        return f"{int(value):+d}"
    return f"{value:+.{digits}f}"


def render_single_markdown(analysis: dict) -> str:
    lines = []
    meta = analysis["report"]
    lines.append("# Arenabench Score")
    lines.append("")
    lines.append(
        f"- Report: `{meta['path']}` (manifest `{meta.get('manifest')}`, "
        f"mode `{meta.get('mode')}`, runs `{meta.get('runs')}`)"
    )
    lines.append(
        f"- Valid runs: {analysis['validRuns']}  |  Invalid runs: {analysis['invalidRuns']}"
    )
    lines.append("")

    metrics = analysis["metrics"]
    if analysis["validRuns"] == 0:
        lines.append("No valid runs; metrics are unavailable.")
    else:
        lines.append("## Summary")
        lines.append("")
        lines.append("| Metric | Value |")
        lines.append("|---|---|")
        lines.append(f"| Pass@1 | {fmt_ratio(metrics['passAt1'])} |")
        lines.append(f"| Score | {fmt_number(metrics['score'])} |")
        fd = metrics["falseDone"]
        lines.append(
            f"| falseDone | {fd['count']}/{metrics['validRuns']} "
            f"({fmt_ratio(fd['rate'])}) |"
        )
        eff = metrics["efficiency"]
        lines.append(f"| Median steps (passing) | {fmt_number(eff['medianSteps'])} |")
        lines.append(f"| Elapsed p50 (passing) | {fmt_number(eff['p50ElapsedMS'], 0)} ms |")
        lines.append(f"| Elapsed p95 (passing) | {fmt_number(eff['p95ElapsedMS'], 0)} ms |")
        if "games" in metrics:
            games = metrics["games"]
            lines.append(
                f"| Game bonus total (0-10) | +{fmt_number(games['totalBonus'], 3)} |"
            )
            lines.append(
                f"| Score with game bonus | {fmt_number(games['scoreWithGames'])} |"
            )
    lines.append("")

    if analysis["cases"]:
        lines.append("## Cases")
        lines.append("")
        include_games = "games" in metrics
        header = "| Case | Stability | Pass@1 | Score | falseDone | Median steps | p50 ms | p95 ms |"
        sep = "|---|---|---:|---:|---:|---:|---:|---:|"
        if include_games:
            header += " Game bonus |"
            sep += "---:|"
        lines.append(header)
        lines.append(sep)
        for c in analysis["cases"]:
            row = (
                f"| `{c['name']}` | {c['stability']} | {fmt_ratio(c['passRate'])} | "
                f"{fmt_number(c['score'])} | {c['falseDone']} | "
                f"{fmt_number(c['medianSteps'])} | "
                f"{fmt_number(c['p50ElapsedMS'], 0)} | "
                f"{fmt_number(c['p95ElapsedMS'], 0)} |"
            )
            if include_games:
                row += f" +{fmt_number(c.get('gameBonusAverage', 0.0), 3)} |"
            lines.append(row)
        lines.append("")

    if analysis["invalidList"]:
        lines.append("## Invalid runs")
        lines.append("")
        lines.append("| Case | Run | Outcome | Reason |")
        lines.append("|---|---:|---|---|")
        for r in analysis["invalidList"]:
            reason = r["reason"].replace("|", "\\|")
            lines.append(
                f"| `{r['case']}` | {r['run']} | {r['outcome']} | {reason} |"
            )
        lines.append("")

    if analysis["warnings"]:
        lines.append("## Warnings")
        lines.append("")
        for w in analysis["warnings"]:
            lines.append(f"- {w}")
        lines.append("")
    return "\n".join(lines).rstrip() + "\n"


def render_comparison_markdown(result: dict) -> str:
    baseline = result["baseline"]
    candidate = result["candidate"]
    comp = result["comparison"]
    summary = comp["summary"]
    lines = []
    lines.append("# Arenabench Score Comparison")
    lines.append("")
    lines.append(
        f"- Baseline: `{baseline['report']['path']}` "
        f"(valid {baseline['validRuns']}, invalid {baseline['invalidRuns']})"
    )
    lines.append(
        f"- Candidate: `{candidate['report']['path']}` "
        f"(valid {candidate['validRuns']}, invalid {candidate['invalidRuns']})"
    )
    lines.append("")

    lines.append("## Summary")
    lines.append("")
    lines.append("| Metric | Baseline | Candidate | Delta |")
    lines.append("|---|---:|---:|---:|")
    lines.append(
        f"| Pass@1 | {fmt_ratio(summary['passAt1']['baseline'])} | "
        f"{fmt_ratio(summary['passAt1']['candidate'])} | "
        f"{fmt_signed(summary['passAt1']['delta'], 4)} |"
    )
    lines.append(
        f"| Score | {fmt_number(summary['score']['baseline'])} | "
        f"{fmt_number(summary['score']['candidate'])} | "
        f"{fmt_signed(summary['score']['delta'])} |"
    )
    lines.append(
        f"| falseDone rate | {fmt_ratio(summary['falseDoneRate']['baseline'])} | "
        f"{fmt_ratio(summary['falseDoneRate']['candidate'])} | "
        f"{fmt_signed(summary['falseDoneRate']['delta'], 4)} |"
    )
    lines.append(
        f"| Invalid runs | {summary['invalidRuns']['baseline']} | "
        f"{summary['invalidRuns']['candidate']} | "
        f"{fmt_signed(summary['invalidRuns']['delta'])} |"
    )
    if "scoreWithGames" in summary:
        sg = summary["scoreWithGames"]
        lines.append(
            f"| Score with game bonus | {fmt_number(sg['baseline'])} | "
            f"{fmt_number(sg['candidate'])} | {fmt_signed(sg['delta'])} |"
        )
    lines.append("")

    lines.append("## Regressions (baseline passed, candidate 0 passes)")
    lines.append("")
    if comp["regressions"]:
        lines.append(
            "| Case | Baseline | Candidate | Baseline score | Candidate score | Score delta |"
        )
        lines.append("|---|---|---|---:|---:|---:|")
        for r in comp["regressions"]:
            lines.append(
                f"| `{r['case']}` | {r['baselineStability']} | "
                f"{r['candidateStability']} | {fmt_number(r['baselineScore'])} | "
                f"{fmt_number(r['candidateScore'])} | {fmt_signed(r['scoreDelta'])} |"
            )
    else:
        lines.append("None.")
    lines.append("")

    lines.append("## Pass-rate declines (non-zero candidate passes)")
    lines.append("")
    if comp["declines"]:
        lines.append("| Case | Baseline | Candidate | Pass delta | Score delta |")
        lines.append("|---|---|---|---:|---:|")
        for r in comp["declines"]:
            lines.append(
                f"| `{r['name']}` | {r['baseline']['stability']} | "
                f"{r['candidate']['stability']} | "
                f"{fmt_signed(r['passRateDelta'], 4)} | "
                f"{fmt_signed(r['scoreDelta'])} |"
            )
    else:
        lines.append("None.")
    lines.append("")

    lines.append("## Case comparison")
    lines.append("")
    lines.append(
        "| Case | Baseline | Candidate | Baseline score | Candidate score | Score delta | Status |"
    )
    lines.append("|---|---|---|---:|---:|---:|---|")
    for r in comp["caseComparisons"]:
        lines.append(
            f"| `{r['name']}` | {r['baseline']['stability']} | "
            f"{r['candidate']['stability']} | "
            f"{fmt_number(r['baseline']['score'])} | "
            f"{fmt_number(r['candidate']['score'])} | "
            f"{fmt_signed(r['scoreDelta'])} | {r['status']} |"
        )
    lines.append("")

    mismatch = comp["caseSetMismatch"]
    if mismatch["onlyInBaseline"] or mismatch["onlyInCandidate"]:
        lines.append("## Case set mismatch")
        lines.append("")
        if mismatch["onlyInBaseline"]:
            lines.append(
                "- Only in baseline: "
                + ", ".join(f"`{n}`" for n in mismatch["onlyInBaseline"])
            )
        if mismatch["onlyInCandidate"]:
            lines.append(
                "- Only in candidate: "
                + ", ".join(f"`{n}`" for n in mismatch["onlyInCandidate"])
            )
        lines.append("")

    for label, analysis in (("Baseline", baseline), ("Candidate", candidate)):
        if analysis["invalidList"]:
            lines.append(f"## {label} invalid runs")
            lines.append("")
            lines.append("| Case | Run | Outcome | Reason |")
            lines.append("|---|---:|---|---|")
            for r in analysis["invalidList"]:
                reason = r["reason"].replace("|", "\\|")
                lines.append(
                    f"| `{r['case']}` | {r['run']} | {r['outcome']} | {reason} |"
                )
            lines.append("")

    if baseline["warnings"] or candidate["warnings"]:
        lines.append("## Warnings")
        lines.append("")
        for label, analysis in (("Baseline", baseline), ("Candidate", candidate)):
            for w in analysis["warnings"]:
                lines.append(f"- {label}: {w}")
        lines.append("")
    return "\n".join(lines).rstrip() + "\n"


def main(argv=None) -> int:
    default_manifest = str(Path(__file__).resolve().parent / "manifest.json")
    parser = argparse.ArgumentParser(
        description=(
            "Score an ArenaBenchReport JSON, or compare baseline and candidate reports."
        )
    )
    parser.add_argument(
        "reports",
        nargs="+",
        metavar="REPORT",
        help="one report to score, or two reports (baseline candidate) to compare",
    )
    parser.add_argument(
        "--manifest",
        default=default_manifest,
        help=f"arenabench manifest path (default: {default_manifest})",
    )
    parser.add_argument(
        "--games",
        default=None,
        help='optional JSON object: case name -> {"score": number, "max": number}',
    )
    parser.add_argument(
        "--json",
        action="store_true",
        dest="as_json",
        help="emit structured JSON instead of Markdown",
    )
    args = parser.parse_args(argv)

    if len(args.reports) not in (1, 2):
        parser.error("expected 1 report (score) or 2 reports (baseline candidate)")

    reports = []
    try:
        for path in args.reports:
            reports.append((path, load_report(path)))
    except Exception as exc:
        print(f"score.py: cannot read report: {exc}", file=sys.stderr)
        return 2

    max_steps, manifest_warnings = load_max_steps(args.manifest)
    games, games_warnings = load_games(args.games)
    games_enabled = games is not None

    analyses = []
    for path, report in reports:
        analysis = analyze_report(report, path, max_steps, games)
        analysis["warnings"] = (
            list(manifest_warnings) + games_warnings + analysis["warnings"]
        )
        analyses.append(analysis)

    if len(analyses) == 1:
        analysis = analyses[0]
        output_json = strip_internal(analysis)
        if args.as_json:
            print(json.dumps(output_json, ensure_ascii=False, indent=2, sort_keys=False))
        else:
            print(render_single_markdown(output_json), end="")
        return 0

    baseline, candidate = analyses
    comparison = compare_analyses(baseline, candidate, games_enabled)
    result = {
        "baseline": strip_internal(baseline),
        "candidate": strip_internal(candidate),
        "comparison": comparison,
    }
    if args.as_json:
        print(json.dumps(result, ensure_ascii=False, indent=2, sort_keys=False))
    else:
        print(render_comparison_markdown(result), end="")
    return 0


if __name__ == "__main__":
    sys.exit(main())
