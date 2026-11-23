# 新しい10シード・全6ゲーム・3秒

| ゲーム | 条件 | 解決 / 試行 | 新規 / 回帰 | 終了理由 | 全実行秒 | 割り当てGiB | 最大RSS MiB |
| --- | --- | --- | --- | --- | --- | --- | --- |
| all | baseline | 35/60 | 0 / 0 | Pruned: 16, Timeout: 9, Victory: 35 | 60.94 | 155.49 | 78.38 |
| freecell | baseline | 9/10 | 0 / 0 | Timeout: 1, Victory: 9 | 10.35 | 34.82 | 78.38 |
| golf | baseline | 2/10 | 0 / 0 | Pruned: 8, Victory: 2 | 6.04 | 19.83 | 33.96 |
| grandfathers-clock | baseline | 10/10 | 0 / 0 | Victory: 10 | 1.89 | 9.22 | 20.41 |
| klondike | baseline | 7/10 | 0 / 0 | Pruned: 3, Victory: 7 | 8.14 | 41.55 | 41.99 |
| spider | baseline | 2/10 | 0 / 0 | Timeout: 8, Victory: 2 | 28.70 | 22.66 | 62.79 |
| yukon | baseline | 5/10 | 0 / 0 | Pruned: 5, Victory: 5 | 5.80 | 27.42 | 23.01 |
| all | selected-speed | 36/60 | 1 / 0 | Pruned: 16, Timeout: 8, Victory: 36 | 58.42 | 157.47 | 78.73 |
| freecell | selected-speed | 9/10 | 0 / 0 | Timeout: 1, Victory: 9 | 10.08 | 34.81 | 78.73 |
| golf | selected-speed | 2/10 | 0 / 0 | Pruned: 8, Victory: 2 | 5.61 | 19.82 | 33.98 |
| grandfathers-clock | selected-speed | 10/10 | 0 / 0 | Victory: 10 | 1.81 | 9.22 | 20.50 |
| klondike | selected-speed | 7/10 | 0 / 0 | Pruned: 3, Victory: 7 | 7.82 | 39.50 | 39.89 |
| spider | selected-speed | 3/10 | 1 / 0 | Timeout: 7, Victory: 3 | 27.53 | 27.96 | 66.70 |
| yukon | selected-speed | 5/10 | 0 / 0 | Pruned: 5, Victory: 5 | 5.57 | 26.15 | 23.06 |
| all | selected-search | 39/60 | 5 / 1 | Pruned: 14, Timeout: 7, Victory: 39 | 63.14 | 172.44 | 96.80 |
| freecell | selected-search | 9/10 | 1 / 1 | Timeout: 1, Victory: 9 | 11.00 | 33.05 | 86.68 |
| golf | selected-search | 2/10 | 0 / 0 | Pruned: 8, Victory: 2 | 6.10 | 20.63 | 32.02 |
| grandfathers-clock | selected-search | 10/10 | 0 / 0 | Victory: 10 | 2.02 | 9.37 | 20.54 |
| klondike | selected-search | 8/10 | 1 / 0 | Pruned: 1, Timeout: 1, Victory: 8 | 8.85 | 25.38 | 96.80 |
| spider | selected-search | 5/10 | 3 / 0 | Timeout: 5, Victory: 5 | 28.42 | 55.10 | 70.01 |
| yukon | selected-search | 5/10 | 0 / 0 | Pruned: 5, Victory: 5 | 6.75 | 28.91 | 24.94 |

[全実行](results.jsonl) / [全条件](metadata.json) / [盤面別差分](paired.json)。

タイムアウトは未解決として数えている。タイムアウトした実行のRTS最終統計は得られないため、この表の割り当て合計は完了した実行分のみであり、条件間の総割り当て比較には使わない。
