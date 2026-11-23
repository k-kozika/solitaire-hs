"""Validate the three paired game runs and summarize successful solve times."""

from __future__ import annotations

import csv
import hashlib
import json
import statistics
from pathlib import Path
from typing import Any

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
GAMES = ("klondike", "spider", "freecell")


def distribution(values: list[float]) -> dict[str, float | None]:
    """Summarize a sample, leaving empty success sets explicitly missing."""
    return {
        "min": min(values) if values else None,
        "median": statistics.median(values) if values else None,
        "mean": statistics.mean(values) if values else None,
        "max": max(values) if values else None,
    }


def main() -> None:
    """Check identical seeds/configuration/binaries and export timing summaries."""
    seeds = json.loads((HERE.parent / "2026-11-23/seeds.json").read_text())
    metadata = {game: json.loads((HERE / game / "metadata.json").read_text()) for game in GAMES}
    invariant_fields = (
        "work_limit",
        "beam_width_per_stock_phase",
        "depth_limit",
        "timeout_seconds",
        "heap_limit_mib",
        "cpu",
        "binary_sha256",
        "weights",
        "tie_break_hash_seed",
        "source_sha256",
    )
    for game, meta in metadata.items():
        assert meta["game"] == game and meta["seeds"] == seeds
        for field in invariant_fields:
            assert meta[field] == metadata[GAMES[0]][field], (game, field)
        assert hashlib.sha256(Path(meta["binary"]).read_bytes()).hexdigest() == meta["binary_sha256"]
        for relative, expected in meta["source_sha256"].items():
            assert hashlib.sha256((ROOT / relative).read_bytes()).hexdigest() == expected, relative
    all_rows = []
    summary: list[dict[str, Any]] = []
    for game in GAMES:
        rows = [json.loads(line) for line in (HERE / game / "results.jsonl").read_text().splitlines()]
        assert len(rows) == len(seeds) == 30 and {r["seed"] for r in rows} == set(seeds)
        assert len({r["seed"] for r in rows}) == 30
        assert all(seeds[r["index"]] == r["seed"] for r in rows)
        assert all(r["game"] == game and r["algorithm"] == "beam" for r in rows)
        assert all(r.get("expansions", 0) <= metadata[game]["work_limit"] for r in rows)
        assert not any(r["status"] == "Error" for r in rows)
        solved = [r for r in rows if r["status"] == "Victory"]
        for row in solved:
            assert row["returncode"] == 0
            assert row["solution"].count("Move ") + row["solution"].count("Draw") == row["actions"]
        row_summary = {
            "game": game,
            "trials": len(rows),
            "solved": len(solved),
            "statuses": {s: sum(r["status"] == s for r in rows) for s in sorted({r["status"] for r in rows})},
            "solved_process_seconds": distribution([r["process_seconds"] for r in solved]),
            "solved_search_seconds": distribution([r["search_seconds"] for r in solved]),
            "total_process_seconds": sum(r["process_seconds"] for r in rows),
            "solved_total_process_seconds": sum(r["process_seconds"] for r in solved),
            "unsolved_total_process_seconds": sum(r["process_seconds"] for r in rows if r["status"] != "Victory"),
            "median_actions_solved": statistics.median(r["actions"] for r in solved) if solved else None,
            "mean_peak_rss_mib": statistics.mean(r["peak_rss_kib"] / 1024 for r in rows),
            "max_peak_rss_mib": max(r["peak_rss_kib"] / 1024 for r in rows),
        }
        summary.append(row_summary)
        all_rows.extend(
            {**row, "log_directory": f"{game}/{row['log_directory']}"}
            for row in sorted(rows, key=lambda r: r["index"])
        )
    (HERE / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    fields = sorted({key for row in all_rows for key in row} - {"solution"})
    with (HERE / "results.csv").open("w") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(all_rows)
    lines = [
        "# 共通ビーム探索・同じ30シードのゲーム別実行時間",
        "",
        "ゲームの定義データだけを変更し、同じ実行ファイル・探索設定で各30シードを測定した。",
        "",
        "| ゲーム | 解決 / 30 | 解決時の中央値 秒 | 解決時の平均 秒 | 解決時の最短〜最長 秒 | 30件の総時間 秒 |",
        "|---|---:|---:|---:|---:|---:|",
    ]
    for row in summary:
        timing = row["solved_process_seconds"]
        values = [f"{timing[k]:.3f}" if timing[k] is not None else "—" for k in ("median", "mean", "min", "max")]
        lines.append(
            f"| {row['game']} | {row['solved']} | {values[0]} | {values[1]} | "
            f"{values[2]}〜{values[3]} | {row['total_process_seconds']:.3f} |"
        )
    lines += [
        "",
        "中央値・平均・範囲は**解けたシードだけ**の実行時間。総時間には未解決分も含める。",
        "時間は各ネイティブプロセスの起動から終了までで、盤面生成・解の再生検証・RTS終了処理を含む。",
        "Pythonによる実行管理の時間は含めない。探索内時間は `summary.json` と各実行の `search_seconds` に別途保存した。",
        "",
        "## 共通条件",
        "",
        "- [元の30シード](../2026-11-23/seeds.json)を全ゲームで共用。各条件1回ずつ。",
        "- 共通の `searchBeam` を使用。ゲームによるアルゴリズム・重み・予算の切り替えはない。",
        "- 作業上限500,000回（合法手の全列挙＋連結スキャン）、各配札段階の候補幅64、深さ500。",
        "- 1実行の時間上限30秒、GHCヒープ上限512 MiB、nursery 4 MiB、最大stack 64 MiB。",
        "- GHC 9.10.3 / `-O2`、CPU 0に固定、1プロセスずつ実行。",
        "- ゲームはKlondike→Spider→FreeCellの順。ゲーム内のシード順は固定シャッフルで共通。",
        "- 元のプリセットを使用。Spiderは4スート104枚、Klondikeは1枚めくり・再利用あり。",
        "- 見つけた手順は全件エンジンで再生し、勝利条件を満たすことを確認した。",
        "",
        "## 未解決の終了理由",
        "",
    ]
    for row in summary:
        reasons = ", ".join(f"{s}: {n}" for s, n in row["statuses"].items() if s != "Victory") or "なし"
        lines.append(f"- {row['game']}: {reasons}")
    lines += [
        "",
        "`Pruned` は候補削除後の探索終了または深さ上限、`ExpansionLimit` は作業上限。解なしの証明ではない。",
        "単回のローカル計測であり、別の計測回との小さな時間差は速度差として断定しない。",
        "",
        "## 保存データ",
        "",
        "- [ゲーム別の統計](summary.json) / [全90実行のCSV](results.csv)",
        "- 各ゲームの `results.jsonl` に全手順、`runs/INDEX/rts.txt` にRTS統計を保存。",
        "- [Klondike](klondike/results.csv) / [Spider](spider/results.csv) / [FreeCell](freecell/results.csv)",
        "- 各ゲームの `metadata.json` に設定・実行ファイル・ソースのハッシュを保存。3ゲームすべての一致を検証した。",
        "- [集計と検証コード](analyze.py)",
    ]
    (HERE / "README.md").write_text("\n".join(lines) + "\n")
    print(json.dumps(summary, indent=2))


if __name__ == "__main__":
    main()
