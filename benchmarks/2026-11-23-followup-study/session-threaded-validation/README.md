# 通常ソルバー：計画を引数で渡す新しい60盤面

| ゲーム | 条件 | 解決 / 試行 | 新規 / 回帰 | 終了理由 | 全実行秒 | 割り当てGiB | 最大RSS MiB |
| --- | --- | --- | --- | --- | --- | --- | --- |
| all | baseline | 24/60 | 0 / 0 | ExpansionLimit: 36, Victory: 24 | 22.86 | 75.45 | 217.73 |
| freecell | baseline | 1/10 | 0 / 0 | ExpansionLimit: 9, Victory: 1 | 9.88 | 35.95 | 217.73 |
| golf | baseline | 0/10 | 0 / 0 | ExpansionLimit: 10 | 0.97 | 3.14 | 20.55 |
| grandfathers-clock | baseline | 10/10 | 0 / 0 | Victory: 10 | 0.57 | 2.32 | 20.36 |
| klondike | baseline | 7/10 | 0 / 0 | ExpansionLimit: 3, Victory: 7 | 1.48 | 4.91 | 42.92 |
| spider | baseline | 0/10 | 0 / 0 | ExpansionLimit: 10 | 8.29 | 23.30 | 116.98 |
| yukon | baseline | 6/10 | 0 / 0 | ExpansionLimit: 4, Victory: 6 | 1.66 | 5.83 | 49.03 |
| all | session-threaded | 24/60 | 0 / 0 | ExpansionLimit: 36, Victory: 24 | 22.67 | 73.53 | 222.91 |
| freecell | session-threaded | 1/10 | 0 / 0 | ExpansionLimit: 9, Victory: 1 | 10.07 | 35.25 | 222.91 |
| golf | session-threaded | 0/10 | 0 / 0 | ExpansionLimit: 10 | 1.01 | 3.04 | 20.42 |
| grandfathers-clock | session-threaded | 10/10 | 0 / 0 | Victory: 10 | 0.50 | 2.17 | 20.61 |
| klondike | session-threaded | 7/10 | 0 / 0 | ExpansionLimit: 3, Victory: 7 | 1.41 | 4.67 | 43.91 |
| spider | session-threaded | 0/10 | 0 / 0 | ExpansionLimit: 10 | 8.06 | 22.74 | 118.84 |
| yukon | session-threaded | 6/10 | 0 / 0 | ExpansionLimit: 4, Victory: 6 | 1.62 | 5.66 | 48.97 |

[全実行](results.jsonl) / [全条件](metadata.json) / [盤面別差分](paired.json)。
