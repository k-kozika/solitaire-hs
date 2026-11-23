#!/usr/bin/env python3
"""Compare cumulative solver stages on paired seeds, with regressions visible."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
from typing import Any

GAMES = ("klondike", "spider", "freecell")


def trials(stage: Path) -> dict[tuple[str, int], dict[str, Any]]:
    """Load one complete stage keyed by game and exact deal seed."""
    rows = [json.loads(s) for s in (stage / "results.jsonl").read_text().splitlines()]
    assert len(rows) == 90 and len({(r["game"], r["seed"]) for r in rows}) == 90
    return {(r["game"], r["seed"]): r for r in rows}


def paired(left: dict, right: dict, game: str) -> dict[str, Any]:
    """Compare success sets, then time/actions only for the same solved deals."""
    keys = [k for k in left if game == "all" or k[0] == game]
    a = {k for k in keys if left[k]["status"] == "Victory"}
    b = {k for k in keys if right[k]["status"] == "Victory"}
    both = sorted(a & b)
    old_time = sum(left[k]["process_seconds"] for k in both)
    new_time = sum(right[k]["process_seconds"] for k in both)
    old_actions = sum(left[k]["actions"] for k in both)
    new_actions = sum(right[k]["actions"] for k in both)
    ids = lambda selected: [
        {"game": k[0], "seed": k[1], "index": right[k]["index"]}
        for k in sorted(selected)
    ]
    return {
        "game": game,
        "common_solved": len(both),
        "gained": ids(b - a),
        "lost": ids(a - b),
        "old_common_seconds": old_time,
        "new_common_seconds": new_time,
        "common_speedup": old_time / new_time if new_time else None,
        "old_common_actions": old_actions,
        "new_common_actions": new_actions,
        "common_actions_reduction_percent": 100
        * (old_actions - new_actions)
        / old_actions
        if old_actions
        else None,
        "fewer_actions": sum(right[k]["actions"] < left[k]["actions"] for k in both),
        "equal_actions": sum(right[k]["actions"] == left[k]["actions"] for k in both),
        "more_actions": sum(right[k]["actions"] > left[k]["actions"] for k in both),
    }


def main() -> None:
    """Create a rolling stage report and comparison data for completed stages."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    args = parser.parse_args()
    root = args.root
    stages = [p for p in sorted(root.glob("0*-*")) if (p / "summary.json").exists()]
    assert stages and stages[0].name == "00-baseline"
    rows = {p.name: trials(p) for p in stages}
    baseline = rows[stages[0].name]
    if "02-deduplicate" in rows:
        fields = [
            "status",
            "actions",
            "solution",
            "expansions",
            "branch_expansions",
            "closure_scans",
            "closure_moves",
            "generated_transitions",
            "peak_frontier",
            "peak_visited",
            "best_progress",
            "recoveries",
            "recovered_nodes",
            "peak_reserve",
        ]
        before, after = rows["01-recovery"], rows["02-deduplicate"]
        mismatches = [
            {
                "game": key[0],
                "seed": key[1],
                "fields": [f for f in fields if before[key][f] != after[key][f]],
            }
            for key in before
            if any(before[key][f] != after[key][f] for f in fields)
        ]
        (root / "trace-equivalence.json").write_text(
            json.dumps(
                {"trials": len(before), "fields": fields, "mismatches": mismatches},
                indent=2,
            )
            + "\n"
        )
        assert not mismatches, "The duplicate optimization changed a search trace"
    comparisons = []
    for index, stage in enumerate(stages[1:], 1):
        current = rows[stage.name]
        assert current.keys() == baseline.keys()
        for label, previous in (
            ("baseline", baseline),
            ("previous", rows[stages[index - 1].name]),
        ):
            for game in (*GAMES, "all"):
                comparisons.append(
                    {
                        "stage": stage.name,
                        "against": label,
                        **paired(previous, current, game),
                    }
                )
    (root / "paired.json").write_text(json.dumps(comparisons, indent=2) + "\n")
    common = set(baseline)
    for stage in stages:
        common &= {k for k, r in rows[stage.name].items() if r["status"] == "Victory"}
    cohort = []
    for stage in stages:
        data = rows[stage.name]
        cohort.append(
            {
                "stage": stage.name,
                "trials": len(common),
                "seconds": sum(data[k]["process_seconds"] for k in common),
                "actions": sum(data[k]["actions"] for k in common),
            }
        )
    (root / "common-cohort.json").write_text(json.dumps(cohort, indent=2) + "\n")
    lines = [
        "# 共通探索・4段階の累積改善",
        "",
        (
            "①順位スライスへの戻り探索 → ②評価前の重複判定 → ③最少手数の到達保持 → "
            "④連結の代案・候補の多様化の順に変更し、各段階のソースと実測値を保存する。"
        ),
        "",
        "| 段階 | Klondike /30 | Spider /30 | FreeCell /30 | 合計 /90 | 全実行の合計秒 | 最大RSS MiB |",
        "|---|---:|---:|---:|---:|---:|---:|",
    ]
    summaries = {}
    for stage in stages:
        summary = json.loads((stage / "summary.json").read_text())
        summaries[stage.name] = {s["game"]: s for s in summary}
        s = summaries[stage.name]
        lines.append(
            f"| [{stage.name}]({stage.name}/summary.csv) | {s['klondike']['solved']} | "
            f"{s['spider']['solved']} | {s['freecell']['solved']} | {s['all']['solved']} | "
            f"{s['all']['total_seconds']:.3f} | {s['all']['max_peak_rss_mib']:.2f} |"
        )
    if len(stages) == 5:
        ranked = summaries["03-shortest"]["all"]
        final = summaries["04-diverse"]["all"]
        old = summaries["00-baseline"]["all"]
        rank_pair = next(
            c
            for c in comparisons
            if c["stage"] == "03-shortest"
            and c["against"] == "baseline"
            and c["game"] == "all"
        )
        final_pair = next(
            c
            for c in comparisons
            if c["stage"] == "04-diverse"
            and c["against"] == "baseline"
            and c["game"] == "all"
        )
        lines += [
            "",
            (
                "推奨既定値は③までの`RankedBeam`。既存の成功を維持し、時間とメモリのバランスがよい。"
                "④の`DiverseBeam`は解決件数と手数では有利だが、Spiderの回帰と時間・メモリの増加があるため選択式で残す。"
            ),
            "",
            (
                f"- ③：{old['solved']}→{ranked['solved']}件、既存成功の回帰{len(rank_pair['lost'])}件。共通成功56盤面の時間"
                f"{rank_pair['old_common_seconds']:.3f}→{rank_pair['new_common_seconds']:.3f}秒"
                f"（{100 * (1 - 1 / rank_pair['common_speedup']):.2f}%減）。最大RSSは"
                f"{100 * (1 - ranked['max_peak_rss_mib'] / old['max_peak_rss_mib']):.2f}%減。"
            ),
            (
                f"- ④：{old['solved']}→{final['solved']}件、新規成功{len(final_pair['gained'])}件・回帰{len(final_pair['lost'])}件。"
                f"共通成功{final_pair['common_solved']}盤面の手数は{final_pair['common_actions_reduction_percent']:.2f}%減。"
                f"全90実行の時間は{100 * (final['total_seconds'] / old['total_seconds'] - 1):.2f}%増、"
                f"最大RSSは{100 * (final['max_peak_rss_mib'] / old['max_peak_rss_mib'] - 1):.2f}%増。"
            ),
            (
                "- FreeCellは④で30/30。連結代案は0回なので、このゲームの変化は候補の多様化による。"
                "Spiderの④は11/30で、③の14/30を下回った。"
            ),
            "",
            "![段階別の比較](comparison.png)",
            "",
            "## ゲーム別の秒数",
            "",
            "| ゲーム | 元:30件の合計秒 | ③:合計秒 | ④:合計秒 | 元:成功時の中央値秒 | ③:中央値秒 | ④:中央値秒 |",
            "|---|---:|---:|---:|---:|---:|---:|",
        ]
        for game in GAMES:
            a, b, c = (
                summaries[s][game] for s in ("00-baseline", "03-shortest", "04-diverse")
            )
            lines.append(
                f"| {game} | {a['total_seconds']:.3f} | {b['total_seconds']:.3f} | {c['total_seconds']:.3f} | "
                f"{a['solved_median_seconds']:.3f} | {b['solved_median_seconds']:.3f} | {c['solved_median_seconds']:.3f} |"
            )
        lines += [
            "",
            "成功時の中央値は各段階で成功した集合の分布であり、同じ盤面の速度比較ではない。",
        ]
    lines += [
        "",
        "## GHC RTSのプロファイリング集計",
        "",
        "| 段階 | 累積割り当てGiB | GC秒 | 平均ピークRSS MiB | 短い到達への置換回数 | 採用した連結前代案回数 |",
        "|---|---:|---:|---:|---:|---:|",
    ]
    for stage in stages:
        s = summaries[stage.name]["all"]
        lines.append(
            f"| {stage.name} | {s['allocated_gib']:.2f} | {s['gc_seconds']:.3f} | "
            f"{s['mean_peak_rss_mib']:.2f} | {s['shorter_replacements']} | {s['closure_alternatives']} |"
        )
    lines += [
        "",
        (
            "累積割り当ては各実行中に確保した領域の総和で、同時使用メモリではない。"
            "RTS統計と探索カウンタを全450実行で記録し、関数別のCPUコストセンタープロファイルは今回追加採取していない。"
        ),
    ]
    lines += [
        "",
        "総時間は未解決・上限到達も含む。各段階で解決集合が異なるため、速度・手数は同じ盤面でも比較する。",
        "",
        f"## 全{len(stages)}段階で解けた同じ{len(common)}盤面",
        "",
        "| 段階 | 合計秒 | 手数合計 |",
        "|---|---:|---:|",
    ]
    for s in cohort:
        lines.append(f"| {s['stage']} | {s['seconds']:.3f} | {s['actions']} |")
    lines += [
        "",
        "## 各変更の実装",
        "",
        (
            "1. 4層ごとに次点2スライスと訪問集合の共有スナップショットを保留。候補消尽・深さ上限時に戻る。"
            "最大32チェックポイント・4,096保留ノード・32回の戻り・経路内2回の順位逸脱。作業上限は共用。"
        ),
        (
            "2. 勝利確認・状態キー・重複判定を先に行い、残す候補だけをスコア化。"
            "[90件の全手順・探索カウンタの一致検証](trace-equivalence.json)。"
        ),
        (
            "3. ノードに連結を含む実手数gを保持。同一層では最小gを残し、既訪問でもgが改善すれば再展開。"
            "同手数は先着を維持。保留から戻る場合も最良gのスナップショットを復元する。"
        ),
        (
            "4. 連結を実行する前の盤面も共通候補プールへ追加し、次の展開で連結先・配札などを選び直せるようにする。"
            "各stock phase内で評価上位32件＋未代表の特徴を優先する32件。特徴は進捗・裏枚数・空き場・2種の隣接数。"
            "特徴は状態の同一性判定には使わず、総保持幅64を維持する。"
        ),
        "",
        (
            "①〜③は`RankedBeam`、④まで含む方式は`DiverseBeam`として同じ共通エンジンから選択できる。"
            "④は連結代案と多様化の組合せとして1段階で測っており、両者個別の寄与はこの実験では分離しない。"
        ),
    ]
    if comparisons:
        final = stages[-1].name
        lines += [
            "",
            f"## {final} と比較元の差",
            "",
            "| ゲーム | 新たに解けた | 解けなくなった | 共通解決数 | 共通盤面の速度比 | 共通盤面の手数削減率 |",
            "|---|---:|---:|---:|---:|---:|",
        ]
        for game in (*GAMES, "all"):
            row = next(
                c
                for c in comparisons
                if c["stage"] == final
                and c["against"] == "baseline"
                and c["game"] == game
            )
            speed = (
                f"{row['common_speedup']:.3f}倍"
                if row["common_speedup"] is not None
                else "—"
            )
            reduction = (
                f"{row['common_actions_reduction_percent']:.2f}%"
                if row["common_actions_reduction_percent"] is not None
                else "—"
            )
            lines.append(
                f"| {game} | {len(row['gained'])} | {len(row['lost'])} | {row['common_solved']} | {speed} | {reduction} |"
            )
    lines += [
        "",
        "## 条件と記録",
        "",
        "- 元の30シードを各ゲームで共用。全段階で同じ固定シャッフル順、CPU 0で逐次実行。各条件1回。",
        "- Native GHC 9.10.3 / -O2。作業上限500,000回、幅64、深さ500、各実行30秒、GHCヒープ512 MiB。",
        "- 連結のない場合も論理的なスキャンの数え方を維持し、予算変更による見かけの改善を混ぜない。",
        "- 勝利手順は全件、エンジンのapplyActionで再生してwonを確認。ゲーム名による探索分岐は加えない。",
        "- 各段階のmetadata.jsonとsource/に設定・ソース・実行ファイルのハッシュを保存。",
        "- 各段階のresults.jsonlに手順とRTS統計、results.csvに数値、runs/に全実行ログを保存。",
        "- [前段階・比較元との全ペア比較と回帰シード](paired.json) / [固定の共通解決集合](common-cohort.json)",
        "- 経過時間はプロセス起動〜終了。速度比は同じ成功盤面の時間合計の比較。単回計測の小差は断定しない。",
        "- 元の30シード上での結果。未使用シードでの一般化性能は、この段階比較ではまだ確認していない。",
        "- 保留上限や貪欲連結があるため完全性・最短性の保証はない。未解決は解なしの証明ではない。",
    ]
    (root / "README.md").write_text("\n".join(lines) + "\n")
    print(f"Compared {len(stages)} stages; fixed common solved cohort={len(common)}")


if __name__ == "__main__":
    main()
