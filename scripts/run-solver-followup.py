#!/usr/bin/env python3
"""Run serial paired experiments against the frozen current solver."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import platform
import random
import runpy
import subprocess
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
STUDY = ROOT / "benchmarks/2026-11-23-followup-study"
GAMES = ["klondike", "spider", "freecell", "golf", "yukon", "grandfathers-clock"]


def write(path: Path, value: object) -> None:
    path.write_text(json.dumps(value, indent=2, ensure_ascii=False) + "\n")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--suite", required=True)
    parser.add_argument("--variants", nargs="+", required=True)
    parser.add_argument("--seeds", type=Path, default=ROOT / "benchmarks/2026-11-23/seeds.json")
    parser.add_argument("--count", type=int, default=10)
    parser.add_argument("--cases", nargs="+")
    parser.add_argument("--diagnostics", action="store_true")
    parser.add_argument("--repeat", type=int, default=1)
    parser.add_argument("--work", type=int, default=500000)
    parser.add_argument("--timeout", type=float, default=30)
    parser.add_argument("--profile", action="store_true")
    parser.add_argument("--ordinary", action="store_true")
    args = parser.parse_args()
    seeds = json.loads(args.seeds.read_text())
    cases = [(game, i) for game in GAMES for i in range(args.count)]
    if args.diagnostics:
        cases = sorted(set(cases + [("klondike", 4), ("klondike", 11), ("spider", 12),
            ("spider", 13), ("freecell", 22), ("freecell", 27)]))
    if args.cases:
        cases = [(item.split(":")[0], int(item.split(":")[1])) for item in args.cases]
    output = STUDY / args.suite
    output.mkdir(parents=True, exist_ok=True)
    name = "ordinary-bench" if args.ordinary else "beam-bench"
    mode = "profile" if args.profile else "native"
    binaries = {v: ROOT / "build/followup-study" / v / mode / name for v in args.variants}
    metadata = {
        "variants": args.variants, "cases": cases, "seeds": seeds, "repeat": args.repeat,
        "work": args.work, "width": 256 if args.ordinary else 64,
        "capacity_or_depth": 4096 if args.ordinary else 500,
        "timeout": args.timeout, "ordinary": args.ordinary, "profile": args.profile,
        "cpu": min(os.sched_getaffinity(0)), "heap_mib": 512, "nursery_mib": 4,
        "stack_mib": 64, "platform": platform.platform(),
        "ghc": subprocess.check_output(["ghc", "--numeric-version"], text=True).strip(),
        "cpu_model": next(line.split(":", 1)[1].strip() for line in Path("/proc/cpuinfo").read_text().splitlines()
            if line.startswith("model name")),
        "order_seed": 2026112317,
        "binaries": {v: {"path": str(p), "sha256": hashlib.sha256(p.read_bytes()).hexdigest(),
            "source_manifest": json.loads((STUDY / "sources" / v / "manifest.json").read_text())}
            for v, p in binaries.items()},
    }
    # JSON round trip normalizes the tuple cases for comparison on resume.
    metadata = json.loads(json.dumps(metadata))
    path = output / "metadata.json"
    if path.exists():
        if json.loads(path.read_text()) != metadata:
            raise SystemExit("Refusing to resume changed suite metadata")
    else:
        write(path, metadata)
    for variant in args.variants:
        (STUDY / "sources" / variant / "SEALED").write_text("Measured source: do not edit.\n")
    rows_path = output / "results.jsonl"
    rows = [json.loads(line) for line in rows_path.read_text().splitlines()] if rows_path.exists() else []
    done = {(r["variant"], r["game"], r["index"], r["repeat"]) for r in rows}
    blocks = [(game, index, rep) for game, index in cases for rep in range(args.repeat)]
    rng = random.Random(metadata["order_seed"])
    rng.shuffle(blocks)
    launch = runpy.run_path(str(ROOT / "scripts/benchmark-strategies.py"))["launch"]
    total = len(blocks) * len(args.variants)
    with rows_path.open("a") as results:
        for game, index, rep in blocks:
            variants = list(args.variants)
            rng.shuffle(variants)
            for variant in variants:
                if (variant, game, index, rep) in done:
                    continue
                row = launch({"binary": str(binaries[variant]), "game": game,
                    "algorithm": "current" if args.ordinary else "beam", "seed": seeds[index],
                    "index": index, "budget": args.work, "width": metadata["width"],
                    "capacity": metadata["capacity_or_depth"], "timeout": args.timeout,
                    "cpu": metadata["cpu"], "output": str(output),
                    "directory": str(output / "runs" / f"{game}-{index:02}-{variant}-{rep}"),
                    "profile": args.profile})
                row.update(variant=variant, repeat=rep)
                rows.append(row)
                results.write(json.dumps(row) + "\n")
                results.flush()
                done.add((variant, game, index, rep))
                print(f"{args.suite} {len(done)}/{total} {game}[{index}] {variant} {row['status']} {row['process_seconds']:.3f}s", flush=True)
                if row["status"] == "Error":
                    raise SystemExit(f"Trial error: inspect {row['log_directory']}")
    write(output / "completed.json", {"trials": total,
        "finished_utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())})
    print("COMPLETE", args.suite, total, flush=True)


if __name__ == "__main__":
    main()
