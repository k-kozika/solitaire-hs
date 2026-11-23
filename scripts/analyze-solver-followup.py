#!/usr/bin/env python3
"""Analyze paired traces, native timings, and exclusive profiler costs."""
from __future__ import annotations
import csv
import json
import math
import random
import re
import runpy
import statistics
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
STUDY = ROOT / "benchmarks/2026-11-23-followup-study"
TRACE = ["status", "actions", "solution", "expansions", "branch_expansions", "closure_scans",
    "closure_moves", "generated_transitions", "peak_frontier", "peak_visited", "best_progress",
    "recoveries", "recovered_nodes", "peak_reserve", "shorter_replacements", "closure_alternatives",
    "shortening_expansions", "discarded_nodes"]


def write(path: Path, value: object) -> None:
    path.write_text(json.dumps(value, indent=2, ensure_ascii=False) + "\n")


def read(path: Path) -> list[dict]:
    return [json.loads(line) for line in path.read_text().splitlines()] if path.exists() else []


def identity(row: dict) -> tuple:
    return row["game"], row["seed"], row["repeat"]


def summarize(suite: Path) -> list[dict]:
    rows = read(suite / "results.jsonl")
    meta = json.loads((suite / "metadata.json").read_text())
    reference = "baseline" if "baseline" in meta["variants"] else "diversity"
    baseline = {identity(row): row for row in rows if row["variant"] == reference}
    summary = []
    pairs = []
    for variant in meta["variants"]:
        for game in ["all", *sorted({r["game"] for r in rows})]:
            group = [r for r in rows if r["variant"] == variant and (game == "all" or r["game"] == game)]
            if not group:
                continue
            matched = [(baseline[identity(r)], r) for r in group if identity(r) in baseline]
            common = [(a, b) for a, b in matched if a["status"] == b["status"] == "Victory"]
            complete = [(a, b) for a, b in matched if "search_seconds" in a and "search_seconds" in b]
            summary.append({"variant": variant, "game": game, "trials": len(group),
                "solved": sum(r["status"] == "Victory" for r in group),
                "new_wins": sum(a["status"] != "Victory" and b["status"] == "Victory" for a, b in matched),
                "lost_wins": sum(a["status"] == "Victory" and b["status"] != "Victory" for a, b in matched),
                "statuses": {s: sum(r["status"] == s for r in group) for s in sorted({r["status"] for r in group})},
                "trace_mismatches": sum(any(a.get(k) != b.get(k) for k in TRACE) for a, b in matched),
                "common_solved": len(common),
                "common_speedup": sum(a["search_seconds"] for a, _ in common) / sum(b["search_seconds"] for _, b in common)
                    if common and not meta["profile"] else None,
                "all_complete_speedup": sum(a["search_seconds"] for a, _ in complete) / sum(b["search_seconds"] for _, b in complete)
                    if complete and not meta["profile"] else None,
                "total_process_seconds": sum(r["process_seconds"] for r in group),
                "allocated_gib": sum(r.get("allocated_bytes", 0) for r in group) / 2**30,
                "gc_seconds": sum(r.get("gc_seconds", 0) for r in group),
                "max_rss_mib": max(r["peak_rss_kib"] / 1024 for r in group),
                "recoveries": sum(r.get("recoveries", 0) for r in group),
                "work": sum(r.get("expansions", 0) for r in group)})
            if game == "all":
                pairs += [{"variant": variant, "game": b["game"], "index": b["index"], "seed": b["seed"],
                    "repeat": b["repeat"], "baseline_status": a["status"], "status": b["status"],
                    "mismatches": [k for k in TRACE if a.get(k) != b.get(k)],
                    "baseline_seconds": a.get("search_seconds"), "seconds": b.get("search_seconds")}
                    for a, b in matched]
    write(suite / "summary.json", summary)
    write(suite / "paired.json", pairs)
    if summary:
        with (suite / "summary.csv").open("w") as out:
            writer = csv.DictWriter(out, fieldnames=summary[0])
            writer.writeheader()
            writer.writerows(summary)
    for row in summary:
        if row["game"] == "all":
            print(suite.name, json.dumps(row), flush=True)
    return summary


def timing(suite: Path) -> None:
    rows = read(suite / "results.jsonl")
    reference = "baseline" if any(r["variant"] == "baseline" for r in rows) else "diversity"
    baseline = {identity(r): r for r in rows if r["variant"] == reference}
    output = []
    for variant in sorted({r["variant"] for r in rows}):
        per_case = defaultdict(list)
        mismatches = 0
        for r in rows:
            if r["variant"] != variant:
                continue
            a = baseline.get(identity(r))
            if a is None or "search_seconds" not in a or "search_seconds" not in r:
                continue
            mismatches += any(a.get(k) != r.get(k) for k in TRACE)
            per_case[(r["game"], r["seed"])].append(a["search_seconds"] / r["search_seconds"])
        ratios = [statistics.median(values) for values in per_case.values()]
        if not ratios:
            continue
        rng = random.Random(2026112319)
        draws = sorted(statistics.geometric_mean(rng.choices(ratios, k=len(ratios))) for _ in range(10000))
        output.append({"variant": variant, "cases": len(ratios), "repeats": [len(v) for v in per_case.values()],
            "trace_mismatches": mismatches, "geometric_speedup": statistics.geometric_mean(ratios),
            "bootstrap_95": [draws[250], draws[9750]],
            "per_case": [{"game": k[0], "seed": k[1], "median_speedup": statistics.median(v)} for k, v in per_case.items()]})
    write(suite / "timing-analysis.json", output)


def category(stack: list[str]) -> str:
    # Late SCCs retain GHC's worker/specialization prefixes. Keep raw centre
    # names in the evidence; strip only these prefixes for activity grouping.
    normalized = []
    for name in stack:
        while name.startswith(("$w", "$s")):
            name = name[2:]
        normalized.append(name)
    stack = normalized
    if any(s.startswith("ruleKey") for s in stack):
        return "state_key"
    if any(s.startswith(("ruleScore", "ruleProfile", "boardFeatures", "adjacencies")) for s in stack):
        return "features"
    if any(s.startswith(("settle", "settlePlan")) for s in stack):
        return "automatic"
    if any(s.startswith("ruleJoins") for s in stack):
        return "closure_join"
    if any(s.startswith(("legalTransitions", "plannedTransitions", "compileTransitions")) for s in stack):
        return "legal_transitions"
    if any(s.startswith("searchKey") for s in stack):
        return "session_key"
    if any(s.startswith(("trim", "entryCount", "updateCache", "cachedPriority", "cachedTransitions")) for s in stack):
        return "session_management"
    if any(".offer" in s for s in stack):
        return "duplicate_offer"
    if any(s == "compare" for s in stack):
        return "comparison"
    return "other"


def parse_profile(path: Path) -> dict:
    """Read own costs, including late SCCs with '<no location info>' SRCs."""
    source = path.read_text()
    seconds = float(re.search(r"total time\s*=\s*([\d.]+)", source).group(1))
    allocation = int(re.search(r"total alloc\s*=\s*([\d,]+)", source).group(1).replace(",", ""))
    # The source column may contain spaces. Match the six numeric columns
    # from the right instead of silently dropping generated late SCC rows.
    pattern = re.compile(r"^(\s*)(\S+)\s+(\S+)\s+(.+?)\s+\d+\s+\d+\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)\s*$")
    tree = False
    stack = []
    centres = defaultdict(lambda: [0.0, 0.0])
    categories = defaultdict(lambda: [0.0, 0.0])
    for line in source.splitlines():
        if line.startswith("COST CENTRE") and "entries" in line:
            tree = True
            continue
        match = pattern.match(line) if tree else None
        if match is None:
            continue
        indent, name, module, location, own_time, own_alloc, _, _ = match.groups()
        depth = len(indent)
        while stack and stack[-1][0] >= depth:
            stack.pop()
        stack.append((depth, name))
        t, a = float(own_time), float(own_alloc)
        centres[(name, module, location.strip())][0] += t
        centres[(name, module, location.strip())][1] += a
        bucket = categories[category([name for _, name in stack])]
        bucket[0] += t
        bucket[1] += a
    if not centres:
        raise ValueError(f"No cost-centre tree: {path}")
    samples = []
    sample = {}
    for line in path.with_suffix(".hp").read_text().splitlines():
        if line.startswith("BEGIN_SAMPLE"):
            sample = {}
        elif line.startswith("END_SAMPLE"):
            samples.append(sample)
        elif "\t" in line:
            name, value = line.rsplit("\t", 1)
            if value.isdigit():
                sample[name] = int(value)
    peak = max(samples, key=lambda s: sum(s.values()), default={})
    return {"profile_seconds": seconds, "profile_allocated_bytes": allocation,
        "categories": {name: {"cpu_percent": round(v[0], 2), "allocation_percent": round(v[1], 2)} for name, v in categories.items()},
        "cost_centres": [{"name": key[0], "module": key[1], "source": key[2],
            "cpu_percent": round(v[0], 2), "allocation_percent": round(v[1], 2)}
            for key, v in sorted(centres.items(), key=lambda item: -item[1][0]) if any(v)],
        "rounded_tree_cpu_sum": round(sum(v[0] for v in categories.values()), 2),
        "heap_samples": len(samples), "sampled_peak_live_bytes": sum(peak.values()),
        "heap_types_at_peak": dict(sorted(peak.items(), key=lambda item: -item[1])[:12])}


def profiles() -> None:
    native = {}
    for suite in ["main", "ordinary", "timing", "ordinary-timing", "profile-native", "diversity-timing", "auto-shared-timing", "combination-check"]:
        for row in read(STUDY / suite / "results.jsonl"):
            native[(row["variant"], row["game"], row["seed"], "ordinary" in suite)] = row
    output = []
    for suite in ["profiles", "ordinary-profiles", "ordinary-coarse-profiles", "selected-profiles", "late-profiles", "ordinary-late-profiles"]:
        for row in read(STUDY / suite / "results.jsonl"):
            ordinary = "ordinary" in suite
            path = STUDY / suite / row["log_directory"] / ("ordinary-bench.prof" if ordinary else "beam-bench.prof")
            if not path.exists():
                raise RuntimeError(f"Missing profile: {path}")
            reference_variant = {"coarse-baseline": "baseline", "coarse-session": "session-plan",
                "late-baseline": "baseline", "late-session": "session-plan", "late-auto": "auto-shared",
                "late-diversity": "diversity", "late-features": "diversity-features"}.get(row["variant"], row["variant"])
            a = native.get((reference_variant, row["game"], row["seed"], ordinary))
            if a is None:
                raise RuntimeError(f"Missing matching native run: {suite} {row}")
            output.append({"suite": suite, "variant": row["variant"], "game": row["game"], "index": row["index"],
                "status": row["status"], "native_reference": reference_variant,
                "trace_mismatches": [k for k in TRACE if a.get(k) != row.get(k)],
                "path": str(path.relative_to(STUDY)), **parse_profile(path)})
    write(STUDY / "profile-analysis.json", output)


def main() -> None:
    for path in sorted(STUDY.iterdir()):
        if path.is_dir() and (path / "results.jsonl").exists():
            summarize(path)
            if "timing" in path.name:
                timing(path)
    if (STUDY / "profiles/results.jsonl").exists():
        profiles()


if __name__ == "__main__":
    main()
