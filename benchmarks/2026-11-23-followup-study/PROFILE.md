# 関数別プロファイリング

別ビルドの`-O2 -prof`で、全関数は`-fprof-auto`、粗粒度版は明示的SCC、最適化後のSCC版は`-fprof-late`を使う。共通の実行オプションは`-p -hy -i0.02`。[計測方式の比較](PROFILE-METHOD.md)。以下は関数呼び出し木の**個別コスト**を分類し、継承コストの二重計上を避けたCPU tick比率。通常版の速度向上率ではない。丸め誤差のため行の合計が100%からずれる。

![全関数profileのCPU内訳](profiles.png)

図は丸め誤差を100%へ正規化し、下表とJSONは元の丸め値を保つ。

## Beam：全関数

| ゲーム / index | 条件 | 合法手 | 自動処理 | 連結の残り | キー | 特徴 | 通常キー | セッション管理 | 残りの比較 | 手順・カウンタ差 | 元データ |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| klondike / 11 | baseline | 26.5% | 7.5% | 0.1% | 41.1% | 4.9% | 0.0% | 0.0% | 1.9% | 0 | [prof](profiles/runs/klondike-11-baseline-0/beam-bench.prof) / [heap](profiles/runs/klondike-11-baseline-0/beam-bench.hp) |
| klondike / 11 | mechanics | 26.1% | 6.9% | 0.1% | 40.4% | 5.6% | 0.0% | 0.0% | 2.0% | 0 | [prof](profiles/runs/klondike-11-mechanics-0/beam-bench.prof) / [heap](profiles/runs/klondike-11-mechanics-0/beam-bench.hp) |
| klondike / 11 | paged-recovery | 25.0% | 9.2% | 0.0% | 40.9% | 4.1% | 0.0% | 0.0% | 1.9% | 0 | [prof](profiles/runs/klondike-11-paged-recovery-0/beam-bench.prof) / [heap](profiles/runs/klondike-11-paged-recovery-0/beam-bench.hp) |
| klondike / 11 | portfolio | 24.6% | 7.9% | 0.0% | 38.6% | 7.6% | 0.0% | 0.0% | 1.9% | 0 | [prof](profiles/runs/klondike-11-portfolio-0/beam-bench.prof) / [heap](profiles/runs/klondike-11-portfolio-0/beam-bench.hp) |
| klondike / 11 | diversity | 25.0% | 8.1% | 0.0% | 36.6% | 9.2% | 0.0% | 0.0% | 1.6% | 0 | [prof](profiles/runs/klondike-11-diversity-0/beam-bench.prof) / [heap](profiles/runs/klondike-11-diversity-0/beam-bench.hp) |
| klondike / 11 | compact | 26.3% | 8.8% | 0.0% | 39.4% | 4.3% | 0.0% | 0.0% | 1.9% | 0 | [prof](profiles/runs/klondike-11-compact-0/beam-bench.prof) / [heap](profiles/runs/klondike-11-compact-0/beam-bench.hp) |
| klondike / 4 | paged-recovery | 27.1% | 9.8% | 0.0% | 35.7% | 7.0% | 0.0% | 0.0% | 2.3% | 0 | [prof](profiles/runs/klondike-04-paged-recovery-0/beam-bench.prof) / [heap](profiles/runs/klondike-04-paged-recovery-0/beam-bench.hp) |
| klondike / 4 | baseline | 24.8% | 8.4% | 0.0% | 36.0% | 7.1% | 0.0% | 0.0% | 1.8% | 0 | [prof](profiles/runs/klondike-04-baseline-0/beam-bench.prof) / [heap](profiles/runs/klondike-04-baseline-0/beam-bench.hp) |
| klondike / 4 | compact | 25.1% | 7.8% | 0.0% | 36.3% | 7.5% | 0.0% | 0.0% | 1.6% | 0 | [prof](profiles/runs/klondike-04-compact-0/beam-bench.prof) / [heap](profiles/runs/klondike-04-compact-0/beam-bench.hp) |
| klondike / 4 | diversity | 22.9% | 7.5% | 0.0% | 30.8% | 19.3% | 0.0% | 0.0% | 1.2% | 0 | [prof](profiles/runs/klondike-04-diversity-0/beam-bench.prof) / [heap](profiles/runs/klondike-04-diversity-0/beam-bench.hp) |
| klondike / 4 | portfolio | 26.6% | 7.7% | 0.1% | 33.7% | 14.7% | 0.0% | 0.0% | 1.7% | 0 | [prof](profiles/runs/klondike-04-portfolio-0/beam-bench.prof) / [heap](profiles/runs/klondike-04-portfolio-0/beam-bench.hp) |
| klondike / 4 | mechanics | 26.1% | 5.9% | 0.1% | 37.7% | 8.3% | 0.0% | 0.0% | 1.7% | 0 | [prof](profiles/runs/klondike-04-mechanics-0/beam-bench.prof) / [heap](profiles/runs/klondike-04-mechanics-0/beam-bench.hp) |
| freecell / 22 | portfolio | 15.4% | 0.1% | 0.0% | 38.7% | 21.2% | 0.0% | 0.0% | 1.8% | 0 | [prof](profiles/runs/freecell-22-portfolio-0/beam-bench.prof) / [heap](profiles/runs/freecell-22-portfolio-0/beam-bench.hp) |
| freecell / 22 | paged-recovery | 17.4% | 0.2% | 0.1% | 42.9% | 14.9% | 0.0% | 0.0% | 1.8% | 0 | [prof](profiles/runs/freecell-22-paged-recovery-0/beam-bench.prof) / [heap](profiles/runs/freecell-22-paged-recovery-0/beam-bench.hp) |
| freecell / 22 | compact | 18.1% | 0.1% | 0.0% | 43.3% | 14.4% | 0.0% | 0.0% | 1.7% | 0 | [prof](profiles/runs/freecell-22-compact-0/beam-bench.prof) / [heap](profiles/runs/freecell-22-compact-0/beam-bench.hp) |
| freecell / 22 | baseline | 18.5% | 0.0% | 0.1% | 43.9% | 13.7% | 0.0% | 0.0% | 1.6% | 0 | [prof](profiles/runs/freecell-22-baseline-0/beam-bench.prof) / [heap](profiles/runs/freecell-22-baseline-0/beam-bench.hp) |
| freecell / 22 | mechanics | 17.9% | 0.2% | 0.0% | 43.5% | 14.8% | 0.0% | 0.0% | 1.7% | 0 | [prof](profiles/runs/freecell-22-mechanics-0/beam-bench.prof) / [heap](profiles/runs/freecell-22-mechanics-0/beam-bench.hp) |
| freecell / 22 | diversity | 12.6% | 0.1% | 0.0% | 37.4% | 28.4% | 0.0% | 0.0% | 1.8% | 0 | [prof](profiles/runs/freecell-22-diversity-0/beam-bench.prof) / [heap](profiles/runs/freecell-22-diversity-0/beam-bench.hp) |
| freecell / 27 | mechanics | 25.8% | 0.2% | 0.0% | 38.4% | 12.7% | 0.0% | 0.0% | 1.3% | 0 | [prof](profiles/runs/freecell-27-mechanics-0/beam-bench.prof) / [heap](profiles/runs/freecell-27-mechanics-0/beam-bench.hp) |
| freecell / 27 | compact | 24.0% | 0.1% | 0.0% | 39.9% | 12.4% | 0.0% | 0.0% | 1.2% | 0 | [prof](profiles/runs/freecell-27-compact-0/beam-bench.prof) / [heap](profiles/runs/freecell-27-compact-0/beam-bench.hp) |
| freecell / 27 | portfolio | 23.2% | 0.1% | 0.0% | 34.5% | 22.7% | 0.0% | 0.0% | 1.5% | 0 | [prof](profiles/runs/freecell-27-portfolio-0/beam-bench.prof) / [heap](profiles/runs/freecell-27-portfolio-0/beam-bench.hp) |
| freecell / 27 | baseline | 24.0% | 0.1% | 0.0% | 40.5% | 12.3% | 0.0% | 0.0% | 2.1% | 0 | [prof](profiles/runs/freecell-27-baseline-0/beam-bench.prof) / [heap](profiles/runs/freecell-27-baseline-0/beam-bench.hp) |
| freecell / 27 | diversity | 14.0% | 0.1% | 0.0% | 34.4% | 28.7% | 0.0% | 0.0% | 1.3% | 0 | [prof](profiles/runs/freecell-27-diversity-0/beam-bench.prof) / [heap](profiles/runs/freecell-27-diversity-0/beam-bench.hp) |
| freecell / 27 | paged-recovery | 25.5% | 0.3% | 0.1% | 37.8% | 12.5% | 0.0% | 0.0% | 1.6% | 0 | [prof](profiles/runs/freecell-27-paged-recovery-0/beam-bench.prof) / [heap](profiles/runs/freecell-27-paged-recovery-0/beam-bench.hp) |
| spider / 13 | baseline | 5.2% | 22.4% | 48.5% | 10.3% | 4.1% | 0.0% | 0.0% | 1.0% | 0 | [prof](profiles/runs/spider-13-baseline-0/beam-bench.prof) / [heap](profiles/runs/spider-13-baseline-0/beam-bench.hp) |
| spider / 13 | diversity | 4.7% | 21.4% | 45.5% | 9.4% | 8.8% | 0.0% | 0.0% | 0.8% | 0 | [prof](profiles/runs/spider-13-diversity-0/beam-bench.prof) / [heap](profiles/runs/spider-13-diversity-0/beam-bench.hp) |
| spider / 13 | compact | 4.5% | 22.5% | 50.1% | 9.2% | 4.2% | 0.0% | 0.0% | 0.8% | 0 | [prof](profiles/runs/spider-13-compact-0/beam-bench.prof) / [heap](profiles/runs/spider-13-compact-0/beam-bench.hp) |
| spider / 13 | paged-recovery | 4.4% | 21.9% | 49.8% | 10.0% | 4.2% | 0.0% | 0.0% | 0.8% | 0 | [prof](profiles/runs/spider-13-paged-recovery-0/beam-bench.prof) / [heap](profiles/runs/spider-13-paged-recovery-0/beam-bench.hp) |
| spider / 13 | mechanics | 5.1% | 15.8% | 53.4% | 10.5% | 4.7% | 0.0% | 0.0% | 0.9% | 0 | [prof](profiles/runs/spider-13-mechanics-0/beam-bench.prof) / [heap](profiles/runs/spider-13-mechanics-0/beam-bench.hp) |
| spider / 13 | portfolio | 5.3% | 19.4% | 46.5% | 9.6% | 6.8% | 0.0% | 0.0% | 0.8% | 0 | [prof](profiles/runs/spider-13-portfolio-0/beam-bench.prof) / [heap](profiles/runs/spider-13-portfolio-0/beam-bench.hp) |
| spider / 12 | baseline | 4.3% | 23.7% | 51.1% | 8.4% | 3.3% | 0.0% | 0.0% | 1.1% | 0 | [prof](profiles/runs/spider-12-baseline-0/beam-bench.prof) / [heap](profiles/runs/spider-12-baseline-0/beam-bench.hp) |
| spider / 12 | compact | 4.1% | 24.1% | 50.2% | 8.5% | 3.6% | 0.0% | 0.0% | 0.8% | 0 | [prof](profiles/runs/spider-12-compact-0/beam-bench.prof) / [heap](profiles/runs/spider-12-compact-0/beam-bench.hp) |
| spider / 12 | paged-recovery | 4.3% | 24.0% | 50.7% | 8.4% | 3.2% | 0.0% | 0.0% | 1.0% | 0 | [prof](profiles/runs/spider-12-paged-recovery-0/beam-bench.prof) / [heap](profiles/runs/spider-12-paged-recovery-0/beam-bench.hp) |
| spider / 12 | portfolio | 3.7% | 21.7% | 47.8% | 8.3% | 5.9% | 0.0% | 0.0% | 0.8% | 0 | [prof](profiles/runs/spider-12-portfolio-0/beam-bench.prof) / [heap](profiles/runs/spider-12-portfolio-0/beam-bench.hp) |
| spider / 12 | diversity | 3.5% | 22.6% | 47.9% | 8.1% | 7.8% | 0.0% | 0.0% | 0.9% | 0 | [prof](profiles/runs/spider-12-diversity-0/beam-bench.prof) / [heap](profiles/runs/spider-12-diversity-0/beam-bench.hp) |
| spider / 12 | mechanics | 4.7% | 16.6% | 54.0% | 10.1% | 3.8% | 0.0% | 0.0% | 0.9% | 0 | [prof](profiles/runs/spider-12-mechanics-0/beam-bench.prof) / [heap](profiles/runs/spider-12-mechanics-0/beam-bench.hp) |

## Beam：最適化後のSCC

最適化で小関数がインライン化されると呼び出し側へ帰属するため、全関数版の分類列と直接比較せず、元のcost centre名を示す。生成された`<no location info>`の行も解析に含める。

| ゲーム / index | 条件 | 個別CPUの上位3 cost centre | 手順・カウンタ差 | 元データ |
| --- | --- | --- | --- | --- |
| klondike / 11 | late-auto | `$wruleKey` 37.4%; `$wplannedTransitions` 13.4%; `$wpileCards` 7.6% | 0 | [prof](late-profiles/runs/klondike-11-late-auto-0/beam-bench.prof) / [heap](late-profiles/runs/klondike-11-late-auto-0/beam-bench.hp) |
| klondike / 11 | late-diversity | `$wruleKey` 33.1%; `$wplannedTransitions` 11.7%; `$wpileCards` 8.0% | 0 | [prof](late-profiles/runs/klondike-11-late-diversity-0/beam-bench.prof) / [heap](late-profiles/runs/klondike-11-late-diversity-0/beam-bench.hp) |
| klondike / 11 | late-baseline | `$wruleKey` 36.8%; `$wplannedTransitions` 11.3%; `encode` 7.2% | 0 | [prof](late-profiles/runs/klondike-11-late-baseline-0/beam-bench.prof) / [heap](late-profiles/runs/klondike-11-late-baseline-0/beam-bench.hp) |
| klondike / 11 | late-features | `$wruleKey` 33.3%; `$wplannedTransitions` 12.5%; `encode` 7.2% | 0 | [prof](late-profiles/runs/klondike-11-late-features-0/beam-bench.prof) / [heap](late-profiles/runs/klondike-11-late-features-0/beam-bench.hp) |
| klondike / 4 | late-baseline | `$wruleKey` 33.5%; `$wplannedTransitions` 12.4%; `pilesIn` 6.6% | 0 | [prof](late-profiles/runs/klondike-04-late-baseline-0/beam-bench.prof) / [heap](late-profiles/runs/klondike-04-late-baseline-0/beam-bench.hp) |
| klondike / 4 | late-diversity | `$wruleKey` 30.6%; `$wplannedTransitions` 11.3%; `$wpileCards` 7.2% | 0 | [prof](late-profiles/runs/klondike-04-late-diversity-0/beam-bench.prof) / [heap](late-profiles/runs/klondike-04-late-diversity-0/beam-bench.hp) |
| klondike / 4 | late-auto | `$wruleKey` 34.4%; `$wplannedTransitions` 13.3%; `$wpileCards` 6.7% | 0 | [prof](late-profiles/runs/klondike-04-late-auto-0/beam-bench.prof) / [heap](late-profiles/runs/klondike-04-late-auto-0/beam-bench.hp) |
| klondike / 4 | late-features | `$wruleKey` 31.7%; `$wplannedTransitions` 13.9%; `$wpileCards` 7.5% | 0 | [prof](late-profiles/runs/klondike-04-late-features-0/beam-bench.prof) / [heap](late-profiles/runs/klondike-04-late-features-0/beam-bench.hp) |
| freecell / 22 | late-diversity | `$wruleKey` 33.8%; `$wpileCards` 9.4%; `$wadjacencies` 8.8% | 0 | [prof](late-profiles/runs/freecell-22-late-diversity-0/beam-bench.prof) / [heap](late-profiles/runs/freecell-22-late-diversity-0/beam-bench.hp) |
| freecell / 22 | late-baseline | `$wruleKey` 38.2%; `$wpileCards` 8.3%; `encode` 7.6% | 0 | [prof](late-profiles/runs/freecell-22-late-baseline-0/beam-bench.prof) / [heap](late-profiles/runs/freecell-22-late-baseline-0/beam-bench.hp) |
| freecell / 22 | late-features | `$wruleKey` 37.0%; `$wpileCards` 7.9%; `$wplannedTransitions` 6.6% | 0 | [prof](late-profiles/runs/freecell-22-late-features-0/beam-bench.prof) / [heap](late-profiles/runs/freecell-22-late-features-0/beam-bench.hp) |
| freecell / 22 | late-auto | `$wruleKey` 37.9%; `$wpileCards` 8.7%; `$wplannedTransitions` 7.4% | 0 | [prof](late-profiles/runs/freecell-22-late-auto-0/beam-bench.prof) / [heap](late-profiles/runs/freecell-22-late-auto-0/beam-bench.hp) |
| freecell / 27 | late-diversity | `$wruleKey` 31.5%; `$wadjacencies` 9.7%; `$wpileCards` 9.4% | 0 | [prof](late-profiles/runs/freecell-27-late-diversity-0/beam-bench.prof) / [heap](late-profiles/runs/freecell-27-late-diversity-0/beam-bench.hp) |
| freecell / 27 | late-baseline | `$wruleKey` 33.5%; `$wplannedTransitions` 11.2%; `$wpileCards` 10.2% | 0 | [prof](late-profiles/runs/freecell-27-late-baseline-0/beam-bench.prof) / [heap](late-profiles/runs/freecell-27-late-baseline-0/beam-bench.hp) |
| freecell / 27 | late-features | `$wruleKey` 33.7%; `$wplannedTransitions` 8.4%; `$wpileCards` 7.9% | 0 | [prof](late-profiles/runs/freecell-27-late-features-0/beam-bench.prof) / [heap](late-profiles/runs/freecell-27-late-features-0/beam-bench.hp) |
| freecell / 27 | late-auto | `$wruleKey` 34.4%; `$wplannedTransitions` 10.8%; `$wpileCards` 9.2% | 0 | [prof](late-profiles/runs/freecell-27-late-auto-0/beam-bench.prof) / [heap](late-profiles/runs/freecell-27-late-auto-0/beam-bench.hp) |
| spider / 13 | late-diversity | `$wruleJoins` 13.8%; `pilesIn` 13.3%; `go6` 11.8% | 0 | [prof](late-profiles/runs/spider-13-late-diversity-0/beam-bench.prof) / [heap](late-profiles/runs/spider-13-late-diversity-0/beam-bench.hp) |
| spider / 13 | late-features | `$wruleJoins` 15.1%; `go6` 13.7%; `$wruleKey` 11.7% | 0 | [prof](late-profiles/runs/spider-13-late-features-0/beam-bench.prof) / [heap](late-profiles/runs/spider-13-late-features-0/beam-bench.hp) |
| spider / 13 | late-auto | `$wruleJoins` 17.6%; `automaticApply_go1` 13.6%; `$wruleKey` 13.2% | 0 | [prof](late-profiles/runs/spider-13-late-auto-0/beam-bench.prof) / [heap](late-profiles/runs/spider-13-late-auto-0/beam-bench.hp) |
| spider / 13 | late-baseline | `$wruleJoins` 15.9%; `go6` 13.4%; `pilesIn` 12.0% | 0 | [prof](late-profiles/runs/spider-13-late-baseline-0/beam-bench.prof) / [heap](late-profiles/runs/spider-13-late-baseline-0/beam-bench.hp) |
| spider / 12 | late-diversity | `$wruleJoins` 15.3%; `pilesIn` 14.7%; `$wpileCards` 11.9% | 0 | [prof](late-profiles/runs/spider-12-late-diversity-0/beam-bench.prof) / [heap](late-profiles/runs/spider-12-late-diversity-0/beam-bench.hp) |
| spider / 12 | late-features | `$wruleJoins` 15.8%; `pilesIn` 13.6%; `go6` 13.2% | 0 | [prof](late-profiles/runs/spider-12-late-features-0/beam-bench.prof) / [heap](late-profiles/runs/spider-12-late-features-0/beam-bench.hp) |
| spider / 12 | late-auto | `$wruleJoins` 18.9%; `automaticApply_go1` 13.8%; `$wpileCards` 13.4% | 0 | [prof](late-profiles/runs/spider-12-late-auto-0/beam-bench.prof) / [heap](late-profiles/runs/spider-12-late-auto-0/beam-bench.hp) |
| spider / 12 | late-baseline | `$wruleJoins` 16.6%; `pilesIn` 14.7%; `go6` 12.7% | 0 | [prof](late-profiles/runs/spider-12-late-baseline-0/beam-bench.prof) / [heap](late-profiles/runs/spider-12-late-baseline-0/beam-bench.hp) |

## 通常ソルバー：全関数

| ゲーム / index | 条件 | 合法手 | 自動処理 | 連結の残り | キー | 特徴 | 通常キー | セッション管理 | 残りの比較 | 手順・カウンタ差 | 元データ |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| klondike / 4 | session-plan | 15.2% | 2.4% | 0.0% | 0.0% | 0.0% | 24.0% | 16.0% | 27.2% | 0 | [prof](ordinary-profiles/runs/klondike-04-session-plan-0/ordinary-bench.prof) / [heap](ordinary-profiles/runs/klondike-04-session-plan-0/ordinary-bench.hp) |
| klondike / 4 | baseline | 19.4% | 1.4% | 0.0% | 0.0% | 0.0% | 22.7% | 13.8% | 28.9% | 0 | [prof](ordinary-profiles/runs/klondike-04-baseline-0/ordinary-bench.prof) / [heap](ordinary-profiles/runs/klondike-04-baseline-0/ordinary-bench.hp) |
| yukon / 5 | baseline | 13.6% | 2.0% | 0.0% | 0.0% | 0.0% | 13.4% | 13.3% | 42.0% | 0 | [prof](ordinary-profiles/runs/yukon-05-baseline-0/ordinary-bench.prof) / [heap](ordinary-profiles/runs/yukon-05-baseline-0/ordinary-bench.hp) |
| yukon / 5 | session-plan | 10.4% | 1.7% | 0.0% | 0.0% | 0.0% | 14.3% | 12.6% | 47.4% | 0 | [prof](ordinary-profiles/runs/yukon-05-session-plan-0/ordinary-bench.prof) / [heap](ordinary-profiles/runs/yukon-05-session-plan-0/ordinary-bench.hp) |
| spider / 3 | session-plan | 2.2% | 5.8% | 0.0% | 0.0% | 0.0% | 0.8% | 34.9% | 45.0% | 0 | [prof](ordinary-profiles/runs/spider-03-session-plan-0/ordinary-bench.prof) / [heap](ordinary-profiles/runs/spider-03-session-plan-0/ordinary-bench.hp) |
| spider / 3 | baseline | 3.4% | 5.6% | 0.0% | 0.0% | 0.0% | 0.4% | 36.0% | 43.8% | 0 | [prof](ordinary-profiles/runs/spider-03-baseline-0/ordinary-bench.prof) / [heap](ordinary-profiles/runs/spider-03-baseline-0/ordinary-bench.hp) |
| freecell / 2 | session-plan | 3.6% | 0.0% | 0.0% | 0.0% | 0.0% | 15.3% | 32.1% | 41.8% | 0 | [prof](ordinary-profiles/runs/freecell-02-session-plan-0/ordinary-bench.prof) / [heap](ordinary-profiles/runs/freecell-02-session-plan-0/ordinary-bench.hp) |
| freecell / 2 | baseline | 5.0% | 0.0% | 0.0% | 0.0% | 0.0% | 15.5% | 30.2% | 42.4% | 0 | [prof](ordinary-profiles/runs/freecell-02-baseline-0/ordinary-bench.prof) / [heap](ordinary-profiles/runs/freecell-02-baseline-0/ordinary-bench.hp) |

## 通常ソルバー：粗粒度SCC

| ゲーム / index | 条件 | 合法手 | 自動処理 | 連結の残り | キー | 特徴 | 通常キー | セッション管理 | 残りの比較 | 手順・カウンタ差 | 元データ |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| klondike / 4 | coarse-session | 0.0% | 3.6% | 0.0% | 0.0% | 0.0% | 25.6% | 31.7% | 0.0% | 0 | [prof](ordinary-coarse-profiles/runs/klondike-04-coarse-session-0/ordinary-bench.prof) / [heap](ordinary-coarse-profiles/runs/klondike-04-coarse-session-0/ordinary-bench.hp) |
| klondike / 4 | coarse-baseline | 7.8% | 2.2% | 0.0% | 0.0% | 0.0% | 21.3% | 22.3% | 0.0% | 0 | [prof](ordinary-coarse-profiles/runs/klondike-04-coarse-baseline-0/ordinary-bench.prof) / [heap](ordinary-coarse-profiles/runs/klondike-04-coarse-baseline-0/ordinary-bench.hp) |
| yukon / 5 | coarse-baseline | 9.8% | 2.3% | 0.0% | 0.0% | 0.0% | 11.9% | 13.7% | 0.0% | 0 | [prof](ordinary-coarse-profiles/runs/yukon-05-coarse-baseline-0/ordinary-bench.prof) / [heap](ordinary-coarse-profiles/runs/yukon-05-coarse-baseline-0/ordinary-bench.hp) |
| yukon / 5 | coarse-session | 0.0% | 0.8% | 0.0% | 0.0% | 0.0% | 13.3% | 23.8% | 0.0% | 0 | [prof](ordinary-coarse-profiles/runs/yukon-05-coarse-session-0/ordinary-bench.prof) / [heap](ordinary-coarse-profiles/runs/yukon-05-coarse-session-0/ordinary-bench.hp) |
| spider / 3 | coarse-session | 0.0% | 6.2% | 0.0% | 0.0% | 0.0% | 0.7% | 37.8% | 0.0% | 0 | [prof](ordinary-coarse-profiles/runs/spider-03-coarse-session-0/ordinary-bench.prof) / [heap](ordinary-coarse-profiles/runs/spider-03-coarse-session-0/ordinary-bench.hp) |
| spider / 3 | coarse-baseline | 2.8% | 5.2% | 0.0% | 0.0% | 0.0% | 0.8% | 37.4% | 0.0% | 0 | [prof](ordinary-coarse-profiles/runs/spider-03-coarse-baseline-0/ordinary-bench.prof) / [heap](ordinary-coarse-profiles/runs/spider-03-coarse-baseline-0/ordinary-bench.hp) |
| freecell / 2 | coarse-session | 0.0% | 0.1% | 0.0% | 0.0% | 0.0% | 14.6% | 35.5% | 0.0% | 0 | [prof](ordinary-coarse-profiles/runs/freecell-02-coarse-session-0/ordinary-bench.prof) / [heap](ordinary-coarse-profiles/runs/freecell-02-coarse-session-0/ordinary-bench.hp) |
| freecell / 2 | coarse-baseline | 3.0% | 0.1% | 0.0% | 0.0% | 0.0% | 15.3% | 30.3% | 0.0% | 0 | [prof](ordinary-coarse-profiles/runs/freecell-02-coarse-baseline-0/ordinary-bench.prof) / [heap](ordinary-coarse-profiles/runs/freecell-02-coarse-baseline-0/ordinary-bench.hp) |

## 通常ソルバー：最適化後のSCC

最適化で小関数がインライン化されると呼び出し側へ帰属するため、全関数版の分類列と直接比較せず、元のcost centre名を示す。生成された`<no location info>`の行も解析に含める。

| ゲーム / index | 条件 | 個別CPUの上位3 cost centre | 手順・カウンタ差 | 元データ |
| --- | --- | --- | --- | --- |
| klondike / 4 | late-session | `cachedPriority_go15` 14.6%; `$fOrdCard_$ccompare` 13.4%; `$fOrdEntry_$ccompare` 12.0% | 0 | [prof](ordinary-late-profiles/runs/klondike-04-late-session-0/ordinary-bench.prof) / [heap](ordinary-late-profiles/runs/klondike-04-late-session-0/ordinary-bench.hp) |
| klondike / 4 | late-baseline | `cachedPriority_go15` 15.5%; `go15` 10.3%; `$fOrdCard_$ccompare` 9.0% | 0 | [prof](ordinary-late-profiles/runs/klondike-04-late-baseline-0/ordinary-bench.prof) / [heap](ordinary-late-profiles/runs/klondike-04-late-baseline-0/ordinary-bench.hp) |
| yukon / 5 | late-baseline | `go15` 23.3%; `cachedPriority_go15` 13.2%; `$fOrdCard_$ccompare` 9.4% | 0 | [prof](ordinary-late-profiles/runs/yukon-05-late-baseline-0/ordinary-bench.prof) / [heap](ordinary-late-profiles/runs/yukon-05-late-baseline-0/ordinary-bench.hp) |
| yukon / 5 | late-session | `go15` 21.0%; `cachedPriority_go15` 13.9%; `$fOrdCard_$ccompare` 12.6% | 0 | [prof](ordinary-late-profiles/runs/yukon-05-late-session-0/ordinary-bench.prof) / [heap](ordinary-late-profiles/runs/yukon-05-late-session-0/ordinary-bench.hp) |
| spider / 3 | late-session | `$fOrdCard_$ccompare` 17.6%; `$fOrdEntry_$ccompare` 15.3%; `cachedPriority_go15` 15.3% | 0 | [prof](ordinary-late-profiles/runs/spider-03-late-session-0/ordinary-bench.prof) / [heap](ordinary-late-profiles/runs/spider-03-late-session-0/ordinary-bench.hp) |
| spider / 3 | late-baseline | `cachedPriority_go15` 17.4%; `$fOrdCard_$ccompare` 17.2%; `go15` 15.3% | 0 | [prof](ordinary-late-profiles/runs/spider-03-late-baseline-0/ordinary-bench.prof) / [heap](ordinary-late-profiles/runs/spider-03-late-baseline-0/ordinary-bench.hp) |
| freecell / 2 | late-session | `go15` 20.9%; `cachedPriority_go15` 16.0%; `$fOrdCard_$ccompare` 12.1% | 0 | [prof](ordinary-late-profiles/runs/freecell-02-late-session-0/ordinary-bench.prof) / [heap](ordinary-late-profiles/runs/freecell-02-late-session-0/ordinary-bench.hp) |
| freecell / 2 | late-baseline | `go15` 22.1%; `cachedPriority_go15` 15.9%; `$fOrdCard_$ccompare` 10.6% | 0 | [prof](ordinary-late-profiles/runs/freecell-02-late-baseline-0/ordinary-bench.prof) / [heap](ordinary-late-profiles/runs/freecell-02-late-baseline-0/ordinary-bench.hp) |

## 追加した速度変更

| ゲーム / index | 条件 | 合法手 | 自動処理 | 連結の残り | キー | 特徴 | 通常キー | セッション管理 | 残りの比較 | 手順・カウンタ差 | 元データ |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| klondike / 4 | auto-shared | 27.2% | 5.5% | 0.1% | 39.0% | 7.1% | 0.0% | 0.0% | 1.5% | 0 | [prof](selected-profiles/runs/klondike-04-auto-shared-0/beam-bench.prof) / [heap](selected-profiles/runs/klondike-04-auto-shared-0/beam-bench.hp) |
| klondike / 4 | diversity-features | 27.7% | 6.8% | 0.0% | 36.5% | 8.9% | 0.0% | 0.0% | 1.2% | 0 | [prof](selected-profiles/runs/klondike-04-diversity-features-0/beam-bench.prof) / [heap](selected-profiles/runs/klondike-04-diversity-features-0/beam-bench.hp) |
| freecell / 22 | diversity-features | 15.8% | 0.2% | 0.0% | 43.1% | 15.3% | 0.0% | 0.0% | 1.6% | 0 | [prof](selected-profiles/runs/freecell-22-diversity-features-0/beam-bench.prof) / [heap](selected-profiles/runs/freecell-22-diversity-features-0/beam-bench.hp) |
| freecell / 22 | auto-shared | 18.3% | 0.0% | 0.0% | 43.6% | 13.3% | 0.0% | 0.0% | 2.0% | 0 | [prof](selected-profiles/runs/freecell-22-auto-shared-0/beam-bench.prof) / [heap](selected-profiles/runs/freecell-22-auto-shared-0/beam-bench.hp) |
| spider / 12 | auto-shared | 4.7% | 17.3% | 53.1% | 9.9% | 3.5% | 0.0% | 0.0% | 1.2% | 0 | [prof](selected-profiles/runs/spider-12-auto-shared-0/beam-bench.prof) / [heap](selected-profiles/runs/spider-12-auto-shared-0/beam-bench.hp) |
| spider / 12 | diversity-features | 4.4% | 24.4% | 48.0% | 9.3% | 4.5% | 0.0% | 0.0% | 1.0% | 0 | [prof](selected-profiles/runs/spider-12-diversity-features-0/beam-bench.prof) / [heap](selected-profiles/runs/spider-12-diversity-features-0/beam-bench.hp) |

`automatic`は合法手生成中・連結中などの自動処理を呼び出し元から分離した分類。`closure_join`はそれを除いた連結候補の処理である。`comparison`は他の分類へ帰属しないcompareのコストで、特定のMapだけに帰属させていない。全cost centre、割り当て比率、ヒープ型のピークは[解析JSON](profile-analysis.json)に保存した。プロファイルと通常版の全手順・探索カウンタの一致も同JSONで確認できる。
