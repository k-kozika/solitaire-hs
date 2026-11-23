#!/usr/bin/env python3
"""Measure rule-driven beam search for a selected game definition."""

from __future__ import annotations

import argparse
import csv
import hashlib
import json
import os
import random
import runpy
import statistics
import time
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]


def main() -> None:
    """Run serial pinned trials and optionally profile a representative solution."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", required=True, type=Path)
    parser.add_argument("--game", required=True)
    parser.add_argument("--algorithm", choices=("beam", "beam-quality", "beam-ranked", "beam-diverse"), default="beam")
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--seeds", type=Path, default=ROOT / "benchmarks/2026-11-23/seeds.json")
    parser.add_argument("--work", type=int, default=500000)
    parser.add_argument("--width", type=int, default=64)
    parser.add_argument("--depth", type=int, default=500)
    parser.add_argument("--timeout", type=float, default=30)
    parser.add_argument("--profile-binary", type=Path)
    args = parser.parse_args()
    if args.work < 0 or args.width <= 0 or args.depth <= 0 or args.timeout <= 0:
        parser.error("Invalid work/width/depth/timeout")
    helpers = runpy.run_path(str(ROOT / "scripts/benchmark-strategies.py"))
    launch, write_json = helpers["launch"], helpers["write_json"]
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    seeds = json.loads(args.seeds.read_text())
    metadata_path = output / "metadata.json"
    results_path = output / "results.jsonl"
    if results_path.exists():
        if not args.profile_binary:
            raise SystemExit("Results exist; choose a new directory or pass --profile-binary to add a profile")
        metadata = json.loads(metadata_path.read_text())
        rows = [json.loads(line) for line in results_path.read_text().splitlines()]
    else:
        metadata = {
            "game": args.game,
            "algorithm": args.algorithm,
            "timestamp_utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
            "seeds": seeds,
            "work_limit": args.work,
            "beam_width_per_stock_phase": args.width,
            "depth_limit": args.depth,
            "timeout_seconds": args.timeout,
            "heap_limit_mib": 512,
            "cpu": min(os.sched_getaffinity(0)),
            "binary": str(args.binary.resolve()),
            "binary_sha256": hashlib.sha256(args.binary.read_bytes()).hexdigest(),
            "weights": {"collected": 1000, "hidden": -80, "vacant": 250, "run_adjacency": 80, "building_adjacency": 3},
            "tie_break_hash_seed": 2,
            "work_unit": "one full legalTransitions enumeration or one greedy closure scan",
            "source_sha256": {
                str(p.relative_to(ROOT)): hashlib.sha256(p.read_bytes()).hexdigest()
                for p in [*ROOT.glob("src/**/*.hs"), *ROOT.glob("internal/**/*.hs"), ROOT / "app/BeamBenchmark.hs"]
            },
        }
        write_json(metadata_path, metadata)
        jobs = []
        for index, seed in enumerate(seeds):
            jobs.append(
                {
                    "binary": metadata["binary"],
                    "game": args.game,
                    "algorithm": args.algorithm,
                    "seed": seed,
                    "index": index,
                    "budget": args.work,
                    "width": args.width,
                    "capacity": args.depth,
                    "timeout": args.timeout,
                    "cpu": metadata["cpu"],
                    "output": str(output),
                    "directory": str(output / "runs" / f"{index:02}"),
                }
            )
        random.Random(20261123).shuffle(jobs)
        rows = []
        with results_path.open("w") as results:
            for number, job in enumerate(jobs, 1):
                row = launch(job)
                rows.append(row)
                results.write(json.dumps(row) + "\n")
                results.flush()
                print(
                    f"{number}/{len(jobs)} seed[{row['index']}] {row['status']} "
                    f"actions={row['actions']} {row['process_seconds']:.3f}s",
                    flush=True,
                )
                if row["status"] == "Error":
                    raise SystemExit(f"Trial failed: {job['directory']}")
    if metadata["game"] != args.game:
        raise SystemExit("Existing results belong to another game")
    if metadata.get("algorithm", "beam") != args.algorithm:
        raise SystemExit("Existing results use a different beam policy")
    if len(rows) != len(seeds) or len({r["seed"] for r in rows}) != len(seeds):
        raise SystemExit("Incomplete or duplicated trials")
    fields = sorted({key for row in rows for key in row} - {"solution"})
    with (output / "results.csv").open("w") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(sorted(rows, key=lambda r: r["index"]))
    solved = [r for r in rows if r["status"] == "Victory"]
    summary: dict[str, Any] = {
        "trials": len(rows),
        "solved": len(solved),
        "statuses": {s: sum(r["status"] == s for r in rows) for s in sorted({r["status"] for r in rows})},
        "total_process_seconds": sum(r["process_seconds"] for r in rows),
        "mean_peak_rss_mib": statistics.mean(r["peak_rss_kib"] / 1024 for r in rows),
        "max_peak_rss_mib": max(r["peak_rss_kib"] / 1024 for r in rows),
        "median_actions": statistics.median(r["actions"] for r in solved) if solved else None,
        "min_actions": min((r["actions"] for r in solved), default=None),
        "max_actions": max((r["actions"] for r in solved), default=None),
    }
    write_json(output / "summary.json", summary)
    if args.profile_binary:
        candidates = sorted(solved or rows, key=lambda r: r["process_seconds"])
        chosen = candidates[len(candidates) // 2]
        binary = args.profile_binary.resolve()
        job = {
            "binary": str(binary),
            "game": args.game,
            "algorithm": args.algorithm,
            "seed": chosen["seed"],
            "index": chosen["index"],
            "budget": metadata["work_limit"],
            "width": metadata["beam_width_per_stock_phase"],
            "capacity": metadata["depth_limit"],
            "timeout": 120,
            "cpu": metadata["cpu"],
            "output": str(output),
            "directory": str(output / "profile"),
            "profile": True,
        }
        profiled = launch(job)
        profiled["binary_sha256"] = hashlib.sha256(binary.read_bytes()).hexdigest()
        profiled["matches_unprofiled"] = all(
            profiled.get(k) == chosen.get(k) for k in ("status", "actions", "expansions", "solution")
        )
        write_json(output / "profile.json", profiled)
        if profiled["returncode"] or not profiled["matches_unprofiled"]:
            raise SystemExit("Profile failed or did not match the original solution")
    print(json.dumps(summary, indent=2), flush=True)


if __name__ == "__main__":
    main()
