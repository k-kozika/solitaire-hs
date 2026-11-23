#!/usr/bin/env python3
"""Plot paired, cumulative beam experiments without mixing solved cohorts."""

from __future__ import annotations

import argparse
import json

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt


def main() -> None:
    """Export a compact overview and a game-by-game comparison."""
    from pathlib import Path

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    args = parser.parse_args()
    root = args.root
    stages = [p for p in sorted(root.glob("0*-*")) if (p / "summary.json").exists()]
    data = [
        {s["game"]: s for s in json.loads((p / "summary.json").read_text())}
        for p in stages
    ]
    cohort = json.loads((root / "common-cohort.json").read_text())
    labels = [
        "Baseline",
        "+ Recovery",
        "+ Early dedup",
        "+ Shortest arrival",
        "+ Alternatives / diversity",
    ][: len(stages)]
    colors = ["#687786", "#367ba7", "#288d85", "#9068ac", "#bd7736"][: len(stages)]
    fig, axes = plt.subplots(2, 3, figsize=(15, 8), layout="constrained")
    metrics = [
        ([d["all"]["solved"] for d in data], "Solved / 90 (higher is better)", ".0f"),
        ([d["all"]["total_seconds"] for d in data], "All trials: total seconds", ".1f"),
        (
            [d["all"]["max_peak_rss_mib"] for d in data],
            "Maximum process RSS (MiB)",
            ".1f",
        ),
        (
            [c["seconds"] for c in cohort],
            f"Same {cohort[0]['trials']} solved deals: seconds",
            ".1f",
        ),
        (
            [c["actions"] for c in cohort],
            f"Same {cohort[0]['trials']} solved deals: actions",
            ".0f",
        ),
        (
            [d["all"]["allocated_gib"] for d in data],
            "Allocated across all trials (GiB)",
            ".1f",
        ),
    ]
    for ax, (values, title, fmt) in zip(axes.flat, metrics, strict=True):
        ax.barh(labels, values, color=colors)
        ax.invert_yaxis()
        ax.set_title(title, loc="left", fontsize=11)
        ax.spines[["top", "right", "left"]].set_visible(False)
        ax.grid(axis="x", alpha=0.2)
        ax.set_axisbelow(True)
        ax.set_xlim(0, max(values) * 1.2)
        for i, value in enumerate(values):
            ax.text(
                value + max(values) * 0.015,
                i,
                format(value, fmt),
                va="center",
                fontsize=10,
            )
    fig.suptitle(
        "Definition-driven solitaire: cumulative changes on the original 30 seeds per game\n"
        "500,000 work units / width 64 / depth 500; one serial run per condition",
        fontsize=14,
    )
    fig.canvas.draw()
    fig.set_layout_engine("none")
    fig.savefig(root / "comparison.svg", bbox_inches="tight")
    fig.savefig(root / "comparison.png", dpi=160, bbox_inches="tight")
    plt.close(fig)


if __name__ == "__main__":
    main()
