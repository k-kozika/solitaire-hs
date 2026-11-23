#!/usr/bin/env python3
"""Run isolated native solver trials, collect profiles, and summarize paired seeds."""

from __future__ import annotations

import argparse
import csv
import hashlib
import json
import os
import platform
import random
import resource
import signal
import statistics
import subprocess
import sys
import time
from pathlib import Path
from types import FrameType
from typing import Any

GAMES = ("klondike", "spider", "freecell")
ALGORITHMS = ("current", "bfs", "greedy", "weighted-astar", "bounded-best-first")
ROOT = Path(__file__).resolve().parents[1]


def write_json(path: Path, value: Any) -> None:
    """Write readable UTF-8 JSON with a final newline."""
    path.write_text(json.dumps(value, indent=2, ensure_ascii=False) + "\n")


def worker(job: dict[str, Any]) -> dict[str, Any]:
    """Measure one child in a fresh Python process so ru_maxrss is per trial."""
    os.sched_setaffinity(0, {job["cpu"]})
    directory = Path(job["directory"])
    directory.mkdir(parents=True, exist_ok=True)
    command = [
        job["binary"],
        job["game"],
        job["algorithm"],
        str(job["seed"]),
        str(job["budget"]),
        str(job["width"]),
        str(job["capacity"]),
        "+RTS",
        "-T",
        "-s",
        "-A4m",
        "-M512m",
        "-K64m",
    ]
    if job.get("profile"):
        command += ["-p", "-hy", "-i0.02", "-L40"]
    command += ["-RTS"]

    def deadline(_signum: int, _frame: FrameType | None) -> None:
        raise TimeoutError

    signal.signal(signal.SIGALRM, deadline)
    start = time.monotonic()
    with (
        (directory / "stdout.json").open("w") as out,
        (directory / "rts.txt").open("w") as err,
        subprocess.Popen(command, stdout=out, stderr=err, cwd=directory) as process,
    ):
        signal.setitimer(signal.ITIMER_REAL, job["timeout"])
        try:
            _, wait_status, _ = os.wait4(process.pid, 0)
            status = "Error"
        except TimeoutError:
            process.kill()
            _, wait_status, _ = os.wait4(process.pid, 0)
            status = "Timeout"
        finally:
            signal.setitimer(signal.ITIMER_REAL, 0)
        returncode = os.waitstatus_to_exitcode(wait_status)
        process.returncode = returncode
    wall = time.monotonic() - start
    usage = resource.getrusage(resource.RUSAGE_CHILDREN)
    row = {key: job[key] for key in ("game", "algorithm", "seed", "index")}
    if returncode == 0:
        row.update(json.loads((directory / "stdout.json").read_text()))
    else:
        error = (directory / "rts.txt").read_text()
        if "heap exhausted" in error:
            status = "HeapLimit"
        row.update(status=status, actions=None)
    row.update(
        process_seconds=wall,
        cpu_seconds=usage.ru_utime + usage.ru_stime,
        peak_rss_kib=usage.ru_maxrss,
        returncode=returncode,
        log_directory=str(directory.relative_to(Path(job["output"]))),
    )
    return row


def launch(job: dict[str, Any]) -> dict[str, Any]:
    """Spawn a fresh resource-accounting worker without shell interpolation."""
    result = subprocess.run(
        [sys.executable, str(Path(__file__).resolve()), "worker", json.dumps(job)],
        capture_output=True,
        text=True,
        check=True,
    )
    return json.loads(result.stdout)


def run(args: argparse.Namespace) -> None:
    """Run the same randomized seed set for every game and search policy."""
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    if (output / "results.jsonl").exists():
        raise SystemExit("Use a new output directory; existing trials are never overwritten")
    rng = random.Random(args.seed)
    seeds = [rng.getrandbits(64) for _ in range(args.count)]
    assert len(set(seeds)) == len(seeds)
    write_json(output / "seeds.json", seeds)
    cpu = min(os.sched_getaffinity(0))
    binary = args.binary.resolve()
    metadata = {
        "timestamp_utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "platform": platform.platform(),
        "python": sys.version,
        "cpu": cpu,
        "cpu_model": next(
            (
                line.split(":", 1)[1].strip()
                for line in Path("/proc/cpuinfo").read_text().splitlines()
                if line.startswith("model name")
            ),
            "unknown",
        ),
        "ghc": subprocess.check_output(["ghc", "--numeric-version"], text=True).strip(),
        "base_commit": subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip(),
        "binary": str(binary),
        "binary_sha256": hashlib.sha256(binary.read_bytes()).hexdigest(),
        "seed_generator": "Python random.Random(seed).getrandbits(64)",
        "generator_seed": args.seed,
        "count": args.count,
        "budget": args.budget,
        "timeout_seconds": args.timeout,
        "heap_limit_mib": 512,
        "nursery_mib": 4,
        "frontier_width": args.width,
        "visited_capacity": args.capacity,
        "repetitions": 1,
        "order": "fixed-seed shuffle; serial execution; pinned CPU",
        "source_sha256": {
            str(p.relative_to(ROOT)): hashlib.sha256(p.read_bytes()).hexdigest()
            for p in [*ROOT.glob("src/**/*.hs"), *ROOT.glob("internal/**/*.hs"), ROOT / "app/Benchmark.hs"]
        },
    }
    write_json(output / "metadata.json", metadata)
    jobs = [
        {
            "binary": str(binary),
            "game": game,
            "algorithm": algorithm,
            "seed": seed,
            "index": index,
            "budget": args.budget,
            "width": args.width,
            "capacity": args.capacity,
            "timeout": args.timeout,
            "cpu": cpu,
            "output": str(output),
            "directory": str(output / "runs" / f"{game}-{algorithm}-{index:02}"),
        }
        for index, seed in enumerate(seeds)
        for game in GAMES
        for algorithm in ALGORITHMS
    ]
    random.Random(args.seed ^ 0xABCDEF).shuffle(jobs)
    with (output / "results.jsonl").open("w") as results:
        for number, job in enumerate(jobs, 1):
            row = launch(job)
            results.write(json.dumps(row) + "\n")
            results.flush()
            print(
                f"{number}/{len(jobs)} {row['game']} {row['algorithm']} {row['status']} {row['process_seconds']:.3f}s",
                flush=True,
            )
            if row["status"] == "Error":
                raise SystemExit(f"Benchmark failed: inspect {job['directory']}")
    summarize(output)


def read_rows(output: Path) -> list[dict[str, Any]]:
    """Load completed raw trials."""
    return [json.loads(line) for line in (output / "results.jsonl").read_text().splitlines()]


def summarize(output: Path) -> None:
    """Save aggregate and pairwise comparisons, preserving unsuccessful trials."""
    rows = read_rows(output)
    metadata = json.loads((output / "metadata.json").read_text())
    expected = metadata["count"] * len(GAMES) * len(ALGORITHMS)
    if len(rows) != expected or len({(r["game"], r["algorithm"], r["seed"]) for r in rows}) != expected:
        raise SystemExit(f"Incomplete or duplicated trials: expected {expected}, got {len(rows)}")
    fields = sorted({key for row in rows for key in row} - {"solution"})
    with (output / "results.csv").open("w") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(rows)
    summary = []
    for game in GAMES:
        for algorithm in ALGORITHMS:
            group = [r for r in rows if r["game"] == game and r["algorithm"] == algorithm]
            solved = [r for r in group if r["status"] == "Victory"]
            summary.append(
                {
                    "game": game,
                    "algorithm": algorithm,
                    "trials": len(group),
                    "solved": len(solved),
                    "statuses": {
                        status: sum(r["status"] == status for r in group)
                        for status in sorted({r["status"] for r in group})
                    },
                    "total_process_seconds": sum(r["process_seconds"] for r in group),
                    "complete_statistics_trials": sum("search_seconds" in r for r in group),
                    "total_search_seconds": sum(r["search_seconds"] for r in group)
                    if all("search_seconds" in r for r in group)
                    else None,
                    "median_actions": statistics.median(r["actions"] for r in solved) if solved else None,
                    "min_actions": min((r["actions"] for r in solved), default=None),
                    "mean_peak_rss_mib": statistics.mean(r["peak_rss_kib"] / 1024 for r in group),
                    "max_peak_rss_mib": max(r["peak_rss_kib"] / 1024 for r in group),
                    "total_allocated_gib": sum(r["allocated_bytes"] for r in group) / 2**30
                    if all("allocated_bytes" in r for r in group)
                    else None,
                    "total_gc_seconds": sum(r["gc_seconds"] for r in group)
                    if all("gc_seconds" in r for r in group)
                    else None,
                }
            )
    write_json(output / "summary.json", summary)
    with (output / "summary.csv").open("w") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(summary[0]))
        writer.writeheader()
        writer.writerows(summary)
    paired = []
    for game in GAMES:
        for i, left in enumerate(ALGORITHMS):
            for right in ALGORITHMS[i + 1 :]:
                a = {
                    r["seed"]: r
                    for r in rows
                    if r["game"] == game and r["algorithm"] == left and r["status"] == "Victory"
                }
                b = {
                    r["seed"]: r
                    for r in rows
                    if r["game"] == game and r["algorithm"] == right and r["status"] == "Victory"
                }
                common = sorted(a.keys() & b.keys())
                paired.append(
                    {
                        "game": game,
                        "left": left,
                        "right": right,
                        "common_solved": len(common),
                        "left_fewer_actions": sum(a[s]["actions"] < b[s]["actions"] for s in common),
                        "right_fewer_actions": sum(a[s]["actions"] > b[s]["actions"] for s in common),
                        "equal_actions": sum(a[s]["actions"] == b[s]["actions"] for s in common),
                        "left_actions": sum(a[s]["actions"] for s in common),
                        "right_actions": sum(b[s]["actions"] for s in common),
                        "left_search_seconds": sum(a[s]["search_seconds"] for s in common),
                        "right_search_seconds": sum(b[s]["search_seconds"] for s in common),
                    }
                )
    write_json(output / "paired.json", paired)
    seed_comparisons = []
    for game in GAMES:
        for index, seed in enumerate(json.loads((output / "seeds.json").read_text())):
            group = [r for r in rows if r["game"] == game and r["seed"] == seed]
            solved = [r for r in group if r["status"] == "Victory"]
            best = min((r["actions"] for r in solved), default=None)
            comparison = {
                "game": game,
                "index": index,
                "seed": seed,
                "min_actions": best,
                "fewest_actions_algorithms": ";".join(r["algorithm"] for r in solved if r["actions"] == best),
                "fastest_solved_algorithm": min(solved, key=lambda r: r["search_seconds"])["algorithm"]
                if solved
                else "",
                "lowest_rss_solved_algorithm": min(solved, key=lambda r: r["peak_rss_kib"])["algorithm"]
                if solved
                else "",
            }
            for algorithm in ALGORITHMS:
                row = next(r for r in group if r["algorithm"] == algorithm)
                comparison[algorithm] = row["actions"] if row["status"] == "Victory" else row["status"]
            seed_comparisons.append(comparison)
    with (output / "seed-comparison.csv").open("w") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(seed_comparisons[0]))
        writer.writeheader()
        writer.writerows(seed_comparisons)
    overall = []
    for algorithm in ALGORITHMS:
        group = [r for r in rows if r["algorithm"] == algorithm]
        overall.append(
            {
                "algorithm": algorithm,
                "trials": len(group),
                "solved": sum(r["status"] == "Victory" for r in group),
                "total_process_seconds": sum(r["process_seconds"] for r in group),
                "mean_peak_rss_mib": statistics.mean(r["peak_rss_kib"] / 1024 for r in group),
                "max_peak_rss_mib": max(r["peak_rss_kib"] / 1024 for r in group),
            }
        )
    write_json(output / "overall.json", overall)
    lines = [
        "# 探索アルゴリズム比較",
        "",
        f"{metadata['count']}シード × 3ゲーム × 5方式 = {len(rows)}実行。",
        "",
        "| ゲーム | 方式 | 解決数 | 手数中央値 | 合計実行秒 | 平均ピークRSS MiB | 最大ピークRSS MiB |",
        "|---|---|---:|---:|---:|---:|---:|",
    ]
    for row in summary:
        lines.append(
            f"| {row['game']} | {row['algorithm']} | {row['solved']}/{row['trials']} | "
            f"{row['median_actions'] if row['median_actions'] is not None else '—'} | "
            f"{row['total_process_seconds']:.3f} | {row['mean_peak_rss_mib']:.2f} | "
            f"{row['max_peak_rss_mib']:.2f} |"
        )
    (output / "table.md").write_text("\n".join(lines) + "\n")


def profile(args: argparse.Namespace) -> None:
    """Profile the median-time solved trial (or median trial if none solved)."""
    output = args.output.resolve()
    rows = read_rows(output)
    metadata = json.loads((output / "metadata.json").read_text())
    binary = args.binary.resolve()
    write_json(
        output / "profile-metadata.json",
        {
            "timestamp_utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
            "binary": str(binary),
            "binary_sha256": hashlib.sha256(binary.read_bytes()).hexdigest(),
            "profiling_detail": "all-functions",
            "timeout_seconds": args.timeout,
            "selection": "median process time among solved trials, otherwise among all trials",
            "rts_flags": ["-T", "-s", "-A4m", "-M512m", "-K64m", "-p", "-hy", "-i0.02", "-L40"],
        },
    )
    profiles = []
    for game in GAMES:
        for algorithm in ALGORITHMS:
            group = [r for r in rows if r["game"] == game and r["algorithm"] == algorithm]
            solved = [r for r in group if r["status"] == "Victory"]
            candidates = sorted(solved or group, key=lambda r: r["process_seconds"])
            selected = candidates[len(candidates) // 2]
            directory = output / "profiles" / f"{game}-{algorithm}"
            job = {
                "binary": str(binary),
                "game": game,
                "algorithm": algorithm,
                "seed": selected["seed"],
                "index": selected["index"],
                "budget": metadata["budget"],
                "width": metadata["frontier_width"],
                "capacity": metadata["visited_capacity"],
                "timeout": args.timeout,
                "cpu": metadata["cpu"],
                "output": str(output),
                "directory": str(directory),
                "profile": True,
            }
            result = launch(job)
            result["selection"] = "median solved trial" if solved else "median trial (none solved)"
            result["matches_unprofiled"] = all(
                result.get(k) == selected.get(k) for k in ("status", "actions", "expansions", "solution")
            )
            profiles.append(result)
            print(
                f"Profile {game} {algorithm}: {result['status']}, deterministic={result['matches_unprofiled']}",
                flush=True,
            )
    write_json(output / "profiles.json", profiles)
    if any(r["returncode"] != 0 or not r["matches_unprofiled"] for r in profiles):
        raise SystemExit("Profile failure or outcome mismatch; inspect profiles.json")


def main() -> None:
    """Dispatch trial execution, profile capture, or summary regeneration."""
    if len(sys.argv) > 1 and sys.argv[1] == "worker":
        print(json.dumps(worker(json.loads(sys.argv[2]))))
        return
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    run_parser = commands.add_parser("run")
    run_parser.add_argument("--binary", type=Path, required=True)
    run_parser.add_argument("--output", type=Path, required=True)
    run_parser.add_argument("--count", type=int, default=30)
    run_parser.add_argument("--seed", type=int, default=20261123)
    run_parser.add_argument("--budget", type=int, default=10000)
    run_parser.add_argument("--timeout", type=float, default=15)
    run_parser.add_argument("--width", type=int, default=256)
    run_parser.add_argument("--capacity", type=int, default=4096)
    profile_parser = commands.add_parser("profile")
    profile_parser.add_argument("--binary", type=Path, required=True)
    profile_parser.add_argument("--output", type=Path, required=True)
    profile_parser.add_argument("--timeout", type=float, default=60)
    summary_parser = commands.add_parser("summarize")
    summary_parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if args.command == "run":
        if args.count <= 0 or args.budget < 0 or args.width <= 0 or args.capacity <= 0 or args.timeout <= 0:
            parser.error("count, width, capacity and timeout must be positive; budget must be nonnegative")
        run(args)
    elif args.command == "profile":
        profile(args)
    else:
        summarize(args.output.resolve())


if __name__ == "__main__":
    main()
