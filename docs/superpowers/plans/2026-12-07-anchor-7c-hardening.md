# 7c hardening Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 2026-12-07 の 7c の 4 つのつまずき（索引の不調・確認の語・keystore の lock・読めない push の出力）を、認可の前に機械で見つけるか、機械が自分で確かめる形にする。

**Architecture:** 判定は既にある部品を再利用する（absence check は子として呼ぶ・履歴の確かめは id-only のループを関数に出す）。新しい部品は keystore の確かめのライブラリ 1 つと、それを人に見せる読み取りの台本 1 つだけ。手順（7b・7c の印字と CYCLE_GATE）は非対話の 1 行に固定する。

**Tech Stack:** bash・jq・curl・GNU `timeout`・proton CLI。新しい依存は無し。

**Spec:** `docs/superpowers/specs/2026-12-07-anchor-7c-hardening-design.md`（承認 2026-12-07 17:0x「推奨で」= §11 の 1〜3 は全て推奨。commit 2655d90）。担当はこの計画と設計書の両方を読む。

## Global Constraints

- 監査の段 3。PRIME DIRECTIVE: 担当は broadcast・push・deploy・host の変更・testnet の稽古の起動をしない。試験は全て偽の `proton`・`curl`（PATH の stub）で、本物の keystore に触らない（HOME は使い捨ての dir）。
- 変異の試し（壊して落とす）は safe-run（`~/htdocs/00_INFRA_TOOLS/safe-run`）で包んで流す（憲法 6 章 #23）。
- `/tmp` に書かない（試験の一時の物は自分の worktree の `.tmp-<lane>/` か `mktemp -d` を worktree の下に）。
- 判定の部品は安全な側に倒す（全条件が揃った時だけ例外。欠け・想定外は「開いていない」「確かめきれない」）。設定の鍵・止める旗を足さない。
- パス・定数は定義の節に 1 回だけ書く（coding-design の芯）。keystore の HOME は `scripts/lib/operator-paths.sh` の `FYD_KEYSTORE_MAINNET_REL`・`FYD_KEYSTORE_TESTNET_REL` だけを使う。
- 実在のオンチェーンのアカウント名を試験・文書に書かない（fixture は既にある偽の名を使う）。
- **`/tmp` の置き場（token・dry-run log・断片）は監督 C の工程 5 の持ち場。** この計画のどの工程も `/tmp/…` の道の値・`FY_SIGN_OUTPUT_DIR` の既定・`DRYLOG` の既定・token の道の値を変えない。ぶつかる行は下の「C とぶつかる所」の表のとおりに書き分ける。

### C とぶつかる所（書き分け）

| ファイル・行（`5b36568`） | B が変える所 | B が変えない所（C の持ち場） | 合流の順 |
|---|---|---|---|
| `scripts/preview-cycle-anchor-broadcast.sh:157`（`DRYLOG` の既定）・`:483-492`（`[5/5]` の token と 7c の印字） | `[5/5]` の印字に `--non-interactive` を足し、token の行と 7c の行を `&&` の 1 行にし、「60s」と書き、「typing verbatim」の行を消す | token の道の文字列・`$DRYLOG` の値 | C の束が先に main に入っていれば、B の枝を main に rebase し、道は C の値（変数）をそのまま使う。B が先なら、C が B の 1 行の形の中の道だけを替える |
| `scripts/cycle-transition.sh:754`・`:757`（7c の行）・`:725-726`（token の片付け） | 7c の行に `--non-interactive` と token の前置きの説明 | `/tmp/fya-…` と token の道の文字列 | 同上 |
| `scripts/sign-anchor-event.sh` の `OUTPUT_FILE` の既定（`FY_SIGN_OUTPUT_DIR`） | exit 9 の時に同じ `OUTPUT_FILE` へ書く処理を足す | 既定の dir の値 | 同上（B は `$OUTPUT_FILE` しか参照しない） |
| `docs/CYCLE_GATE.md` の 7c の箱 | 確認の語の説明・2026-11-24 の注記・exit 9 の 1 項・keystore の確かめの 1 項 | `/tmp/…` の道を書いた行 | 同上 |

## Review Focus

1. **lock の keystore で `key:list` が鍵を出さずに rc 0 で終わる**（prompt が EOF で黙って終わる形）→ 鍵 0 個なので「開いていない」（rc 1）。W1 の試験 `t_rc0_no_keys` で固定。
2. **履歴が tx を引けるが `executed:false`** → 確かめきれない（exit 9）。W2 の試験 `t_confirm_executed_false` で固定。
3. **wrapper の stdout が exit 9 で 64 hex の後ろに空行や 2 行目を持つ** → 断片を書かない。W3 の試験 `t_rc9_two_lines` で固定。
4. **absence check の子が見つからない・実行できない**（127/126）→ 7b は exit 12（0 以外は全て止める）。W4 の試験 `t_absence_child_missing` で固定。
5. **非対話で gate 1 の curl が 2 回とも 15 秒の上限まで待つ（最悪 30 秒）** → 直前に作った token は gate 2 を通る。W2 の試験 `t_gate1_slow_token_ok` で固定（時間を実際に待たず、token の時刻を 45 秒前にして通ること・61 秒前にして exit 3 になることで、60 秒の期限の境を固定する。harness の delay は時間でなく回数なので使わない）。

---

### Task W1: keystore の確かめ（ライブラリと読み取りの台本）

**Files:**
- Create: `scripts/lib/keystore-unlock-probe.sh`
- Create: `scripts/check-keystore-unlocked.sh`
- Test: `tests/keystore-unlock-probe/test-keystore-unlock-probe.sh`

**Interfaces:**
- Produces: `ksp_keystore_is_unlocked`（引数なし。今の `$HOME` で判定。rc 0 = 開いている・rc 1 = それ以外。rc 0 の時だけ stdout に鍵の数の 10 進 1 行。stderr に理由 1 行 `keystore-unlock-probe: <理由>`）。定義の節: `KSP_TIMEOUT_SECONDS=15`・`KSP_PROMPT_WORD=password`・`KSP_PUBKEY_PATTERN='(PUB_K1_|EOS)[1-9A-HJ-NP-Za-km-z]+'`。読み込みの印 `KSP_LOADED=1`（W2 が「読めたか」を確かめる）。
- Produces: `scripts/check-keystore-unlocked.sh --chain=<mainnet-a|testnet-a>`。exit 0 → stdout `UNLOCKED keystore=<mainnet|testnet> keys=<n>`・exit 2 → 開いていない・分からない（stderr に unlock を経営者にお願いする 1 行。proton の命令そのものは書かない）・exit 1 → 使い方の誤り。HOME は呼んだ側のものを使わず、`operator-paths.sh` の名前から `$(fyd_login_home)/<REL>` で組んで関数を呼ぶ（`fyd_login_home` は `scripts/lib/require-keystore-home.sh`）。頭の 10 行内に `# PRIME_DIRECTIVE: TESTNET-FIRST — safe (no broadcast).` と `CHAIN: none — READ ONLY`。

- [ ] **Step 1: 試験を書く**（偽の `proton` と偽の `timeout` は試験の dir の PATH に置く。偽の proton は `STUB_KEYLIST_MODE` で振る舞いを変える）
  - `t_unlocked`: rc 0・stdout に `PUB_K1_…` 3 つ → rc 0・stdout `3`
  - `t_timeout`: 偽の timeout が 124 → rc 1
  - `t_rc_nonzero`: rc 2 → rc 1
  - `t_rc0_no_keys`: rc 0・鍵 0 → rc 1
  - `t_prompt_with_keys`: 鍵 2 つ＋stderr に `Enter Password:` → rc 1（大文字小文字を問わない）
  - `t_no_timeout_bin`・`t_no_proton_bin`: PATH に無い → rc 1
  - `t_stdin_closed`: 偽の proton が stdin を読んで記録 → 記録が空（`</dev/null` で呼んだ証拠）
  - `t_cli_home_from_chain`: 呼ぶ側の HOME を testnet の dir にして `--chain=mainnet-a` → 偽の proton が見た HOME が mainnet の REL で終わる
  - `t_cli_exit_codes`: 開いている → 0 と `UNLOCKED keystore=mainnet keys=3`・lock → 2・`--chain=x` → 1・引数なし → 1
  - `t_cli_readonly_grep`: 台本とライブラリに `transaction:push`・`proton action`・`key:unlock`・`key:lock` の語が無い
- [ ] **Step 2: 走らせて落ちるのを見る** — Run: `bash tests/keystore-unlock-probe/test-keystore-unlock-probe.sh` Expected: FAIL（ファイルが無い）
- [ ] **Step 3: ライブラリと台本を書く**（判定は「全条件が揃った時だけ 0」の 1 つの if にし、除外を積まない）
- [ ] **Step 4: 走らせて通るのを見る** — Expected: 全 PASS・exit 0
- [ ] **Step 5: 壊して落とす（safe-run の中）** — K1（語の確かめを外す → `t_prompt_with_keys` が落ちる）・K2（124 を 0 に倒す → `t_timeout` が落ちる）・HOME を呼ぶ側のまま使う → `t_cli_home_from_chain` が落ちる。出力を報告のファイルに残す
- [ ] **Step 6: Commit** — `feat(keystore): read-only probe that the project keystore is unlocked`

### Task W2: wrapper（`bin/safe-broadcast`）

**Files:**
- Modify: `bin/safe-broadcast`（頭の説明と exit の表・`:1599` の直後・`:1689-1712` の確認・`:1814-1912` の分類の後と id-only の確かめ）
- Modify: `tests/safe-broadcast/sb-harness.sh`（偽の proton に `key:list` の振る舞い `STUB_KEYLIST_MODE` を足す・`sbh_tree` が新しいライブラリを写す）
- Modify: `tests/safe-broadcast/test-safe-broadcast-outcome.sh`・`test-safe-broadcast.sh`・`test-safe-broadcast-equivalence.sh`（＋`fixtures/equivalence-golden.txt` のブロックの削除だけ）

**Interfaces:**
- Consumes: W1 の `ksp_keystore_is_unlocked`・`KSP_LOADED`（読み込みは `require-keystore-home.sh` と同じく `REPO_ROOT/scripts/lib/` から。読めない・`KSP_LOADED` が無い → exit 4「library unusable」で何も呼ばない）。
- Produces（W3 が頼る）: wrapper の exit の意味 — 0 = tx_id を確かめた（stdout に 64 hex 1 行）・**9 = tx_id はあるが確かめきれない（stdout に 64 hex 1 行・stderr に帯）。profile を問わない**・10 = tx_id が無く分からない（stdout 空）・8 = keystore の HOME の守り、または keystore が開いていない。
- Produces: `sb_confirm_tx_in_history <tx_id>`（rc 0/1・`CONFIRM_NOTE` と `CONFIRM_BASE` を設定・audit log に `phase=confirm … confirmed=<0|1>\tbase=<url|none>` を 1 行）。

- [ ] **Step 1: 試験を書く**
  - `t_locked_exit8`: `STUB_KEYLIST_MODE=locked` → exit 8・calls.log に `chain:set` も `transaction:push` も無い（K3）
  - `t_probe_lib_missing`: 写した木からライブラリを消す → exit 4・proton の呼び出し 0
  - `t_unknown_txid_confirmed`: push の stdout が `get abi for x` の行＋JSON（tx_id あり・receipt 有り）、履歴が同じ action の組で引ける → exit 0・stdout = tx_id・stderr に `CONFIRMED via <base> (round 1)`・audit に `phase=confirm` `confirmed=1` `base=`
  - `t_unknown_txid_wrong_set`: 履歴の組が違う → exit 9・stdout = tx_id（K4）
  - `t_confirm_executed_false`: 履歴が `executed:false` → exit 9
  - `t_unknown_no_txid`: 空の出力 → exit 10・stdout 空・履歴の呼び出し 0（K5）
  - `t_receipt_executed_no_confirm`: 綺麗な JSON の executed → exit 0・履歴の確かめは呼ばない（今と同じ）
  - `t_idonly_unconfirmed_stdout`: id-only の profile で確かめきれない → exit 9・stdout = tx_id（今は空。意図した変更）
  - `t_noninteractive_block_printed`: `--non-interactive` → stderr に `BROADCAST CONFIRMATION` の塊・`read` しない（stdin に何も渡さず通る）
  - `t_interactive_unchanged`: 対話で語が違う → exit 5（今と同じ）
  - `t_gate1_slow_token_ok`: 非対話・token の時刻を 45 秒前に → gate 2 を通る／61 秒前に → exit 3・push 0（Review Focus 5）
- [ ] **Step 2: 落ちるのを見る** — Run: `bash tests/safe-broadcast/test-safe-broadcast-outcome.sh` ほか 2 本 Expected: 新しい項が FAIL
- [ ] **Step 3: 実装** — (a) `require_project_keystore_home` の直後に probe（失敗 → stderr に「keystore is LOCKED or unreadable — nothing was called」・exit 8）(b) id-only のループを `sb_confirm_tx_in_history` に出し、id-only の場所はその呼び出しにする (c) 分類が `unknown` で `TX_ID` が 64 hex の時だけ、帯を出す前に確かめを呼ぶ。0 → 成功の道へ（stdout に tx_id・exit 0）、1 → 帯・stdout に tx_id・exit 9 (d) 確認の塊は両方の mode で出し、`read` と語の比べだけを対話に限る (e) 頭の exit の表と説明を書き直す（9 を「profile を問わず」・8 に lock を足す・非対話の 60 秒）
- [ ] **Step 4: 等価の試験** — golden を作り直さない。probe と確認の塊で変わる場面のブロックを `fixtures/equivalence-golden.txt` から消し、試験の頭の注（`:51` 付近の「DELETED」の一覧）に、消したブロックの名と、それを今固定している試験の名を足す（2026-11-17 の先例）
- [ ] **Step 5: 通るのを見る** — Run: `bash tests/safe-broadcast/test-safe-broadcast.sh && bash tests/safe-broadcast/test-safe-broadcast-outcome.sh && bash tests/safe-broadcast/test-safe-broadcast-profiles.sh && bash tests/safe-broadcast/test-safe-broadcast-equivalence.sh` Expected: 全 exit 0。加えて `tests/check-cycle-anchor-absent/`・`tests/anchor-history-read/`・`tests/broadcast-guard/` が緑（P7）
- [ ] **Step 6: 壊して落とす（safe-run の中）** — K3・K4・K5 と「確かめの 0 を無視して常に 9」→ `t_unknown_txid_confirmed` が落ちる
- [ ] **Step 7: Commit** — `fix(safe-broadcast): refuse a locked keystore before any proton call; confirm an unknown push with a tx_id from history`

### Task W3: 断片（`scripts/sign-anchor-event.sh`）

**Files:**
- Modify: `scripts/sign-anchor-event.sh`（頭の exit 9 の説明・`RECEIPT_JSON` の組み立て・`unknown` の case）
- Test: `tests/sign-anchor-event/test-sign-anchor-event-wrapper-exits.sh`

**Interfaces:**
- Consumes: W2 の exit 9 の stdout の形（64 hex 1 行）。W2 と並行で書く（試験は偽の wrapper）。
- Produces: `sae_build_receipt_fragment <tx_id>`（stdout に断片の JSON。今の `RECEIPT_JSON` と 1 byte も違わない形）。exit 9 の時: `$OUTPUT_FILE` にだけ断片を書き、stderr に `UNCONFIRMED fragment written: <path> tx_id=<tx_id> — unit 8 decides`、stdout は空、exit 9。

- [ ] **Step 1: 試験を書く**
  - `t_rc9_txid_fragment_file_only`: 偽の wrapper が rc 9・stdout に 64 hex → exit 9・stdout 空・`$OUTPUT_FILE` の JSON の `.tx_id` が同じ・stderr に `UNCONFIRMED fragment written:`（K6）
  - `t_rc9_two_lines`: stdout に 64 hex＋2 行目 → 断片を書かない・exit 9（Review Focus 3）
  - `t_rc9_empty`・`t_rc10_txid`: 断片を書かない・exit 9
  - `t_rc0_fragment_unchanged`: rc 0 の断片が関数に出す前と同じ（既存の試験の期待値をそのまま使う）
- [ ] **Step 2: 落ちるのを見る** — Run: `bash tests/sign-anchor-event/test-sign-anchor-event-wrapper-exits.sh` Expected: 新しい項が FAIL
- [ ] **Step 3: 実装** — `RECEIPT_JSON` を関数に出して 2 か所から呼ぶ。`unknown` の case で rc が 9 かつ stdout がちょうど 64 hex の 1 行の時だけ、`write_output_fragment "$OUTPUT_FILE" "$(sae_build_receipt_fragment "$TX_ID")"` と stderr の 1 行。`OUTPUT_FILE` の決め方は触らない（C の持ち場）
- [ ] **Step 4: 通るのを見る** — `tests/sign-anchor-event/` の全 6 本が exit 0
- [ ] **Step 5: 壊して落とす（safe-run の中）** — K6（stdout にも出す）・「64 hex の確かめを外す」→ `t_rc9_two_lines` が落ちる
- [ ] **Step 6: Commit** — `fix(sign-anchor-event): leave an unconfirmed fragment for unit 8 when the broadcast outcome is unknown`

### Task W4: 7b（`scripts/preview-cycle-anchor-broadcast.sh`）

**Files:**
- Modify: `scripts/preview-cycle-anchor-broadcast.sh`（頭の exit の表に 12・`[4/5]` に absence の行・`[5/5]` の印字）
- Test: `tests/preview-cycle-anchor-broadcast/test-preview-cycle-anchor-broadcast.sh`

**Interfaces:**
- Consumes: `scripts/check-cycle-anchor-absent.sh --chain=mainnet-a --memo-prefix=<$DRYLOG の .memo_prefix>`（子として呼ぶ。その exit を印字）。
- Produces: exit 12 = 「この cycle の不在が証明できない — do not unlock, do not authorize」。`[5/5]` の印字は token の行と 7c の行が ` && ` の 1 つの論理行（バックスラッシュの続きは可）で、7c に `--non-interactive`、注に「valid 60 s」。`BROADCAST mainnet-a` を打てという行は無い。

- [ ] **Step 1: 試験を書く**（absence check は試験の木の中の偽の台本で差し替える。既存の試験の枠の流儀に合わせる）
  - `t_absence_ok`: 偽の子が 0 と `ABSENT …` → `[4/5]` に `absence … ✓`・exit 0
  - `t_absence_3`・`t_absence_10`・`t_absence_4`: → exit 12・stderr に `do not unlock`
  - `t_absence_child_missing`: 子が無い → exit 12（Review Focus 4）
  - `t_absence_prefix_from_drylog`: 子が受け取った `--memo-prefix` が dry-run log の `.memo_prefix` と同じ
  - `t_stage2_noninteractive_line`: `[5/5]` の出力に `--non-interactive` と ` && ` と `60` が在り、`typing verbatim`・`BROADCAST mainnet-a` を打てという行が無い（K8 の 7b 側）
- [ ] **Step 2: 落ちるのを見る** — Expected: 新しい項が FAIL
- [ ] **Step 3: 実装** — `[4/5]` の末尾に子の呼び出しを足し、0 以外は印字の後に exit 12（`set -e` の下なので `|| rc=$?` で受ける）。`[5/5]` の heredoc を書き直す（token の道と `$DRYLOG` は今の値のまま。C の表）
- [ ] **Step 4: 通るのを見る** — 試験 exit 0
- [ ] **Step 5: 壊して落とす（safe-run の中）** — K7（子の exit を無視）→ `t_absence_3` が落ちる
- [ ] **Step 6: Commit** — `feat(preview): refuse the 7b preview when the cycle's absence is not proven; print 7c non-interactive`

### Task W5: 手順（`scripts/cycle-transition.sh`・`docs/CYCLE_GATE.md`）

**Files:**
- Modify: `scripts/cycle-transition.sh`（7c の行 `:754`・`:757`・7c の箱の文 `:748-752`・stop 4 の文 `:425` の「token ritual」の所）
- Modify: `docs/CYCLE_GATE.md`（7b と 7c の箱）
- Test: `tests/cycle-transition/test-cycle-transition.sh`

**Interfaces:**
- Consumes: W1 の台本の名と出力（`UNLOCKED …`・exit 2）、W4 の exit 12、W3 の `UNCONFIRMED fragment written:`、W2 の exit 9 の意味（全て上の Interfaces の文のとおり。コードは呼ばない）。
- Produces: 7c の行に `--non-interactive`。7c の箱の順: 「7b が exit 0（absence を含む）→ 経営者の unlock → `bash scripts/check-keystore-unlocked.sh --chain=mainnet-a` が `UNLOCKED`（exit 2 なら認可を求めない）→ 認可の復唱 → token の行と 7c の行を `&&` で 1 回（60 秒）」。

- [ ] **Step 1: 試験を書く**
  - `t_7c_line_noninteractive`: `--testnet-tx-id=<64hex>` 付きの印字の 7c の行に `--non-interactive`（K8）
  - `t_7c_box_keystore_check`: 7c の箱に `check-keystore-unlocked.sh --chain=mainnet-a` が在る
  - `t_orchestrator_guard_still_green`: `tests/orchestrator-guard/` が緑（署名の CLI の名を印字しない決まり。台本の名 `check-keystore-unlocked.sh` は CLI の名ではない）
  - CYCLE_GATE の確かめ（試験の中の grep）: 2026-11-24 の注記が無い・`BROADCAST mainnet-a` の完全一致を求める文が無い・exit 9 の道に「trx_id が断片の tx_id と同じ時だけ断片を 7.5 と 8 の入力に使ってよい・判断は operator のまま」が在る・keystore の確かめの 1 項が在る
- [ ] **Step 2: 落ちるのを見る**
- [ ] **Step 3: 書き直す** — 道の文字列（`/tmp/…`）は触らない（C の表）。CYCLE_GATE の「AI が提示するもの (5 点)」の出所の行番号（`bin/safe-broadcast:1685-1707`）は W2 の後に変わるので、行番号でなく「wrapper の `BROADCAST CONFIRMATION` の塊」と書く
- [ ] **Step 4: 通るのを見る** — `tests/cycle-transition/`・`tests/cycle-transition-steps/`・`tests/orchestrator-guard/`・`tests/cycle-gate/` の試験が exit 0
- [ ] **Step 5: Commit** — `docs(cycle): 7c runs non-interactive after a keystore check; drop the 11-24 note`

### 束の最後（担当でなく監督の段）

- [ ] 合流の順: W1 → W2 → W3・W4・W5（W3 は W2 の後に結合で `tests/sign-anchor-event/` と `tests/safe-broadcast/` を同じ木で流す）。C の工程 5 の束が先に main に入っていれば、合流の前に枝を rebase し、上の「C とぶつかる所」の表で衝突を解く
- [ ] 全体の試験 `bash tests/run-all-tests.sh`（CI と同じ入口）を 1 回
- [ ] 盲検の確認役（opus。指示書・差分・試験の値・K1〜K8 の確かめ方だけを渡す）を束の最後に 1 回
- [ ] testnet の稽古は起動しない。段取りは設計書 §9 の R0〜R7（日時は経営者が決める）
- [ ] 合流の一覧を総監督へ（デプロイの前の監査は総監督が起こす）
