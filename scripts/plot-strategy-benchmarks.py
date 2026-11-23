#!/usr/bin/env python3
"""Export benchmark comparisons and GHC heap samples as standalone figures."""

from __future__ import annotations

import argparse
import csv
import json
from pathlib import Path
from typing import Any

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt

ALGORITHMS = ("current", "bfs", "greedy", "weighted-astar", "bounded-best-first")
LABELS = ("Current", "BFS", "Greedy", "Weighted A*", "Bounded")
GAMES = ("klondike", "spider", "freecell")
COLORS = ("#456990", "#777777", "#2a9d8f", "#c07929", "#855e9e")


def save_figure(fig: Any, path: Path) -> None:
    """Export both scalable SVG and a PNG preview."""
    fig.canvas.draw()
    fig.set_layout_engine("none")
    fig.savefig(path.with_suffix(".svg"), bbox_inches="tight")
    fig.savefig(path.with_suffix(".png"), dpi=160, bbox_inches="tight")
    plt.close(fig)


def comparison(output: Path) -> None:
    """Compare success, solution lengths, total runtime, and resident memory."""
    summary = json.loads((output / "summary.json").read_text())
    rows = [json.loads(line) for line in (output / "results.jsonl").read_text().splitlines()]
    fig, axes = plt.subplots(3, 4, figsize=(17, 10), layout="constrained")
    for i, game in enumerate(GAMES):
        group = [
            next(r for r in summary if r["game"] == game and r["algorithm"] == algorithm) for algorithm in ALGORITHMS
        ]
        y = list(range(len(ALGORITHMS)))
        for ax in axes[i]:
            ax.spines[["top", "right", "left"]].set_visible(False)
            ax.set_yticks(y, LABELS)
            ax.invert_yaxis()
            ax.grid(axis="x", alpha=0.2)
            ax.set_axisbelow(True)
        axes[i, 0].barh(y, [r["solved"] for r in group], color=COLORS)
        axes[i, 0].set_xlim(0, group[0]["trials"] + 3)
        for j, row in enumerate(group):
            axes[i, 0].text(row["solved"] + 0.3, j, str(row["solved"]), va="center")
        axes[i, 0].set_title(f"{game.title()}: solved / {group[0]['trials']}", loc="left", fontweight="bold")
        any_solved = False
        for j, algorithm in enumerate(ALGORITHMS):
            lengths = [
                r["actions"]
                for r in rows
                if r["game"] == game and r["algorithm"] == algorithm and r["status"] == "Victory"
            ]
            if lengths:
                any_solved = True
                axes[i, 1].boxplot(
                    lengths,
                    positions=[j],
                    orientation="horizontal",
                    widths=0.5,
                    manage_ticks=False,
                    patch_artist=True,
                    boxprops={"facecolor": COLORS[j], "alpha": 0.65},
                    medianprops={"color": "black"},
                    flierprops={"markersize": 3},
                )
        if not any_solved:
            axes[i, 1].text(0.5, 0.5, "No solutions within budget", ha="center", transform=axes[i, 1].transAxes)
        axes[i, 1].set_title("Actions (solved seeds only)", loc="left")
        axes[i, 1].set_ylim(4.6, -0.6)
        axes[i, 2].barh(y, [r["total_process_seconds"] for r in group], color=COLORS)
        axes[i, 2].set_title("Total process time (s)", loc="left")
        axes[i, 3].barh(y, [r["mean_peak_rss_mib"] for r in group], color=COLORS, alpha=0.8)
        axes[i, 3].scatter([r["max_peak_rss_mib"] for r in group], y, marker="|", s=120, color="black", label="Max")
        axes[i, 3].set_title("Peak RSS (MiB): mean / max |", loc="left")
        for ax in axes[i, 1:]:
            ax.set_yticklabels([])
    metadata = json.loads((output / "metadata.json").read_text())
    fig.suptitle(
        f"Solitaire search: {metadata['count']} paired random seeds, "
        f"{metadata['budget']:,} expansions per trial\n"
        "Single serial run per seed; four-suit Spider; action distributions use different solved subsets",
        fontsize=14,
    )
    save_figure(fig, output / "comparison")


def heap_samples(path: Path) -> tuple[list[float], dict[str, list[float]]]:
    """Parse GHC -hy heap samples, converting bytes to MiB."""
    samples: list[tuple[float, dict[str, float]]] = []
    current: dict[str, float] = {}
    timestamp = 0.0
    for line in path.read_text().splitlines():
        if line.startswith("BEGIN_SAMPLE"):
            timestamp = float(line.split()[1])
            current = {}
        elif line.startswith("END_SAMPLE"):
            samples.append((timestamp, current))
        elif "\t" in line:
            name, value = line.rsplit("\t", 1)
            try:
                current[name] = float(value) / 2**20
            except ValueError:
                pass
    totals: dict[str, float] = {}
    for _, sample in samples:
        for name, value in sample.items():
            totals[name] = totals.get(name, 0) + value
    names = sorted(totals, key=totals.get, reverse=True)[:5]
    values = {name: [sample.get(name, 0) for _, sample in samples] for name in names}
    values["Other"] = [sum(v for k, v in sample.items() if k not in names) for _, sample in samples]
    return [t for t, _ in samples], values


def profiles(output: Path) -> None:
    """Render heap traces and extract the cost-centre summary tables."""
    if not (output / "profiles.json").exists():
        return
    records = json.loads((output / "profiles.json").read_text())
    fig, axes = plt.subplots(3, 5, figsize=(18, 10), layout="constrained")
    hotspots = []
    for i, game in enumerate(GAMES):
        for j, algorithm in enumerate(ALGORITHMS):
            record = next(r for r in records if r["game"] == game and r["algorithm"] == algorithm)
            directory = output / record["log_directory"]
            times, values = heap_samples(directory / "solitaire-bench.hp")
            ax = axes[i, j]
            if times:
                type_colors = {
                    "Map": "#4c91c2",
                    "List": "#ed9c45",
                    "Pile": "#59a75a",
                    "Entry": "#d65d5d",
                    "Seq": "#9775ba",
                    "Tuple2": "#ad8172",
                    "Tuple3": "#cf88b3",
                    "STACK": "#878787",
                    "Action": "#a5a449",
                    "Other": "#b8b8b8",
                }
                ax.stackplot(
                    times,
                    *values.values(),
                    labels=values.keys(),
                    alpha=0.85,
                    step="post",
                    colors=[type_colors.get(name, "#6a9a9d") for name in values],
                )
                ax.legend(loc="upper left", fontsize=6)
            ax.set_title(f"{game.title()} / {LABELS[j]}", fontsize=10)
            ax.set_xlabel("Profile time (s)", fontsize=8)
            ax.set_ylabel("Live heap (MiB)", fontsize=8)
            ax.spines[["top", "right"]].set_visible(False)
            in_table = False
            for line in (directory / "solitaire-bench.prof").read_text().splitlines():
                if line.startswith("COST CENTRE"):
                    if in_table:
                        break
                    in_table = True
                    continue
                parts = line.split()
                if in_table and len(parts) >= 5:
                    try:
                        time_pct, allocation_pct = float(parts[-2]), float(parts[-1])
                    except ValueError:
                        continue
                    hotspots.append(
                        {
                            "game": game,
                            "algorithm": algorithm,
                            "cost_centre": parts[0],
                            "module": parts[1],
                            "source": " ".join(parts[2:-2]),
                            "time_percent": time_pct,
                            "allocation_percent": allocation_pct,
                        }
                    )
    fig.suptitle(
        "GHC -hy heap profiles: median solved trial, or median trial when none solved\n"
        "Separate profiling build; requested sampling interval 20 ms; scales vary by panel",
        fontsize=14,
    )
    save_figure(fig, output / "heap-profiles")
    with (output / "hotspots.csv").open("w") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(hotspots[0]))
        writer.writeheader()
        writer.writerows(hotspots)


def main() -> None:
    """Render figures from a completed benchmark directory."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    plt.rcParams.update({"font.family": "DejaVu Sans", "font.size": 10, "svg.fonttype": "none"})
    comparison(args.output)
    profiles(args.output)


if __name__ == "__main__":
    main()
