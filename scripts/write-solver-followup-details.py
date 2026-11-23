#!/usr/bin/env python3
"""Produce inspectable Markdown tables from the audited raw summaries."""
from __future__ import annotations
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
STUDY = ROOT / "benchmarks/2026-11-23-followup-study"


def load(name: str):
    return json.loads((STUDY / name).read_text())


def table(headers: list[str], rows: list[list[object]]) -> str:
    return "\n".join(["| " + " | ".join(headers) + " |",
        "| " + " | ".join("---" for _ in headers) + " |",
        *("| " + " | ".join(map(str, row)) + " |" for row in rows)]) + "\n"


def main() -> None:
    text = "# 現行版を起点とする独立比較\n\n"
    for suite, title in [("main", "Beam：同じ65盤面・作業500,000"), ("ordinary", "通常ソルバー：同じ60盤面・2500展開")]:
        rows = [r for r in load(f"{suite}/summary.json") if r["game"] == "all"]
        text += f"## {title}\n\n"
        text += table(["条件", "解決 / 試行", "新規 / 回帰", "共通成功の時間比", "全実行秒", "割り当てGiB", "GC秒", "最大RSS MiB", "トレース不一致"],
            [[r["variant"], f"{r['solved']}/{r['trials']}", f"{r['new_wins']} / {r['lost_wins']}",
                f"{r['common_speedup']:.3f}×" if r["common_speedup"] else "—", f"{r['total_process_seconds']:.2f}",
                f"{r['allocated_gib']:.2f}", f"{r['gc_seconds']:.2f}", f"{r['max_rss_mib']:.2f}", r["trace_mismatches"]] for r in rows])
        text += f"\n[全実行]({suite}/results.jsonl) / [条件・バイナリ・ソースハッシュ]({suite}/metadata.json) / [盤面別差分]({suite}/paired.json)\n\n"
        rows = [r for r in load(f"{suite}/summary.json") if r["game"] != "all"]
        text += table(["ゲーム", "条件", "解決 / 試行", "新規 / 回帰", "全実行秒"],
            [[r["game"], r["variant"], f"{r['solved']}/{r['trials']}", f"{r['new_wins']} / {r['lost_wins']}",
                f"{r['total_process_seconds']:.2f}"] for r in rows]) + "\n"
    text += "共通成功の時間比は同じ成功盤面での探索内時間合計の比（比較元 / 条件）。探索方針が違う行は探索量・手順も異なり、純粋な速度効果ではない。\n\n"
    text += "割り当ては累積値で、同時使用メモリではない。GC統計は探索後の採取GCを含むが独立した再生は含まない。Beamと通常ソルバーでは作業単位・予算が違うため、両表を直接順位付けしない。\n"
    (STUDY / "MAIN.md").write_text(text)

    text = "# 同じ探索を繰り返した速度比較\n\n各盤面・各反復の対応時間比を計算し、盤面ごとに3反復の中央値を取った後、盤面間の幾何平均を取る。区間は盤面を単位に10,000回bootstrapした95%区間。診断例は無作為標本ではなく、全配札への一般化を保証しない。\n\n"
    for suite, title in [("timing", "RankedBeamの速度変更"), ("auto-shared-timing", "自動処理の計画を連結からも再利用"), ("diversity-timing", "多様化時の特徴共有"), ("ordinary-timing", "通常ソルバー"), ("session-threaded-timing", "通常ソルバー：計画への余分なMap参照を除去")]:
        if not (STUDY / suite / "timing-analysis.json").exists():
            continue
        rows = load(f"{suite}/timing-analysis.json")
        text += f"## {title}\n\n"
        text += table(["条件", "盤面", "反復", "幾何平均速度比", "盤面bootstrap 95%区間", "トレース不一致"],
            [[r["variant"], r["cases"], "/".join(map(str, sorted(set(r["repeats"])))), f"{r['geometric_speedup']:.3f}×",
                f"{r['bootstrap_95'][0]:.3f}–{r['bootstrap_95'][1]:.3f}", r["trace_mismatches"]] for r in rows])
        text += f"\n[全反復]({suite}/results.jsonl) / [盤面別速度比]({suite}/timing-analysis.json) / [条件]({suite}/metadata.json)\n\n"
    (STUDY / "TIMING.md").write_text(text)

    text = "# 関数別プロファイリング\n\n別ビルドの`-O2 -prof`で、全関数は`-fprof-auto`、粗粒度版は明示的SCC、最適化後のSCC版は`-fprof-late`を使う。共通の実行オプションは`-p -hy -i0.02`。[計測方式の比較](PROFILE-METHOD.md)。以下は関数呼び出し木の**個別コスト**を分類し、継承コストの二重計上を避けたCPU tick比率。通常版の速度向上率ではない。丸め誤差のため行の合計が100%からずれる。\n\n"
    text += "![全関数profileのCPU内訳](profiles.png)\n\n図は丸め誤差を100%へ正規化し、下表とJSONは元の丸め値を保つ。\n\n"
    profiles = load("profile-analysis.json")
    for suite, title in [("profiles", "Beam：全関数"), ("late-profiles", "Beam：最適化後のSCC"), ("ordinary-profiles", "通常ソルバー：全関数"), ("ordinary-coarse-profiles", "通常ソルバー：粗粒度SCC"), ("ordinary-late-profiles", "通常ソルバー：最適化後のSCC"), ("selected-profiles", "追加した速度変更")]:
        group = [r for r in profiles if r["suite"] == suite]
        if not group:
            continue
        text += f"## {title}\n\n"
        if "late" in suite:
            text += "最適化で小関数がインライン化されると呼び出し側へ帰属するため、全関数版の分類列と直接比較せず、元のcost centre名を示す。生成された`<no location info>`の行も解析に含める。\n\n"
            text += table(["ゲーム / index", "条件", "個別CPUの上位3 cost centre", "手順・カウンタ差", "元データ"],
                [[f"{r['game']} / {r['index']}", r["variant"],
                    "; ".join(f"`{c['name']}` {c['cpu_percent']:.1f}%" for c in r["cost_centres"][:3]),
                    len(r["trace_mismatches"]), f"[prof]({r['path']}) / [heap]({Path(r['path']).with_suffix('.hp')})"] for r in group]) + "\n"
            continue
        keys = ["legal_transitions", "automatic", "closure_join", "state_key", "features", "session_key", "session_management", "comparison"]
        text += table(["ゲーム / index", "条件", "合法手", "自動処理", "連結の残り", "キー", "特徴", "通常キー", "セッション管理", "残りの比較", "手順・カウンタ差", "元データ"],
            [[f"{r['game']} / {r['index']}", r["variant"],
                *[f"{r['categories'].get(k, {}).get('cpu_percent', 0):.1f}%" for k in keys],
                len(r["trace_mismatches"]), f"[prof]({r['path']}) / [heap]({Path(r['path']).with_suffix('.hp')})"] for r in group]) + "\n"
    text += "`automatic`は合法手生成中・連結中などの自動処理を呼び出し元から分離した分類。`closure_join`はそれを除いた連結候補の処理である。`comparison`は他の分類へ帰属しないcompareのコストで、特定のMapだけに帰属させていない。全cost centre、割り当て比率、ヒープ型のピークは[解析JSON](profile-analysis.json)に保存した。プロファイルと通常版の全手順・探索カウンタの一致も同JSONで確認できる。\n"
    (STUDY / "PROFILE.md").write_text(text)

    for suite, title in [("holdout", "新しい20シード・全6ゲーム"), ("equal-time", "新しい10シード・全6ゲーム・3秒"), ("ordinary-holdout", "通常ソルバーの新しい10シード・全6ゲーム"), ("session-threaded-validation", "通常ソルバー：計画を引数で渡す新しい60盤面")]:
        if not (STUDY / suite / "summary.json").exists():
            continue
        rows = load(f"{suite}/summary.json")
        text = f"# {title}\n\n"
        text += table(["ゲーム", "条件", "解決 / 試行", "新規 / 回帰", "終了理由", "全実行秒", "割り当てGiB", "最大RSS MiB"],
            [[r["game"], r["variant"], f"{r['solved']}/{r['trials']}", f"{r['new_wins']} / {r['lost_wins']}",
                ", ".join(f"{k}: {v}" for k, v in r["statuses"].items()), f"{r['total_process_seconds']:.2f}",
                f"{r['allocated_gib']:.2f}", f"{r['max_rss_mib']:.2f}"] for r in rows])
        text += f"\n[全実行](results.jsonl) / [全条件](metadata.json) / [盤面別差分](paired.json)。\n"
        if suite == "equal-time":
            text += "\nタイムアウトは未解決として数えている。タイムアウトした実行のRTS最終統計は得られないため、この表の割り当て合計は完了した実行分のみであり、条件間の総割り当て比較には使わない。\n"
        (STUDY / suite / "README.md").write_text(text)


if __name__ == "__main__":
    main()
