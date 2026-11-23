#!/usr/bin/env python3
"""Replay the recorded 270 game/deal pairs through the applied solver build."""

from __future__ import annotations

import argparse
import difflib
import hashlib
import json
import os
import random
import runpy
import subprocess
import time
from pathlib import Path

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


def digest(path: Path) -> str:
    """Identify an immutable reference or the source used for this run."""
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main() -> None:
    """Check exact traces, retaining timings and RTS logs for every trial."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", required=True, type=Path)
    parser.add_argument(
        "--output", type=Path, default=ROOT / "benchmarks/2026-11-23-speed-applied"
    )
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    if (output / "results.jsonl").exists():
        raise SystemExit(
            "Use a new output directory; recorded runs are not overwritten"
        )
    binary = args.binary.resolve()
    references = {name: STUDY / name / "results.jsonl" for name in ["main", "holdout"]}
    cases = [
        (name, row)
        for name, path in references.items()
        for row in map(json.loads, path.read_text().splitlines())
        if row["variant"] == "baseline"
    ]
    assert len(cases) == len({(row["game"], row["seed"]) for _, row in cases}) == 270
    random.Random(20261124).shuffle(cases)
    original = json.loads((STUDY / "baseline-manifest.json").read_text())
    source_hashes = {name: digest(ROOT / name) for name in original}
    patch = "".join(
        "".join(
            difflib.unified_diff(
                (STUDY / "baseline" / name).read_text().splitlines(True),
                (ROOT / name).read_text().splitlines(True),
                fromfile="a/" + name,
                tofile="b/" + name,
            )
        )
        for name in original
    )
    (output / "implementation.patch").write_text(patch)
    metadata = {
        "binary": str(binary),
        "binary_sha256": digest(binary),
        "source_sha256": source_hashes,
        "reference_sha256": {name: digest(path) for name, path in references.items()},
        "trace_fields": TRACE_FIELDS,
        "work": 500000,
        "algorithm": "beam-ranked",
        "width": 64,
        "depth": 500,
        "cpu": min(os.sched_getaffinity(0)),
        "timeout_seconds": 30,
        "heap_mib": 512,
        "ghc": subprocess.check_output(["ghc", "--numeric-version"], text=True).strip(),
        "started_utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
    }
    (output / "metadata.json").write_text(json.dumps(metadata, indent=2) + "\n")
    launch = runpy.run_path(str(ROOT / "scripts/benchmark-strategies.py"))["launch"]
    rows = []
    with (output / "results.jsonl").open("w") as handle:
        for number, (reference, old) in enumerate(cases, 1):
            job = {
                "binary": str(binary),
                "game": old["game"],
                "algorithm": "beam-ranked",
                "seed": old["seed"],
                "index": old["index"],
                "budget": 500000,
                "width": 64,
                "capacity": 500,
                "timeout": 30,
                "cpu": metadata["cpu"],
                "output": str(output),
                "directory": str(
                    output / "runs" / f"{reference}-{old['game']}-{old['index']:02}"
                ),
            }
            row = launch(job)
            row.update(
                reference=reference,
                mismatches=[
                    field for field in TRACE_FIELDS if old.get(field) != row.get(field)
                ],
            )
            rows.append(row)
            handle.write(json.dumps(row) + "\n")
            handle.flush()
            print(
                f"{number}/270 {reference} {row['game']}[{row['index']}] {row['status']} mismatches={row['mismatches']}",
                flush=True,
            )
            if row["returncode"] or row["mismatches"]:
                raise SystemExit(f"Trace regression: {job['directory']}")
    summary = {
        "trials": len(rows),
        "matched": sum(not row["mismatches"] for row in rows),
        "solved_and_replayed": sum(row["status"] == "Victory" for row in rows),
        "process_seconds": sum(row["process_seconds"] for row in rows),
        "max_rss_mib": max(row["peak_rss_kib"] / 1024 for row in rows),
        "finished_utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
    }
    (output / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(json.dumps(summary, indent=2), flush=True)


if __name__ == "__main__":
    main()
