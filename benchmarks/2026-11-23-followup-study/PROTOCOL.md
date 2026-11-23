# 現行ソルバーを起点とする6案の独立実験

本体は変更せず、`baseline/` に入力を凍結し、`sources/` に独立した試作を保存する。
各実行はソースとバイナリのSHA-256に対応付ける。ゲーム名による処理・配点の変更はしない。

## 比較する具体的な実装

| 提案 | 条件 | 実装 |
|---|---|---|
| 1 多様化の分離 | diversity | 上位半分＋未登場特徴。連結前盤面を投入しない |
| 2 通常ソルバーのルート再利用 | session-plan | 各再開可能SearchにTransitionPlanを保持。異なる山集合のrootは別計画 |
| 3 連結・自動処理 | mechanics | 自動処理の山集合を計画化し、連結候補のルート表と同じ盤面の空き数を共有 |
| 3 の切り分け | auto-plan / join-plan | 上記2変更を単独でも比較 |
| 4 キー・特徴の中間データ削減 | compact | 山ごとにByteString化して正規化・連結。Nodeに特徴を保持し、評価と多様化で共有 |
| 4 の切り分け | key-bytes / feature-share | キー変更と特徴共有を単独でも比較 |
| 5 方針の交互再開 | portfolio | Rankedとdiversityを4096作業ごとに交互進行。継続を保持し合計予算を共有 |
| 5 の対照 | resume-control | 同じ継続実装でRankedだけを最後まで進め、再開機構の負担を測る |
| 6 復帰の順位範囲拡大 | paged-recovery | 各checkpointに次の2組だけでなく後続順位範囲を順に保存。32 checkpoint/4096 node/32復帰/逸脱2回は維持 |

3は事前計算と盤面内共有の実験であり、全特徴や自動処理を完全に差分更新する実装ではない。
4はバイト列による山単位処理であり、盤面全体の配列表現への置換ではない。
6は有限メモリの順位範囲回収であり、完全なbeam-stack/BULBの実装や完全性の主張ではない。
結果の否定範囲はこれらの具体的実装に限る。

## 事前に固定する測定

- GHC 9.10.3、通常版`-O2`。CPUを固定して1プロセスずつ実行し、条件順を固定乱数で並べ替える。
- ヒープ512 MiB、nursery 4 MiB、stack 64 MiB。通常のdeadline 30秒。
- 主比較：既存シード先頭10件×6ゲームに以前の診断6例を追加した65盤面。
  baseline / diversity / mechanics / key-bytes / feature-share / compact / portfolio / paged-recovery。
  幅64/phase、深さ500、総作業500,000。すべての解を外部の通常applyActionで再生する。
- 通常ソルバー：先頭10件×6ゲーム、baseline / session-plan、2500展開。
  主探索と短縮を含むCurrentの同じ測定器を使用し、保持制限なし。
- 反復：以前の診断6盤面でbaselineと速度変更を3反復。通常ソルバーも成功・失敗を含む例で3反復。
- 関数別プロファイル：診断6盤面でbaseline / diversity / mechanics / compact / portfolio / paged-recovery。
  別ビルド`-prof -fprof-auto`、`-p -hy -i0.02`。通常版の手順・探索カウンタとの一致を検証する。
  通常ソルバーはbaseline / session-planの診断例を追加する。
- 選択後：新しい`Random(2026112318).getrandbits(64)`の20シード×全6ゲーム。
  選択した速度変更を単独で、および選択した探索方針との組合せで評価する。
  選択は新シードを実行する前に`selection.json`へ保存し、条件を追加調整しない。
- 同時間比較：新シード先頭10件×全6ゲーム、プロセス全体3秒、作業上限5,000,000。
  baseline / 選択速度変更 / 選択探索方針を比較する。タイムアウトとメモリ失敗は未解決に含める。

## 指標と解釈

- 解決数、ゲーム別の新規成功・回帰、終了理由、実手数。
- 同じ盤面の探索時間、全試行時間、累積割り当て、GC時間、最大RSS。
- 速度変更は終了理由・全手順・探索カウンタの一致を必要条件にする。
- 反復速度比は盤面ごとの対応比の中央値を取り、盤面間で幾何平均する。
  区間は盤面単位のbootstrapとし、反復を別の配札として数えない。
- profilingの比率を通常版の速度向上率と読み替えない。
- 割り当て・GCの統計採取は独立した手順再生より前に移して全条件で共有する。
  統計採取のための探索後GCはGC時間に含まれるが、探索内時間には含まれない。
- portfolioのfrontier/visited/reserveカウンタは2探索の個別high-water markの和なので上界。
  実メモリ比較にはプロセスRSSとGHC live bytesを使う。
- 成功集合が変わる条件の総時間差は、純粋な速度改善として扱わない。
- Beamの未解決は解なしの証明ではない。ネイティブの結果をWasmへ外挿しない。

## 再現

`scripts/prepare-solver-followup.py` がスナップショット、差分、ビルド記録を生成する。
`scripts/run-solver-followup.py` が同じ入力・バイナリ・設定での再開を検証し、raw JSON、RTS、profileを保存する。
測定済みソースには`SEALED`を置き、異なる内容への上書きを拒否する。

## 主比較の途中に固定する追加の切り分け・選択基準

主比較の完了前に、次を追加する。いずれも新シードの結果を見ずに固定する。

- 特徴共有はRankedでは重複計算を減らせないため、diversity / diversity-features /
  diversity-compactも診断6例で3反復し、多様化時の共有効果を直接測る。
- 通常ソルバーはKlondike index 4、Spider index 3、FreeCell index 2、Yukon index 5を
  同じ2500展開で各3反復し、同じ4例で別ビルドのprofileも採取する。
- Beamの速度候補はauto-plan / join-plan / mechanics / key-bytes / feature-share / compact。
  全トレースが一致し、反復の幾何平均速度比が1を上回る候補のうち最大のものを
  新シード検証へ進める。差が小さい・区間が1を跨ぐ場合は、選択しても採用根拠が弱いと明記する。
- 探索方針は主比較65盤面で解決数最大、同点なら回帰が少ないもの、なお同点なら
  全プロセス時間が短いものを選ぶ。ゲーム別の切り替えや配点調整はしない。
- 多様化時の特徴共有が反復で1.05倍以上かつ盤面bootstrap区間の下限が1より大きい場合だけ、
  最終探索条件に追加する。キーの共有効果と混ぜず、単独のdiversity-featuresで判定する。
- 新シード先頭10件×全6ゲームでも通常ソルバーのbaseline / session-planを2500展開で比較する。

## 関数別profileを受けた追加（新シードの実行前）

Spider診断2例の比較元では自動処理がCPUの22.4% / 23.7%、割り当ての42.5% / 43.6%を占めた。
`auto-plan`はplannedTransitionsでだけ計画を再利用し、`mechanics`は連結にも再利用するが
移動ルート表への置換を同時に含む。その切り分けとして`auto-shared`を追加する。

- 移動判定は既存の`applyMove`をそのまま使い、自動処理の計画だけを合法手生成と連結から共有。
- baseline / auto-plan / auto-shared / mechanicsを診断6例×3反復で比較し、同じトレースを必要条件とする。
- `auto-shared`も速度候補の選択対象に追加する。他の選択基準は変えない。
- 追加profileはKlondike index 4、Spider index 12、FreeCell index 22で採取する。
  多様化時の特徴共有が採用基準を満たす場合は同じ3例のprofileも追加する。
- 既存の測定済みソースは変更せず、追加条件を独立したディレクトリとハッシュで保存する。

## 通常ソルバーの計測負荷の確認

全関数profileのFreeCell index 2では1実行が約87秒となり、通常版より計測負荷が大きい。
小さい比較関数への`-fprof-auto`の影響を区別するため、通常ソルバーの4診断例を
`-prof`と明示的な粗粒度SCC（advance / searchKey / cache / trim / 合法手生成 / 自動処理）でも採取する。
自動の全関数SCCは付けず、同じ2500展開・同じ手順を確認する。これは速度候補を追加する実験ではなく、
関数別のCPU比率がinstrumentationに依存する度合いを確認する補助測定である。
