#!/usr/bin/env python3
"""Render standalone comparison and diagnostic charts with matplotlib."""

from __future__ import annotations

import json
import sys
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np

ROOT = Path(__file__).resolve().parents[1]
STUDY = ROOT / "benchmarks/2026-11-23-next-study"
ORDER = [
    "baseline",
    "routes",
    "key-plan",
    "closure-priority",
    "closure-cache",
    "recovery-schedule",
    "recovery-cap",
    "score-space",
    "diversity-only",
    "closure-only",
    "closure-reserve",
    "diverse",
]
COLORS = ["#2563eb", "#d97706", "#0f766e"]


def main() -> None:
    """Plot solved sets, paired native speed, and exclusive profiler attribution."""
    plt.rcParams.update(
        {
            "font.size": 10,
            "axes.spines.top": False,
            "axes.spines.right": False,
            "svg.fonttype": "none",
        }
    )
    rows = json.loads((STUDY / "main/summary.json").read_text())
    by = {(r["variant"], r["game"]): r for r in rows}
    fig, axes = plt.subplots(
        1,
        2,
        figsize=(14, 6.2),
        gridspec_kw={"width_ratios": [1.3, 1]},
        layout="constrained",
    )
    y = np.arange(len(ORDER))
    left = np.zeros(len(ORDER))
    for game, color in zip(["klondike", "spider", "freecell"], COLORS, strict=True):
        values = [by[(v, game)]["solved"] for v in ORDER]
        axes[0].barh(y, values, left=left, color=color, label=game, height=0.72)
        for i, value in enumerate(values):
            axes[0].text(
                left[i] + value / 2,
                i,
                str(value),
                color="white",
                va="center",
                ha="center",
                fontsize=9,
            )
        left += values
    for i, total in enumerate(left):
        axes[0].text(total + 0.5, i, str(int(total)), va="center")
    axes[0].set(
        yticks=y,
        yticklabels=ORDER,
        xlim=(0, 90),
        xlabel="Solved deals / 90",
        title="Independent variants · same 500,000 work budget",
    )
    axes[0].invert_yaxis()
    fig.legend(
        *axes[0].get_legend_handles_labels(),
        ncol=3,
        loc="outside lower center",
        frameon=False,
    )
    speed = [by[(v, "all")]["common_speedup"] for v in ORDER]
    axes[1].barh(
        y,
        speed,
        color=["#64748b" if v == "baseline" else "#2563eb" for v in ORDER],
        height=0.72,
    )
    for i, value in enumerate(speed):
        axes[1].text(value + 0.02, i, f"{value:.2f}x", va="center")
    axes[1].axvline(1, color="#475569", linewidth=1, linestyle="--")
    axes[1].set(
        yticks=y,
        yticklabels=ORDER,
        xlim=(0, max(speed) * 1.18),
        xlabel="Baseline seconds / variant seconds",
        title="Native speed on each variant's common solved cohort",
    )
    axes[1].invert_yaxis()
    fig.suptitle("RankedBeam follow-up: success and speed", fontsize=15)
    for extension in ["svg", "png"]:
        fig.savefig(STUDY / f"comparison.{extension}", dpi=170)
    plt.close(fig)
    plot_profiles()
    if (STUDY / "holdout/summary.json").exists() and (
        STUDY / "equal-time/summary.json"
    ).exists():
        plot_validation()


def plot_profiles() -> None:
    """Draw the completed diagnostic profiles independently of native suites."""
    plt.rcParams.update(
        {
            "font.size": 10,
            "axes.spines.top": False,
            "axes.spines.right": False,
            "svg.fonttype": "none",
        }
    )
    profiles = [
        r
        for r in json.loads((STUDY / "profile-analysis.json").read_text())
        if r["variant"] == "baseline"
    ]
    profiles.sort(
        key=lambda r: (["klondike", "spider", "freecell"].index(r["game"]), r["index"])
    )
    categories = [
        "legal_transitions",
        "closure_join",
        "state_key",
        "score_and_profile",
        "duplicate_and_offer",
        "closure_other",
        "other",
    ]
    colors = [
        "#2563eb",
        "#d97706",
        "#0f766e",
        "#9333ea",
        "#be185d",
        "#a16207",
        "#94a3b8",
    ]
    fig, ax = plt.subplots(figsize=(12, 4.8), layout="constrained")
    bottom = np.zeros(len(profiles))
    totals = [
        sum(r["categories"].get(name, {}).get("cpu_percent", 0) for name in categories)
        for r in profiles
    ]
    for name, color in zip(categories, colors, strict=True):
        values = [
            100 * r["categories"].get(name, {}).get("cpu_percent", 0) / total
            for r, total in zip(profiles, totals, strict=True)
        ]
        ax.bar(
            range(len(profiles)),
            values,
            bottom=bottom,
            color=color,
            label=name.replace("_", " "),
        )
        bottom += values
    ax.set(
        xticks=range(len(profiles)),
        xticklabels=[f"{r['game']}[{r['index']}]\n{r['status']}" for r in profiles],
        ylabel="Share of attributed CPU time (%)",
        ylim=(0, 100),
        title="Baseline cost-centre profiles · seven selected diagnostic deals",
    )
    ax.legend(bbox_to_anchor=(1.01, 1), loc="upper left")
    fig.suptitle(
        "Rounded cost-centre shares normalized to 100%; native runs establish speed",
        fontsize=13,
    )
    for extension in ["svg", "png"]:
        fig.savefig(STUDY / f"profiles.{extension}", dpi=170)
    plt.close(fig)


def plot_validation() -> None:
    """Show held-out success counts under equal work and equal time."""
    held = {
        (r["variant"], r["game"]): r
        for r in json.loads((STUDY / "holdout/summary.json").read_text())
    }
    timed = {
        (r["variant"], r["game"]): r
        for r in json.loads((STUDY / "equal-time/summary.json").read_text())
    }
    games = ["klondike", "spider", "freecell", "golf", "yukon", "grandfathers-clock"]
    labels = ["Klondike", "Spider", "FreeCell", "Golf", "Yukon", "Grandfather's\nClock"]
    fig, axes = plt.subplots(
        1,
        2,
        figsize=(13.5, 4.8),
        gridspec_kw={"width_ratios": [1.6, 1]},
        layout="constrained",
    )
    x = np.arange(len(games))
    for offset, variant, color, label in [
        (-0.19, "baseline", "#2563eb", "RankedBeam"),
        (0.19, "final-search", "#d97706", "Diversity only + speed changes"),
    ]:
        values = [held[(variant, game)]["solved"] for game in games]
        bars = axes[0].bar(x + offset, values, 0.36, color=color, label=label)
        axes[0].bar_label(bars, padding=3)
    axes[0].set(
        xticks=x,
        xticklabels=labels,
        yticks=[0, 10, 20, 30],
        ylim=(0, 33),
        ylabel="Solved / 30 per game",
        title="Unseen deals · same 500,000 work limit",
    )
    axes[0].legend(loc="upper left", bbox_to_anchor=(0, -0.15), frameon=False)
    variants = ["baseline", "routes-key", "final-search"]
    values = [timed[(variant, "all")]["solved"] for variant in variants]
    bars = axes[1].bar(
        range(3), values, color=["#2563eb", "#0f766e", "#d97706"], width=0.6
    )
    axes[1].bar_label(bars, padding=4)
    axes[1].set(
        xticks=range(3),
        xticklabels=["Ranked", "Speed\nchanges", "Speed +\ndiversity"],
        yticks=[0, 10, 20, 30],
        ylim=(0, 33),
        ylabel="Solved / 30 game/deal pairs",
        title="Same 3-second process deadline",
    )
    axes[1].text(
        0.5,
        -0.15,
        "10 held-out seeds × 3 original games",
        transform=axes[1].transAxes,
        ha="center",
        va="top",
    )
    fig.suptitle("Held-out validation: faster search and broader coverage", fontsize=14)
    for extension in ["svg", "png"]:
        fig.savefig(STUDY / f"validation.{extension}", dpi=170)
    plt.close(fig)


if __name__ == "__main__":
    if "--profiles-only" in sys.argv:
        plot_profiles()
    else:
        main()
