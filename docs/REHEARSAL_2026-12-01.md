# 2026-12-01 testnet 稽古（知らせの道を 1 つにした合流の後）— 記録

> CHAIN: testnet
> PRIME_DIRECTIVE: TESTNET-FIRST — この稽古は testnet だけ。mainnet の鍵・mainnet への送信には触れていない。
>
> 追記だけの文書（`docs/OPERATING_MODEL.md` W11）。書いた結果は書き換えず、直す時は打ち消し線と `REVISION` で直す。形は `docs/REHEARSAL_2026-11-27.md` に倣い、今日の分を最小にした。

## 0. 目的と範囲

- **目的**: 知らせの道を 1 つにした合流（`fyd_notify`。設計書 `docs/superpowers/specs/2026-11-30-notify-single-route-design.md` の 9.3 の手 T3）の後、凍結の範囲（`docs/CYCLE_GATE.md`「Script freeze around a rehearsed transition」）の稽古をやり直す。前回（2026-11-27・`99affb9`）と同じ期待どおりに動くかを見る。
- **範囲**: 前回と同じ。preflight・解錠・testnet への 1 回の送信・監査の記録・dry-run の記録・施錠の道が、期待どおりに動くこと。
- **知らせの段は、この稽古では確かめていない**: 稽古の道（`scripts/run-testnet-rehearsal.sh` から呼ばれる script）は `fyd_notify` を呼ばない。だから T3 は凍結の範囲の稽古として確かめ、新しい知らせの道の確かめは T2（空打ち）が受け持つ。
- **やらないこと**: 判定の直し（2026-11-24 の決定 A のまま。送りの判定は 11-20・11-27 と同じく exit 9 の見込み）。
- **打つ人**: 解錠・稽古の起動・施錠は経営者が Mac の端末で、起動ファイル 2 本（`~/.config/metal.freedom-yield.com/scripts/fy-reh-1-nosend.sh`・`fy-reh-2-send.sh`）で打った。AI は読み取りだけ（鍵の dir の中は読んでいない）。

## 1. 前提の確かめ（AI。読み取りだけ）

| 項目 | 結果 |
|---|---|
| 束ねた実物のコミット | 87c8eff（作業ツリーの変更 0） |
| 起動ファイル 2 本 | 確認役が盲検で見て MERGE（`.superpowers/sdd/2026-12-01-t3/review.md`） |
| 監査の記録の書く先 | 予備の `backup/.fyd-broadcast-audit.log`。稽古の前は `phase=pre` 17・`phase=post` 17 |
| C と P | C=7・P=fya1c7（公開の anchor-source。schema 1）。preflight の記録に 7 と一致と出た |

## 2. 結果

| 稽古の日時 | 2026-12-01 14:37〜14:40 JST（送りの pre の行 05:40:23Z） |
|---|---|

| run | 実際の終了コード | 期待どおりか | 要点 |
|---|---|---|---|
| その 1（`fy-reh-1-nosend.sh`）: preflight | 0 | はい | `PRE-FLIGHT GREEN`（11 check が全て PASS） |
| その 1: 稽古（旗なし） | 10（wrapper 11） | はい | `ALREADY INSCRIBED ON TESTNET`。何も署名していない。施錠 0 |
| その 2（`fy-reh-2-send.sh`）: 稽古（`--allow-existing-cycle-anchor`） | 9（wrapper 10）OUTCOME UNKNOWN | はい（11-20・11-27 と同じ。決定 A） | testnet へ 1 回送った。施錠 0 |

| 欄 | 記入 |
|---|---|
| 監査の記録 | pre 18・post 18（各 1 行増えた）。pre の行: `chain=testnet-a`・`memo_prefix=fya1c7`・`expiration=2026-12-01T05:50:22`。post の行: `outcome=unknown` |
| 送った tx | `2669a0f2bf67ae62ee1db120d96b0aeb4c0b621af6988cd9efe6e7c11b524a9a`（block 419194493・2026-12-01T05:40:26 UTC） |
| executed（Hyperion v2 の get_transaction） | はい。4 action（memo の頭 `fya1c7-id:`・`fya1c7-ob:`・`fya1c7-ar:`・`fya1c7:`） |
| E と block の時刻の差 | 596 秒（`EXPIRE_SECONDS`=600 以内） |
| dry-run の記録（`backup/.fya-testnet-dryrun-log.json`） | 更新の時刻 2026-12-01 14:40（`stat`） |
| receipt（`backup/.fya-testnet-receipt.json`） | **書かれていない**（決定どおり）。更新の時刻は 2026-11-06 13:35 のまま（`stat`）。送りの判定が exit 9（unknown）で、receipt を書く手の前で終わるため。receipt の実物の確かめは、判定を直した後（12/7 の後）の稽古に残る |

**判定**: 前回と同じ期待どおり（preflight 0 → 稽古 10 → 施錠 0、稽古 9 → 施錠 0。監査の記録は各 1 行増。receipt は書かれない）。

## 3. E の確定の後の読み直し（追記）

- 14:54 JST（05:54Z）に読み直した。LIB は 2026-12-01T05:51:23.500 で E（05:50:22）を過ぎていた。
- tx `2669a0f2…4a9a` は executed・4 action のまま（memo の頭は上と同じ 4 つ）。
- 稽古の口座の transfer の total は 12（前回 11-27 の記録の 8 + この tx の 4 と一致）。新しい順の先頭 4 件は、この tx の 4 action（05:40:26）だけで、その次は 11-27 の別の tx。E までに、この tx 以外の `fya1c7` の transfer は無い（2 回目の送信は無い）。tx の直後の total は別に読んでいない（E の後の 1 回の読みだけ）。
- 監査の記録は pre 18・post 18 のまま。
- 終了 9 の判定は 11-20・11-27 と同じく安全な側に倒れたもので、送信は 1 回だけ載った（12/7 の 7c の exit 9 の見込みどおり。`docs/CYCLE_GATE.md` 7c の注記）。

## 4. 正直な限界

- この稽古が確かめたのは、知らせの道を 1 つにした合流の後も、凍結の範囲の稽古（preflight・解錠・稽古・監査の記録・dry-run の記録・施錠）が前回と同じ結果で動いたことだけ。12/7 の転換が安全だという証拠にはならない（`docs/REHEARSAL_2026-11-20.md` §6 の L1〜L8 はそのまま残る）。
- **新しい `fyd_notify` の道は、この稽古では通っていない**（§0）。9.3 の T3 の確かめの列の「知らせの段は新しい `fyd_notify` を通る」は確かめていない。T2（空打ち）の受け持ち。
- mainnet の鍵の dir（`key/mainnet`）と `key/broadcast/config` の道は、この稽古では動いていない。preflight が mainnet の HOME の設定を読む check だけが通った。
- receipt の道は実物で動いていない（§2）。
