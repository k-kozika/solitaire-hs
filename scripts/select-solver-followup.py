#!/usr/bin/env python3
"""Freeze finalists before opening the new-seed measurements."""
from __future__ import annotations
import hashlib
import json
import runpy
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
STUDY = ROOT / "benchmarks/2026-11-23-followup-study"


def load(name: str):
    return json.loads((STUDY / name).read_text())


def main() -> None:
    if (STUDY / "selection.json").exists():
        print("Selection already frozen; retaining it.")
        return
    if (STUDY / "holdout/results.jsonl").exists() or (STUDY / "equal-time/results.jsonl").exists():
        raise SystemExit("Cannot select after new-seed measurements")
    for suite in ["main", "timing", "auto-shared-timing", "diversity-timing", "ordinary-timing"]:
        if not (STUDY / suite / "completed.json").exists():
            raise SystemExit(f"Incomplete selection input: {suite}")
    available = runpy.run_path(str(ROOT / "scripts/prepare-solver-followup.py"))["VARIANTS"]
    estimates = {r["variant"]: r for r in load("timing/timing-analysis.json")}
    estimates.update({r["variant"]: r for r in load("auto-shared-timing/timing-analysis.json")})
    candidates = ["baseline", "auto-plan", "auto-shared", "join-plan", "mechanics", "key-bytes", "feature-share", "compact"]
    for variant in candidates:
        if estimates[variant]["trace_mismatches"]:
            raise SystemExit(f"Speed candidate changed traces: {variant}")
    speed = max(candidates, key=lambda v: estimates[v]["geometric_speedup"])
    main_rows = [r for r in load("main/summary.json") if r["game"] == "all"
        and r["variant"] in ["baseline", "diversity", "portfolio", "paged-recovery"]]
    search = min(main_rows, key=lambda r: (-r["solved"], r["lost_wins"], r["total_process_seconds"], r["variant"]))["variant"]
    diversity_estimate = next(r for r in load("diversity-timing/timing-analysis.json") if r["variant"] == "diversity-features")
    if diversity_estimate["trace_mismatches"]:
        raise SystemExit("Diversity feature sharing changed traces")
    add_features = search == "diversity" and diversity_estimate["geometric_speedup"] >= 1.05 and diversity_estimate["bootstrap_95"][0] > 1
    speed_flags = list(available[speed])
    combined = list(dict.fromkeys([*speed_flags, *available[search], *(["features"] if add_features else [])]))
    inputs = ["main/summary.json", "timing/timing-analysis.json", "auto-shared-timing/timing-analysis.json", "diversity-timing/timing-analysis.json", "ordinary-timing/timing-analysis.json", "PROTOCOL.md"]
    record = {"created_utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "speed_variant": speed, "speed_flags": speed_flags,
        "search_variant": search, "add_diversity_features": add_features,
        "combined_flags": combined, "native_speed_estimates": {v: estimates[v] for v in candidates},
        "diversity_feature_estimate": diversity_estimate,
        "criteria": "PROTOCOL.md: max paired geometric native speedup with identical traces; max main solved count then fewer regressions then less total process time; features require 1.05x and bootstrap lower bound > 1",
        "input_sha256": {name: hashlib.sha256((STUDY / name).read_bytes()).hexdigest() for name in inputs}}
    (STUDY / "selection.json").write_text(json.dumps(record, indent=2, ensure_ascii=False) + "\n")
    print(json.dumps({k: record[k] for k in ["speed_variant", "speed_flags", "search_variant", "add_diversity_features", "combined_flags"]}, indent=2))


if __name__ == "__main__":
    main()
