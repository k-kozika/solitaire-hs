#!/usr/bin/env python3
"""Differential-check frozen key bytes and transitions against applyAction."""
from __future__ import annotations
import hashlib
import argparse
import json
import runpy
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
STUDY = ROOT / "benchmarks/2026-11-23-followup-study"


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--combination", action="store_true")
    args = parser.parse_args()
    if args.combination:
        fields = runpy.run_path(str(ROOT / "scripts/analyze-solver-followup.py"))["TRACE"]
        initial = [json.loads(line) for line in (STUDY / "main/results.jsonl").read_text().splitlines()]
        reference = {(r["variant"], r["game"], r["seed"]): r for r in initial}
        selection = json.loads((STUDY / "selection.json").read_text())
        records = []
        for row in map(json.loads, (STUDY / "combination-check/results.jsonl").read_text().splitlines()):
            variant = selection["search_variant"] if row["variant"] == "selected-search" else "baseline"
            old = reference[(variant, row["game"], row["seed"])]
            differences = [field for field in fields if old.get(field) != row.get(field)]
            records.append({"variant": row["variant"], "reference_variant": variant, "game": row["game"],
                "index": row["index"], "mismatches": differences})
        (STUDY / "checks/combination.json").write_text(json.dumps(records, indent=2) + "\n")
        assert len(records) == 18 and all(not r["mismatches"] for r in records), records
        print("Combined speed/search prototypes match their independent reference traces: 18/18.")
        return
    records = []
    for variant in ["baseline", "mechanics", "key-bytes", "compact"]:
        source = STUDY / "sources" / variant
        build = ROOT / "build/followup-study" / variant / "walk"
        build.mkdir(parents=True, exist_ok=True)
        executable = build / "walk"
        command = ["ghc", "--make", "-O2", "-i", f"-i{source / 'src'}",
            f"-i{source / 'internal'}", str(STUDY / "checks/Walk.hs"),
            "-outputdir", str(build), "-o", str(executable)]
        with (STUDY / "checks" / f"{variant}-walk-build.log").open("w") as log:
            subprocess.run(command, stdout=log, stderr=subprocess.STDOUT, check=True)
        digest = hashlib.sha256()
        size = lines = 0
        with subprocess.Popen([str(executable)], stdout=subprocess.PIPE) as child:
            for line in child.stdout:
                digest.update(line)
                size += len(line)
                lines += 1
            if child.wait():
                raise RuntimeError(f"{variant} walk failed")
        records.append({"variant": variant, "states": lines, "bytes": size,
            "sha256": digest.hexdigest(), "command": command,
            "binary_sha256": hashlib.sha256(executable.read_bytes()).hexdigest()})
        print(variant, lines, size, digest.hexdigest(), flush=True)
    assert len({r["sha256"] for r in records}) == 1, "Key/transition streams differ"
    source = STUDY / "sources/portfolio"
    build = ROOT / "build/followup-study/portfolio/budget-check"
    build.mkdir(parents=True, exist_ok=True)
    command = ["ghc", "--make", "-O2", "-i", f"-i{source / 'src'}",
        f"-i{source / 'internal'}", str(STUDY / "checks/Portfolio.hs"),
        "-outputdir", str(build), "-o", str(build / "check")]
    with (STUDY / "checks/portfolio-budget-build.log").open("w") as log:
        subprocess.run(command, stdout=log, stderr=subprocess.STDOUT, check=True)
    result = subprocess.run([str(build / "check")], text=True, capture_output=True, check=True)
    (STUDY / "checks/portfolio-budget.log").write_text(result.stdout)
    print(result.stdout, end="", flush=True)
    (STUDY / "checks/differential.json").write_text(json.dumps(records, indent=2) + "\n")


if __name__ == "__main__":
    main()
