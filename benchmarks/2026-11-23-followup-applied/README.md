# 自動処理の計画共有と、多様化＋特徴共有の本体適用

[6案の比較](../2026-11-23-followup-study/README.md)で選んだ組み合わせを本体へ取り込んだ。
ゲーム名による方針・配点の切り替えは追加していない。

## 変更

- `TransitionPlan`に自動処理の対象山一覧を保持し、分岐と貪欲連結で同じ計画を使う。
  新しい`plannedAction`は通常の操作と同じ移動・配札の検証を使う。
- 通常の`applyAction`と探索の自動処理本体を共有する。試作にあった重複実装は取り込まず、
  ルール順、山順、回収先の先着順、同じ山の繰り返し回収、表向き化を維持する。
- Nodeの特徴をスコアと多様化で共有し、配点は`scoreProfile`の一か所に置く。
- `QualityDiverseBeam`を追加し、`searchBeam`とCLIの`--beam`の既定方針にする。
  貪欲連結を維持し、連結前盤面は通常候補に追加しない。
- `RankedBeam`と既存の`DiverseBeam`も維持する。

| 利用箇所 | 既定の組み合わせ | 従来の順位付け | 連結前盤面も探索 |
|---|---|---|---|
| Haskell | `searchBeam` / `searchBeamWith QualityDiverseBeam` | `searchBeamWith RankedBeam` | `searchBeamWith DiverseBeam` |
| CLI | `--beam` / `--beam-quality` | `--beam-ranked` | `--beam-diverse` |
| benchmark | `beam` / `beam-quality` | `beam-ranked` | `beam-diverse` |

通常の再開可能best-firstソルバーとそのWasmセッションのインターフェースは維持している。
Quality方針はHaskellのビーム探索と`--beam`で使用する。
その後の[Wasm接続](../2026-11-23-wasm-current/README.md)で、Wasm APIとWeb Workerも
同じQuality方針に切り替えた。本節と以下の記録は、その接続前の本体適用時点のもの。

## 検証

| 検査 | 結果 |
|---|---|
| 既定Qualityと凍結した選択方針 | **185/185実行で終了理由・全手順・全探索カウンタ一致** |
| 明示Rankedと凍結した比較元 | **185/185実行で同じ照合に一致** |
| 既存Diverseと以前の凍結記録 | **6/6診断実行で同じ照合に一致** |
| 返された解の通常操作による再生 | **256件すべて勝利** |
| 1,839盤面のキーと全遷移 | **33,577,369バイトの出力SHA-256が適用前と一致** |
| ネイティブの既存・追加テスト | 通過 |
| Wasmビルド | 通過 |
| Webテスト | **47 pass / 0 fail** |
| TypeScript・Viteビルド | 通過 |

185盤面は、比較に使用した65盤面と新しい20シード×全6ゲームの120盤面。
Qualityは49/65と85/120、Rankedは41/65と78/120という以前の結果を再現した。
各方針に同じルール定義・幅64/山札段階・深さ500・総作業500,000・ヒープ512 MiBを与えた。
CLIの実行オプションも、新規成功例で`--beam`と`--beam-quality`の出力一致、
`--beam-ranked`の従来結果を確認している。

追加テストでは、自動処理の宣言順を固定点反復に変えていないこと、
繰り返し回収と表向き化フラグ、回収先の容量、非連番の山番号、
盤面更新後の計画再利用、検証エラーの一致を確認する。
Qualityの既定選択と、旧Diverseにだけ連結前の代案が残ることも検査する。

今回の再実行は本体適用の同一性確認であり、新たな速度改善率の測定ではない。
速度の根拠は[以前の反復・新シード比較](../2026-11-23-followup-study/TIMING.md)を参照。
Wasmの性能改善率は測定していない。

## 保存データ

- [376実行の集計](summary.json) / [全手順・カウンタ・RTS統計・差分](results.jsonl)
- [使用バイナリ・本体ソース・参照データのハッシュ](metadata.json)
- [元の凍結本体からの実装差分](implementation.patch)
- [キー・全遷移の一致](checks/engine-equivalence.json) / [CLIの実行確認](cli-check.json)
- [ネイティブテスト](checks/native-tests.log) / [Wasmビルド](checks/wasm-build.log)
- [Webテスト](checks/web-tests.log) / [TypeScript](checks/typescript.log) / [Vite](checks/web-build.log)
- [最終ソース・参照・結果の監査](checks/final-audit.json)

## 再現

既存の結果を上書きしない出力先を指定する。

```sh
cabal test -O2 all --test-show-details=direct
cabal build -O2 solitaire-beam-bench solitaire-solve
python3 scripts/verify-solver-followup-applied.py \
  --binary "$(cabal list-bin -O2 exe:solitaire-beam-bench)" \
  --solve-binary "$(cabal list-bin -O2 exe:solitaire-solve)" \
  --output benchmarks/new-followup-application-check
```
