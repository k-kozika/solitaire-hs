# 共通ソルバーへの速度改善の適用

合法手ルートの事前計算と、状態キー構築の一時Map削除を本体に適用した。探索方針・評価・予算・同点時の順序は維持し、多様化やゲーム別の切り替えは追加していない。

## 変更

- [Engine.hs](../../src/Solitaire/Engine.hs): `TransitionPlan`、`compileTransitions`、`plannedTransitions` を追加。定義と実際の山集合から移動元・移動先のルートを作る。通常の `legalTransitions` も同じ列挙処理を使い、外部入力の `applyAction` とルート照合・山の更新を共有する。可動枚数・配置・空き場所・自動処理は現在の盤面で判断する。
- [Beam.hs](../../src/Solitaire/Solver/Beam.hs) / [Strategies.hs](../../src/Solitaire/Solver/Strategies.hs): 探索開始時にルートを一度だけ作り、展開ごとに再利用する。
- [Rules.hs](../../internal/Solitaire/Solver/Rules.hs): 山のグループを最初にまとめ、必要な対称性だけを並べ替えて直接キーへ符号化する。一時Mapを作らず、以前のキーバイトを維持する。

計画を再利用する際は、定義と山の集合が固定であることが前提。エンジンの操作は山の集合を変えない。山番号が非連番の盤面や、`layout` と異なる部分盤面にも対応する。

## 検証

| 確認 | 結果 |
|---|---|
| ネイティブの既存全テスト＋追加回帰テスト | 通過 |
| 既存90盤面＋未使用180盤面 | **270/270件で終了理由・全手順・探索カウンタが一致** |
| 見つけた解の再生 | 169件すべて勝利を確認 |
| キーの出力比較 | **6,197盤面・1,229,696バイトが完全一致** |
| Wasmビルド | 通過 |
| Webテスト | **47 pass / 0 fail** |
| TypeScript・Viteビルド | 通過 |

追加テストは、移動枚数と配置が同じTransferに受理されること、非連番の山番号、盤面更新後の計画の再利用、キーの表裏ビット・区切り・対称性・大きな山札段階の符号化を確認する。合法手全体は独立した総当たり `applyAction` と順序・遷移先を比較している。

270件はRankedBeam、作業上限500,000、幅64/配札段階、深さ500、CPU 0固定、GHCヒープ512 MiBで逐次実行した。[以前の実験](../2026-11-23-next-study/README.md)の比較元と照合しており、多様化した条件を比較元にしていない。

この適用後の実行は動作一致の確認が目的。性能の対応比較とプロファイリングは[以前の測定資料](../2026-11-23-next-study/TIMING.md)を参照する。Wasmの性能改善率は今回測定していない。

## 保存データ

- [270件の集計](summary.json) / [全手順・カウンタ・RTS統計](results.jsonl)
- [実行ファイル・ソース・比較元のハッシュ](metadata.json)
- [凍結した比較元からの実装差分](implementation.patch)
- [キーの一致確認](key-equivalence.json)
- [ネイティブテスト](checks/native-tests.log) / [Wasmビルド](checks/wasm-build.log)
- [Webテスト](checks/web-tests.log) / [Webビルド](checks/web-build.log)

再実行時は既存の記録を上書きしない新しい出力先を指定する。

```sh
cabal test -O2 all --test-show-details=direct
cabal build -O2 solitaire-beam-bench
python3 scripts/verify-solver-speed.py \
  --binary "$(cabal list-bin -O2 exe:solitaire-beam-bench)" \
  --output benchmarks/new-speed-verification
```
