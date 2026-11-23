#!/usr/bin/env python3
"""Run paired independent beam experiments, retaining raw trials and profiles."""

from __future__ import annotations

import argparse
import csv
import hashlib
import json
import os
import platform
import random
import runpy
import statistics
import subprocess
import time
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
STUDY = ROOT / "benchmarks/2026-11-23-next-study"
GAMES = ("klondike", "spider", "freecell")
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


def write_json(path: Path, data: Any) -> None:
    """Save readable analysis without losing Unicode labels."""
    path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n")


def summarize(output: Path) -> None:
    """Summarize complete pairs; show regressions and exact trace equivalence."""
    rows = [
        json.loads(line) for line in (output / "results.jsonl").read_text().splitlines()
    ]
    timed = not json.loads((output / "metadata.json").read_text())["profile"]
    summary = []
    pairs = []
    for variant in sorted({r["variant"] for r in rows}):
        for game in (*sorted({r["game"] for r in rows}), "all"):
            group = [
                r
                for r in rows
                if r["variant"] == variant and (game == "all" or r["game"] == game)
            ]
            if not group:
                continue
            baseline = {
                (r["game"], r["seed"], r["repeat"]): r
                for r in rows
                if r["variant"] == "baseline"
            }
            matched = [
                (baseline[(r["game"], r["seed"], r["repeat"])], r)
                for r in group
                if (r["game"], r["seed"], r["repeat"]) in baseline
            ]
            common = [
                (a, b) for a, b in matched if a["status"] == b["status"] == "Victory"
            ]
            solved = [r for r in group if r["status"] == "Victory"]
            summary.append(
                {
                    "variant": variant,
                    "game": game,
                    "trials": len(group),
                    "solved": len(solved),
                    "statuses": {
                        s: sum(r["status"] == s for r in group)
                        for s in sorted({r["status"] for r in group})
                    },
                    "total_seconds": sum(r["process_seconds"] for r in group),
                    "common_solved": len(common),
                    "common_speedup": sum(a["search_seconds"] for a, _ in common)
                    / sum(b["search_seconds"] for _, b in common)
                    if common and timed
                    else None,
                    "common_action_ratio": sum(b["actions"] for _, b in common)
                    / sum(a["actions"] for a, _ in common)
                    if common
                    else None,
                    "new_wins": sum(
                        a["status"] != "Victory" and b["status"] == "Victory"
                        for a, b in matched
                    ),
                    "lost_wins": sum(
                        a["status"] == "Victory" and b["status"] != "Victory"
                        for a, b in matched
                    ),
                    "trace_mismatches": sum(
                        any(a.get(k) != b.get(k) for k in TRACE_FIELDS)
                        for a, b in matched
                    ),
                    "max_rss_mib": max(r["peak_rss_kib"] / 1024 for r in group),
                    "allocated_gib": sum(r.get("allocated_bytes", 0) for r in group)
                    / 2**30,
                    "gc_seconds": sum(r.get("gc_seconds", 0) for r in group),
                    "median_actions": statistics.median(r["actions"] for r in solved)
                    if solved
                    else None,
                    "cache_hits": sum(r.get("cache_hits", 0) for r in group),
                    "avoided_closure_scans": sum(
                        r.get("avoided_closure_scans", 0) for r in group
                    ),
                    "scheduled_recoveries": sum(
                        r.get("scheduled_recoveries", 0) for r in group
                    ),
                    "recoveries": sum(r.get("recoveries", 0) for r in group),
                }
            )
            if game == "all":
                pairs.extend(
                    {
                        "variant": variant,
                        "game": b["game"],
                        "seed": b["seed"],
                        "index": b["index"],
                        "repeat": b["repeat"],
                        "baseline_status": a["status"],
                        "status": b["status"],
                        "mismatches": [k for k in TRACE_FIELDS if a.get(k) != b.get(k)],
                        "baseline_seconds": a["process_seconds"],
                        "seconds": b["process_seconds"],
                    }
                    for a, b in matched
                )
    write_json(output / "summary.json", summary)
    write_json(output / "paired.json", pairs)
    if summary:
        with (output / "summary.csv").open("w") as handle:
            writer = csv.DictWriter(handle, fieldnames=list(summary[0]))
            writer.writeheader()
            writer.writerows(summary)
    fields = sorted({key for row in rows for key in row} - {"solution"})
    with (output / "results.csv").open("w") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(rows)
    for row in summary:
        if row["game"] == "all":
            print(json.dumps(row), flush=True)


def main() -> None:
    """Run one serial, pinned suite and permit resuming unchanged jobs."""
    prepare = runpy.run_path(str(ROOT / "scripts/prepare-beam-next-study.py"))
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--suite", required=True)
    parser.add_argument(
        "--variants",
        nargs="+",
        choices=prepare["VARIANTS"],
        default=prepare["DEFAULT_VARIANTS"],
    )
    parser.add_argument(
        "--seeds", type=Path, default=ROOT / "benchmarks/2026-11-23/seeds.json"
    )
    parser.add_argument("--games", nargs="+", default=list(GAMES))
    parser.add_argument("--indices", nargs="+", type=int)
    parser.add_argument(
        "--cases",
        nargs="+",
        help="Explicit GAME:INDEX pairs instead of a Cartesian product",
    )
    parser.add_argument("--repeat", type=int, default=1)
    parser.add_argument("--work", type=int, default=500000)
    parser.add_argument("--timeout", type=float, default=30)
    parser.add_argument("--profile", action="store_true")
    parser.add_argument("--summarize", action="store_true")
    args = parser.parse_args()
    output = STUDY / args.suite
    output.mkdir(parents=True, exist_ok=True)
    if args.summarize:
        summarize(output)
        return
    seeds = json.loads(args.seeds.read_text())
    indices = args.indices if args.indices is not None else list(range(len(seeds)))
    binary_paths = {
        v: ROOT
        / "build/next-study"
        / v
        / ("profile" if args.profile else "native")
        / "beam-bench"
        for v in args.variants
    }
    metadata = {
        "variants": args.variants,
        "seeds": seeds,
        "indices": indices,
        "games": args.games,
        "repeat": args.repeat,
        "work": args.work,
        "width": 64,
        "depth": 500,
        "timeout": args.timeout,
        "cases": args.cases,
        "profile": args.profile,
        "cpu": min(os.sched_getaffinity(0)),
        "heap_mib": 512,
        "nursery_mib": 4,
        "stack_mib": 64,
        "platform": platform.platform(),
        "ghc": subprocess.check_output(["ghc", "--numeric-version"], text=True).strip(),
        "binaries": {
            v: {"path": str(p), "sha256": hashlib.sha256(p.read_bytes()).hexdigest()}
            for v, p in binary_paths.items()
        },
        "source_manifest_sha256": hashlib.sha256(
            (STUDY / "experiment-manifest.json").read_bytes()
        ).hexdigest(),
        "order": "shuffled game/seed/repeat blocks; shuffled variants inside each block; serial pinned processes",
    }
    metadata_path = output / "metadata.json"
    if any("KEY_PLAN" in prepare["VARIANTS"][variant] for variant in args.variants):
        metadata["key_source_manifest_sha256"] = hashlib.sha256(
            (STUDY / "key-plan-manifest.json").read_bytes()
        ).hexdigest()
    if metadata_path.exists():
        if json.loads(metadata_path.read_text()) != metadata:
            raise SystemExit("Cannot resume changed suite metadata")
    else:
        write_json(metadata_path, metadata)
    results_path = output / "results.jsonl"
    completed = (
        {
            (r["variant"], r["game"], r["index"], r["repeat"])
            for r in map(json.loads, results_path.read_text().splitlines())
        }
        if results_path.exists()
        else set()
    )
    cases = (
        [(g, i) for g in args.games for i in indices]
        if args.cases is None
        else [(entry.split(":")[0], int(entry.split(":")[1])) for entry in args.cases]
    )
    blocks = [(g, i, rep) for g, i in cases for rep in range(args.repeat)]
    rng = random.Random(2026112305)
    rng.shuffle(blocks)
    launch = runpy.run_path(str(ROOT / "scripts/benchmark-strategies.py"))["launch"]
    total = len(blocks) * len(args.variants)
    done = len(completed)
    with results_path.open("a") as results:
        for game, index, repeat in blocks:
            variants = list(args.variants)
            rng.shuffle(variants)
            for variant in variants:
                if (variant, game, index, repeat) in completed:
                    continue
                job = {
                    "binary": str(binary_paths[variant]),
                    "game": game,
                    "algorithm": "beam",
                    "seed": seeds[index],
                    "index": index,
                    "budget": args.work,
                    "width": 64,
                    "capacity": 500,
                    "timeout": args.timeout,
                    "cpu": metadata["cpu"],
                    "output": str(output),
                    "directory": str(
                        output / "runs" / f"{game}-{index:02}-{variant}-{repeat}"
                    ),
                    "profile": args.profile,
                }
                row = launch(job)
                row.update(variant=variant, repeat=repeat)
                if args.profile:
                    row["binary_sha256"] = metadata["binaries"][variant]["sha256"]
                results.write(json.dumps(row) + "\n")
                results.flush()
                done += 1
                print(
                    f"{args.suite} {done}/{total} {game}[{index}] {variant} {row['status']} {row['process_seconds']:.3f}s",
                    flush=True,
                )
                if row["status"] == "Error":
                    raise SystemExit(f"Trial error: {job['directory']}")
    summarize(output)
    write_json(
        output / "completed.json",
        {
            "trials": total,
            "finished_utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        },
    )


if __name__ == "__main__":
    main()
