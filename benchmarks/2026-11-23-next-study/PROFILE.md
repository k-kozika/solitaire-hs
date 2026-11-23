# 関数別プロファイリングの根拠

GHC 9.10.3 / `-O2 -prof -fprof-auto`、`-p -hy -i0.02` で84件を採取した。対象は以前の診断6例と、現行RankedBeamでも未解決のFreeCell index 2。無作為標本ではない。

**以下はプロファイリング版の診断値であり、通常版の速度改善率ではない。** 計測コードによりインライン化などの最適化も変わり得るため、改善の判断には別ビルドした通常版を使う。

![CPUの処理別内訳](profiles.png)

## 比較元の処理別CPU割合

| ゲーム / index | 結果 | 合法手生成 | 連結候補 | 状態キー | 評価・特徴 | キーの割り当て割合 | 生データ |
|---|---|---:|---:|---:|---:|---:|---|
| klondike / 4 | Victory | 55.2% | 0.0% | 30.7% | 4.6% | 41.4% | [prof](profiles/runs/klondike-04-baseline-0/beam-bench.prof) |
| klondike / 11 | Pruned | 56.2% | 0.0% | 29.7% | 3.0% | 41.9% | [prof](profiles/runs/klondike-11-baseline-0/beam-bench.prof) |
| spider / 12 | Victory | 23.8% | 55.0% | 9.2% | 3.2% | 14.3% | [prof](profiles/runs/spider-12-baseline-0/beam-bench.prof) |
| spider / 13 | ExpansionLimit | 25.4% | 52.8% | 10.1% | 3.2% | 16.5% | [prof](profiles/runs/spider-13-baseline-0/beam-bench.prof) |
| freecell / 2 | Pruned | 60.4% | 0.0% | 23.9% | 7.2% | 38.7% | [prof](profiles-failure/runs/freecell-02-baseline-0/beam-bench.prof) |
| freecell / 22 | Victory | 34.0% | 0.0% | 44.1% | 8.6% | 60.1% | [prof](profiles/runs/freecell-22-baseline-0/beam-bench.prof) |
| freecell / 27 | Victory | 42.4% | 0.0% | 39.0% | 7.4% | 54.8% | [prof](profiles/runs/freecell-27-baseline-0/beam-bench.prof) |

コストセンター木の個別コストを呼び出し元で分類し、継承コストの二重計上を避けた。元の各行が小数1桁に丸められているため、集計は100%から数ポイントずれる。図では合計100%に正規化している。[全数値・ヒープ型](profile-analysis.json) / [集計コード](../../scripts/analyze-beam-next-study.py)。

## 判断に使えること

- Spiderでは連結候補の探索がCPUの約半分。評価関数の計算だけを軽くしても、大部分は残る。
- Klondikeでは合法手生成が約半分、状態キーが約3割。FreeCellの成功例ではキーが約4割。
- Spider index 13では `ruleJoins`、`Pile` の比較、`pileCards`、`pilesIn`、自動回収が上位。`pilesIn` は割り当ての約22%。定義と初期盤面から山集合を再利用する方向に根拠がある。
- キーの試作は一時Mapを作らず符号化する。FreeCell index 22ではキーのCPU割合が約44%→約30%、割り当て割合が約60%→約45%へ変化。ただし全体に対する割合なので、これを速度向上率とは解釈しない。

## 連結キャッシュの実績

| Spider index | 生成合法手 | キャッシュヒット | ヒット / 生成手 | 実計算を省いたスキャン | 論理スキャン中の割合 |
|---|---:|---:|---:|---:|---:|
| 12 | 249,338 | 11,355 | 4.55% | 12,951 | 2.98% |
| 13 | 285,605 | 19,666 | 6.89% | 21,080 | 4.33% |

生成手数には最後に列挙した未処理の後続を含み得るため、上表は厳密な問い合わせ当たりのヒット率ではない。連結後に重複することと、連結前の実盤面が再登場することは別。この実装は後者だけをキャッシュする。

探索内の完全な実盤面キーを使い、4,096エントリで全消去する。連結パターンがない場合は問い合わせを省く。論理スキャンと予算は元のまま。キーの追加生成、Map操作、保持盤面によるGCは通常版で別途測る。

## 保存データ

- [11条件・66件](profiles/results.jsonl) / [キー最適化6件](profiles-key/results.jsonl) / [現行FreeCell未解決例12件](profiles-failure/results.jsonl)
- 各試行ディレクトリに `beam-bench.prof`、`beam-bench.hp`、`stdout.json`、`rts.txt`。
- [6,197盤面のキーバイト同一性](key-equivalence.json) / [ソース・バイナリ・予算の監査](audit.json)
- [実験手順と条件](PROTOCOL.md)
