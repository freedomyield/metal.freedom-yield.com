# 2026-12-10 testnet 稽古（metalgo v1.14.2・7b の新しい照らし・publish-guard が入った main で、初めから通し直す）— 記録（下書き。結果は空）

> CHAIN: testnet
> PRIME_DIRECTIVE: TESTNET-FIRST — この稽古は testnet だけ。mainnet の鍵・mainnet への送信には触れない。
>
> 追記だけの文書（`docs/OPERATING_MODEL.md` W11）。書いた結果は書き換えず、直す時は打ち消し線と `REVISION` で直す。形は `docs/REHEARSAL_2026-12-03.md` に倣った。この版は下書きで、結果の欄は全て空。稽古を打った後に追記する。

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
| 3 | 7b の新しい照らし（L5）の dry-run | 経営者 | 要らない | 判断待ち（mainnet の HOME と設定の dir が要るため。総監督の判断待ち） |

## 2. 結果（空。稽古の後に追記する）

### 順 0

- 結果: （空）
- 記録のファイル: （空）
- testnet の tx: （空）

### 順 1

- 結果: （空）
- 記録のファイル: （空）
- testnet の tx: （空）

### 順 2

- 結果: （空）
- 記録のファイル: （空）
- testnet の tx: （空）

### 順 3

- 結果: （空）
- 記録のファイル: （空）
- testnet の tx: （空）

## 3. 正直な限界

（稽古の後に書く）
