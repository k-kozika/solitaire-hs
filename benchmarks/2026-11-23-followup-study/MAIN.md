# 現行版を起点とする独立比較

## Beam：同じ65盤面・作業500,000

| 条件 | 解決 / 試行 | 新規 / 回帰 | 共通成功の時間比 | 全実行秒 | 割り当てGiB | GC秒 | 最大RSS MiB | トレース不一致 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| baseline | 41/65 | 0 / 0 | 1.000× | 77.38 | 365.80 | 6.99 | 76.64 | 0 |
| diversity | 49/65 | 9 / 1 | 0.983× | 76.21 | 326.77 | 7.11 | 75.88 | 65 |
| mechanics | 41/65 | 0 / 0 | 1.087× | 71.67 | 306.04 | 6.80 | 74.44 | 0 |
| key-bytes | 41/65 | 0 / 0 | 0.971× | 77.68 | 347.78 | 7.16 | 106.95 | 0 |
| feature-share | 41/65 | 0 / 0 | 0.991× | 78.65 | 366.75 | 7.55 | 74.58 | 0 |
| compact | 41/65 | 0 / 0 | 0.978× | 78.39 | 348.74 | 7.56 | 115.85 | 0 |
| portfolio | 39/65 | 5 / 7 | 0.550× | 118.07 | 520.89 | 11.74 | 100.55 | 65 |
| paged-recovery | 40/65 | 0 / 1 | 0.963× | 75.61 | 353.72 | 7.12 | 70.05 | 54 |

[全実行](main/results.jsonl) / [条件・バイナリ・ソースハッシュ](main/metadata.json) / [盤面別差分](main/paired.json)

| ゲーム | 条件 | 解決 / 試行 | 新規 / 回帰 | 全実行秒 |
| --- | --- | --- | --- | --- |
| freecell | baseline | 8/12 | 0 / 0 | 16.12 |
| golf | baseline | 1/10 | 0 / 0 | 6.74 |
| grandfathers-clock | baseline | 10/10 | 0 / 0 | 1.93 |
| klondike | baseline | 8/11 | 0 / 0 | 7.81 |
| spider | baseline | 8/12 | 0 / 0 | 39.81 |
| yukon | baseline | 6/10 | 0 / 0 | 4.98 |
| freecell | diversity | 12/12 | 4 / 0 | 13.46 |
| golf | diversity | 1/10 | 0 / 0 | 7.18 |
| grandfathers-clock | diversity | 10/10 | 0 / 0 | 2.33 |
| klondike | diversity | 9/11 | 1 / 0 | 7.79 |
| spider | diversity | 11/12 | 3 / 0 | 37.89 |
| yukon | diversity | 6/10 | 1 / 1 | 7.57 |
| freecell | mechanics | 8/12 | 0 / 0 | 16.27 |
| golf | mechanics | 1/10 | 0 / 0 | 6.61 |
| grandfathers-clock | mechanics | 10/10 | 0 / 0 | 1.99 |
| klondike | mechanics | 8/11 | 0 / 0 | 6.97 |
| spider | mechanics | 8/12 | 0 / 0 | 34.83 |
| yukon | mechanics | 6/10 | 0 / 0 | 4.99 |
| freecell | key-bytes | 8/12 | 0 / 0 | 16.11 |
| golf | key-bytes | 1/10 | 0 / 0 | 6.60 |
| grandfathers-clock | key-bytes | 10/10 | 0 / 0 | 2.18 |
| klondike | key-bytes | 8/11 | 0 / 0 | 7.54 |
| spider | key-bytes | 8/12 | 0 / 0 | 40.24 |
| yukon | key-bytes | 6/10 | 0 / 0 | 5.01 |
| freecell | feature-share | 8/12 | 0 / 0 | 16.05 |
| golf | feature-share | 1/10 | 0 / 0 | 6.87 |
| grandfathers-clock | feature-share | 10/10 | 0 / 0 | 2.07 |
| klondike | feature-share | 8/11 | 0 / 0 | 7.75 |
| spider | feature-share | 8/12 | 0 / 0 | 40.54 |
| yukon | feature-share | 6/10 | 0 / 0 | 5.37 |
| freecell | compact | 8/12 | 0 / 0 | 16.52 |
| golf | compact | 1/10 | 0 / 0 | 6.46 |
| grandfathers-clock | compact | 10/10 | 0 / 0 | 2.27 |
| klondike | compact | 8/11 | 0 / 0 | 7.44 |
| spider | compact | 8/12 | 0 / 0 | 40.52 |
| yukon | compact | 6/10 | 0 / 0 | 5.19 |
| freecell | portfolio | 11/12 | 3 / 0 | 24.20 |
| golf | portfolio | 1/10 | 0 / 0 | 14.68 |
| grandfathers-clock | portfolio | 10/10 | 0 / 0 | 4.09 |
| klondike | portfolio | 9/11 | 1 / 0 | 13.14 |
| spider | portfolio | 1/12 | 0 / 7 | 51.45 |
| yukon | portfolio | 7/10 | 1 / 0 | 10.51 |
| freecell | paged-recovery | 7/12 | 0 / 1 | 13.84 |
| golf | paged-recovery | 1/10 | 0 / 0 | 6.54 |
| grandfathers-clock | paged-recovery | 10/10 | 0 / 0 | 2.08 |
| klondike | paged-recovery | 8/11 | 0 / 0 | 7.68 |
| spider | paged-recovery | 8/12 | 0 / 0 | 40.57 |
| yukon | paged-recovery | 6/10 | 0 / 0 | 4.89 |

## 通常ソルバー：同じ60盤面・2500展開

| 条件 | 解決 / 試行 | 新規 / 回帰 | 共通成功の時間比 | 全実行秒 | 割り当てGiB | GC秒 | 最大RSS MiB | トレース不一致 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| baseline | 17/60 | 0 / 0 | 1.000× | 30.24 | 88.47 | 4.93 | 226.95 | 0 |
| session-plan | 17/60 | 0 / 0 | 1.060× | 30.28 | 86.61 | 4.86 | 217.96 | 0 |

[全実行](ordinary/results.jsonl) / [条件・バイナリ・ソースハッシュ](ordinary/metadata.json) / [盤面別差分](ordinary/paired.json)

| ゲーム | 条件 | 解決 / 試行 | 新規 / 回帰 | 全実行秒 |
| --- | --- | --- | --- | --- |
| freecell | baseline | 0/10 | 0 / 0 | 13.43 |
| golf | baseline | 0/10 | 0 / 0 | 0.96 |
| grandfathers-clock | baseline | 10/10 | 0 / 0 | 0.59 |
| klondike | baseline | 3/10 | 0 / 0 | 2.71 |
| spider | baseline | 0/10 | 0 / 0 | 10.60 |
| yukon | baseline | 4/10 | 0 / 0 | 1.96 |
| freecell | session-plan | 0/10 | 0 / 0 | 13.54 |
| golf | session-plan | 0/10 | 0 / 0 | 0.96 |
| grandfathers-clock | session-plan | 10/10 | 0 / 0 | 0.53 |
| klondike | session-plan | 3/10 | 0 / 0 | 2.39 |
| spider | session-plan | 0/10 | 0 / 0 | 10.79 |
| yukon | session-plan | 4/10 | 0 / 0 | 2.07 |

共通成功の時間比は同じ成功盤面での探索内時間合計の比（比較元 / 条件）。探索方針が違う行は探索量・手順も異なり、純粋な速度効果ではない。

割り当ては累積値で、同時使用メモリではない。GC統計は探索後の採取GCを含むが独立した再生は含まない。Beamと通常ソルバーでは作業単位・予算が違うため、両表を直接順位付けしない。
