#!/usr/bin/env python3
"""Render standalone figures from reviewed follow-up experiment summaries."""
from __future__ import annotations
import json
from pathlib import Path
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np

ROOT = Path(__file__).resolve().parents[1]
STUDY = ROOT / "benchmarks/2026-11-23-followup-study"
COLORS = {"baseline": "#687686", "diversity": "#7759ae", "mechanics": "#27876c",
    "key-bytes": "#557fb1", "feature-share": "#71949e", "compact": "#2f668c",
    "portfolio": "#c88635", "paged-recovery": "#af5960", "selected-speed": "#27876c",
    "selected-search": "#7759ae", "session-plan": "#27876c"}


def load(name: str):
    return json.loads((STUDY / name).read_text())


def save(fig, name: str) -> None:
    fig.savefig(STUDY / f"{name}.svg", bbox_inches="tight")
    fig.savefig(STUDY / f"{name}.png", bbox_inches="tight", dpi=160)
    plt.close(fig)


def main() -> None:
    plt.rcParams.update({"font.size": 10, "axes.spines.top": False, "axes.spines.right": False,
        "figure.facecolor": "white", "axes.facecolor": "white", "savefig.facecolor": "white"})
    (STUDY / "plot-environment.json").write_text(json.dumps({"matplotlib": matplotlib.__version__,
        "numpy": np.__version__}, indent=2) + "\n")
    rows = [r for r in load("main/summary.json") if r["game"] == "all"]
    timing = [r for r in load("timing/timing-analysis.json") if r["variant"] != "baseline"]
    timing += [r for r in load("auto-shared-timing/timing-analysis.json") if r["variant"] == "auto-shared"]
    timing += [r for r in load("diversity-timing/timing-analysis.json") if r["variant"] == "diversity-features"]
    fig, axes = plt.subplots(1, 2, figsize=(12, 5.4), layout="constrained")
    labels = [r["variant"] for r in rows]
    axes[0].barh(labels, [r["solved"] for r in rows], color=[COLORS[v] for v in labels])
    for i, r in enumerate(rows):
        axes[0].text(r["solved"] + .5, i, str(r["solved"]), va="center")
    axes[0].invert_yaxis()
    axes[0].set(xlim=(0, rows[0]["trials"]), xlabel="Solved deals (same 65 selected deals)",
        title="Search behavior: 500,000 work units")
    y = np.arange(len(timing))
    mid = np.array([r["geometric_speedup"] for r in timing])
    low = np.array([r["bootstrap_95"][0] for r in timing])
    high = np.array([r["bootstrap_95"][1] for r in timing])
    axes[1].errorbar(mid, y, xerr=[mid-low, high-mid], fmt="o", color="#27876c", capsize=3)
    axes[1].set_yticks(y, [r["variant"].replace("diversity-features", "features (vs diversity)") for r in timing])
    axes[1].invert_yaxis()
    axes[1].axvline(1, color="#8b929b", linestyle="--", linewidth=1)
    axes[1].set(xlabel="Paired native speedup (own reference / variant)", title="6 diagnostic deals × 3 repeats")
    axes[1].grid(axis="x", alpha=.15)
    save(fig, "comparison")

    profiles = load("profile-analysis.json")
    cases = [("klondike", 4), ("klondike", 11), ("spider", 12), ("spider", 13), ("freecell", 22), ("freecell", 27)]
    categories = ["automatic", "closure_join", "legal_transitions", "state_key", "features", "duplicate_offer", "comparison", "other"]
    palette = ["#b87532", "#c69b57", "#407d9c", "#7759ae", "#4e9b7c", "#9ba349", "#838ba5", "#b9bdc4"]
    fig, axes = plt.subplots(3, 2, figsize=(12, 8), layout="constrained")
    for ax, (game, index) in zip(axes.flat, cases):
        group = [next(r for r in profiles if r["suite"] == "profiles" and r["variant"] == v and r["game"] == game and r["index"] == index)
            for v in ["baseline", "mechanics", "compact"]]
        left = np.zeros(len(group))
        totals = [sum(v["cpu_percent"] for v in r["categories"].values()) for r in group]
        for cat, color in zip(categories, palette):
            values = [100 * r["categories"].get(cat, {}).get("cpu_percent", 0) / total for r, total in zip(group, totals)]
            ax.barh([r["variant"] for r in group], values, left=left, color=color, label=cat)
            left += values
        ax.invert_yaxis()
        ax.set(xlim=(0, 100), xlabel="Exclusive CPU ticks (%; separately profiled build)", title=f"{game} / index {index}")
    handles, labels = axes.flat[0].get_legend_handles_labels()
    fig.legend(handles, labels, loc="outside lower center", ncol=4, frameon=False)
    save(fig, "profiles")

    for suite, name, title in [("holdout", "validation", "New seeds: 500,000 work units"),
        ("equal-time", "equal-time", "New seeds: 3-second process deadline")]:
        if not (STUDY / suite / "summary.json").exists():
            continue
        rows = [r for r in load(f"{suite}/summary.json") if r["game"] != "all"]
        variants = list(dict.fromkeys(r["variant"] for r in rows))
        games = list(dict.fromkeys(r["game"] for r in rows))
        fig, ax = plt.subplots(figsize=(11, 4.5), layout="constrained")
        x = np.arange(len(games))
        width = .8 / len(variants)
        for j, variant in enumerate(variants):
            group = [next(r for r in rows if r["variant"] == variant and r["game"] == game) for game in games]
            bars = ax.bar(x + (j - (len(variants)-1)/2) * width, [r["solved"] for r in group],
                width, color=COLORS.get(variant, "#7759ae"), label=variant)
            ax.bar_label(bars, fontsize=9)
        ax.set_xticks(x, [g.replace("grandfathers-clock", "clock") for g in games])
        ax.set(ylabel="Solved deals", ylim=(0, group[0]["trials"] + 3), title=title)
        ax.legend(frameon=False, ncol=len(variants), loc="upper left")
        save(fig, name)


if __name__ == "__main__":
    main()
