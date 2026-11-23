# 同じ探索を繰り返した速度比較

各盤面・各反復の対応時間比を計算し、盤面ごとに3反復の中央値を取った後、盤面間の幾何平均を取る。区間は盤面を単位に10,000回bootstrapした95%区間。診断例は無作為標本ではなく、全配札への一般化を保証しない。

## RankedBeamの速度変更

| 条件 | 盤面 | 反復 | 幾何平均速度比 | 盤面bootstrap 95%区間 | トレース不一致 |
| --- | --- | --- | --- | --- | --- |
| auto-plan | 6 | 3 | 1.049× | 1.027–1.072 | 0 |
| baseline | 6 | 3 | 1.000× | 1.000–1.000 | 0 |
| compact | 6 | 3 | 0.992× | 0.965–1.022 | 0 |
| feature-share | 6 | 3 | 1.011× | 1.001–1.022 | 0 |
| join-plan | 6 | 3 | 1.000× | 0.981–1.020 | 0 |
| key-bytes | 6 | 3 | 0.990× | 0.976–1.010 | 0 |
| mechanics | 6 | 3 | 1.047× | 0.996–1.106 | 0 |
| resume-control | 6 | 3 | 1.010× | 1.004–1.015 | 0 |

[全反復](timing/results.jsonl) / [盤面別速度比](timing/timing-analysis.json) / [条件](timing/metadata.json)

## 自動処理の計画を連結からも再利用

| 条件 | 盤面 | 反復 | 幾何平均速度比 | 盤面bootstrap 95%区間 | トレース不一致 |
| --- | --- | --- | --- | --- | --- |
| auto-plan | 6 | 3 | 1.027× | 0.989–1.058 | 0 |
| auto-shared | 6 | 3 | 1.063× | 0.996–1.135 | 0 |
| baseline | 6 | 3 | 1.000× | 1.000–1.000 | 0 |
| mechanics | 6 | 3 | 1.036× | 0.971–1.101 | 0 |

[全反復](auto-shared-timing/results.jsonl) / [盤面別速度比](auto-shared-timing/timing-analysis.json) / [条件](auto-shared-timing/metadata.json)

## 多様化時の特徴共有

| 条件 | 盤面 | 反復 | 幾何平均速度比 | 盤面bootstrap 95%区間 | トレース不一致 |
| --- | --- | --- | --- | --- | --- |
| diversity | 6 | 3 | 1.000× | 1.000–1.000 | 0 |
| diversity-compact | 6 | 3 | 1.051× | 0.984–1.114 | 0 |
| diversity-features | 6 | 3 | 1.085× | 1.056–1.121 | 0 |

[全反復](diversity-timing/results.jsonl) / [盤面別速度比](diversity-timing/timing-analysis.json) / [条件](diversity-timing/metadata.json)

## 通常ソルバー

| 条件 | 盤面 | 反復 | 幾何平均速度比 | 盤面bootstrap 95%区間 | トレース不一致 |
| --- | --- | --- | --- | --- | --- |
| baseline | 4 | 3 | 1.000× | 1.000–1.000 | 0 |
| session-plan | 4 | 3 | 0.983× | 0.924–1.046 | 0 |

[全反復](ordinary-timing/results.jsonl) / [盤面別速度比](ordinary-timing/timing-analysis.json) / [条件](ordinary-timing/metadata.json)

## 通常ソルバー：計画への余分なMap参照を除去

| 条件 | 盤面 | 反復 | 幾何平均速度比 | 盤面bootstrap 95%区間 | トレース不一致 |
| --- | --- | --- | --- | --- | --- |
| baseline | 4 | 3 | 1.000× | 1.000–1.000 | 0 |
| session-plan | 4 | 3 | 0.982× | 0.939–1.028 | 0 |
| session-threaded | 4 | 3 | 1.000× | 0.926–1.057 | 0 |

[全反復](session-threaded-timing/results.jsonl) / [盤面別速度比](session-threaded-timing/timing-analysis.json) / [条件](session-threaded-timing/metadata.json)

