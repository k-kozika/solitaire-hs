# ゲーム定義から動く共通探索への置き換え

その後の[3ゲーム共通設定の実測](../2026-11-23-common-games/README.md)では、同じ30シードでKlondike 19件・Spider 14件・FreeCell 23件を解決した。ゲームごとの解決時間の中央値・範囲・総時間もそちらに記録した。

Spider専用の探索を削除し、`Definition` と `Board` を受け取る共通のビーム探索へ置き換えた。探索コードはゲーム名・プリセットを参照せず、列数・山札の位置・配札単位・回収する並び順を定義データから導出する。

**元の30シードを再実行し、30件すべての終了理由・手数・全手順・探索回数が専用実装と一致した。** 解決数14/30、手数中央値131手を維持した。[項目別の同一性検証](equivalence.json)

## 設計

共通の入口は次の関数。

```haskell
searchBeam :: BeamLimits -> Definition -> Board -> BeamResult
```

- `CollectRun` のsource groupとsequenceから、連結対象の山と並び順を決める。
- `StockRule` と実際の山の数から、配札の段階を計算する。
- `transfers` から移動・構築の並び順、作業用の山、ゴールへ進める候補を導出する。重み付き探索もこの情報を使う。
- 山札を再補充できる場合や、特定の山を指定する場合には、その情報を状態キーに残す。
- 自動回収先を省略できるのは、他のルールが触れず、全カードを収める容量がある単一の回収先groupなど、データから条件を確認できる場合だけ。
- 並びの解釈はエンジン共通の `sequencePrefix` / `follows` / `fitsPlacement` を使用する。

[共通探索の設計と使い方](../../docs/solver-beam.md) / [実装](../../src/Solitaire/Solver/Beam.hs) / [定義から作る探索プラン](../../internal/Solitaire/Solver/Rules.hs)

## 同じ30シードの比較

いずれも作業上限500,000回、配札段階ごとの候補幅64、深さ500、CPU 0に固定、プロセス時間上限30秒、ヒープ512 MiB、GHC 9.10.3 / `-O2`。各条件1回ずつ。勝利した全手順をエンジンで再生検証した。

| 実装 | 解決 / 30 | 手数中央値 | 合計経過秒 | 平均ピークRSS MiB | 最大ピークRSS MiB |
|---|---:|---:|---:|---:|---:|
| 旧専用実装 | 14 | 131 | 118.218 | 68.01 | 99.62 |
| 定義駆動の共通実装 | 14 | 131 | 137.925 | 67.34 | 90.02 |

今回の経過時間は共通化後に約16.7%増えた。ゲーム固有の決め打ちを除いた結果、状態キーの構築やルール由来の情報の処理が増えている。単回のローカル計測であり、速度の同等性までは主張しない。

30件すべてについて、`status`、`actions`、`solution`、`expansions`、`branch_expansions`、`closure_scans`、`closure_moves`、`generated_transitions`、`peak_frontier`、`peak_visited` と最大ゴール進捗が一致した。残り16件は両実装とも作業上限到達で、解なしの証明ではない。

[全30件のCSV](results.csv) / [手順・RTS統計を含むJSONL](results.jsonl) / [集計](summary.json) / [設定・ソースハッシュ](metadata.json)

## 定義に依存しないことのテスト

- 全6プリセットの終盤を、同じ `searchBeam limits definition board` で解き、再生して勝利を確認した。
- ゲーム名だけを変更しても探索結果は同じ。
- 「spider」という名前を付けた、3列・非連番のCell番号・Wasteを山札に使う・昇順交互色の別定義でも、定義どおりに解ける。
- 13枚以外の3枚回収と `Clear` ゴールでも動作する。
- 巡回する並び順、複数の自動回収先、不足した回収容量、列を区別するExact selector、再補充可能な山札を検証した。
- 大きな配札枚数でも段階計算が整数オーバーフローしないことを確認した。

[回帰テスト](../../test/BeamSpec.hs)。探索ライブラリにはゲームカタログのimportや `gameName` による分岐がないことも確認した。

## 実行

ゲーム名はCLIで定義を選ぶためだけに使う。ゲームごとに探索コードを追加する必要はない。

```sh
cabal run -O2 solitaire-solve -- --beam spider 542614340635066467 500000
cabal run -O2 solitaire-solve -- --beam freecell 42 500000
python3 scripts/benchmark-beam.py --game spider \
  --binary /absolute/path/to/solitaire-beam-bench --output benchmarks/new-run
```

通常の探索テストに加え、共通CLIで実際の4スート盤面を124手で解く動作確認を行った。ネイティブテスト・PythonスクリプトのRuffチェック・差分の空白チェックは成功した。

過去の実験は当時の測定値を保持している。[最初の比較](../2026-11-23/README.md)と[専用探索の実験](../2026-11-23-spider/README.md)には、当時のソースを `source/` に保存し、測定時のハッシュとの一致を確認した。
