#!/usr/bin/env python3
"""Verify the applied default and retained policies against frozen experiment traces."""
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
STUDY = ROOT / "benchmarks/2026-11-23-followup-study"
FIELDS = ("status", "actions", "solution", "expansions", "branch_expansions", "closure_scans",
    "closure_moves", "generated_transitions", "peak_frontier", "peak_visited", "best_progress",
    "recoveries", "recovered_nodes", "peak_reserve", "shorter_replacements", "closure_alternatives")


def read(path: Path) -> list[dict]:
    return [json.loads(line) for line in path.read_text().splitlines()]


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def save(path: Path, value: object) -> None:
    path.write_text(json.dumps(value, indent=2, ensure_ascii=False) + "\n")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--solve-binary", type=Path, required=True)
    parser.add_argument("--output", type=Path, default=ROOT / "benchmarks/2026-11-23-followup-applied")
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    references = {suite: STUDY / suite / "results.jsonl" for suite in ["main", "holdout"]}
    references["legacy-diverse"] = ROOT / "benchmarks/2026-11-23-next-study/main/results.jsonl"
    cases = []
    for suite in ["main", "holdout"]:
        rows = read(references[suite])
        quality = "diversity" if suite == "main" else "selected-search"
        for row in rows:
            if row["variant"] == quality:
                cases.append((suite, "beam", row))
            elif row["variant"] == "baseline":
                cases.append((suite, "beam-ranked", row))
    diagnostics = {("klondike", 4), ("klondike", 11), ("spider", 12), ("spider", 13), ("freecell", 22), ("freecell", 27)}
    cases += [("legacy-diverse", "beam-diverse", r) for r in read(references["legacy-diverse"])
        if r["variant"] == "diverse" and (r["game"], r["index"]) in diagnostics]
    assert len(cases) == 376
    random.Random(2026112321).shuffle(cases)
    binary = args.binary.resolve()
    solve_binary = args.solve_binary.resolve()
    paths = sorted([*ROOT.glob("src/**/*.hs"), *ROOT.glob("internal/**/*.hs"),
        *ROOT.glob("app/*.hs"), *ROOT.glob("test/*.hs"), ROOT / "solitire-hs.cabal"])
    metadata = {"binary": str(binary), "binary_sha256": digest(binary),
        "solve_binary": str(solve_binary), "solve_binary_sha256": digest(solve_binary),
        "sources": {str(p.relative_to(ROOT)): digest(p) for p in paths},
        "references": {name: digest(p) for name, p in references.items()},
        "work": 500000, "width_per_phase": 64, "depth": 500, "heap_mib": 512,
        "cpu": min(os.sched_getaffinity(0)), "trace_fields": FIELDS}
    metadata = json.loads(json.dumps(metadata))
    meta_path = output / "metadata.json"
    if meta_path.exists() and json.loads(meta_path.read_text()) != metadata:
        raise SystemExit("Refusing to resume changed sources, binaries or references")
    save(meta_path, metadata)
    patch = "".join("".join(difflib.unified_diff((STUDY / "baseline" / str(p.relative_to(ROOT))).read_text().splitlines(True),
        p.read_text().splitlines(True), fromfile="a/" + str(p.relative_to(ROOT)), tofile="b/" + str(p.relative_to(ROOT))))
        for p in paths if (STUDY / "baseline" / str(p.relative_to(ROOT))).exists())
    (output / "implementation.patch").write_text(patch)
    rows_path = output / "results.jsonl"
    rows = read(rows_path) if rows_path.exists() else []
    completed = {(r["reference"], r["algorithm"], r["game"], r["seed"]) for r in rows}
    launch = runpy.run_path(str(ROOT / "scripts/benchmark-strategies.py"))["launch"]
    with rows_path.open("a") as handle:
        for suite, algorithm, old in cases:
            if (suite, algorithm, old["game"], old["seed"]) in completed:
                continue
            row = launch({"binary": str(binary), "game": old["game"], "algorithm": algorithm,
                "seed": old["seed"], "index": old["index"], "budget": 500000, "width": 64,
                "capacity": 500, "timeout": 30, "cpu": metadata["cpu"], "output": str(output),
                "directory": str(output / "runs" / f"{suite}-{algorithm}-{old['game']}-{old['index']:02}")})
            row.update(reference=suite, mismatches=[k for k in FIELDS if old.get(k) != row.get(k)])
            rows.append(row)
            handle.write(json.dumps(row) + "\n")
            handle.flush()
            print(f"{len(rows)}/376 {suite} {algorithm} {row['game']}[{row['index']}] {row['status']} differences={row['mismatches']}", flush=True)
            if row["returncode"] or row["mismatches"]:
                raise SystemExit(f"Trace changed: {row['log_directory']}")
    # Check the real terminal option dispatch on a new win, not just a no-op root.
    held = read(references["holdout"])
    base = {(r["game"], r["seed"]): r for r in held if r["variant"] == "baseline"}
    wins = [r for r in held if r["variant"] == "selected-search" and r["status"] == "Victory"
        and base[(r["game"], r["seed"])]["status"] != "Victory"]
    chosen = min(wins, key=lambda r: r["search_seconds"])
    cli = {}
    for flag in ["--beam", "--beam-quality", "--beam-ranked"]:
        result = subprocess.run([str(solve_binary), flag, chosen["game"], str(chosen["seed"]), "500000"],
            text=True, capture_output=True, check=True, timeout=30)
        cli[flag] = result.stdout
    assert cli["--beam"] == cli["--beam-quality"] and cli["--beam"].startswith("Solved in ")
    assert not cli["--beam-ranked"].startswith("Solved in ")
    save(output / "cli-check.json", {"game": chosen["game"], "seed": chosen["seed"], "outputs": cli})
    summary = {"trials": len(rows), "matched": sum(not r["mismatches"] for r in rows),
        "solved_and_replayed": sum(r["status"] == "Victory" for r in rows),
        "policies": {policy: {"trials": sum(r["algorithm"] == policy for r in rows),
            "solved": sum(r["algorithm"] == policy and r["status"] == "Victory" for r in rows)}
            for policy in ["beam", "beam-ranked", "beam-diverse"]},
        "finished_utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())}
    save(output / "summary.json", summary)
    print(json.dumps(summary, indent=2), flush=True)


if __name__ == "__main__":
    main()
