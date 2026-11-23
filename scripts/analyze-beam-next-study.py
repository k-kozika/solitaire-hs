#!/usr/bin/env python3
"""Analyze exact traces, profiler cost centres, and paired repeated timings."""

from __future__ import annotations

import json
import math
import random
import re
import statistics
from collections import defaultdict
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
STUDY = ROOT / "benchmarks/2026-11-23-next-study"
TRACE_FIELDS = (
    "status",
    "actions",
    "solution",
    "expansions",
    "branch_expansions",
    "closure_scans",
    "closure_moves",
    "generated_transitions",
    "peak_frontier",
    "peak_visited",
    "best_progress",
    "recoveries",
    "recovered_nodes",
    "peak_reserve",
    "shorter_replacements",
    "closure_alternatives",
)


def read_rows(path: Path) -> list[dict[str, Any]]:
    """Read completed JSONL rows, treating an absent suite as pending."""
    return (
        [json.loads(line) for line in path.read_text().splitlines()]
        if path.exists()
        else []
    )


def write_json(path: Path, data: Any) -> None:
    """Write deterministic readable JSON."""
    path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n")


def category(stack: list[str]) -> str:
    """Attribute exclusive profiler ticks to a search activity by call ancestry."""
    if any(name.startswith("ruleExactKey") for name in stack):
        return "cache_key"
    if any(name.startswith("ruleKey") for name in stack):
        return "state_key"
    if any(
        name.startswith(("ruleScore", "ruleProfile", "vacancyValue")) for name in stack
    ):
        return "score_and_profile"
    if any(name.startswith("ruleJoins") for name in stack):
        return "closure_join"
    if any(
        name.startswith(("legalTransitions", "plannedTransitions")) for name in stack
    ):
        return "legal_transitions"
    if any(name.startswith("closeRuns") for name in stack):
        return "closure_other"
    if any(name.startswith("searchBeamWith.offer") for name in stack):
        return "duplicate_and_offer"
    return "other"


def parse_profile(path: Path) -> dict[str, Any]:
    """Parse the full cost-centre tree, avoiding double-counted inherited costs."""
    text = path.read_text()
    seconds = float(re.search(r"total time\s*=\s*([\d.]+)", text).group(1))
    allocation = int(
        re.search(r"total alloc\s*=\s*([\d,]+)", text).group(1).replace(",", "")
    )
    tree = False
    stack: list[tuple[int, str]] = []
    centres: dict[tuple[str, str, str], list[float]] = defaultdict(lambda: [0.0, 0.0])
    categories: dict[str, list[float]] = defaultdict(lambda: [0.0, 0.0])
    pattern = re.compile(
        r"^(\s*)(\S+)\s+(\S+)\s+(\S+)\s+\d+\s+\d+\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)\s*$"
    )
    for line in text.splitlines():
        if line.startswith("COST CENTRE") and "entries" in line:
            tree = True
            continue
        if not tree or (match := pattern.match(line)) is None:
            continue
        indent, centre, module, source, own_time, own_alloc, _, _ = match.groups()
        depth = len(indent)
        while stack and stack[-1][0] >= depth:
            stack.pop()
        stack.append((depth, centre))
        t, a = float(own_time), float(own_alloc)
        centres[(centre, module, source)][0] += t
        centres[(centre, module, source)][1] += a
        bucket = categories[category([name for _, name in stack])]
        bucket[0] += t
        bucket[1] += a
    assert centres, path
    heap_samples: list[dict[str, int]] = []
    sample: dict[str, int] = {}
    for line in path.with_suffix(".hp").read_text().splitlines():
        if line.startswith("BEGIN_SAMPLE"):
            sample = {}
        elif line.startswith("END_SAMPLE"):
            heap_samples.append(sample)
        elif "\t" in line:
            name, value = line.rsplit("\t", 1)
            if value.isdigit():
                sample[name] = int(value)
    peak = max(heap_samples, key=lambda s: sum(s.values()), default={})
    return {
        "profile_seconds": seconds,
        "profile_allocated_bytes": allocation,
        "categories": {
            k: {"cpu_percent": round(v[0], 2), "allocation_percent": round(v[1], 2)}
            for k, v in categories.items()
        },
        "cost_centres": [
            {
                "name": k[0],
                "module": k[1],
                "source": k[2],
                "cpu_percent": round(v[0], 2),
                "allocation_percent": round(v[1], 2),
            }
            for k, v in sorted(centres.items(), key=lambda item: -item[1][0])
            if any(v)
        ],
        "rounded_tree_cpu_sum": round(sum(v[0] for v in categories.values()), 2),
        "heap_samples": len(heap_samples),
        "sampled_peak_live_bytes": sum(peak.values()),
        "heap_types_at_peak": dict(
            sorted(peak.items(), key=lambda item: -item[1])[:12]
        ),
    }


def profiles() -> None:
    """Compare profiled traces against their native counterparts."""
    native = {
        (r["variant"], r["game"], r["seed"]): r
        for r in read_rows(STUDY / "main/results.jsonl")
    }
    output = []
    profile_rows = [
        (suite, row)
        for suite in ["profiles", "profiles-key", "profiles-failure"]
        for row in read_rows(STUDY / suite / "results.jsonl")
    ]
    for suite, row in profile_rows:
        path = STUDY / suite / row["log_directory"] / "beam-bench.prof"
        if row["returncode"] or not path.exists():
            output.append(
                {
                    "variant": row["variant"],
                    "game": row["game"],
                    "index": row["index"],
                    "error": row["status"],
                }
            )
            continue
        original = native.get((row["variant"], row["game"], row["seed"]))
        output.append(
            {
                "variant": row["variant"],
                "game": row["game"],
                "index": row["index"],
                "status": row["status"],
                "trace_mismatches": [
                    k for k in TRACE_FIELDS if row.get(k) != original.get(k)
                ]
                if original
                else None,
                "profile": str(path.relative_to(STUDY)),
                **parse_profile(path),
            }
        )
    write_json(STUDY / "profile-analysis.json", output)


def equivalence() -> None:
    """Verify instrumented baseline against all prior recorded RankedBeam traces."""
    reference = {
        (r["game"], r["seed"]): r
        for r in read_rows(
            ROOT / "benchmarks/2026-11-23-four-stages/03-shortest/results.jsonl"
        )
    }
    results = []
    for row in read_rows(STUDY / "main/results.jsonl"):
        if row["variant"] != "baseline":
            continue
        old = reference[(row["game"], row["seed"])]
        fields = [k for k in TRACE_FIELDS if k != "closure_alternatives"]
        results.append(
            {
                "game": row["game"],
                "index": row["index"],
                "mismatches": [k for k in fields if row.get(k) != old.get(k)],
            }
        )
    write_json(STUDY / "baseline-equivalence.json", results)


def repeated_timings() -> None:
    """Bootstrap case-level speed ratios; repetitions are not independent deals."""
    rows = read_rows(STUDY / "timing/results.jsonl")
    base = {
        (r["game"], r["seed"], r["repeat"]): r
        for r in rows
        if r["variant"] == "baseline"
    }
    by_variant: dict[str, dict[tuple[str, int], list[float]]] = defaultdict(
        lambda: defaultdict(list)
    )
    for row in rows:
        old = base.get((row["game"], row["seed"], row["repeat"]))
        if old is not None:
            by_variant[row["variant"]][(row["game"], row["seed"])].append(
                old["search_seconds"] / row["search_seconds"]
            )
    output = []
    rng = random.Random(2026112307)
    for variant, cases in by_variant.items():
        logs = [math.log(statistics.median(ratios)) for ratios in cases.values()]
        boot = sorted(
            math.exp(statistics.mean(rng.choices(logs, k=len(logs))))
            for _ in range(10000)
        )
        output.append(
            {
                "variant": variant,
                "cases": len(cases),
                "repetitions_per_case": sorted({len(v) for v in cases.values()}),
                "geomean_case_median_speedup": math.exp(statistics.mean(logs)),
                "case_bootstrap_95_percent_interval": [boot[250], boot[9749]],
                "per_case": [
                    {"game": g, "seed": seed, "median_speedup": statistics.median(v)}
                    for (g, seed), v in cases.items()
                ],
            }
        )
    write_json(STUDY / "timing-analysis.json", output)


def main() -> None:
    """Produce analyses that remain inspectable while long suites are running."""
    profiles()
    equivalence()
    repeated_timings()


if __name__ == "__main__":
    main()
