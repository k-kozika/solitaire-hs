# 共通ビーム探索・改善検討用の診断

[検討結果と実験案](../../docs/beam-improvements.md) / [一次資料の調査](../../docs/beam-search-research.md)

このディレクトリは現行探索の診断用。改善アルゴリズムの勝率や速度を測ったものではない。

- [既存90実行の停止理由・作業量の集計](baseline-analysis.json)
- [代表6例の診断結果](diagnostics.json)
- [診断の範囲・ソースハッシュ](metadata.json)
- [追加カウンタだけのパッチ](diagnostic.patch)
- [診断用Beamソース](diagnostic/Solitaire/Solver/Beam.hs)
- `source/` に検証時のエンジン・探索・CLIのソースを保存。

## 対象の選び方

元データは [共通設定による各30シードの計測](../2026-11-23-common-games/README.md)。各ゲームで成功例を実行時間順に並べて中央（偶数なら後者）を選び、未解決例から最大ゴール進捗のものを選んだ。同値の場合は元ログの順に従う。無作為な標本ではない。

診断は、処理した後続数、連結後に既訪問と分かった回数、同層での重複回数、既存候補より短いのに捨てた回数、完了層で幅制限によって捨てた回数を追加する。

6件とも終了理由・手数・全手順・既存の探索カウンタが元の結果と一致した。診断コードは計時や評価の強制順を変えるため、出力された実行時間を速度比較に使わない。生産用の探索コードは変更していない。

## 再現するビルド

リポジトリのルートから実行する。

```sh
ghc -O2 -rtsopts \
  -ibenchmarks/2026-11-23-improvement-study/diagnostic \
  -ibenchmarks/2026-11-23-improvement-study/source/src \
  -ibenchmarks/2026-11-23-improvement-study/source/internal \
  -outputdir build/beam-study-reproduce \
  benchmarks/2026-11-23-improvement-study/source/app/BeamBenchmark.hs \
  -o build/beam-study-reproduce/diagnose
```

`diagnostics.json` のゲーム・seed・indexを使い、例えば次のように実行する。

```sh
build/beam-study-reproduce/diagnose spider beam 13415623520395460304 500000 64 500 +RTS -T -s -A4m -M512m -K64m
```

stderrの `DIAG` は順に、処理後続数、既訪問、同層重複、短い到達、幅での破棄を表す。最後の2つは異なる状態数ではなく発生回数。
