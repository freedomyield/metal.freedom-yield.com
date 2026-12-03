# 2026-12-03 testnet 稽古（手元の proton CLI を 0.1.100 へ上げた後）— 記録

> CHAIN: testnet
> PRIME_DIRECTIVE: TESTNET-FIRST — この稽古は testnet だけ。mainnet の鍵・mainnet への送信には触れていない。
>
> 追記だけの文書（`docs/OPERATING_MODEL.md` W11）。書いた結果は書き換えず、直す時は打ち消し線と `REVISION` で直す。形は `docs/REHEARSAL_2026-12-01.md` に倣った。

## 0. 目的と範囲

- **目的**: 手元の proton CLI を 0.1.98 から 0.1.100 に上げた（2026-12-03・経営者の指示。別プロジェクトで見つかった依存の脆弱性の照らしから。`@proton/js` は 27.13.0 のまま）後も、凍結の範囲（`docs/CYCLE_GATE.md`「Script freeze around a rehearsed transition」）の稽古が前回（2026-12-01）と同じ期待どおりに動くかを見る。12/7 の 7c の exit 9 の見込み（`docs/CYCLE_GATE.md` の注記。0.1.98 を前提に書いた）がそのまま使えるかを見る。
- **範囲**: 前回と同じ。preflight・解錠・testnet への 1 回の送信・監査の記録・dry-run の記録・施錠の道が、期待どおりに動くこと。
- **やらないこと**: 判定の直し（2026-11-24 の決定 A のまま。送りの判定は exit 9 の見込み）。
- **打つ人**: 解錠・稽古の起動・施錠は経営者が Mac の端末で、起動ファイル 2 本（`~/.config/metal.freedom-yield.com/scripts/fy-reh-1-nosend.sh`・`fy-reh-2-send.sh`。共通部は `fy-reh-lib.sh`）で打った。AI は読み取りだけ（鍵の dir の中は読んでいない）。

## 1. 前提の確かめ（AI。読み取りだけ）

| 項目 | 結果 |
|---|---|
| 束ねた実物のコミット | 2ff0501（作業ツリーの変更 0） |
| 起動ファイル | 12-01 の物は使い終えて消していたので、要件から作り直した。確認役が盲検で見て、1 型の指摘（端末に残った preflight の上書きの env を外していない）→ 直し → 再確認で MERGE（`.superpowers/sdd/2026-12-03-t4/review.md`） |
| 監査の記録の書く先 | 予備の `backup/.fyd-broadcast-audit.log`。稽古の前は `phase=pre` 18・`phase=post` 18 |
| C と P | preflight の記録に 11 check が全て PASS と出た（C と P の一致を含む） |

## 2. 結果

| 稽古の日時 | 2026-12-03 12:21〜12:23 JST（送りの pre の行 03:23:09Z） |
|---|---|

| run | 実際の終了コード | 期待どおりか | 要点 |
|---|---|---|---|
| その 1（`fy-reh-1-nosend.sh`）: preflight | 0 | はい | `PRE-FLIGHT GREEN`（`checks: PASS=11 FAIL=0`） |
| その 1: 稽古（旗なし） | 10（wrapper 11） | はい | `ALREADY INSCRIBED ON TESTNET`。何も署名していない。施錠 0 |
| その 2（`fy-reh-2-send.sh`）: 稽古（`--allow-existing-cycle-anchor`） | 9（wrapper 10）OUTCOME UNKNOWN | はい（前回と同じ。決定 A） | testnet へ 1 回送った。施錠 0 |

| 欄 | 記入 |
|---|---|
| 監査の記録 | pre 19・post 19（各 1 行増えた）。末尾 2 行: `chain=testnet-a`・`memo_prefix=fya1c7`・`expiration=2026-12-03T03:33:07`。post の行は `outcome=unknown` |
| 送った tx | `3601aa1c50b3e4f406b25190055435f87dd48ae068c716babf581f9c1cf462f0`（block 419523564・2026-12-03T03:23:13 UTC） |
| executed（history の get_transaction。12:23 JST に AI が読んだ） | はい。4 action（全て `eosio.token::transfer`。memo の頭 `fya1c7-id`・`fya1c7-ob`・`fya1c7-ar`・`fya1c7`） |
| E と block の時刻の差 | 594 秒（`EXPIRE_SECONDS`=600 以内） |
| dry-run の記録（`backup/.fya-testnet-dryrun-log.json`） | 更新の時刻 2026-12-03 12:22（`stat`） |
| receipt（`backup/.fya-testnet-receipt.json`） | **書かれていない**（決定どおり）。更新の時刻は 2026-11-06 13:35 のまま（`stat`）。送りの判定が exit 9（unknown）で、receipt を書く手の前で終わるため |

**判定**: 前回と同じ期待どおり（preflight 0 → 稽古 10 → 施錠 0、稽古 9 → 施錠 0。監査の記録は各 1 行増。receipt は書かれない）。前回との違いは proton CLI の版だけで、終了コードは全て 12-01 と同じ。

## 3. E の確定の後の読み直し（追記）

- 12:36 JST に読み直した。LIB は 2026-12-03T03:33:17.500 で E（03:33:07）を過ぎていた。
- tx `3601aa1c…62f0` は executed・4 action のまま。
- 稽古の口座の 03:00Z 以降の `fya1c7` の transfer は、この tx の 4 件だけ（2 回目の送信は無い）。
- 監査の記録は pre 19・post 19 のまま。
- 終了 9 の判定は前回までと同じく安全な側に倒れたもので、送信は 1 回だけ載った。

## 4. 正直な限界

- この稽古が確かめたのは、proton CLI を 0.1.100 に上げた後も、凍結の範囲の稽古（preflight・解錠・稽古・監査の記録・dry-run の記録・施錠）が前回と同じ終了コードで動いたことだけ。12/7 の転換が安全だという証拠にはならない（`docs/REHEARSAL_2026-11-20.md` §6 の L1〜L8 と、`docs/REHEARSAL_2026-12-01.md` §4 の限界はそのまま残る）。
- **判定が unknown に倒れる原因（push の出力の JSON の前の行）は、今回のログでは確かめていない。** 材料のログに `get abi` の行は 0 件。出力は wrapper の中で読まれ、ログには出ない形の見込みだが、確かめていない。12/7 の 7c が exit 9 になる見込みは、終了コードが前回と同じという事実からの推定。
- 起動ファイルは作り直した物で、前回の物と行単位で同じかは分からない。
- mainnet の鍵の dir と `key/broadcast/config` の道は、この稽古では動いていない。receipt の道は実物で動いていない。
