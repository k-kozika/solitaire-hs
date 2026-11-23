#!/usr/bin/env python3
"""Freeze one cumulative solver stage and benchmark all paired game deals."""

from __future__ import annotations

import argparse
import csv
import hashlib
import json
import os
import platform
import random
import runpy
import shutil
import statistics
import subprocess
import time
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
GAMES = ("klondike", "spider", "freecell")


def summarize(output: Path) -> None:
    """Export per-game and pooled measurements, preserving incomplete trials."""
    rows = [json.loads(line) for line in (output / "results.jsonl").read_text().splitlines()]
    metadata = json.loads((output / "metadata.json").read_text())
    seeds = metadata["seeds"]
    assert len(rows) == len(seeds) * len(GAMES)
    assert len({(r["game"], r["seed"]) for r in rows}) == len(rows)
    summaries: list[dict[str, Any]] = []
    for game in (*GAMES, "all"):
        group = [r for r in rows if game == "all" or r["game"] == game]
        solved = [r for r in group if r["status"] == "Victory"]
        for row in solved:
            assert row["solution"].count("Move ") + row["solution"].count("Draw") == row["actions"]
        summaries.append(
            {
                "stage": metadata["stage"],
                "game": game,
                "trials": len(group),
                "solved": len(solved),
                "statuses": {s: sum(r["status"] == s for r in group) for s in sorted({r["status"] for r in group})},
                "total_seconds": sum(r["process_seconds"] for r in group),
                "solved_median_seconds": statistics.median(r["process_seconds"] for r in solved) if solved else None,
                "solved_mean_seconds": statistics.mean(r["process_seconds"] for r in solved) if solved else None,
                "median_actions": statistics.median(r["actions"] for r in solved) if solved else None,
                "mean_peak_rss_mib": statistics.mean(r["peak_rss_kib"] / 1024 for r in group),
                "max_peak_rss_mib": max(r["peak_rss_kib"] / 1024 for r in group),
                "allocated_gib": sum(r["allocated_bytes"] for r in group) / 2**30
                if all("allocated_bytes" in r for r in group)
                else None,
                "gc_seconds": sum(r["gc_seconds"] for r in group) if all("gc_seconds" in r for r in group) else None,
                "recoveries": sum(r.get("recoveries", 0) for r in group),
                "shorter_replacements": sum(r.get("shorter_replacements", 0) for r in group),
                "closure_alternatives": sum(r.get("closure_alternatives", 0) for r in group),
            }
        )
    (output / "summary.json").write_text(json.dumps(summaries, indent=2) + "\n")
    with (output / "summary.csv").open("w") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(summaries[0]))
        writer.writeheader()
        writer.writerows(summaries)
    fields = sorted({key for row in rows for key in row} - {"solution"})
    with (output / "results.csv").open("w") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(sorted(rows, key=lambda r: (GAMES.index(r["game"]), r["index"])))
    print(json.dumps(summaries, indent=2), flush=True)


def main() -> None:
    """Run immutable stages in reproducibly shuffled serial order on one CPU."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--stage", required=True)
    parser.add_argument("--binary", type=Path)
    parser.add_argument("--algorithm", choices=("beam", "beam-quality", "beam-ranked", "beam-diverse"), default="beam")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--seeds", type=Path, default=ROOT / "benchmarks/2026-11-23/seeds.json")
    parser.add_argument("--summarize", action="store_true")
    args = parser.parse_args()
    output = args.output.resolve()
    if args.summarize:
        summarize(output)
        return
    if args.binary is None:
        parser.error("--binary is required to run")
    output.mkdir(parents=True, exist_ok=True)
    if (output / "results.jsonl").exists():
        raise SystemExit("Use a new directory; recorded stages are not overwritten")
    binary_dir = ROOT / "build/beam-stages" / args.stage
    binary_dir.mkdir(parents=True, exist_ok=True)
    binary = binary_dir / "solitaire-beam-bench"
    shutil.copy2(args.binary, binary)
    sources = [
        *ROOT.glob("src/**/*.hs"),
        *ROOT.glob("internal/**/*.hs"),
        ROOT / "app/BeamBenchmark.hs",
        ROOT / "solitire-hs.cabal",
    ]
    hashes = {}
    for source in sources:
        relative = source.relative_to(ROOT)
        hashes[str(relative)] = hashlib.sha256(source.read_bytes()).hexdigest()
        destination = output / "source" / relative
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, destination)
    seeds = json.loads(args.seeds.read_text())
    assert len(seeds) == len(set(seeds)) == 30
    metadata = {
        "stage": args.stage,
        "algorithm": args.algorithm,
        "seeds": seeds,
        "source_sha256": hashes,
        "binary": str(binary),
        "binary_sha256": hashlib.sha256(binary.read_bytes()).hexdigest(),
        "timestamp_utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "platform": platform.platform(),
        "ghc": subprocess.check_output(["ghc", "--numeric-version"], text=True).strip(),
        "optimization": "-O2",
        "cpu": min(os.sched_getaffinity(0)),
        "work": 500000,
        "width": 64,
        "depth": 500,
        "timeout_seconds": 30,
        "heap_mib": 512,
        "nursery_mib": 4,
        "stack_mib": 64,
        "order": "serial; identical shuffled game/seed order for every stage",
        "repetitions": 1,
    }
    (output / "metadata.json").write_text(json.dumps(metadata, indent=2) + "\n")
    jobs = []
    for game in GAMES:
        for index, seed in enumerate(seeds):
            jobs.append(
                {
                    "binary": str(binary),
                    "game": game,
                    "algorithm": args.algorithm,
                    "seed": seed,
                    "index": index,
                    "budget": 500000,
                    "width": 64,
                    "capacity": 500,
                    "timeout": 30,
                    "cpu": metadata["cpu"],
                    "output": str(output),
                    "directory": str(output / "runs" / f"{game}-{index:02}"),
                }
            )
    random.Random(20261123).shuffle(jobs)
    helpers = runpy.run_path(str(ROOT / "scripts/benchmark-strategies.py"))
    with (output / "results.jsonl").open("w") as results:
        for number, job in enumerate(jobs, 1):
            row = helpers["launch"](job)
            row["stage"] = args.stage
            assert row.get("expansions", 0) <= 500000
            results.write(json.dumps(row) + "\n")
            results.flush()
            print(
                f"{args.stage} {number}/90 {row['game']}[{row['index']}] {row['status']} "
                f"actions={row['actions']} {row['process_seconds']:.3f}s",
                flush=True,
            )
            if row["status"] == "Error":
                raise SystemExit(f"Trial error: {job['directory']}")
    summarize(output)


if __name__ == "__main__":
    main()
