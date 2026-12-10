# 2026-12-10 testnet 稽古（metalgo v1.14.2・7b の新しい照らし・publish-guard が入った main で、初めから通し直す）— 記録

> CHAIN: testnet
> PRIME_DIRECTIVE: TESTNET-FIRST — この稽古は testnet だけ。mainnet の鍵・mainnet への送信には触れない。
>
> 追記だけの文書（`docs/OPERATING_MODEL.md` W11）。書いた結果は書き換えず、直す時は打ち消し線と `REVISION` で直す。形は `docs/REHEARSAL_2026-12-03.md` に倣った。~~この版は下書きで、結果の欄は全て空。稽古を打った後に追記する。~~ REVISION 2026-12-10: 順 0〜3 の結果を追記した。

## 0. 目的と範囲

- **目的**: metalgo v1.14.2・7b の新しい照らし（L5・230983e）・publish-guard などが入った今の main（a12d5a7）で、凍結の範囲（`docs/CYCLE_GATE.md`「Script freeze around a rehearsed transition」）の稽古を初めから通し直す。経営者の承認 2026-12-10「今日テストしましょう。」
- **凍結の範囲の差**（機械の洗い出し。監督が出した）:
  - 12/3 の基点 2ff0501 から a12d5a7 までに、凍結の範囲で 12 ファイルが変わった: `bin/safe-broadcast`・`preview-cycle-anchor-broadcast.sh`・`sign-anchor-event.sh`・`run-testnet-rehearsal.sh`・`gen-identity.sh`・`gen-anchor-source.sh`・`resume-after-cycle-start.sh`・`append-anchor-history.sh`・`gen-anchor-receipt.sh`・`commit-anchor-source.sh`・`push-to-web-host.sh`・`uptime-history.sh`。
  - 12/9 の基点 210f178 からは 3 ファイル: `preview-cycle-anchor-broadcast.sh`（7b の照らし・230983e）・`run-testnet-rehearsal.sh` と `sign-anchor-event.sh`（コメントだけ・6e28ab1）。
  - 洗い出しの命令: `git diff --stat <基点> a12d5a7 -- <steps[].scripts と CYCLE_GATE の拡張の 6 本>`（bash で）。
- **打つ人**: 解錠・稽古の起動・施錠は経営者が Mac の端末で、`bash ~/.config/metal.freedom-yield.com/scripts/<台本>.sh` の 1 行で打つ。AI は読み取りだけ。
- **作業ツリー**: `.claude/worktrees/rh1210`（detached・a12d5a7・変更 0）。
- **やらないこと**: mainnet への送信。判定の直し。

## 1. 打つ順

| 順 | 台本 | 打つ人 | 解錠 | 期待 |
|---|---|---|---|---|
| 0 | `fy-rh-1210-0-run-precheck.sh` | AI（読むだけ） | 要らない | `PRECHECK_RC=0` |
| 1 | `fy-rh-1210-1-first.sh` | 経営者 | 台本の中で 1 回 | `WORKTREE_RC=0`・`R1_RC=2`・`UNLOCK_RC=0`・`R4_RC=0`・`PREFLIGHT_RC=0`・`REHEARSAL_RC=10`・`LOCK_RC=0`・`R7_RC=2` |
| 2 | `fy-rh-1210-2-flagged.sh` | 経営者（1 の結果を見て、改めての承認の後） | 台本の中で 1 回 | `WORKTREE_RC=0`・`R1_RC=2`・`UNLOCK_RC=0`・`R4_RC=0`・`REHEARSAL_RC=0`・`LOCK_RC=0`・`R7_RC=2` |
| 3 | 7b の新しい照らし（L5）の dry-run | 経営者 | 要らない | ~~判断待ち（mainnet の HOME と設定の dir が要るため。総監督の判断待ち）~~ REVISION 2026-12-10 12:2x: 経営者の承認（「はい」）で台本 `fy-rh-1210-3-preview7b.sh` を置いた（解錠しない・送信しない・dry-run だけ。tx は順 2 の記録から読む）。期待: `[3/5]` の ✓ の行・`PREVIEW7B_RC=12`（cycle 8 は mainnet に既に在る＝正しい止まり方）・`MATCH_LINE=present` |

## 2. 結果（2026-12-10 に追記）

### 順 0

- 結果: `PRECHECK_RC=0`（27 項目 PASS。7b の前提 3 項目を含む）。確認役の指摘 1 型（dag_root の読み）を直した後に、もう一度 `PRECHECK_RC=0`
- 記録のファイル: 無し（AI が画面の出力で確かめた）
- testnet の tx: 無し（読むだけ）

### 順 1

- 結果: 全て期待どおり（`WORKTREE_RC=0`・`R1_RC=2`・`UNLOCK_RC=0`・`R4_RC=0`・`PREFLIGHT_RC=0`・`REHEARSAL_RC=10`・`LOCK_RC=0`・`R7_RC=2`）。送信なし
- 記録のファイル: `~/.config/metal.freedom-yield.com/backup/fy-rh-1210-1-first-20261210-121325.log`
- testnet の tx: 無し

### 順 2

- 結果: 全て期待どおり（7 つの RC が PASS: `WORKTREE_RC=0`・`R1_RC=2`・`UNLOCK_RC=0`・`R4_RC=0`・`REHEARSAL_RC=0`・`LOCK_RC=0`・`R7_RC=2`）。testnet へ 1 回送信
- 記録のファイル: `~/.config/metal.freedom-yield.com/backup/fy-rh-1210-2-flagged-20261210-121654.log`
- testnet の tx: `52b9a8487f124ca1ac03e7c8f85b0761178fb52720e9736f8f2d027b35650053`

### 順 3

- 結果: 期待どおり。`[3/5]` の ✓ の行（公開の刻印の記録・設定・dry-run の actor と sink が一致）あり・`PREVIEW7B_RC=12`・`MATCH_LINE=present`。gate 1 の testnet tx（順 2 の tx）は block 420730671 で ✓・gate 3 の chain_id ✓。`[4/5]` の absence の確かめの子は present（cycle 8 の刻印が mainnet に在る）で 0 以外を返し、7b は exit 12（正しい止まり方）。解錠なし・送信なし
- 記録のファイル: `~/.config/metal.freedom-yield.com/backup/fy-rh-1210-3-preview7b-20261210-122502.log`
- testnet の tx: 無し（gate 1 の照らしに順 2 の tx を使った）

## 3. 正直な限界

- 順 2 は `BROADCAST OK` が直接返る道を通った。「OUTCOME UNKNOWN → 履歴で確定」の道は今回も通っていない。
- 順 3 の 7b は `[4/5]` の exit 12 で止まる形でしか通せない（今の cycle の刻印が既に在るため）。exit 0 まで通る形は次の転換の日に初めて走る。
- 7b の出力に「reason above」と出るが、その上に理由の行が記録に無い（absence の子の present の行が記録に入っていない）。次の工程の候補。
- 7b が読む env のうち、台本が外していないもの（作業ツリー・公開のサイトの向き先を変えうる名）がある。本番の 7b の形も同じで、外すかは本番の手順と組で決める（次の工程）。
- 7b は mainnet の鍵の HOME と設定の dir の道を渡して打つ（解錠はしない）。鍵の dir の中は AI が読んでいない。
