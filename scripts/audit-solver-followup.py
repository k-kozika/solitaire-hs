#!/usr/bin/env python3
"""Audit recorded trials, immutable inputs, work limits, and paired semantics."""
from __future__ import annotations
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
STUDY = ROOT / "benchmarks/2026-11-23-followup-study"
SPEED = {"auto-plan", "auto-shared", "join-plan", "mechanics", "key-bytes", "feature-share", "compact",
    "resume-control", "session-plan", "session-threaded", "selected-speed"}
TRACE = ["status", "actions", "solution", "expansions", "branch_expansions", "closure_scans",
    "closure_moves", "generated_transitions", "peak_frontier", "peak_visited", "best_progress",
    "recoveries", "recovered_nodes", "peak_reserve", "shorter_replacements", "closure_alternatives",
    "shortening_expansions", "discarded_nodes"]


def main() -> None:
    suites = []
    failures = []
    if (STUDY / "selection.json").exists():
        selection = json.loads((STUDY / "selection.json").read_text())
        for relative, digest in selection["input_sha256"].items():
            if hashlib.sha256((STUDY / relative).read_bytes()).hexdigest() != digest:
                failures.append(f"Selection input changed: {relative}")
    for suite in sorted(STUDY.iterdir()):
        if not (suite / "results.jsonl").exists():
            continue
        metadata = json.loads((suite / "metadata.json").read_text())
        rows = [json.loads(line) for line in (suite / "results.jsonl").read_text().splitlines()]
        expected = {(v, game, metadata["seeds"][index], rep)
            for v in metadata["variants"] for game, index in metadata["cases"] for rep in range(metadata["repeat"])}
        actual = [(r["variant"], r["game"], r["seed"], r["repeat"]) for r in rows]
        if set(actual) != expected or len(actual) != len(expected):
            failures.append(f"{suite.name}: incomplete or duplicate trials")
        for variant, binary in metadata["binaries"].items():
            if hashlib.sha256(Path(binary["path"]).read_bytes()).hexdigest() != binary["sha256"]:
                failures.append(f"{suite.name}/{variant}: binary changed")
            for relative, digest in binary["source_manifest"].items():
                path = STUDY / "sources" / variant / relative
                if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
                    failures.append(f"{suite.name}/{variant}/{relative}: source changed")
        baseline = {(r["game"], r["seed"], r["repeat"]): r for r in rows if r["variant"] == "baseline"}
        trace_checks = 0
        for row in rows:
            if row["status"] == "Error":
                failures.append(f"{suite.name}: trial error")
            if row.get("expansions", 0) > metadata["work"]:
                failures.append(f"{suite.name}/{row['variant']}: work exceeded")
            if not metadata["ordinary"] and row.get("expansions", 0) != row.get("branch_expansions", 0) + row.get("closure_scans", 0):
                failures.append(f"{suite.name}: inconsistent beam work")
            if metadata["timeout"] >= 30 and row["variant"] in SPEED:
                original = baseline.get((row["game"], row["seed"], row["repeat"]))
                if original:
                    trace_checks += 1
                    if any(original.get(k) != row.get(k) for k in TRACE):
                        failures.append(f"{suite.name}/{row['variant']}/{row['game']}/{row['index']}: trace changed")
        suites.append({"suite": suite.name, "trials": len(rows), "distinct_game_deals": len({(r['game'],r['seed']) for r in rows}),
            "wins_replayed_by_benchmark": sum(r["status"] == "Victory" for r in rows),
            "timeouts": sum(r["status"] == "Timeout" for r in rows),
            "heap_limits": sum(r["status"] == "HeapLimit" for r in rows), "speed_trace_checks": trace_checks})
    live = json.loads((STUDY / "baseline-manifest.json").read_text())
    unchanged = all(hashlib.sha256((ROOT / relative).read_bytes()).hexdigest() == digest for relative, digest in live.items())
    if not unchanged:
        failures.append("Live solver/test input changed")
    output = {"suites": suites, "trials": sum(s["trials"] for s in suites),
        "distinct_game_deals": len({(r["game"], r["seed"]) for s in suites
            for r in map(json.loads, (STUDY / s["suite"] / "results.jsonl").read_text().splitlines())}),
        "live_source_unchanged": unchanged, "failures": failures}
    if (STUDY / "profile-analysis.json").exists():
        profiles = json.loads((STUDY / "profile-analysis.json").read_text())
        output["profile_trials"] = len(profiles)
        output["profile_trace_mismatches"] = sum(bool(r["trace_mismatches"]) for r in profiles)
        output["profile_rounded_cpu_sum_range"] = [min(r["rounded_tree_cpu_sum"] for r in profiles),
            max(r["rounded_tree_cpu_sum"] for r in profiles)]
        if output["profile_trace_mismatches"]:
            failures.append("Profile/native traces differ")
    support = [*ROOT.glob("scripts/*solver-followup*.py"), *STUDY.glob("checks/*.hs"), STUDY / "PROTOCOL.md", STUDY / "PROFILE-METHOD.md"]
    output["support_sha256"] = {str(p.relative_to(ROOT)): hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(support)}
    (STUDY / "audit.json").write_text(json.dumps(output, indent=2, ensure_ascii=False) + "\n")
    print(json.dumps(output, indent=2, ensure_ascii=False))
    if failures:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
