# push の門: 門の部品の書き換えを経営者の承認で通す道と、前からの穴 2 つ（hooksPath・NUL）の閉じ方

- 日付: 2026-12-03 ／ 書いた人: 設計室の監督（lane D2） ／ 起点: main `2ff0501`
- 実装の時の監査の段: **3 強**（門・判定・許可の部品。全ての部品が段 3。段 1・2 の部品は無い）
- 見える化のページ: 同じ dir の `2026-12-03-push-gate-approval-design.html`
- 時期: 作るのは 12/7 の転換の後（総監督の決め。11-30 18:17 の台帳）。この設計書は設計だけで、コードを書かせない

## 1. 何のためか（意図）

push の門（`.githooks/pre-push` が送り先の今の版から写して走らせる `scripts/pre-push-scan.sh`）は、送るコミットごとに「門の部品 5 つ（`PROTECTED`）が送り先の版と同じ byte か」を見て、違えば必ず拒む。拒む知らせは「門のファイルの変更は経営者の判断が要る」と言うが、**経営者が承認しても通す道が無い**。そのため、確認役が MERGE を出した門の直しが 2 つ（L2 の heredoc の直し・区切りの直し）branch に止まっている（台帳 391 行・490 行）。

もう 1 つ、門の中に前からある穴を 2 つ実測した（§3.2）。どちらも「門が見ている物と、実際に動く・公開される物がずれる」型。

この設計書で決めること:

1. 門の部品を書き換える束を、**経営者の承認で**、しかも**門の検査を 1 つも飛ばさずに**通す道（§5.1・§5.2）
2. 前からの穴 2 つの閉じ方（§5.3・§5.4）
3. 止まっている 4 つの branch を、この道でどう合流させるか（§6）

## 2. 目標・目標でないこと・失敗とみなすこと

- 目標 G1: 経営者が中身を見て承認した門の書き換えだけが、ふつうの push で通る（承認の後も、そのコミットは今の門の gitleaks と publish-guard で検査される）
- 目標 G2: 承認は「どのファイルを、どの byte から、どの byte へ」に結び付き、中身が 1 byte でも変われば効かない
- 目標 G3: AI は承認を作れない（AI の Bash は端末を開けない。§3.2 の実測 3）。AI がうっかり承認を書く・読み違えて書く道を、機械で止める
- 目標 G4: hook を外して commit・push する形（`core.hooksPath` の書き換え・git の設定の env）を、publish-guard が拒む
- 目標 G5: NUL（0 の byte）や、バイナリと見なされる byte が混ざっても、publish-guard が検査する文字と公開される文字がずれない（落ち方を道具に任せず、門が決める）
- 目標でないこと: 意図して門を外す手元の人を止めること（門の頭の注の SCOPE のとおり。受け手の側の壁は GitHub の push protection と CI）。承認の真正性を署名で保証すること（§4 の案 B。選ぶなら別の設計）
- 失敗とみなすこと: 承認の道が「承認さえあれば検査を飛ばす」道になる／承認の記録を AI の 1 回の命令で作れる／新しい作りが今の main の拒む命令を 1 つでも通す（後退）／止まっている束の確認役の判定（MERGE）の前提が、合流の時に崩れたまま通る

## 3. 制約と、今の作り（実測）

### 3.1 今の作り

| 部品 | 置き場 | 今の振る舞い |
|---|---|---|
| hook | `.githooks/pre-push` | 作業ツリーから走る（`.git/hooks/pre-push` の P1 の連ねが先に呼ぶ）。送り先に `git ls-remote` で聞き、基点（送り先の今の先端、新しい ref は main との merge-base）を決め、基点から門 3 つ（scanner・push-range・publish-guard）を写して走らせる。送り先が空の時だけ、経営者が `git config --local metal.prepush.pin.*` に記した値と合う時に送る先端の門を使う |
| scanner | `scripts/pre-push-scan.sh` | 送るコミットを 1 つずつ: (1) `PROTECTED` の 5 つの blob が基点と同じか（違えば `continue` で拒む）(2) gitleaks（基点の `.gitleaks.toml`）(3) publish-guard `--diff`（差分は `--text --no-textconv --no-ext-diff --no-color`） |
| `PROTECTED` | scanner の中の 1 行 | `.gitleaks.toml` `scripts/pre-push-scan.sh` `scripts/lib/push-range.sh` `scripts/publish-guard.sh` `.githooks/pre-push` |
| publish-guard | `scripts/publish-guard.sh` | 3 つの型: Claude の PreToolUse の hook（Bash は `git commit|push` と hook を飛ばす旗を拒む。Write/Edit は中身を検査）・`--diff`・`--text`。呼ぶ所: Claude の hook・pre-commit・pre-push の scanner・CI（`ci-main.yml`・`validate.yml`）・`scripts/lib/publish-scan.sh`（web host へ送る前） |
| global の hook | `~/.claude/hooks/guard-git.py` | `git commit --no-verify`・`-n`・`git -c core.hooksPath=…`・`--config-env` の hooksPath を拒む（repo の外。経営幹部の持ち物） |

### 3.2 実測（2026-12-03 11 時台。命令はこの設計室が手元で打った。読むだけ）

1. **NUL・バイナリ（pre-push の門の publish-guard が、バイナリを含むコミットを全く見ていない）**: main の履歴の `9da6573`（`public/api/identity.json.mldsa87.sig` のバイナリと `identity.json.sig` の文字の変更）を scanner と同じ旗で差分にすると、NUL を含む行が 20 行。publish-guard の `--diff` の最初の `grep -E '^\+'` はこれをバイナリと見て **0 行**を返す（`grep -aE` なら 22 行）。同じ形の作った入力（本物の公開 IP の行 ＋ NUL の行）は main の `--diff` で rc 0（NUL の行を外すと rc 1）。つまり、バイナリを 1 つでも含むコミットは、同じコミットの文字のファイルまで publish-guard を素通りしている。追跡しているバイナリは 79 本（空の木から `2ff0501` への `git diff --numstat` で `-` の行。拡張子で数えると 80 本）
   - 確かめ: `git show --format= -U0 -m --first-parent --root --text --no-textconv --no-ext-diff --no-color 9da6573 | grep -E '^\+' | wc -l` → 0 ／ 同じで `grep -aE` → 22
   - CI の publish-guard は `git diff -U0`（`--text` 無し）なので、バイナリは `Binary files differ` の 1 行になり NUL が来ない。文字のファイルは CI では見えていた（main の上だけ。push の前ではない）
   - `--text` の型と Claude の hook の Write/Edit は、中身を `$(…)` で取るので bash が NUL を落とし、前後の文字がくっつく（語の境が消える。禁止の語の後ろに NUL と英字が続くと語の照合を外れる型）
   - Claude の hook の Bash: `CMD="$(… jq -r …)"` で NUL が落ちる。判定するのは NUL を外した文で、実際に何が走るか（拒む・切る・落とす）は確かめていない（11-30 の確認役の記録）
2. **hooksPath（main の publish-guard は hook を外す設定を全く見ていない）**: Claude の hook の型に Bash の JSON を流した結果（rc 0 = 通す）:

   | 命令の形 | main の publish-guard | global の guard-git.py |
   |---|---|---|
   | `git -c core.hooksPath=/dev/null commit -m a` | 0（通す） | 拒む |
   | `git -c core.hookspath=/tmp/x push origin main` | 0 | 拒む（小文字で照らす） |
   | `git config core.hooksPath /dev/null; git commit -m a` | 0 | 拒まない（コードを読んだ。`overrides_hooks_path` は git の全体の旗の `-c` と `--config-env` だけを見る） |
   | `GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null git commit -m a` | 0 | 拒まない（同上。env は見ない） |
   | `git --config-env=core.hooksPath=HP commit -m a` | 0 | 拒む |
   | `git -c core.hooksPath= commit -m a` | 0 | 拒む |

   main が `git -c core.hooksPath=/dev/null commit -m a; grep -<n> x` を拒むのは、grep の旗に当たったからで、hooksPath を見たからではない（11-30 の確認役の記録）。試しの台本: この設計室の scratchpad の `d2/probe-hooks.sh`（読むだけ。repo に入れない）
3. **AI の Bash は端末を開けない**: この設計室の Bash で `[ -t 0 ]` は偽、`exec 3</dev/tty` は `device not configured`、`tty` は `not a tty`
4. **手元の hook の配線**: この clone は `core.hooksPath` が未設定（`git config --get` rc 1）で、`.git/hooks/pre-push` は P1 の連ね（作業ツリーの `.githooks/pre-push` を先に走らせ、次に語の一覧で検査）。一方 `scripts/install-git-hooks.sh` は `core.hooksPath=.githooks` を設定する（設定すると P1 の連ねが走らなくなる。§9 の次の工程）

### 3.3 制約

- org.md §5.3: 判定・許可・門の部品は、全ての条件が明示的に揃った時だけ例外にし、欠け・NULL・想定外は拒む側
- 門の信頼の起点は「送り先の今の版の門」。送るコミットの中の門で自分を確かめない（自分で自分を承認する形を作らない。10-27 の例外の門の設計 §3 と同じ）
- hook は作業ツリーから走り、scanner は基点から写して走る。**両方を同時に変えて約束（`FYD_PREPUSH_PROTOCOL`）の値を上げる変更は、その変更を運ぶ push で必ず「約束が合わない」で拒まれる**。この設計は約束の値を変えない（hook を変えない）
- 新しい依存を足さない（bash・git・perl・jq・gitleaks のまま）
- 変異の試しは safe-run で包む（憲法 6 章 #23）
- 転換の script（凍結の範囲）に触らない。ただし `scripts/lib/publish-scan.sh` は publish-guard の `--text` を呼ぶので、§5.4 の直しの影響を受ける（試験で確かめる。§7）

## 4. 案（承認の道。3 つを比べた）

| 案 | 中身 | 良い所 | 悪い所 |
|---|---|---|---|
| **A（推奨）経営者の端末で打つ承認を、中身の blob に結んで手元の git の設定に記す** | 経営者が自分の端末で `bash scripts/approve-gate-change.sh <先端>` を打つ → 変わる門のファイルの差分の全文を見る → 先端の hash の頭 8 文字を打つ → `git config --local metal.prepush.approved` に「パス・前の blob・後の blob」を 1 行ずつ記す。scanner は、門のファイルが基点と違うコミットを、記録とちょうど合う時だけ通し、通したコミットも今どおり gitleaks と publish-guard で検査する | 手元の pin（送り先が空の時の経営者の記録。R3）と同じ型で、新しい鍵や依存が無い。AI の Bash は端末を開けないので、承認の場面を AI が作れない（うっかりも、チャットの「はい」の読み違いも止まる）。中身が変われば効かない。経営者の手間は 1 回 30 秒ほど | 意図した手元の人（または AI が pty を作る・設定を直に書く）には破られる。これは今の門の範囲（事故を止める）と同じで、範囲を狭めない |
| B 承認専用の署名の鍵（10-27 の例外の門の設計 §4 の案 A） | 承認の文（変わるファイルと blob）に経営者の SSH の鍵（パスフレーズ・agent に入れない）で署名し、scanner が基点の `allowed_signers` で照らす | 承認の真正性が最も強い（AI が設定を直に書いても通らない） | 鍵の管理（作る・予備・失くした時の戻り方）と、#20 の 5 節が要る。部品が増える（署名のファイルの置き場・`allowed_signers`）。10-27 の設計は protocol-fit と一緒に止めて保管された |
| C 道を作らない | 門の書き換えは毎回、経営者が自分の端末で hook を飛ばして push する | 部品が 0 | 毎回、門の検査が全部飛ぶ（承認の道が門を迂回する道そのもの）。外した |

推奨は A。理由: 門の範囲は「事故を止める」と頭に書いてあり、A はその範囲を 1 つも狭めずに、承認の場面を「AI が作れない所（端末）」に置く。B は範囲を「意図した手元の人まで」に広げる設計で、選ぶなら鍵の管理を含めて別の設計にする。

## 5. 決めた作り（案 A）

### 5.1 scanner（`scripts/pre-push-scan.sh`）の変更

1. **定義を出す型を足す**: `pre-push-scan.sh --print-gate-definitions` は、約束の値の確かめより前に、次の行だけを標準出力に出して 0 で終わる（git の作業ツリーの中でなくてよい）:
   - `protected<TAB><パス>`（`PROTECTED` の並びのまま 5 行）
   - `approval_key<TAB>metal.prepush.approved`
   これが門のファイルの一覧と承認の鍵の**正本**。承認の道具と統合の担当の照らしは、この出力だけを読む（同じ一覧を 2 か所に書かない。org.md §5.4）
2. **承認の記録を 1 回だけ読む**（送る ref の回しの前）: `git config --local --get-all metal.prepush.approved`
   - rc 1（記録が無い）→ 承認は 0 件（ふつうの push はこれ）
   - rc 0 → 1 行ずつ、形 `^<パス> <40 桁の小文字 16 進> <40 桁の小文字 16 進>$` で、パスが `PROTECTED` のどれかにちょうど一致し、前と後が違う時だけ有効な承認として持つ
   - 形が合わない行が 1 つでもある・rc が 0 と 1 以外 → push 全体を拒む（「承認の記録が読めない」。記録を直すか `--clear` で消すよう知らせる）
3. **門のファイルの照らし**（今の `for f in "${PROTECTED[@]}"` の中）: コミット c・ファイル f について、`blob_of c f` が `blob_of 基点 f` と同じなら今どおり。違う時は、次の**全部**が揃った時だけ通す:
   - 基点の blob が `none` でない（門のファイルを新しく足す承認は無い）
   - c の blob が `none` でない（門のファイルを消す承認は無い）
   - 有効な承認に「f・基点の blob・c の blob」がちょうど在る
   - 1 つでも欠けたら今どおり拒む（知らせに「承認の記録が無い・合わない」を足す）
   通した時は stderr に `pre-push-scan: approved gate change <短い hash> <パス>` を 1 行出す。**通したコミットも、続けて gitleaks と publish-guard で検査する**（今の `continue` は拒んだ時だけ）
   - **改め（2026-12-08。監督の裁定・束 0 で実装済み）**: 承認が効くのは、そのコミットの blob が**送る先端の blob と同じ時だけ**（範囲の途中で blob が先端と違うコミットは、記録の「後」と合っていても通さない）
4. 承認の記録を scanner は書かない・消さない（読むだけ）。基点が進めば「前の blob」が合わなくなり、記録はひとりでに効かなくなる
5. 範囲の中で f が 2 回以上変わる束（途中の版の blob が基点とも承認の後の blob とも違う）は、途中のコミットで拒まれる。門のファイルを変える束は、各ファイルが範囲の中で 1 回だけ変わる形に整えてから承認する（§6）
6. 変えない所: hook・約束の値（3）・push-range・pin の道・gitleaks と publish-guard の呼び方・タグの検査

### 5.2 承認の道具（`scripts/approve-gate-change.sh`。新しい）

使い方: `bash scripts/approve-gate-change.sh [--show] <先端>` ／ `--list` ／ `--clear`

1. 既定（承認）の型は、最初に `/dev/tty` を読み書きで開く。開けなければ何もせず「経営者の端末で打ってください」と出して 1 で終わる（AI の Bash はここで止まる。§3.2 の 3）。`--show` は端末を要らず、書かない（AI が経営者に渡す要約を作る・試験に使う）
2. 基点 = `git ls-remote origin refs/heads/main` の先端（送り先に聞く。手元の `refs/remotes/*` を使わない。hook と同じ考え）。手元に無い・取れない → 1
3. 先端が基点の子孫でない（`git merge-base --is-ancestor` が偽）→ 1
4. 門の定義は、**基点の** scanner の `--print-gate-definitions` から取る（`git show <基点>:scripts/pre-push-scan.sh` を一時のファイルに書いて `bash` で走らせる）。基点の scanner にこの型が無い・出力の形が合わない → 1（「基点の門は承認の道を持っていない」）
5. 門のファイルごとに、前 = 基点の blob・後 = 先端の blob。同じなら飛ばす。前か後が `none` → 1。基点..先端の全てのコミットで、そのファイルの blob が前か後のどちらかでない → 1（「途中で 2 回以上変わっている。1 回にまとめてから」）
   - **改め（2026-12-08。監督の裁定・束 0 で実装済み）**: 前と後が同じ門のファイルでも、範囲の途中のコミットで blob が前とも後とも違えば 1（同じなら飛ばす、は途中の版が全て前か後に等しい時だけ）
6. 変わる門のファイルが 0 → 「承認するものは無い」と出して 0
7. 要約を出す: 先端・基点の短い hash、ファイルごとの前 → 後、`git --no-pager diff --no-color --no-ext-diff --no-textconv <基点> <先端> -- <変わる門のファイル>` の全文
8. 承認の型だけ: 端末に「承認するなら、先端の hash の頭 8 文字を打ってください」と出し、端末から 1 行読む。ちょうど一致した時だけ、(a) 前が今の基点の blob と合わない古い記録を消し (b) 新しい記録を `git config --local --add` で足し (c) 足した行を出して 0。一致しない・読めない → 何も書かずに 1
9. `--list` は記録を出すだけ。`--clear` は記録を全て消す（許しを減らす向きなので端末を要らない）
10. 終わりの値: 0 承認した・承認するもの無し・`--show`/`--list`/`--clear` の成功 ／ 1 拒んだ・失敗 ／ 2 使い方の誤り

### 5.3 hooksPath の穴の閉じ方（`scripts/publish-guard.sh` の Claude の hook の Bash の型）

**決め**: Bash の命令の文に、git の hook と門の状態を変える語が 1 つでもあれば、git commit/push の有無に関わらず拒む（OR で足すだけ。今の判定の通す側を 1 つも増やさない）。

- 語の一覧 `@GATE_STATE_WORDS`（小文字）: `hookspath`・`git_config`（`GIT_CONFIG_COUNT/KEY/VALUE/PARAMETERS/GLOBAL/SYSTEM/NOSYSTEM` をまとめて当てる）・`--config-env`・`include.path`・`includeif`・`metal.prepush`（pin と承認の記録。AI が書く・読む命令をうっかり打つのを止める）
- 照らす写し（3 つのどれかで当たれば拒む。どれも生の文から作る）:
  1. 生の文を小文字にしたもの
  2. 生の文から `\`・`'`・`"` を全て除いて小文字にしたもの（`hooks"P"ath`・`hooks\Path`・`'hooks''Path'` の分け書きを閉じる）
  3. P3 の `shellwords` の語を空白でつないで小文字にしたもの（分けた引用の結合）
- perl が無い・壊れた時の後ろ盾（今の grep の後ろ盾と同じ考え）: perl の印に関わらず、bash の側で 1 の写し（`tr '[:upper:]' '[:lower:]'` の後に `grep -F`）を毎回 OR で走らせる
- 拒む知らせは今の `PUBLISH_GUARD_BLOCK` と別の文にする（「git の hook と門の状態を変える命令は拒みます。設定は経営者の端末で」）
- 実装で決めた語の一覧の正本の置き場（g-pg3）: `scripts/publish-guard.sh` の先頭の bash の 1 行の定数 `GATE_STATE_WORDS`（空白区切り）。perl へは env（`GATE_WORDS`）で渡し、bash の後ろ盾は同じ定数を `for` で回して `case` で当てる（`grep -F` でなく `case` にしたのは、`--config-env` が `-` で始まり grep の旗に読まれうるため。結果は同じ）。一覧を 2 か所に書かない
- 閉じない形（§10 に書く）: 展開で語を作る形（`$(…)`・変数・`$'\x68…'`）・前の呼び出しで書いたファイル（repo の外の設定のファイル）。これらは意図した操作で、門の範囲（事故）の外

### 5.4 NUL・バイナリの穴の閉じ方（`scripts/publish-guard.sh` の全ての型）

**決め**: 門が NUL の落ち方を決める。検査する文字の中の NUL は、読み込む時に**空白 1 文字**に替える（くっつけない＝語の境を消さない・行を割らない＝ `--diff` の `+` の頭を失わない）。Bash の命令に NUL がある時は拒む。

| 型 | 今 | 変えた後 |
|---|---|---|
| `--diff` | `grep -E '^\+'` が NUL をバイナリと見て 0 行 | 読み込みの最初で `LC_ALL=C tr '\000' ' '`、続く grep は全て `-a`（文字として読む）と `LC_ALL=C`（UTF-8 として読めない byte でバイナリと見なさない。GNU の grep の型） |
| `--text` | `$(cat)` が NUL を落としてくっつける | `$(LC_ALL=C tr '\000' ' ')` |
| hook の Write/Edit/MultiEdit | `$(jq -r …)` が NUL を落とす | jq の中で `gsub("\u0000"; " ")` してから出す |
| hook の Bash | `$(jq -r …)` が NUL を落とし、落とした文を判定 | 命令の文に `\u0000` があるかを jq で先に見て、あれば拒む（「命令に NUL がある」）。jq が答えを出さない時も拒む |
| perl の判定の中 | ― | 変えない（bash の側で NUL は来ない形にする） |

- **改め（2026-12-08。経営者の選択 A）: バイナリのファイルの追加の行は、語の hash の検査と local denylist だけにする**。理由: 上の作り（NUL を空白に替えて全部検査）で、過去のバイナリを含む 54 コミットを流し直したところ、フォントの `.ttf` を足した 2 コミットが public-IPv6 で誤検知した（バイナリの偶然の byte 列が形に当たる）。経営者が「バイナリの行は形で当てる検査から外す」を選んだ。作り（`--diff` だけ。`--text`・Write/Edit・Bash は変えない）:
  - （改め 2 で置き換え。元の文）- 見分けは `--diff` の入力の中だけで決める（publish-guard は git を呼ばない）。入力を `diff --git ` の頭の行（定数 `DIFF_SECTION_HEAD`）でファイルごとの節に分け、**節の追加の行（`+` の行。`+++` を除く）に NUL が 1 つでもあれば、その節はバイナリ**（git の「NUL があればバイナリ」に倣う）。見分けは NUL を空白に替える**前**の byte で行う。バイナリの節は、NUL の行より前の追加の行も全てバイナリ
  - バイナリの節の追加の行 → 語の hash の検査（B・C）と local denylist（D）だけ。文字の節の追加の行 → 今どおり全ての検査（A〜D）。同じコミットにバイナリがあっても、文字のファイルの行は素通りしない（上の穴は閉じたまま）
  - （改め 2 で置き換え。元の文）- **安全な側（org.md §5.3）**: バイナリは「頭の行で始まる節で、その節の追加の行に NUL がある」が明示的に揃った時だけ。頭の行が 1 つも無い入力・最初の頭の行の前の行・分けが最後まで走らなかった時は、文字として全部検査する（分けが走り切らなければ拒む）
  - 試験の性質: (a) バイナリの行で語の hash が当たれば止まる (b) バイナリの行で形（IPv4/IPv6・電話・メール・ntfy の topic）だけでは止まらない (c) 同じコミットの文字のファイルの形は止まる（順を入れ替えても） (d) 頭が無い・頭の前の行に NUL＋形 → 止まる（文字として検査）。壊して落とす網は `tests/publish-guard/mutants-publish-guard-binary.sh`
- **改め 2（2026-12-08。総監督の裁定）: バイナリかどうかは、節のパスの拡張子が許可リストに在るかだけで決める（中身の NUL では決めない）**。理由: 上の改めの見分け（節の追加の行に NUL があればバイナリ）だと、文字のファイル（`.sh`・`.md`・`.json` など）に NUL を 1 つ混ぜるだけで形の検査（IP・電話・メール・topic）を逃れられた（§10 にこの穴を書いていた）。この穴を閉じる:
  - 許可リスト = 定数 `BINARY_PATH_EXTENSIONS`（`ico jpg png sig ttf webp woff2`。main の `989b438` までの履歴で git がバイナリと見なしたファイルの拡張子を機械で数えた全て。小文字・点なし）。置き場は `scripts/publish-guard.sh` の頭の 1 か所（門のファイルの中。許可リストを増やすことも経営者の承認の道を通る。別の設定のファイルにしない）
  - 節のパスは頭の行 `diff --git a/<p> b/<p2>` の b 側 `<p2>`。最初の `@@` の前の `+++` の行が、`+++ b/<p2>` とちょうど同じでなければ文字。引用されたパス・空白や `\` を含んで割れない頭・`/dev/null`・頭の形が想定外・頭の無い入力・頭の前の行・`diff --git ` でない種類の `diff ` の頭（結合差分）は、全て文字
  - 追加の行の数え方（改め 3。2026-12-08）: 最初の `@@` の行より後は、`+++` で始まる行（中身が `++` で始まる行）も追加の行として集める（頭として読むのは最初の `@@` より前の `+++` だけ。節の頭で戻る）。これを捨てると、`++ host …` を足すだけで全ての検査を逃れられた
  - 拡張子 = 最後の名前の最後の `.` の後ろ（その `.` の前に点でない文字がある時だけ）を小文字にして、許可リストの語とちょうど一致。`foo.png.sh` は `sh`、`.png`・`foo.`・拡張子の無い名・`dir.png/file` は無し＝文字。大文字（`FOO.PNG`）は小文字にして照らす＝バイナリ（決め）
  - 頭が読めて b 側の拡張子が許可リストに在る節 → 語の hash の検査（B・C）と local denylist（D）だけ（経営者の決め A のまま。節の全ての追加の行。NUL の有無は問わない）。それ以外の節 → NUL は空白に替え、全ての検査（A〜D）。見分けに使うのは頭の行とパスだけで、中身の byte では決めない
  - 試験の性質（`BIN-` の節）: (a)〜(d) は拡張子に合わせて直した。(e) 許可リストに無い拡張子（`.sh`・`.md`・`.json`・`.txt`・拡張子無し）に NUL と IPv6 を混ぜても止まる (f) `foo.png.sh`・大文字・`.png`・`foo.`・`dir.png/file`・`+++` と頭の食い違い・b 側の読み方（改名）・引用・空白・結合差分の頭。壊して落とす網は 18 通り（`mutants-publish-guard-binary.sh`）
  - 流し直し: 同じ 54 コミットを新しい作りで流して、当たり 0・走れない 0
- 他の制御の文字（`\x01` など）は、区切りの直し（`89c965d`）の「生の制御の文字があれば行の全体で見る」で扱う（§6 で合流する）
- CI の `git diff -U0`（`--text` 無し）は変えない（バイナリは 1 行の知らせになり、文字のファイルは見える）

### 5.5 判定の部品の欠け・NULL・想定外の表（org.md §4.3 の 4。全ての行を試験の case にする）

**scanner の承認の照らし（§5.1）**

| 入力の鍵 | 欠け・空・想定外 | 振る舞い |
|---|---|---|
| 承認の記録 | 無い（rc 1） | 承認 0 件。門のファイルの違いは今どおり拒む |
| 承認の記録 | rc が 0・1 以外（設定のファイルが壊れている等） | push 全体を拒む |
| 記録の行 | 欄が 3 でない・空白の数が違う・16 進が 40 桁でない・大文字・前後に空白 | push 全体を拒む |
| 記録のパス | `PROTECTED` に無い・`./` 付き・大文字の違い | push 全体を拒む |
| 記録の前と後 | 同じ blob | push 全体を拒む |
| 基点の blob | `none`（基点にファイルが無い） | そのファイルの違いは拒む（承認では通らない） |
| c の blob | `none`（門のファイルを消した） | 拒む |
| 前の blob | 今の基点の blob と違う（古い記録） | その記録は当たらない → 拒む |
| 後の blob | c の blob と違う（承認の後に 1 byte 変えた） | 拒む |
| 途中のコミット | blob が基点とも後とも違う | そのコミットで拒む |
| 承認で通したコミット | gitleaks・publish-guard が当たる・走れない | 今どおり拒む（承認は検査を飛ばさない） |
| 送り先が空（pin の道） | scanner は pin の道かを知らない（hook は印を渡さない） | 承認の記録も同じく照らす（設計室の決め。builder check の問い 1）。pin の道では基点 = 送る先端なので、承認の道具はこの形の記録を作れない（道具は送り先の main を基点にする）。記録を手で書く形は §10 |

**承認の道具（§5.2）**

| 入力の鍵 | 欠け・空・想定外 | 振る舞い |
|---|---|---|
| 端末 | `/dev/tty` を開けない（AI・cron・CI） | 承認の型は何も書かずに 1 |
| 先端 | 無い・commit でない・空 | 2（使い方）か 1 |
| 送り先 | ls-remote が失敗・main が無い・手元に無い | 1 |
| 先端と基点 | 子孫でない | 1 |
| 基点の scanner | 型が無い・出力の行の形が違う・0 行 | 1 |
| 門のファイル | 前か後が `none` | 1 |
| 範囲の途中 | 2 回以上変わる | 1 |
| 打った文字 | 空・違う・9 文字以上・前後の空白・読めない（EOF） | 何も書かずに 1 |
| 既にある記録 | 前が今の基点と合わない | 承認の時に消す（`--show` では消さない） |

**hooksPath の語（§5.3）**

| 入力の鍵 | 欠け・空・想定外 | 振る舞い |
|---|---|---|
| 命令の文 | 空 | 今どおり（通す） |
| 語 | 大文字・小文字の混ざり | 小文字にして当てる → 拒む |
| 語 | 引用・`\` で分けて書く | 写し 2・3 で当てる → 拒む |
| 語 | 引用の中（`git commit -m "hooksPath を直す"`） | 拒む（安全な側。メッセージは `-F` のファイルで渡す。P1 と同じ扱い） |
| perl | 無い・壊れた・印が無い | bash の側の写し 1 の grep で拒む |

**NUL（§5.4）**

| 入力の鍵 | 欠け・空・想定外 | 振る舞い |
|---|---|---|
| `--diff`・`--text` の入力 | NUL がある | 空白に替えて全ての行を検査する |
| `--diff` の入力 | UTF-8 として読めない byte | 文字として読む（バイナリと見なさない） |
| Write/Edit の中身 | `\u0000` がある | 空白に替えて検査する |
| Bash の命令 | `\u0000` がある | 拒む |
| Bash の命令 | jq が NUL の有無の答えを出さない | 拒む |
| `--diff` の入力（改め 2026-12-08） | `diff --git ` の頭の行が 1 つも無い | 全ての追加の行を文字として、全ての検査にかける（NUL があってもバイナリ扱いにしない） |
| `--diff` の入力（同） | 最初の頭の行より前の行（NUL と形があっても） | 文字として全ての検査にかける |
| `--diff` の入力（同。改め 2 で置き換え。元の行） | 頭の行で始まる節の追加の行に NUL がある | バイナリの節: 語の hash と local denylist だけ（節の全ての追加の行。NUL の行より前も） |
| `--diff` の入力（改め 2。総監督の裁定） | 頭の行が読めて、b 側のパスの拡張子が `BINARY_PATH_EXTENSIONS` にちょうど在る節 | バイナリの節: 語の hash と local denylist だけ（NUL の有無は問わない。節の全ての追加の行） |
| `--diff` の入力（同） | 拡張子が許可リストに無い・拡張子が無い節（NUL と形があっても） | 文字: NUL を空白に替えて全ての検査にかける |
| `--diff` の入力（同） | 頭が引用・空白や `\` を含む・形が想定外／`+++` の b 側が頭と食い違う／`/dev/null`／`diff --git ` でない頭（結合差分） | 文字として全ての検査にかける |
| `--diff` の入力（同） | 節を分ける処理が最後まで走らなかった（完了の印が無い） | 拒む |

## 6. 止まっている branch の合流（承認の道を通す順）

| branch | 中身 | 扱い |
|---|---|---|
| `fix/publish-guard-heredoc` `81d8133` | heredoc の本文を、許す書き込みの形（`cat >`/`>>`・`tee [-a]` の 1 命令＋引用した区切り＋後に何も無い）の時だけ旗の判定から外す。盲検の確認役 MERGE。総監督の判断つき（引用なしの `<<EOF`・`<<-EOF` と区切りの後の別の命令は拒む側のまま） | 束 1 に入れる |
| `impl/publish-guard-segment` `89c965d` | 区切りの見分けを許す側の一覧で決める（案 A。経営者が承認）＋生の制御の文字の直し。確認役 MERGE | 束 1 に入れる |
| `design/publish-guard-segment` `01868f3` | 上の設計書と見える化のページ（`impl` の `b8e77d5` に写しが在る） | 束 1 に `impl` の側から入る。別に合流しない |
| `fix/publish-guard-segment` `4615387` | 止めた前の直し（否定の形・確認役に 2 回落ちた） | 合流しない。束 1 が main に入った後、総監督が `git cherry` で照らしてから branch を消す |
| `impl/g-fp2`（2026-12-08） | 区切りの許しの誤検知 2 型だけを足す: (i) 語として `2>&1` ちょうど（他のリダイレクトは今のまま拒む） (ii) git の区切りで 2 つ目の語が `log`・`status`・`show`・`diff`・`rev-parse` にちょうど一致し、引用を除いた文に commit・push が無い時、短い旗を旗と見ない。5 つの条件・P1・門の状態の語は狭めない | 束 1 の後の別の枝 |

基点の事実: main は `6ada861`（heredoc の起点）・`ecce2f1`（区切りの起点）の後、門のファイルと `tests/publish-guard`・`tests/pre-push-scan` を 1 行も変えていない（`git diff --stat <起点> 2ff0501 -- <それら>` が空）。heredoc と区切りは `scripts/publish-guard.sh` と `tests/publish-guard/test-publish-guard.sh` の両方を変え、`git merge-tree` で衝突が 1 か所出る。

**順番**:

1. **束 0（承認の道を入れる。最初の 1 回だけ承認の道が使えない）**: §5.1 の scanner・§5.2 の道具・その試験・`TOOLKIT.md` の 1 行。基点の門は承認を知らないので、この束はどの形でもふつうの push で拒まれる。**送り方は経営者の判断**（§11 の 2）。推奨: 経営者が自分の端末で、その 1 回だけ hook を飛ばした push を打つ。その前に AI が証拠を揃える: (a) 束 0 の先端の門を一時の dir に写し、手元の使い捨ての bare の送り先に対して hook と同じ形で走らせ、束 0 自身の変更を承認の記録に入れた時に全てのコミットが gitleaks と publish-guard で検査されて通ること (b) 基点の門の gitleaks と publish-guard を、束 0 の各コミットに scanner と同じ旗で走らせて 0 件 (c) 承認の記録を入れない時に (a) が拒むこと。P1 の語の検査（`.git/hooks/pre-push` の連ね）はその 1 回だけ飛ぶ（§10）
2. **束 1（承認の道の最初の本物の使い）**: main（束 0 の後）から新しい branch を切り、`81d8133` と `89c965d` の差分を持ってきて衝突を解き、§5.3・§5.4 の直しを足す。heredoc の判定と区切りの判定は同じ perl の中で重なるので、合わせた作りに対して、両方の後退の網（区切りの `test-publish-guard-regression.sh`・heredoc の試験。11-30 の確認役の probe の 16 行は scratchpad ごと残っていないので、`81d8133` の試験と heredoc の変異の 14 通りから作り直し、確認役の記録（16 行とも「main は拒み、新しい作りの扱いは許す形の一覧どおり」）と合うことを確かめる。設計室の決め。builder check の問い 2）を**束 0 の後の main の publish-guard** を比べる相手にして流し直し、盲検の確認役を 1 回置く。`scripts/publish-guard.sh` が範囲の中で 1 回だけ変わる形（束を 1 つのコミットにまとめる。元のコミットの hash はコミットの文に並べる）にしてから、経営者が `approve-gate-change.sh` で承認し、ふつうの push で送る
3. 束 1 が main に入った後: 古い 4 つの branch と `wt-pgseg-impl` を、総監督が `git cherry` で中身が main に在ることを確かめてから片付ける（`4615387` は中身が無くても止めた束として消す。台帳に 1 行）

束 1 を heredoc と区切りで 2 つに分けない理由: 両方が同じ判定の流れ（Bash の型の perl）を変え、衝突を解いた時点で、どちらの確認役も見ていない新しい作りになる。分けると承認と push が 2 回になり、間の main の作りも 1 回ずつ確かめ直しになる（設計室の決め）。

## 7. 試験と、壊して落とす項目（実装の担当と確認役に渡す）

### 7.1 束 0

- `tests/pre-push-scan/test-pre-push-scan.sh` に足す（今の使い捨ての repo と bare の送り先を使う形のまま）:
  - 承認なしで門のファイルを変えたコミット → 拒む（今の case 9 などはそのまま）
  - 承認ありで 1 回だけ変えたコミット → 通る・stderr に `approved gate change`
  - case 9（`tests/pre-push-scan/test-pre-push-scan.sh:560`）が期待する拒む知らせの文 `separate gate` は、§8.7 で知らせを替えるので、期待の文も同じ束で替える（builder check で分かった）
- 承認あり、ただし同じコミットに gitleaks の当たる値 → 拒む（承認は検査を飛ばさない）
  - 承認あり、ただし publish-guard の当たる値 → 拒む
  - §5.5 の scanner の表の全ての行（形の壊れた記録・前が古い・後が 1 byte 違う・途中で 2 回変わる・門のファイルを消す・パスが一覧の外・前と後が同じ）
  - `--print-gate-definitions` の出力が `PROTECTED` の行とちょうど同じ並び（scanner の中の配列を写した値を試験に書かない。試験は出力の形と 5 行を照らす）
- `tests/approve-gate-change/test-approve-gate-change.sh`（新しい）:
  - 端末なし（試験の標準のまま）の承認の型 → 1・記録 0 行
  - 端末あり（pty を作って打つ。BSD と GNU の `script` の違いを避け、`python3 -c` の `pty` で作る。python3 は Mac と ubuntu の CI の両方に在る）: 正しい 8 文字 → 記録が増える／違う文字・空・EOF → 0 行
  - `--show`: 書かない・要約に差分の全文
  - §5.5 の道具の表の全ての行
  - 送り先は使い捨ての bare（`file://`）。本物の origin に ls-remote しない（試験の中では `origin` を使い捨ての bare に向けた使い捨ての repo で走らせる）
- 壊して落とす（safe-run で包む。各 1 通りで、名指しの試験が落ちること）:
  1. 承認の照らしで「後の blob」を見ない → 「後が 1 byte 違う」が落ちる
  2. 「前の blob」を見ない → 「前が古い」が落ちる
  3. 承認で通した後に `continue` する（検査を飛ばす） → 「承認あり＋gitleaks」「承認あり＋publish-guard」が落ちる
  4. 形の壊れた記録を飛ばして続ける → 形の壊れた記録の case が落ちる
  5. `none` を承認できる → 消す・足すの case が落ちる
  6. 道具の端末の確かめを外す → 端末なしの case が落ちる
  7. 打った文字の照らしを前方一致にする → 「9 文字以上」の case が落ちる
- 実物で動かす門（§5.2 の org.md）: 束 0 の push の前の (a)〜(c)（§6 の 1）と、束 1 の push そのもの（承認の道の最初の本物の使い）

### 7.2 束 1

- 改め（2026-12-08）: バイナリの節の試験（`test-publish-guard.sh` の `BIN-` の節）と、壊して落とす網（`tests/publish-guard/mutants-publish-guard-binary.sh`。バイナリの節を検査しない・形の検査を外さない・コミットの全体で決める・頭が無い時をバイナリ扱いにする・NUL の行より前を文字に戻す・節を開かない・denylist を読まない・分けの未完了を通す・文字の節の形の検査を外す、の 9 通り）を足す。NUL の網・区切りの網・heredoc の網・後退の網は今までどおり全て通る
- 改め 2（2026-12-08。総監督の裁定）: 上の試験・網を拡張子の前提に直す。試験は許可リストの全ての拡張子・許可リストに無い拡張子（NUL 付き）・拡張子の読み方・頭と `+++` の食い違い・引用や空白の頭・結合差分の頭を足し、網は 18 通り（バイナリの節を検査しない・形の検査を外さない・文字の節の形の検査を外す・denylist を読まない・分けの未完了を通す、の 5 通りは前のまま。NUL で決める・1 つのバイナリが後の節を巻き込む・読めない頭をバイナリ扱い・頭のパスを読まない・最初の点で切る・小文字にしない・パスの部分一致・`+++` を照らさない・a 側を読む・`@@` の後の `+++` を頭と読む・結合差分の頭で節を閉じない・許可リストを空にする・許可リストに文字の拡張子を足す、の 13 通りを足し直した）。NUL の網の M7d は、書き換えた分けの行に合わせて直した
- 土台: `impl` の `tests/publish-guard/test-publish-guard.sh`（`251550a` の時点で 311 件。`89c965d` で足した分を含めて数え直す）と heredoc の試験（270 件の側）を合わせる。期待を変える行は無い見込み。変わったら理由を 1 行ずつ報告に
- 足す（拒む）: §3.2 の 2 の表の 6 形・`include.path` と `includeIf` の 2 形・`metal.prepush` を読む・書く 2 形・分け書きの 3 形（`hooks"P"ath`・`hooks\Path`・`'hooks''Path'`）・大文字の混ざり・Bash の命令に `\u0000`・perl を壊した時の後ろ盾の 1 形
- 足す（通す・検査する）: `--diff` に NUL の行と公開 IP の行 → 1（今は 0）・本物の `9da6573` の差分の形（バイナリ＋文字）に作った IP の行を足したもの → 1・`--text` で「禁止の語＋NUL＋英字」→ 1・Write の中身に `\u0000` と IP → 2・UTF-8 として読めない byte と IP → 1（`LC_ALL` を UTF-8 にした GNU の grep で。CI の ubuntu で走る）
- 後退の網: 区切りの網の `BASELINE_REV` を束 0 の後の main にし、作り直した heredoc の入力・§3.2 の表・上の拒む形を入力に足す。「main は拒み、新しい作りは通す」は `INTENDED_RELEASES`（区切りの 13 件＋heredoc で許す形）だけで、差 0
- `scripts/lib/publish-scan.sh` の呼び手の試験（`tests/side-effects-callers/*`・`tests/push-to-web-host/*`）を流して変化 0
- 壊して落とす（safe-run）: (1) `@GATE_STATE_WORDS` から `git_config` を外す → env の形が落ちる (2) 写し 2 を外す → 分け書きが落ちる (3) bash の側の後ろ盾を外して perl を壊す → 後ろ盾の case が落ちる (4) `--diff` の `-a` を外す → NUL の case が落ちる (5) NUL を空白でなく空に替える → 「禁止の語＋NUL＋英字」が落ちる (6) Bash の NUL の拒みを外す → NUL の命令の case が落ちる ＋ 区切りの網の M1〜M5・heredoc の網の 14 通りをそのまま
- 一度だけの読み直し（読むだけ・束 1 の確かめの中）: 直した publish-guard で、main の履歴のうちバイナリを含むコミットを `--diff` で全て流し直し、当たりが 0 件かを数える（過去に素通りした分。公開は済んでいるので、当たれば経営者に 1 行）

## 8. 設計の 7 つの節（coding-design）

1. **フレームワーク・既存の部品**: 使うのは今ある bash・git（`config --local --get-all`・`ls-remote`・`merge-base --is-ancestor`・`rev-list`）・perl（Text::ParseWords）・jq・python3 の `pty`（試験だけ）。承認の記録の型は、手元の pin（`metal.prepush.pin.*`。R3）に倣う。成熟した製品の型: 承認を中身の hash に結ぶ（コミットの署名・`ssh-keygen -Y` と同じ考えを、鍵なしの範囲で使う）・許可は一覧で決める（allowlist）。署名の道具（`ssh-keygen -Y`・gpg）は使わない（案 B。§4）。shell の構文解析器も使わない（11-30 の設計の案 C と同じ理由）
2. **定義の表**:

   | 名前 | 値 | 置き場 |
   |---|---|---|
   | `PROTECTED` | 今の 5 つ（変えない） | `scripts/pre-push-scan.sh`（正本。他は `--print-gate-definitions` で読む） |
   | `GATE_APPROVAL_KEY` | `metal.prepush.approved` | `scripts/pre-push-scan.sh`（同上） |
   | `GATE_APPROVAL_LINE_RE` | `^(\S+) ([0-9a-f]{40}) ([0-9a-f]{40})$` | `scripts/pre-push-scan.sh` |
   | `APPROVE_REMOTE_NAME` | `origin` | `scripts/approve-gate-change.sh` |
   | `APPROVE_REMOTE_REF` | `refs/heads/main` | 同上 |
   | `APPROVE_CONFIRM_CHARS` | `8` | 同上 |
   | `APPROVE_SCANNER_PATH` | `scripts/pre-push-scan.sh`（基点から写すパス） | 同上 |
   | `@GATE_STATE_WORDS` | `hookspath git_config --config-env include.path includeif metal.prepush` | `scripts/publish-guard.sh` の perl の中、`@INDIRECT_WORDS` の隣。bash の後ろ盾の grep は、同じ一覧を perl の型で出す 1 か所から読む（作り手の決め。2 か所に手で書かない） |
   | `NUL_REPLACEMENT` | 空白 1 文字 | `scripts/publish-guard.sh` の頭の定数 |
   | `BINARY_PATH_EXTENSIONS`（改め 2） | `ico jpg png sig ttf webp woff2` | `scripts/publish-guard.sh` の頭の定数 1 か所（門のファイルの中。増やすのも承認の道を通る） |
   | `DIFF_SECTION_HEAD` | `diff --git `（ファイルの節の頭の行の始まり。2026-12-08 足した） | `scripts/publish-guard.sh` の頭の定数 |

3. **MVC の分け方**（台本なので 入口／処理／出力）: scanner = 入口（hook からの stdin と env）／処理（範囲 → 門のファイルの照らし → gitleaks → publish-guard）／出力（拒む知らせと終わりの値）。道具 = 入口（引数と端末）／処理（基点を聞く → 定義を読む → 差を作る → 照らす）／保存（`git config --local`）。publish-guard = 今の分け方のまま（入口 = 型と jq／処理 = perl と grep／出力 = 印と終わりの値）
4. **デザインパターン**: 無し（承認の形は今 1 つ。署名など 2 つ目の形が来た時に分ける）
5. **命名**: 道具は動詞から（`approve-gate-change.sh`。`install-git-hooks.sh`・`check-identity-pins.sh` に倣う）。scanner の新しい関数は `load_gate_approvals`（記録を読む・形を照らす）・`is_gate_change_approved <パス> <前> <後>`（真偽）。設定の鍵は pin の `metal.prepush.pin.*` に揃えて `metal.prepush.approved`。publish-guard の新しい一覧は `@GATE_STATE_WORDS`、真偽は `$touches_gate_state`
6. **横断の部品**: 門のファイルの一覧と承認の鍵は scanner の `--print-gate-definitions` の 1 か所。blob を取るのは scanner の今の `blob_of`（道具の側は `git rev-parse -q --verify <c>:<パス>` を 1 つの関数にまとめ、同じ形を 2 回書かない）。publish-guard の短い旗の判定は今の `$scan_short`・区切りは `$split_segments`（束 1 で入る）を使い回す
7. **部品の大きさとつなぎ目**:
   - `load_gate_approvals` → 有効な記録の連想配列（鍵 = `パス<TAB>前<TAB>後`）か、拒む（0 以外）
   - `is_gate_change_approved <パス> <前> <後>` → 0 承認あり／1 なし
   - `approve-gate-change.sh`: `resolve_remote_base`（基点の sha）・`read_gate_definitions <基点>`（一覧と鍵）・`collect_gate_changes <基点> <先端>`（パス・前・後の行。途中の 2 回目で拒む）・`show_gate_change_summary`・`confirm_on_terminal <先端>`（0/1）・`record_gate_approvals`（古い記録を消して足す）。各 40 行まで
   - 古くなる物: 拒む知らせの「exception changes go through a separate gate」（`scripts/pre-push-scan.sh:349`）と、終わりの知らせの「`.gitleaks.toml` の例外の変更は、この門ではなく別の門で扱います」（367-368 行）は、例外の門が 10-29 に止めて保管されたので、§11 の 3 の答えに合わせて両方替える（互換の文を残さない）

## 9. 次の工程（この設計の外。台帳へ）

- global の `~/.claude/hooks/guard-git.py` は `git config core.hooksPath …`・`GIT_CONFIG_*` の env・`include.path` を拒まない（`overrides_hooks_path` を読んだ。実物で流してはいない）。横断の hook は経営幹部の持ち物なので、総監督から経営幹部へ 1 行
- `scripts/install-git-hooks.sh` は `core.hooksPath=.githooks` を設定するが、この clone の守りは `.git/hooks` の P1 の連ね（`core.hooksPath` 未設定が前提）。走らせると P1 の語の検査が外れる。どちらを正にするかは総監督の工程
- repo の外の設定のファイル（`~/.gitconfig` など）を Write の道具で書く形は publish-guard が見ない（repo の外は検査の外）。事故の型として起きにくいので今は作らない

## 10. 残る危険（防げないものは防げないと書く）

- 送り先が空（pin の道）でも承認の記録は照らされる。手で書いた記録で、履歴の途中の古い門の版を通す形が残る（意図した操作。道具はこの形の記録を作れない）
- 意図した手元の人・AI は、承認の記録を `git config` で直に書く・pty を作って道具を打つ・設定のファイルを直に書くことで、承認を作れる。防げない（門の範囲の外。publish-guard の `metal.prepush` の語の拒みは、うっかり打つのを止めるだけ）
- hooksPath を展開（`$(…)`・変数）で作る形・前の呼び出しで書いたファイルに頼る形は、publish-guard が文字で見ないので防げない。CI の publish-guard と gitleaks が main の上で見つける（GitHub の上の公開は戻せない）
- 束 0 を送る 1 回は、門の検査と P1 の語の検査が hook では走らない。§6 の 1 の証拠（新しい門の dry-run・基点の門の検査を手で各コミットに）で埋めるが、P1 の語の一覧（経営者の手元）での検査は、その 1 回は経営者の判断で受け入れる
- 承認の後に送り先の main が進むと、記録はひとりでに効かなくなる（拒まれたら承認し直す）。これは安全な側の振る舞いで、危険ではないが手間になる
- 約束の値（`FYD_PREPUSH_PROTOCOL`）を上げる門の書き換えは、承認の道でも通らない（§3.3）。上げる時は 2 段に分ける設計が別に要る
- 閉じた（改め 2。2026-12-08 総監督の裁定。§5.4）: 文字のファイルに NUL を混ぜても、バイナリの扱いにならない（バイナリは拡張子の許可リストだけで決める）。残る形: 許可リストの拡張子（例 `.png`）の名で文字を置くと、形の検査は掛からない（語の hash と denylist は掛かる）。許可リストの拡張子の名を付けるのは、意図した操作の型（門の範囲＝事故の外）。元の文: 文字のファイルでも、追加の行に NUL を 1 つ混ぜると、その節はバイナリの扱いになり、形の検査（IP・電話・メール・topic）を逃れる（語の hash と denylist は掛かる）。経営者の決め A（2026-12-08。§5.4）の帰結で、意図した操作の型（門の範囲＝事故の外）

## 11. 経営者の判断が要ること（推奨を先頭に）

1. **承認の形**: 推奨 = 案 A（経営者の端末で先端の hash の頭 8 文字を打つ。1 回 30 秒ほど・門を変える時だけ）。強い真正性が要るなら案 B（承認専用の署名の鍵。鍵の管理が増える）。事業への影響: 止まっている門の直し 2 つ（担当の打ち直しの手間を毎日減らす誤検知の直し）を、門を飛ばさずに入れられる
2. **束 0 の最初の 1 回の送り方**: 推奨 = 経営者が自分の端末で、その 1 回だけ hook を飛ばした push を打つ（前に AI が §6 の 1 の (a)〜(c) の証拠を揃え、打つ命令は短く `~/.config/metal.freedom-yield.com/scripts/` に置く）。代わり = 承認の道を作らない（案 C。止まっている直しは捨てるか、毎回同じ 1 回の送り方になる）
3. **`.gitleaks.toml`（gitleaks の例外の一覧）もこの承認の道で書き換えてよいか**: 推奨 = よい（例外の門の設計は 10-29 に protocol-fit と一緒に止めて保管され、今は例外を変える道が無い。承認の時に差分の全文を見るので、足す例外も目で確かめられる）。代わり = 例外は別に扱い、承認の道から外す（外す一覧を `--print-gate-definitions` に足す）。事業への影響: 試験の値などで例外が要る時に、作業が止まらなくなる
4. **時期**: 総監督の決めどおり 12/7 の転換の後に作る（束 0 → 束 1 の順）。変える必要があれば

## 12. 設計室が決めたこと（読む時に確かめてほしい所）

- 承認は scanner だけが読み、hook と約束の値を変えない（§3.3。変えると、その変更を運ぶ push が必ず拒まれる）
- 承認は「パス・前の blob・後の blob」に結ぶ（コミットの hash に結ばない。束を main の上に載せ直しても中身が同じなら効き、基点が進めば効かない）
- 門のファイルを足す・消す承認は作らない（一覧を変えるのは scanner の書き換えで、その承認で済む）
- 範囲の中で門のファイルが 2 回以上変わる束は承認できない（1 回にまとめる）。途中の版を検査なしで通さないため
- NUL は空白に替える（拒まない）。追跡しているバイナリが 79 本あり、拒むと画像や署名のコミットが送れなくなるため。Bash の命令の NUL だけは拒む（正当な使い道が無く、実際に何が走るか分からないため）
- 改め（2026-12-08。経営者の選択 A）: `--diff` で、頭の行で始まる節の追加の行に NUL があればバイナリの節とし、その行には語の hash の検査と local denylist だけをかける（形の検査から外す）。理由は、過去のバイナリを含む 54 コミットの流し直しで、フォントの `.ttf` を足した 2 コミットが public-IPv6 の形に偶然当たったため（§5.4 の改め）。文字の節は全部の検査のまま。見分けが読めない・頭が無い時は文字として全部検査する
- 改め 2（2026-12-08。総監督の裁定）: バイナリかどうかは節のパスの拡張子の許可リスト（`BINARY_PATH_EXTENSIONS`）だけで決め、中身の NUL では決めない。理由は、文字のファイルに NUL を 1 つ混ぜて形の検査を逃れる穴を閉じるため。許可リストに無い拡張子の節は、NUL があっても文字として全部検査する。パスが読めない・引用・食い違いは文字（§5.4 の改め 2）
- hooksPath の語は、引用の中（コミットの文）でも拒む（P1 の `--no-verify` と同じ扱い。`-F` のファイルで渡せる）
- 束 1 は heredoc と区切りを分けない（§6）
- 門の書き換えは main へ直に送るだけを支える（この repo は手元で合流して main へ送る形。道具の基点は送り先の main。他の branch へ送ると承認が合わず拒まれる＝安全な側。builder check の問い 4）
- pin の道でも承認を照らす（scanner は pin の道かを知らず、hook を変えないため。§10。builder check の問い 1）
