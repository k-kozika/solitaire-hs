# 探索アルゴリズム比較

30シード × 3ゲーム × 5方式 = 450実行。

| ゲーム | 方式 | 解決数 | 手数中央値 | 合計実行秒 | 平均ピークRSS MiB | 最大ピークRSS MiB |
|---|---|---:|---:|---:|---:|---:|
| klondike | current | 13/30 | 159 | 29.636 | 89.99 | 230.76 |
| klondike | bfs | 0/30 | — | 19.075 | 41.33 | 60.96 |
| klondike | greedy | 13/30 | 159 | 19.174 | 48.41 | 108.97 |
| klondike | weighted-astar | 15/30 | 147 | 22.833 | 57.70 | 192.05 |
| klondike | bounded-best-first | 12/30 | 167.0 | 20.442 | 24.30 | 27.99 |
| spider | current | 0/30 | — | 142.457 | 247.94 | 501.03 |
| spider | bfs | 0/30 | — | 51.885 | 105.69 | 111.82 |
| spider | greedy | 0/30 | — | 71.444 | 147.37 | 418.00 |
| spider | weighted-astar | 0/30 | — | 55.440 | 74.22 | 202.87 |
| spider | bounded-best-first | 0/30 | — | 56.665 | 25.70 | 26.00 |
| freecell | current | 17/30 | 99 | 112.516 | 248.68 | 491.69 |
| freecell | bfs | 0/30 | — | 38.620 | 55.92 | 95.88 |
| freecell | greedy | 17/30 | 99 | 71.901 | 168.27 | 396.63 |
| freecell | weighted-astar | 26/30 | 100.0 | 12.388 | 37.74 | 342.74 |
| freecell | bounded-best-first | 25/30 | 101 | 13.517 | 21.34 | 26.95 |
