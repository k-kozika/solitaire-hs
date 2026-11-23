# 計測方式による最適化阻害の確認

速度の採否には通常の`-O2`実行だけを使う。全関数profileでは通常ソルバーの
FreeCell index 2が通常版約2.6〜3.0秒に対し約85〜87秒、明示的な粗粒度SCCでも約54〜55秒だった。
これらのCPU比率を、通常版の正確なCPU内訳とみなさない。

追加確認として、GHC 9.10.3に実装されている`-prof -fprof-late`を使う。
このオプションはCore最適化後にcost centreを追加し、インライン化された処理は呼び出し先のcost centreへ
帰属するため、`-fprof-auto`とは内訳・関数名が変わり得る。
[GHC 9.10.3公式ガイド](https://downloads.haskell.org/ghc/9.10.3/docs/users_guide/profiling.html#ghc-flag-fprof-late)。

- Beam：診断6例×baseline / auto-shared / diversity / diversity-features（24実行）。
- 通常ソルバー：診断4例×baseline / session-plan（8実行）。
- 手順、終了理由、全探索カウンタを対応する通常版と照合する。
- 通常版の測定とは逐次実行し、コンパイルやprofileが通常版の計時へ重ならないようにする。
- 新しい探索方針や採用基準を増やす測定ではなく、すでに固定した比較の計測負荷を確認する。
- late版の実行時間も速度改善率としては用いない。ヒープのprofiling headerなどの差は残る。

もとの[事前プロトコル](PROTOCOL.md)と[選択記録](selection.json)は変更しない。
この補助測定は、選択を変えずにプロファイラの影響を確認するために追加した。

## 通常ソルバーの試作に含まれる追加Map参照の対照

最初の`session-plan`は、各Searchに保持した計画を`cachedTransitions`内で
`searches Map.! selected`から取り出す。呼び出し元はすでにSearchを持っているので、
その計画を引数で渡す`session-threaded`も試し、余分なMap参照が結論を歪めないか確認する。
新しいルート判定・評価は追加しない。

- 既存の全テストを実行する。
- 同じ4診断例×3反復でbaseline / session-plan / session-threadedを比較する。
- 同じ新シード先頭10件×全6ゲームでもbaseline / session-threadedを対応比較する。
- 終了理由・全手順・探索カウンタが一致することを必要条件にする。
- Beamの速度・探索の選択や設定は変更しない。
