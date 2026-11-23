#!/usr/bin/env python3
"""Select the main-suite search finalist and run predeclared validation suites."""

from __future__ import annotations

import json
import runpy
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
STUDY = ROOT / "benchmarks/2026-11-23-next-study"
CASES = [
    "klondike:4",
    "klondike:11",
    "spider:12",
    "spider:13",
    "freecell:22",
    "freecell:27",
    "freecell:2",
    "klondike:17",
    "spider:8",
    "spider:3",
]
SEARCH_VARIANTS = [
    "recovery-schedule",
    "recovery-cap",
    "score-space",
    "diversity-only",
    "closure-only",
    "closure-reserve",
    "diverse",
]


def run(script: str, *arguments: str) -> None:
    """Run a checked step serially, preserving stdout in the orchestrator log."""
    subprocess.run(
        [sys.executable, str(ROOT / "scripts" / script), *arguments],
        cwd=ROOT,
        check=True,
    )


def main() -> None:
    """Wait for main measurements, then freeze selection before holdout execution."""
    while not (STUDY / "main/completed.json").exists():
        time.sleep(1)
    rows = json.loads((STUDY / "main/summary.json").read_text())
    candidates = [
        r for r in rows if r["game"] == "all" and r["variant"] in SEARCH_VARIANTS
    ]
    winner = min(
        candidates,
        key=lambda r: (-r["solved"], r["lost_wins"], r["total_seconds"], r["variant"]),
    )
    flags = runpy.run_path(str(ROOT / "scripts/prepare-beam-next-study.py"))[
        "VARIANTS"
    ][winner["variant"]]
    selection = {
        "rule": "Highest solved count among seven search changes on main 90; tie: fewer lost baseline wins, less total process time, name.",
        "selected": winner["variant"],
        "selected_main_summary": winner,
        "combined_flags": ["ROUTES", "KEY_PLAN", *flags],
        "holdout_variants": ["baseline", "routes-key", "final-search"],
        "holdout_games": [
            "klondike",
            "spider",
            "freecell",
            "golf",
            "yukon",
            "grandfathers-clock",
        ],
        "holdout_seed_file": "holdout-seeds.json",
        "holdout_seed_count": 30,
        "equal_time": {
            "seconds": 3,
            "work_ceiling": 5000000,
            "indices": list(range(10)),
            "games": ["klondike", "spider", "freecell"],
        },
    }
    path = STUDY / "selection.json"
    if path.exists():
        assert json.loads(path.read_text()) == selection
    else:
        path.write_text(json.dumps(selection, indent=2) + "\n")
    print("Selected", winner["variant"], flush=True)
    run("prepare-beam-next-study.py", "--variants", "final-search")
    run(
        "benchmark-beam-next-study.py",
        "--suite",
        "timing",
        "--variants",
        "baseline",
        "routes",
        "key-plan",
        "routes-key",
        "closure-priority",
        "closure-cache",
        "--repeat",
        "3",
        "--cases",
        *CASES,
    )
    run(
        "benchmark-beam-next-study.py",
        "--suite",
        "combination-check",
        "--variants",
        "final-search",
        "--cases",
        *CASES,
    )
    timing_summary = json.loads((STUDY / "timing/summary.json").read_text())
    assert all(r["trace_mismatches"] == 0 for r in timing_summary)
    trace_fields = runpy.run_path(str(ROOT / "scripts/analyze-beam-next-study.py"))[
        "TRACE_FIELDS"
    ]
    main_rows = [
        json.loads(line)
        for line in (STUDY / "main/results.jsonl").read_text().splitlines()
    ]
    reference = {
        (r["game"], r["seed"]): r
        for r in main_rows
        if r["variant"] == winner["variant"]
    }
    equivalence = []
    for line in (STUDY / "combination-check/results.jsonl").read_text().splitlines():
        row = json.loads(line)
        old = reference[(row["game"], row["seed"])]
        equivalence.append(
            {
                "game": row["game"],
                "index": row["index"],
                "mismatches": [
                    field for field in trace_fields if old.get(field) != row.get(field)
                ],
            }
        )
    (STUDY / "combination-equivalence.json").write_text(
        json.dumps(equivalence, indent=2) + "\n"
    )
    assert all(not row["mismatches"] for row in equivalence)
    run(
        "benchmark-beam-next-study.py",
        "--suite",
        "holdout",
        "--variants",
        "baseline",
        "routes-key",
        "final-search",
        "--seeds",
        str(STUDY / "holdout-seeds.json"),
        "--games",
        *selection["holdout_games"],
    )
    run(
        "benchmark-beam-next-study.py",
        "--suite",
        "equal-time",
        "--variants",
        "baseline",
        "routes-key",
        "final-search",
        "--seeds",
        str(STUDY / "holdout-seeds.json"),
        "--indices",
        *map(str, range(10)),
        "--timeout",
        "3",
        "--work",
        "5000000",
    )
    run("analyze-beam-next-study.py")
    run("audit-beam-next-study.py")
    subprocess.run(
        [
            "uv",
            "run",
            "--with",
            "matplotlib",
            "python",
            "scripts/plot-beam-next-study.py",
        ],
        cwd=ROOT,
        check=True,
    )
    print("All validation suites complete.", flush=True)


if __name__ == "__main__":
    main()
