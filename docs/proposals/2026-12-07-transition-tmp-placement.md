# 転換の手順の /tmp の置き場を直す案（2026-12-07・lane C5・案だけ）

- 何のための物: 2026-12-03 に入った hook `~/.claude/hooks/guard-tmp-write.py` が、cycle の転換の日に AI の端末から打つ命令の `/tmp` の引数を拒む。2026-12-07 の cycle 7→8 の転換は `CLAUDE_ALLOW_TMP_WRITE=1` で起動し直して通した。次の転換までに、hook を迂回しないで済む置き場へ直す案を 1 枚にする。
- この文書は案だけ。台本・`docs/CYCLE_GATE.md`・hook は変えていない。
- 監査の段: 案が触る部品のうち、broadcast に関わる台本（token・署名の断片・gate 4 の材料）は段 3（設計室 B の持ち場）、それ以外の台本と手順書は段 2。

## 1. 今の /tmp の使い場所の一覧

### 作った命令（1 行。もう 1 度流すと同じ 54 行になる）

```sh
git grep -n -E '(^|[^A-Za-z0-9_])/tmp' -- docs/CYCLE_GATE.md 'docs/tasks/validator-renew-cycle-*.md' scripts/ | grep -E '^(docs/CYCLE_GATE\.md|scripts/(cycle-transition|sign-anchor-event|broadcast-guard|preview-cycle-anchor-broadcast|run-testnet-rehearsal|archive-legacy-anchors|verify-legacy-anchor-archive|node-info|check-identity-pins|check-anomalies)\.sh):'
```

- 後ろの `grep -E` が「転換の手順（CYCLE_GATE と、そこから呼ばれる台本）」だけに絞る。絞る前の `git grep` は 81 行。外した 27 行（19 ファイル）は、CYCLE_GATE から名前が出てこない台本（install 系・cron の検査・publish-guard など）。うち 13 行は `mktemp "${TMPDIR:-/tmp}/…"` の台本の中だけの使い方で、残りは注釈・案内の文字・台本の中の既定の値。外した行は、同じ命令の `grep -E` を `grep -vE` に替えると出る。
- 台本を絞る基準: その台本の名前が `docs/CYCLE_GATE.md` に 1 回以上出る（`grep -c -F <名前> docs/CYCLE_GATE.md`）。`broadcast-guard.sh` は CYCLE_GATE に 2 回出るうえ、7a・7c の送信を Claude Code の hook として止める部品なので入れた。
- `docs/tasks/validator-renew-cycle-*.md` は `.gitignore` の対象なので `git grep` に出てこない（main の作業ツリーの cycle 8 の作業メモを grep で照らした: `/tmp` の行は 0）。zsh ではこの pathspec を引用符で包まないと `no matches found` で止まる（上の命令は包んである）。
- `bin/safe-broadcast` は依頼の命令の範囲（`scripts/`）の外だが、設計室 B の持ち場で `/tmp` の行があるので、別の命令で足した（下の表 C。5 行）:
  `git grep -n -E '(^|[^A-Za-z0-9_])/tmp' -- bin/safe-broadcast`
- 表の作り方: 上の 2 つの命令の出力の「ファイル:行」と、行ごとの注記（何の物か・誰が打つ・hook に当たるか・持ち場）を機械で突き合わせて作った。注記の欠け・余りがあれば止まる作り（注記を 1 行消した写しと、存在しない行を足した写しで、両方止まることを確かめた）。行の数は手で数えていない。

### hook に当たるかの決め方

hook は **AI の端末から打つ命令の文字** だけを見る（頭の注釈「スクリプトの中・別の言語から呼ぶ形は捕まえない」）。だから:

- **当たる**: 打つ命令の語に `/tmp` が出る。`>` の次の語、`--output=` などの `=` の後ろ、読むだけの命令の一覧に無い命令（`rm`・`mv`・`curl`・`scp`・`bash` など）の引数。CYCLE_GATE の命令と、`scripts/cycle-transition.sh --print-only` が印字して AI が打つ命令がこれに当たる。
- **当たらない**: 台本の中の既定の値（`${X:-/tmp/…}`）・`mktemp "${TMPDIR:-/tmp}/…"`・注釈・説明の文。経営者が自分の端末で打つ命令も hook の外（hook は Claude Code の中だけ）。
- 12-07 に実際に拒まれたのは、7a の事前表示・token の削除・7c の本体・7.5・step 10/11（`project_session_20261207.md`）。表の「当たる」のうち、step 2.5（637・638）・7b の別の形（1196）・`cycle-transition.sh:229`・`preview-cycle-anchor-broadcast.sh:485` の 5 行は 12-07 に打っていないので、hook の頭の注釈の規則から判じた（hook を自分で流しての実測はしていない）。

### 表 A: hook に当たる行（打つ命令の語に /tmp が出る）

| ファイル:行 | 何の物か | 誰が打つ | hook に当たるか | 持ち場 |
|---|---|---|---|---|
| `docs/CYCLE_GATE.md:637` | step 2.5 の incidents の中間の写し（jq の出力） | AI の端末 | 当たる（`>` の次の語） | 監督 C（7a〜8 の外。pending-disclosure が在る cycle だけ） |
| `docs/CYCLE_GATE.md:638` | 同じ写しを本物へ mv | AI の端末 | 当たる（命令の語） | 監督 C（同上） |
| `docs/CYCLE_GATE.md:1063` | 7a の事前表示の出力（`--output=`） | AI の端末 | 当たる（`--output=` の後ろ） | 設計室 B |
| `docs/CYCLE_GATE.md:1158` | 7a の後の token の削除（`rm -f`） | AI の端末 | 当たる（命令の語） | 設計室 B |
| `docs/CYCLE_GATE.md:1196` | 7b の別の形（dry-run の記録を `>` で書く） | AI の端末 | 当たる（`>` の次の語） | 設計室 B |
| `docs/CYCLE_GATE.md:1253` | 7c の本体の `--dry-run-log=`（gate 4 の材料） | AI の端末 | 当たる（`--dry-run-log=` の後ろ） | 設計室 B |
| `docs/CYCLE_GATE.md:1448` | 7.5 の scp の送り元（7c の署名の断片） | AI の端末 | 当たる（命令の語） | 設計室 B |
| `docs/CYCLE_GATE.md:1587` | step 10 の公開の台帳の写し（curl -o） | AI の端末 | 当たる（命令の語） | 監督 C（7a〜8 の外） |
| `docs/CYCLE_GATE.md:1588` | step 10 の写しを archive に渡す | AI の端末 | 当たる（`--from-file=` の後ろ） | 監督 C（同上） |
| `docs/CYCLE_GATE.md:1589` | step 10 の写しを verify に渡す | AI の端末 | 当たる（`--history=` の後ろ） | 監督 C（同上） |
| `docs/CYCLE_GATE.md:1637` | step 11 の公開の台帳の写し（curl -o） | AI の端末 | 当たる（命令の語） | 監督 C（同上） |
| `docs/CYCLE_GATE.md:1638` | step 11 の写しを check-renewal-memo に渡す | AI の端末 | 当たる（`--history=` の後ろ） | 監督 C（同上） |
| `scripts/cycle-transition.sh:229` | `--ledger` に渡す公開の cycle-history の写し（使い方の注釈の中の命令の例） | AI の端末（例を写して打つ時） | 当たる（打つ時。命令の語） | 設計室 B |
| `scripts/cycle-transition.sh:722` | unit 7a の事前表示の印字（`--output=`） | AI の端末（印字を打つ） | 当たる（`--output=` の後ろ） | 設計室 B |
| `scripts/cycle-transition.sh:726` | unit 7a の後の token の削除の印字 | AI の端末（印字を打つ） | 当たる（命令の語） | 設計室 B |
| `scripts/cycle-transition.sh:754` | unit 7c の本体の印字（`--dry-run-log=`・`--output=`） | AI の端末（印字を打つ） | 当たる（`=` の後ろ） | 設計室 B |
| `scripts/cycle-transition.sh:757` | unit 7c の本体の印字（tx id 待ちの形） | AI の端末（印字を打つ） | 当たる（`=` の後ろ） | 設計室 B |
| `scripts/cycle-transition.sh:763` | unit 7.5 の scp の印字（送り元） | AI の端末（印字を打つ） | 当たる（命令の語） | 設計室 B |
| `scripts/cycle-transition.sh:784` | unit 10 の台帳の写しの印字（curl -o） | AI の端末（印字を打つ） | 当たる（命令の語） | 設計室 B（台本は B。CYCLE_GATE の step 10 は監督 C。名前を揃える） |
| `scripts/cycle-transition.sh:785` | unit 10 の archive の印字 | AI の端末（印字を打つ） | 当たる（`--from-file=` の後ろ） | 設計室 B（同上） |
| `scripts/cycle-transition.sh:786` | unit 10 の verify の印字 | AI の端末（印字を打つ） | 当たる（`--history=` の後ろ） | 設計室 B（同上） |
| `scripts/cycle-transition.sh:797` | unit 11 の台帳の写しの印字（curl -o） | AI の端末（印字を打つ） | 当たる（命令の語） | 設計室 B（台本は B。CYCLE_GATE の step 11 は監督 C。名前を揃える） |
| `scripts/cycle-transition.sh:798` | unit 11 の check-renewal-memo の印字 | AI の端末（印字を打つ） | 当たる（`--history=` の後ろ） | 設計室 B（同上） |
| `scripts/preview-cycle-anchor-broadcast.sh:485` | 7c の前の mainnet の token を作る命令の印字（`printf … >`） | AI の端末（印字を打つ） | 当たる（`>` の次の語） | 設計室 B（列挙の外だが 7b の台本。監督の判断待ち） |

（24 行）

### 表 B: hook に当たらない行（台本の中だけ・注釈・説明の文）

| ファイル:行 | 何の物か | 誰が打つ | hook に当たるか | 持ち場 |
|---|---|---|---|---|
| `docs/CYCLE_GATE.md:396` | 7a の token の説明（rehearsal が自分で作る） | （説明の文） | 当たらない（説明の文） | 設計室 B（節は「実行者と実行場所」で 7a〜8 の外。中身は 7a の token なので B に寄せる案。監督の判断待ち） |
| `docs/CYCLE_GATE.md:1164` | token の削除の理由の説明 | （説明の文） | 当たらない（説明の文） | 設計室 B |
| `docs/CYCLE_GATE.md:1182` | 7b の dry-run の記録の既定の道（`$DRYLOG`）の説明 | （説明の文） | 当たらない（説明の文。書くのは台本の中） | 設計室 B |
| `docs/CYCLE_GATE.md:1400` | 7c の署名の断片の既定の道の説明 | （説明の文） | 当たらない（説明の文） | 設計室 B |
| `docs/CYCLE_GATE.md:1439` | 7.5 の説明（7c の断片の道） | （説明の文） | 当たらない（説明の文） | 設計室 B |
| `scripts/archive-legacy-anchors.sh:126` | 作業の一時の dir（`mktemp -d "${TMPDIR:-/tmp}/…"`） | 台本の中 | 当たらない（台本の中だけ） | 監督 C（直し不要: TMPDIR が先。macOS の TMPDIR は利用者ごとの dir） |
| `scripts/broadcast-guard.sh:38` | token の既定の道の説明（注釈） | （注釈） | 当たらない（注釈） | 設計室 B（列挙の外だが broadcast の token を読む。監督の判断待ち） |
| `scripts/broadcast-guard.sh:43` | 監査の記録の予備の予備（HOME が空の時）の説明 | （注釈） | 当たらない（注釈） | 設計室 B（同上） |
| `scripts/broadcast-guard.sh:55` | token の既定の道（hook の中で読む） | 台本の中（Claude Code の hook） | 当たらない（台本の中だけ） | 設計室 B（同上） |
| `scripts/broadcast-guard.sh:67` | 監査の記録の予備の予備（HOME が空の時だけ） | 台本の中（Claude Code の hook） | 当たらない（台本の中だけ） | 設計室 B（同上。直しは任意: HOME が空の時だけの道） |
| `scripts/check-anomalies.sh:638` | web の probe の一時の dir（TMPDIR が先） | 台本の中（host の cron） | 当たらない（台本の中だけ） | その他（直し不要） |
| `scripts/check-identity-pins.sh:444` | 一時の dir（TMPDIR が先） | 台本の中 | 当たらない（台本の中だけ） | その他（直し不要） |
| `scripts/cycle-transition.sh:725` | token の削除の理由の印字（説明の文） | （説明の文） | 当たらない（説明の文） | 設計室 B |
| `scripts/cycle-transition.sh:752` | unit 7c の `--output=` を固める理由の印字（説明の文） | （説明の文） | 当たらない（説明の文） | 設計室 B |
| `scripts/cycle-transition.sh:762` | unit 7.5 の送り元を 7c と揃える理由の印字（説明の文） | （説明の文） | 当たらない（説明の文） | 設計室 B |
| `scripts/cycle-transition.sh:1394` | `--status` の一時の dir（TMPDIR が先） | 台本の中 | 当たらない（台本の中だけ） | 設計室 B（直し不要） |
| `scripts/node-info.sh:87` | 外の uptime の cache の既定の道 | 台本の中（host の cron） | 当たらない（台本の中だけ。host の上） | その他（直し不要: hook は Mac の AI の端末だけ） |
| `scripts/preview-cycle-anchor-broadcast.sh:89` | `DRYLOG` の既定の道の説明（注釈） | （注釈） | 当たらない（注釈） | 設計室 B（列挙の外だが 7b の台本で token の儀式を印字する。監督の判断待ち） |
| `scripts/preview-cycle-anchor-broadcast.sh:157` | 7b の dry-run の記録の既定の道（`DRYLOG`） | 台本の中 | 当たらない（台本の中だけ） | 設計室 B（同上） |
| `scripts/run-testnet-rehearsal.sh:42` | token の既定の道の説明（注釈） | （注釈） | 当たらない（注釈） | 設計室 B（列挙の外だが testnet の token を書く。監督の判断待ち） |
| `scripts/run-testnet-rehearsal.sh:138` | token の既定の道の説明（注釈） | （注釈） | 当たらない（注釈） | 設計室 B（同上） |
| `scripts/run-testnet-rehearsal.sh:233` | testnet の token の既定の道（台本が書く） | 台本の中 | 当たらない（台本の中だけ） | 設計室 B（同上） |
| `scripts/sign-anchor-event.sh:89` | 署名の断片の既定の道の説明（注釈） | （注釈） | 当たらない（注釈） | 設計室 B |
| `scripts/sign-anchor-event.sh:90` | 既定の dir を /tmp にした理由（注釈） | （注釈） | 当たらない（注釈） | 設計室 B |
| `scripts/sign-anchor-event.sh:102` | `FY_SIGN_OUTPUT_DIR` の説明（注釈） | （注釈） | 当たらない（注釈） | 設計室 B |
| `scripts/sign-anchor-event.sh:180` | 同上（注釈） | （注釈） | 当たらない（注釈） | 設計室 B |
| `scripts/sign-anchor-event.sh:181` | 同上（注釈） | （注釈） | 当たらない（注釈） | 設計室 B |
| `scripts/sign-anchor-event.sh:184` | 署名の断片の既定の dir（`FY_SIGN_OUTPUT_DIR` の既定） | 台本の中 | 当たらない（台本の中だけ） | 設計室 B |
| `scripts/sign-anchor-event.sh:191` | 既定の道を /tmp にした理由（注釈） | （注釈） | 当たらない（注釈） | 設計室 B |
| `scripts/verify-legacy-anchor-archive.sh:83` | 照らしの一時のファイル（TMPDIR が先） | 台本の中 | 当たらない（台本の中だけ） | 監督 C（直し不要） |

（30 行）

### 表 C: `bin/safe-broadcast`（依頼の命令の範囲の外。設計室 B の持ち場なので足した）

| ファイル:行 | 何の物か | 誰が打つ | hook に当たるか | 持ち場 |
|---|---|---|---|---|
| `bin/safe-broadcast:52` | token の既定の道の説明（注釈） | （注釈） | 当たらない（注釈） | 設計室 B |
| `bin/safe-broadcast:76` | token を作る儀式の例（注釈） | （注釈） | 当たらない（注釈） | 設計室 B |
| `bin/safe-broadcast:427` | gate 2 の token の既定の道（台本が読む） | 台本の中 | 当たらない（台本の中だけ） | 設計室 B |
| `bin/safe-broadcast:476` | 監査の記録の予備の説明（注釈） | （注釈） | 当たらない（注釈） | 設計室 B |
| `bin/safe-broadcast:482` | 監査の記録の予備の予備（ログインの home が解けない時だけ） | 台本の中 | 当たらない（台本の中だけ） | 設計室 B（直しは任意） |

（5 行）

### 一覧の外で、同じファイルの名前（`/tmp/fyd-broadcast-token`・`/tmp/fya-…` など）を書いている所

直す時に取りこぼさないための控え（上の 54 行には入らない）。命令:
`git grep -c -E '/tmp/(fyd-broadcast-token|fya-mainnet-dryrun|fya-mainnet-sign-output|fya-7a-preview|fya-anchor-history|incidents\.new|cycle-history\.jsonl)|fya-<testnet\|mainnet>-sign-output' -- . ':!docs/CYCLE_GATE.md' ':!scripts/' ':!bin/'`

| ファイル | 扱いの案 |
|---|---|
| `tests/cycle-transition/test-cycle-transition.sh`・`tests/sign-anchor-event/` の 2 本・`tests/run-testnet-rehearsal/test-rehearsal-wrapper-exits.sh` | 台本と同じ束で直す（設計室 B） |
| `docs/cycle-transition-steps.json`（7.5 の summary） | 設計室 B（7.5 の説明。凍結の範囲の台本の一覧の正本） |
| `docs/VALIDATOR_RENEWAL.md`（17 行）・`docs/PHASE_ALPHA_TESTNET_DRY_RUN.md`・`docs/ANCHOR_ACCOUNT_KEY_ROTATION.md` | 監督 C（CYCLE_GATE の 7a〜8 の外の手順書。名前の正本を指す形に直す） |
| `docs/REHEARSAL_2026-09-01.md`・`docs/superpowers/specs/2026-08-06-single-source-of-truth-design.md` | 直さない（その日の記録・その時の設計書。過去の事実なので書き換えない） |

## 2. 守ること

1. **秘密に近い物の権限**: token（mainnet の送信を 5 分だけ許す、tx に縛った札）・dry-run の記録・署名の断片は、置き場の dir を 700、ファイルを 600 にする。今の台本（`run-testnet-rehearsal.sh`・`preview-cycle-anchor-broadcast.sh` の印字・`sign-anchor-event.sh`）は `umask`・`chmod` を指定していない（3 本を grep して 0 件）ので、今はファイルの権限が打った端末の umask 任せで、置き場は誰でも読める `/tmp`。書く台本が `umask 077` で書き、dir が 700 でなければ止まる（安全な側に倒す）。
2. **転換の後に残さない**: 今は `/tmp` の物が次の起動し直しまで残り、7.5 の説明自身が「前の cycle の残りが、同じ名前で中身の違う物として残る」と書いている（`cycle-transition.sh:762`）。日の終わり（step 11 が exit 0 の後）に、名前の決まった物だけを消す。7a の後の token の削除（今の 1158・726）は置き場を替えて残す。
3. **経営者の手作業を足さない**: 経営者の手は proton の鍵の unlock/lock・ssh-add・Metal Wallet の画面だけ（memory「転換の流れに経営者の手作業を足さない」）。置き場を作る・片付けるのは台本と AI がする。testnet の稽古の起動ファイル（`~/.config/metal.freedom-yield.com/scripts/fy-reh-1-nosend.sh`・`fy-reh-2-send.sh`）は経営者が打つ今の形のまま、中身を変えない。
4. **hook を迂回しない**: `CLAUDE_ALLOW_TMP_WRITE=1` を転換の日の決まりにしない。この案は、どの段でも迂回を要らなくするための物。「迂回を常用する」は選択肢に並べない。
5. **鍵の dir の HOME の罠を踏まない**: 転換の台本は `HOME=~/.config/metal.freedom-yield.com/key/<network>` を付けて起動するので、台本の中の `$HOME` はログインの home ではなく鍵の dir。置き場の道を台本の中の `$HOME` から作ると鍵の dir の中に書いてしまう（`sign-anchor-event.sh` が既定を `/tmp` にした理由がこれ。90・191 行の注釈）。台本の中では既存の部品 `fyd_login_home`（`scripts/lib/require-keystore-home.sh`）で解く。
6. **打つ命令の道の書き方**: 次の 2 つを zsh と bash の両方で測った（`echo` だけで確かめた）。(a) `--output=~/…` のように `=` の後ろの `~` は展開されない。(b) 命令の前の `HOME=…` は、同じ命令の引数の `$HOME`・`~` の展開には効かない（引数は元のログインの home で展開される）。だから、手順書の命令では `=` の後ろに `~/` を書かない。`--output="$HOME/…"` と書く（(b) により元の home になる）。`cycle-transition.sh` が印字する命令は、今の `FY_CONFIG_DIR` と同じく印字の時に解いた絶対の道にする。
7. **送信の門の意味を変えない**: token の TTL（300 秒）・chain と tx への縛り・gate 1/4 の材料の要求はそのまま。変えるのは置き場の道だけ。
8. **凍結の規則**: `docs/CYCLE_GATE.md`「Script freeze around a rehearsed transition」の範囲の台本（`run-testnet-rehearsal.sh`・`preview-cycle-anchor-broadcast.sh`・`sign-anchor-event.sh`・`bin/safe-broadcast` など）を変えたら、変えた段を testnet で稽古し直す。

## 3. 案 A・案 B（推奨は A）

### 案 A（推奨）: 置き場を 1 つの名前にまとめ、手順書と台本はその名前だけを使う

- 置き場は `~/.config/metal.freedom-yield.com/transition/`（dir は 700。名前は経営者に聞く。6 章の 2）。名前の正本は `scripts/lib/operator-paths.sh` に足す。今の名前と同じく「home からの相対」で持つ。
- 書く台本（`sign-anchor-event.sh`・`preview-cycle-anchor-broadcast.sh`・`run-testnet-rehearsal.sh`）は、`fyd_login_home` ＋ 相対の名前で道を解き、dir が無ければ 700 で作り、700 でない・自分の物でない・symlink なら止まる。既定の値だけを替え、試験のための上書きの env（`FYD_BROADCAST_TOKEN_FILE`・`FY_SIGN_OUTPUT_DIR`・`DRYLOG`）は残す。
- 読む部品（`bin/safe-broadcast` の gate 2・`broadcast-guard.sh`）は同じ名前から同じ道を解く。**token の道は、命令ごとの env では hook に届かない**（`broadcast-guard.sh` は Claude Code が起こす hook で、打った命令の env を受け取らない）ので、固定の名前 1 つで全員が一致する必要がある。案 A はこれをそのまま満たす。
- 片付け: 新しい台本 `scripts/transition-work-dir.sh` の `clean` が、名前の決まったファイルだけを消して dir を消す（`rm -rf` は使わない。知らないファイルが残っていれば消さずに知らせて exit 1）。AI が step 11 の後に 1 行打つ。step 2.5 のように書く台本より前に置き場が要る所は、同じ台本の `ensure`（700 で作り、絶対の道を 1 行で出す）を使う。
- トレードオフ: 良い点は、7b→7c→7.5 の間で道を写して運ぶ手が要らないこと（名前で決まる）。`cycle-transition.sh --print-only` が前もって全部の道を解いて印字できる。直す所は「既定の値」と「印字の文字」に限られ、門の作りは変わらない。悪い点は、決まった名前なので前の cycle の残りと取り違える恐れがあること（日の終わりの片付けと、7.5 の前の確かめで閉じる。4 章の B の性質 4）。置き場の dir を 1 つ足すので、置き場の規則（`key/`・`old/`・`backup/`・`scripts/`）に名前が 1 つ増える。
- 事業への影響: 次の転換の日に、起動し直しと迂回の判断のピングが無くなる。経営者の手は今と同じ。稽古は直しの束を合流した後に testnet で 1 回（今の起動ファイル 2 本のまま）。

#### 定義の表（案 A）

| 名前 | 値 | 置き場 |
|---|---|---|
| `FYD_TRANSITION_WORK_DIR_REL` | `"${FYD_PROJECT_CONFIG_REL}/transition"` | `scripts/lib/operator-paths.sh` |
| `FYD_BROADCAST_TOKEN_REL` | `"${FYD_TRANSITION_WORK_DIR_REL}/fyd-broadcast-token"` | 同上 |
| `FYD_7A_PREVIEW_REL` | `"${FYD_TRANSITION_WORK_DIR_REL}/fya-7a-preview.json"` | 同上 |
| `FYD_MAINNET_DRYRUN_LOG_REL` | `"${FYD_TRANSITION_WORK_DIR_REL}/fya-mainnet-dryrun.json"` | 同上 |
| `FYD_MAINNET_SIGN_OUTPUT_REL` | `"${FYD_TRANSITION_WORK_DIR_REL}/fya-mainnet-sign-output.json"`（`sign-anchor-event.sh` の既定の dir も `FYD_TRANSITION_WORK_DIR_REL` にし、既定の名前 `fya-<chain>-sign-output.json` の組み立ては今のまま） | 同上 |
| `FYD_ANCHOR_HISTORY_COPY_REL` | `"${FYD_TRANSITION_WORK_DIR_REL}/fya-anchor-history.jsonl"` | 同上 |
| `FYD_CYCLE_HISTORY_COPY_REL` | `"${FYD_TRANSITION_WORK_DIR_REL}/cycle-history.jsonl"`（`--ledger` に渡す写し） | 同上 |
| `FYD_INCIDENTS_NEXT_REL` | `"${FYD_TRANSITION_WORK_DIR_REL}/incidents.new"`（step 2.5） | 同上 |
| `FYD_TRANSITION_WORK_DIR_MODE` | `700`（ファイルは `umask 077` で 600） | 同上 |

今ある `FYD_TESTNET_DRYRUN_LOG_REL`・`FYD_TESTNET_RECEIPT_REL`（`backup/` の下。稽古の記録として残す物）は変えない。

#### 案 A の部品（コーディングの設計の 7 つの節）

1. フレームワーク・既存の部品: 新しい依存は無し。`scripts/lib/operator-paths.sh`（名前の正本）・`fyd_login_home`（ログインの home を解く既存の関数）・`mkdir -m`・`umask`・`stat` を使う。dir の権限の確かめは `bin/safe-broadcast`・`broadcast-guard.sh` が token の時刻に既に使う `stat -c`／`stat -f` の 2 つの形に倣う。
2. 定義の表: 上の表。手順書と台本に道の文字を直に書かない。
3. 入口／処理／保存: 入口 = `scripts/transition-work-dir.sh {ensure|clean}`（AI が打つ）と、書く台本の頭。処理 = `scripts/lib/transition-work-dir.sh` の関数。保存 = `~/.config/metal.freedom-yield.com/transition/`。
4. デザインパターン: 無し（置き場は今 1 つ）。
5. 命名: 名前は既存に揃えて `FYD_<何>_REL`。関数は `fyd_` ＋ 動詞（`fyd_resolve_transition_work_dir`・`fyd_ensure_transition_work_dir`・`fyd_clean_transition_work_dir`）。
6. 横断の部品: `scripts/lib/transition-work-dir.sh` を新しく置き、`require-keystore-home.sh` を読んで `fyd_login_home` を使う（ログインの home の解き方を 2 か所に書かない）。読む側・書く側の 6 本（`sign-anchor-event.sh`・`preview-cycle-anchor-broadcast.sh`・`run-testnet-rehearsal.sh`・`bin/safe-broadcast`・`broadcast-guard.sh`・`cycle-transition.sh`）がこれを読む。
7. 部品の大きさとつなぎ目: `fyd_resolve_transition_work_dir` は絶対の道を 1 行で出すだけ（副作用なし。hook の中でも使える）。`fyd_ensure_transition_work_dir` は 700 で作るか、今の dir が 700・自分の物・symlink でないことを確かめるだけ（違えば非 0）。`fyd_clean_transition_work_dir` は定義の表のファイルだけを消し、空なら dir を消す（知らない物があれば消さずに非 0）。`/tmp` の既定は互換の層を残さず消す（古い道を読む予備は作らない）。

### 案 B: 台本が自分で `mktemp -d` を `~/.config/metal.freedom-yield.com/` の下に作り、道を出力する

- 7a の事前表示・7b・7c がそれぞれ `mktemp -d` で新しい dir を作り、その道を出力の最後に印字する。次の手（7c の `--dry-run-log=`・7.5 の送り元・step 10/11 の写し）は、その印字から道を写して打つ。
- ただし **token だけは乱数の道にできない**。`bin/safe-broadcast` の gate 2 と hook の `broadcast-guard.sh` が、打った命令の env を受け取らずに同じ道を見つける必要があるため。結局、token は案 A と同じ固定の名前が要り、案 B は「token は固定・ほかは乱数」の 2 つの作りが混ざる。
- トレードオフ: 良い点は、前の cycle の残りと取り違えないこと（毎回新しい dir）。悪い点は、`cycle-transition.sh --print-only` が 7c・7.5・10・11 の道を前もって解けず、今の「tx id 待ち」と同じ「道待ち」の行が増えること。AI が道を写す手が 3 か所増え、写し違いが新しい失敗の型になる。`mktemp` の dir が段ごとに残るので、片付けの対象が日によって変わる。
- 事業への影響: 起動し直しが無くなるのは案 A と同じ。転換の日の AI の手（道を写して `--print-only` を打ち直す）が増え、稽古も「道を写す」所まで通すため、7b・7c の印字の確かめが 1 段増える。

#### 定義の表（案 B）

| 名前 | 値 | 置き場 |
|---|---|---|
| `FYD_TRANSITION_RUNS_DIR_REL` | `"${FYD_PROJECT_CONFIG_REL}/transition-runs"`（700。この下に段ごとの `mktemp -d`） | `scripts/lib/operator-paths.sh` |
| `FYD_BROADCAST_TOKEN_REL` | `"${FYD_TRANSITION_RUNS_DIR_REL}/fyd-broadcast-token"`（固定。上の理由） | 同上 |
| `FYD_TRANSITION_RUN_TEMPLATE` | `"<段の名前>.XXXXXX"`（`mktemp -d` の型） | 同上 |
| 段ごとの dir の道 | `mktemp -d` の結果。台本が `WORK_DIR=<絶対の道>` の 1 行で印字し、次の手が写す | 置き場なし（値は印字だけ） |

### 比べて外した形（選択肢に並べない）

- `CLAUDE_ALLOW_TMP_WRITE=1` で毎回起動し直す: hook の迂回の常用になる（2 章の 4）。
- セッションの scratchpad（`/private/tmp/claude-<数字>/…`）に置く: hook は通るが、道がセッションごとに変わり、hook の `broadcast-guard.sh` と経営者の端末から同じ道を見つけられない。転換の日には host のメンテ枠と Claude Code の起動し直しがあり、途中で消える・変わる。
- `$TMPDIR` に置く: macOS では利用者ごとの dir で hook も通るが、値が端末の env しだいで、hook の `broadcast-guard.sh` と打った命令で食い違えば token が見つからない（安全な側に止まるが、転換の日に止まる）。置き場の規則（`~/.config/metal.freedom-yield.com/`）にも合わない。

## 4. 持ち場ごとの渡し方

名前の定義（`scripts/lib/operator-paths.sh` と `scripts/lib/transition-work-dir.sh`）は両方が読むので、**設計室 B の束で先に入れ、監督 C はその名前を使う**案にする（持ち場の割り振りは監督の判断待ち。報告に書いた）。

### 設計室 B への依頼（段 3）

**直す行**（行の番号は 1 章の表）:

| ファイル | 直す行 | 直し方（案 A） |
|---|---|---|
| `docs/CYCLE_GATE.md`（7a〜8） | 1063・1158・1196・1253・1448（当たる）、1164・1182・1400・1439（説明の文） | 道を定義の表の名前に揃える。`=` の後ろは `"$HOME/…"`（2 章の 6）。396（「実行者と実行場所」の節。中身は 7a の token）も同じ束で揃える案 |
| `scripts/cycle-transition.sh` | 229・722・726・754・757・763・784・785・786・797・798（印字）、725・752・762（説明の文） | 印字の道を定義の表の名前から印字の時に解く（今の `FY_CONFIG_DIR` と同じ）。unit 10・11 の印字は CYCLE_GATE の step 10・11（監督 C）と同じ名前。1394（`--status` の `mktemp "${TMPDIR:-/tmp}/…"`）は台本の中だけなので変えない |
| `scripts/sign-anchor-event.sh` | 184（既定の dir）、89・90・102・180・181・191（注釈） | 既定の dir を `fyd_login_home` ＋ `FYD_TRANSITION_WORK_DIR_REL` に。書く前に `fyd_ensure_transition_work_dir`。「書けなくても警告だけ」の今の決まりは変えない |
| `bin/safe-broadcast` | 427（gate 2 の token の既定）、52・76（注釈）。476・482（監査の記録の予備の予備）は任意 | token の既定を `FYD_BROADCAST_TOKEN_REL` から解く |
| `scripts/check-cycle-anchor-absent.sh`・`scripts/check-anchor-history-reachable.sh` | 無し（`/tmp` の行は 0。`git grep -c` で確かめた） | 変えない |
| 列挙の外で broadcast の token を扱う 3 本（持ち場は監督の判断待ち）: `scripts/broadcast-guard.sh`・`scripts/run-testnet-rehearsal.sh`・`scripts/preview-cycle-anchor-broadcast.sh` | broadcast-guard 55（67 は任意）・38・43、run-testnet-rehearsal 233・42・138、preview 157・485・89 | token の既定を同じ名前から解く。preview の 485 の印字（`printf … >`）は、解いた絶対の道へ書く形に。`DRYLOG` の既定を `FYD_MAINNET_DRYRUN_LOG_REL` に |
| 試験 | `tests/cycle-transition/`・`tests/sign-anchor-event/`・`tests/run-testnet-rehearsal/`・`tests/operator-paths/`・`tests/safe-broadcast/`・`tests/broadcast-guard/`・`tests/preview-cycle-anchor-broadcast/` | 既定の道の期待を替える。試験は今どおり上書きの env で一時の dir に向ける |
| `docs/cycle-transition-steps.json` | 79（7.5 の summary） | 同じ名前に |

**守る性質**:

1. 7a〜8 で AI が打つ命令（CYCLE_GATE の命令の塊と `--print-only` の印字）に `/tmp` が 1 つも無い。
2. token の道を、書く側（`run-testnet-rehearsal.sh`・preview の印字）と読む側（`bin/safe-broadcast` gate 2・`broadcast-guard.sh`）が同じ名前から解く。鍵の dir を HOME にして起動しても、ログインの home の下に解ける（鍵の dir の中に書かない）。
3. 置き場の dir は 700、書いたファイルは 600。dir が 700 でない・自分の物でない・symlink なら、書く台本は書かずに非 0 で止まる。
4. 7.5 が送る断片は、その日の 7c が書いた物（前の cycle の残りを送らない）。日の終わりの片付けと、7.5 の前に断片が今日の cycle の物であることの確かめで閉じる（確かめの形は B が決める）。
5. 送信の門の意味（TTL 300 秒・chain と tx への縛り・gate 1/4 の材料の要求）は変わらない。

**確かめ方**:

- 機械: 直した後に `bash scripts/cycle-transition.sh --print-only --expect-cycle=<N> --ledger=<写し> --testnet-tx-id=<64hex の仮の値>` の出力の `/tmp` が 0（`grep -c '/tmp'`）。1 章の作った命令を流し直し、表 A の「当たる」の行が全て消えている。
- 機械: 印字された 7a〜11 の命令を 1 行ずつ hook `guard-tmp-write.py` に JSON で渡し（命令は流さない）、全て通る（exit 0）。直す前の印字では拒まれることも同じ形で見る（壊して落とす）。
- 機械: 試験の各 dir が緑。性質 2・3 は、鍵の dir を HOME にした起動で道がログインの home の下に解けること、dir を 755 にした写しで書く台本が止まることを、壊して落として見せる。
- testnet の稽古で同じ形が通る（5 章）。

### 監督 C の工程（段 2）

**直す行**:

| ファイル | 直す行 | 直し方（案 A） |
|---|---|---|
| `docs/CYCLE_GATE.md`（7a〜8 の外） | 637・638（step 2.5）、1587・1588・1589（step 10）、1637・1638（step 11） | step 2.5 は `W="$(bash scripts/transition-work-dir.sh ensure)" && jq … > "$W/incidents.new" && mv "$W/incidents.new" public/api/incidents.json` の 1 行の形に。step 10・11 の写しは `FYD_ANCHOR_HISTORY_COPY_REL` の道へ（`curl -o` の後ろは別の語なので `~/…` でよい。`--history=` などの `=` の後ろは `"$HOME/…"`） |
| `docs/CYCLE_GATE.md`「完了判定 checklist」 | 足す 1 行 | step 11 の exit 0 の後に `bash scripts/transition-work-dir.sh clean`（AI が打つ） |
| `docs/VALIDATOR_RENEWAL.md`・`docs/PHASE_ALPHA_TESTNET_DRY_RUN.md`・`docs/ANCHOR_ACCOUNT_KEY_ROTATION.md` | 同じファイルの名前を書いている行（1 章の「一覧の外」） | 名前の正本を指す形に |
| `scripts/archive-legacy-anchors.sh`・`scripts/verify-legacy-anchor-archive.sh` | 無し（`mktemp "${TMPDIR:-/tmp}/…"` は台本の中だけ） | 変えない |

**守る性質**:

1. step 2.5・10・11 と完了判定で AI が打つ命令に `/tmp` が 1 つも無い。
2. step 10・11 の写しの道は、`cycle-transition.sh` の unit 10・11 の印字と同じ名前から来る（1 か所で決まる）。
3. 片付けの後、置き場に何も残らない（名前の外のファイルがあれば消さずに知らせる）。
4. 経営者の手は増えない（ensure・clean は AI が打つ）。

**確かめ方**:

- 1 章の作った命令を流し直し、CYCLE_GATE の 637・638・1587〜1589・1637・1638 にあたる行が消えている。
- step 10・11 の命令を、転換の日でない日に AI の端末から迂回なしで打てる（読み取りだけ。archive の書いた物は worktree の中で commit しない）。`check-renewal-memo.sh` の exit が直す前と同じ。
- `transition-work-dir.sh` の試験: 名前の外のファイルを置いた写しで `clean` が消さずに非 0、dir を 755 にした写しで `ensure` が非 0（壊して落とす）。

## 5. 稽古

直しの束を合流した後、次の転換の凍結に入る前に、次の段を通す。

| 段 | 道具 | 打つ人 | 通ったと言える形 |
|---|---|---|---|
| 機械の試験 | `tests/run-all-tests.sh`（4 章の各試験を含む） | AI | 全部緑。壊して落とした一覧が報告に在る |
| 印字の照らし | `scripts/cycle-transition.sh --print-only`（仮の tx id 付き）＋ hook `guard-tmp-write.py` に印字の行を JSON で渡す | AI | `/tmp` 0・hook が全行を通す |
| 7a の事前表示 | `scripts/sign-anchor-event.sh --chain=testnet-a … --dry-run --output="$HOME/…/fya-7a-preview.json"`（proton を呼ばない。鍵の unlock 不要） | AI の端末（迂回なし） | hook に拒まれずに通り、`target_chain` が `testnet-a`。ファイルが 600・dir が 700 |
| 7a（testnet への 1 回の送信） | `scripts/run-testnet-rehearsal.sh`（経営者の起動ファイル `fy-reh-1-nosend.sh`・`fy-reh-2-send.sh` の中身は変えない） | 経営者（unlock と起動ファイル。今と同じ） | 終了コードがその時の期待どおり（12-03 は 10 → 9。決定 A のまま）。token が新しい置き場に 600 で書かれ、`bin/safe-broadcast` の gate 2 と `broadcast-guard.sh` がそれを読んで通す。`/tmp/fyd-broadcast-token` が作られていない（`test ! -e` で見る） |
| 7a の後の token の削除 | 新しい道への `rm -f` | AI の端末（迂回なし） | hook に拒まれない |
| 7b（mainnet の dry-run。送らない） | `scripts/preview-cycle-anchor-broadcast.sh`（mainnet の鍵の dir の HOME。unlock 不要・読み取りだけ） | AI（流してよいかは経営者に聞く。6 章の 3） | `DRYLOG` が新しい置き場に書かれ、印字の token の儀式と 7c の命令に `/tmp` が無い |
| step 10・11 | `archive-legacy-anchors.sh`・`verify-legacy-anchor-archive.sh`・`check-renewal-memo.sh` | AI の端末（迂回なし） | 写しが新しい置き場に書かれ、各台本が今と同じ exit |
| 片付け | `scripts/transition-work-dir.sh clean` | AI | 置き場が空になる |

稽古で通せない段: 7c（mainnet への送信）と 7.5（host への scp）と 8。`bin/safe-broadcast` の mainnet だけの門（gate 1・4）は testnet では動かない（`docs/REHEARSAL_2026-09-01.md` F1）。token の道の部品は testnet と mainnet で同じ code なので 7a で通り、7c・7.5 の命令は印字の照らし（hook に渡す）までで確かめ、残りは転換の日に見る。

## 6. 経営者に聞くこと

1. **案 A（置き場を 1 つの名前にまとめる）で進めてよいか。** 推奨は A。B は token だけ固定にせざるを得ず、転換の日に AI が道を写す手が 3 か所増える。
2. **置き場の名前を `~/.config/metal.freedom-yield.com/transition/` にしてよいか。** 推奨はこの名前（700・日の終わりに空にする）。今の置き場の規則の 4 つ（`key/`・`old/`・`backup/`・`scripts/`）に 1 つ足すことになる。代わりに `backup/` の下に置くと、規則は増えないが「転換の後に残さない」と「残す物の置き場」が混ざる。
3. **稽古の日に、7b の mainnet の dry-run（`preview-cycle-anchor-broadcast.sh`。送らない・鍵の unlock 不要・読み取りだけ）を AI が流してよいか。** 推奨は「流す」（token の儀式と 7c の印字を、転換の日の前に迂回なしで確かめられる）。流さない場合は、印字の照らし（hook に渡す）までで済ませ、7b は転換の日に初めて通る。
