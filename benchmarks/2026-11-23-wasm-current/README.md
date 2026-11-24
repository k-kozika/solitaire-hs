# 現行ビームソルバーのWasm接続

Wasmの一括`solve`とWeb Workerの`createSolver` / `advanceSolver`を、
本体の`QualityDiverseBeam`へ接続した。全6ゲームで同じ実装・設定を使い、
ゲームIDは`Definition`の選択だけに使う。共有した自動処理計画・特徴をそのまま利用する。

## 再開と保持

- 冷間探索と分割探索は同じカーネルを使う。分岐列挙または連結候補の走査1回を
  1作業として、部分的な連結処理や層の途中から再開する。予算追加のたびに探索し直さない。
- 幅64/山札段階・深さ500・盤面ごとの総作業500,000を維持する。
  Workerは初回32作業、その後1〜4,096作業を10 ms目標で調整してイベントループに戻る。
- Undo用に最大8盤面を保持する。保持中の未完了探索の累積作業合計も500,000以内にし、
  古い非選択盤面を探索ごと破棄する。これは論理的な上限で、バイト単位のメモリ上限ではない。
- 勝利まで再生確認した実盤面の解法末尾を最大4,096件共有する。
  枝刈り・深さ・作業上限による停止は`LimitReached`（判定不能）として扱い、負の証明にしない。
- 参照は不変で、置き換えた参照・一時ステップ・新規配札前の参照を解放する。
  通常操作・Undo・キャンセルでは同じセッションを利用する。

## 検証

[固定した参照データ](../../web/test/fixtures/beam-reference.json)は、以前の未使用20シードの
うち先頭2シード×6ゲームの12件。今回の接続に合わせてシード・配点・探索設定を選び直していない。
解けた7件・判定不能5件すべてで、Wasmと固定済みネイティブ記録の結果・累積作業数が一致した。
解けた7件では全手順のSHA-256も一致し、Wasm上で全手順を再生して勝利した。
これは全120件をWasmで再測定した結果ではない。

[Workerテスト](../../web/test/beam-worker.test.ts)は本物の生成済みWasm APIを
`AnalysisRunner`に渡し、タイマーだけを差し替えて実行する。
実ブラウザ内でのスレッド通信や描画性能の計測ではない。
既存のWorkerライフサイクル検査に加え、保持中のUndo再開と9盤面目での古い探索の破棄も検査した。

ネイティブでは3方針の細かな分割実行と一括実行の完全な`BeamResult`一致を検査する。
分割サイズは0・1・3・17・32で、元の不変参照を再利用しても状態が変わらないことを確認する。
別途、以前の376件の凍結記録と照合し、終了理由・全手順・全探索カウンタが
376/376件で一致した。解けた256件は通常のエンジン操作で勝利まで再生した。
内訳はQuality 185件（134解）、Ranked 185件（119解）、旧Diverseの診断6件（3解）。

| 検査 | 結果 |
|---|---|
| ネイティブの凍結記録照合 | 376/376一致、256解すべて再生して勝利 |
| 本物のWasm APIを使ったWorkerループ | 6ゲーム×2シードで結果・作業数一致、7解の全手順ハッシュ一致・勝利まで再生 |
| Web/Wasmの全体テスト | 59 pass / 0 fail |
| 追加した保持・破棄の検査 | 1 pass / 0 fail |
| ネイティブの全テスト | 通過 |
| Wasm生成・TypeScript・Vite本番ビルド | 通過 |

速度改善率を新たに測定したものではない。ネイティブの実行時間は単発の記録であり、
速度比較の反復実験ではない。Wasmのテスト時間には解法再生とテスト側の処理も含む。

## 記録と再現

Wasm生成物は従来どおりGit管理せず、ソースから再生成する。

- [全376件の結果・全手順・カウンタ・RTS統計](results.jsonl) / [集計](summary.json)
- [ネイティブのバイナリ・ソース・参照ハッシュ](metadata.json)
- [前回コミットからの接続実装差分](integration.patch)
- [ネイティブテスト](checks/native-tests.log) / [Wasm生成](checks/wasm-build.log)
- [Web/Wasmテスト](checks/web-tests.log) / [追加保持テスト](checks/retention-tests.log)
- [型検査](checks/typescript.log) / [本番ビルド](checks/web-build.log)
- [最終ハッシュ・結果監査](checks/final-audit.json)

```sh
cabal test -O2 all --test-show-details=direct
bash scripts/build-wasm.sh
bun run --cwd web test
cd web
bunx tsc -b
bunx vite build
```

全376件のネイティブ記録照合は、既存結果を上書きしない出力先で実行する。

```sh
cabal build -O2 solitaire-beam-bench solitaire-solve
python3 scripts/verify-solver-followup-applied.py \
  --binary "$(cabal list-bin -O2 exe:solitaire-beam-bench)" \
  --solve-binary "$(cabal list-bin -O2 exe:solitaire-solve)" \
  --output benchmarks/new-wasm-current-check
```
