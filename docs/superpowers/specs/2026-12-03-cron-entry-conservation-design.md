# cron の行から「知らせの入り口」を数える部品の作り直し（行と語の保存で型を閉じる）

- 日付: 2026-12-03（設計室の監督 D1・組織の設計 `.superpowers/sdd/2026-12-03-design-pre-transition/org.md`）
- 起点: main `2ff0501`。置き換える物: repo の外の道具 `.superpowers/sdd/2026-11-30-cron-failure/c3/list-cron-notifiers.sh`（branch `docs/t2-cron-notifiers` `64475e0` の 9.3a が説明している物）
- 監査の段（実装の時）: **段 2**（判定の部品を含む。12 章）
- 見える化のページ: 同じ名の `.html`

## 1. 目的と理由

転換の前の確かめ T2（設計書 `2026-11-30-notify-single-route-design.md` 9.3）は、「転換の日に cron で動き、`fyd_notify` に届く物」の一覧を道具で出し、その行ごとに空打ちの台本を作る。一覧から行が黙って落ちると、その cron の知らせは T2 で確かめられないまま転換の日を迎える。

今の道具は確認で 2 回、同じ型で落ちた（`§5.6 (4)` により設計室に戻った）:

| 回 | 型 | 落ちた形 | 道具の中の原因 |
|---|---|---|---|
| 11-30 | A | cron の行が script を変数の道（`bash ${ROUTE_REPO}/${ROUTE_FLUSH_SCRIPT_REL}`）で呼ぶと、その行が tsv にも外の一覧にも unknown にも出ない | script の語を `.sh`/`.py` で終わる語でしか拾わず、拾えない物を unknown に回す道が無い |
| 12-01 | A2 | 行の末尾の `notify-cron-rc.sh`（全ての cron の失敗の知らせ）が「入り口の数」に入るので、script の無い行・`bash` 無しで変数の道を直に実行する行が黙って消える | 「入り口が 0 なら unknown」の数え方に、入り口でない語が混ざる |

2 つは同じ型の別の通り道である: **「道具が知っている書き方に当たらない物は、行ごと出ない」**。通り道を 1 つずつ塞ぐ直しを重ねると、3 つ目の書き方（`bash -c`・行頭の `"${DRIVER}"`・`@daily` の予定・登録の漏れた installer）でまた落ちる。今の道具には、同じ型の落ち口がまだ 5 つある（2.2 の表）。

この設計は、通り道ごとの直しをやめて、**「入れた物は全て、どれか 1 つの出口に出る」ことを数で確かめる**作りにする（行の保存・語の保存）。数が合わなければ道具は失敗で終わる。

## 2. 今の作り（読んだ所）

### 2.1 流れ

1. `scripts/`・`bin/` の全ての file から、行頭が予定の形（5 つの数、または `${…CRON…}` の 1 語）の行を awk で拾う
2. その行の文字から、正規の式で script の語を拾う。変数の道は installer の中の代入を grep で引く
3. script どうしの呼び出し（bash・source・直の実行）を正規の式で辿り、`fyd_notify` を呼ぶ script に届くかを見る
4. tsv に書く。`check-table.sh` が設計書の 9.3a の表と照らす

### 2.2 同じ型の落ち口（「当たらない物は出ない」所）

| # | 所（`list-cron-notifiers.sh` の行） | 落ちる物 | 確認で見つかったか |
|---|---|---|---|
| 1 | 68〜77・85〜95（語の取り出し） | 変数の道で script を呼ぶ行 | 型 A（直しで一部塞いだ） |
| 2 | 113〜114（入り口の数） | 末尾に rc の知らせを持つ、script の無い行・直の変数の実行 | 型 A2 |
| 3 | 64〜67（予定の形） | `@daily`・`@reboot` などの予定 | 未（今の repo に無い） |
| 4 | 249（`-c` の除外） | `bash -c "…"` の中で呼ぶ script | 未 |
| 5 | 271〜275（行頭の変数の呼び） | 代入の無い `"${DRIVER}" --flag` は印も付けない（注釈に明記） | 未 |
| 6 | 41（実行の語） | `python3 x.py` の辿り（実行の語に `python3` が無い） | 未 |
| 7 | 173〜174（env の行） | `$` を含まない env の値は「設定」として捨てる。拡張子の無い script の道も捨てる | 未 |

加えて、**repo の外の登録の漏れ**も同じ型である: repo の試験 `tests/cron-generators-lint/test-cron-generators-lint.sh` は cron を作る installer を手で並べているが、`install-notify-route.sh`（validator host の flush の行）と `install-web-host-external-watch.sh`（web host の 2 行）が並んでいない。15 行のうち 3 行は、その試験の `check-cron-file.sh` の照らしと失敗の知らせの照らしを通っていない（それぞれの installer の自前の試験はある）。この 3 行は規約 3・7 の形（目印・`notify-cron-rc.sh`）をそもそも取っていない（builder check が流した: web host の crontab の行は `check-cron-file.sh` で 5 violations・rc 1。flush の行は rc 0 だが目印と rc の知らせが無い）。この設計は 3 行を「描いて数える」対象に入れるが、lint の照らしは今の 13 行の範囲のまま（7.6 の `lint` の列）。3 行を規約の形にするかは installer（scripts/）の直しで、この設計の外（14 章の 7）。

同じ型はもう 1 つある: `scripts/vps-bootstrap.sh` 314 行目は `/etc/cron.daily/check-validator-period` を置く（cron の行の形をしていない、決まった時刻に動く仕事）。今は `fyd_notify` を呼ばないが、どの出口にも出ない（7.6 の `periodic`）。

### 2.3 正本にできる既にある物

- `tests/cron-generators-lint/test-cron-generators-lint.sh`: cron を作る installer を**試験の形で実際に動かし、出来上がった cron の file の文字（変数が全て埋まった物）を得る**手を、installer ごとに既に持っている（`FYD_*` の差し替え、heredoc を抜いて描く）。変数の道の問題（型 A）は、描いた後の文字を読めば起きない
- `docs/CRON_CONVENTIONS.md` 3・7: cron の行の決まった枠（`{ echo "=== <name> start …"; <仕事>; rc=$?; echo "=== <name> end … rc=$rc ==="; bash <repo>/scripts/notify-cron-rc.sh <name> "$rc" [<codes>]; } <出口>`）。枠の語は入り口でないと決められる（型 A2 は、枠の語を入り口と分ける所が無かった）
- `deploy/publication.json`: `cron_file` と `cron_installer_in_repo: false` で、repo に雛形の無い host の手入れの cron の名を既に持つ

## 3. 目標・目標でない物・失敗とする物

- 目標
  1. 描いた cron の file の全ての行と、cron の行の全ての語の区切り（以下「区切り」）が、出口（入り口の行・外の一覧・unknown の行・枠・設定）のどれか 1 つに必ず出る。数が合わなければ道具は 3 で終わる
  2. cron を作る・直す・読む file が repo に足されたら、登録の表に無い限り道具は 3 で終わる（登録の漏れを機械で止める）
  3. 一覧の正本を repo の文書の 1 か所に置き、CI の試験で道具の出力と照らす（cron の雛形が変わったのに表が古い、を CI で止める）
  4. `fyd_notify` に届くかの判定（i・iii）は今の道具と同じ結論を出す（本物の repo の 15 行で差 0）
- 目標でない物
  - host の実物の `/etc/cron.d` を読むこと（host の手。W7。13 章の判断 4）
  - cron の行の書き方の良し悪しを決めること（`check-cron-file.sh` の仕事）
  - T2 の台本（`fy-t2-*`）を作り直すこと（今の 3 本はそのまま使える。行が増えた時だけ足す）
- 失敗とする物（技術的に動いても）
  - 「知らない書き方」を 1 つずつ足して許す作り（芯の規則 §5.3 に反する。知らない物は unknown が既定）
  - unknown の行が本物の repo で増え続け、誰も読まない状態。unknown は表に載り、試験は表との一致を求めるので、増えたら人が見る

## 4. 制約

- 凍結の範囲（`docs/CYCLE_GATE.md` の「Script freeze」）の script を変えない。この設計が触るのは `tests/` と `docs/MONITORING_NOTIFY_CALLERS.md` だけで、凍結の範囲に入らない
- 実装は 12/7 の転換の後（13 章の判断 3）。転換の前の T2 は `64475e0` の道具と 3 本の台本のまま（本物の 15 行は全て名が出ていると確認役が 2 回確かめた）
- 新しい依存を足さない。CI（ubuntu）と Mac に既にある `bash`・`python3`（標準の `shlex`・`re`・`json`・`argparse` だけ）・`jq` を使う
- 流れに AI を入れない: この部品は CI と手で流す試験で、AI を呼ぶ段は無い（呼び出しの道具・API の鍵を読む所を持たない）
- 道具は repo を読むだけ。描く時に installer を動かすが、書く先は全て一時の dir（今の lint の試験と同じ差し替え）。`/etc/cron.d`・crontab・host に触れない

## 5. やり方の検討（Approaches）

| 案 | 中身 | 得 | 失 | 採否 |
|---|---|---|---|---|
| **A（推奨）: 描いてから読み、行と区切りの数を保存する** | lint の試験が持つ「installer を試験の形で動かして cron の file を描く」手を `tests/lib/cron-render.sh` に移して 2 つの試験で共有し、描いた文字を Python の標準の `shlex` で区切って、決まった表（7.2）で分ける。表に無い物は全て unknown。入れた数と出た数を 4 か所で照らす | 型 A は描いた後に変数が無いので起きない。型 A2 は「枠」の区切りが入り口と別の出口なので起きない。知らない書き方は unknown に倒れ、数が合わなければ道具が失敗する。lint の試験の登録の漏れ（3 行）も同じ登録の表で止まる | 新しい試験の部品が 3 つ（描く lib・Python の道具・試験）。lint の試験を描く lib に移す直しが要る。描けない installer は登録で「描き方」を書く手間 | 採る |
| B: 今の静的な道具に門を足す | awk の道具のまま、行ごとの鍵・rc の語を数から外す・入れた行と出た行の数の照らしを足す | 直しが小さい | 変数の道は installer の代入を grep で当てる推測のまま。関数の中の `local`・`printf` で組む行・条件で変わる行は、今後も 1 つずつの直しになる（型の通り道が残る）。repo の外のままなら CI で止まらない | 見送る |
| C: host の実物を読む | validator host・web host の `/etc/cron.d` と crontab を読むだけで取り、同じ表で分ける | 手入れの cron（`metal-renewal-ics` など、repo に雛形が無い物）まで見える。本当に動いている物が正本 | host の手（W7。1 手ずつ経営者の承認）が毎回要り、CI で回せない。雛形が変わった時の止めにならない | 今は見送る。A の後に、転換の前の 1 手として足すかは経営者の判断（13 章の 4） |

- 分け方（7.2）を正規の式で書き続ける案は見送る: 引用符・`{ }`・`;`・`&&`・`|` の区切りは、成熟した標準の字句の区切り（`shlex`、`punctuation_chars`）に任せる（先人に倣う・車輪を作らない）。`shlex` が区切れない文字（引用符の不揃い）は unknown:unparsable に倒す

## 6. 作りの全体（案 A）

```
tests/cron-notifiers/test-cron-notifiers.sh  ← CI（tests/run-all-tests.sh が見つける）と手で流す入口
  1. cron_render_all <描く dir>              ← tests/lib/cron-render.sh（登録の表を読み、installer ごとに描く）
  2. python3 tests/cron-notifiers/list_cron_notifiers.py --repo <repo> --registry <表> --rendered <描く dir> --out <出す dir>
  3. 出した tsv と docs/MONITORING_NOTIFY_CALLERS.md の表を照らす
tests/cron-generators-lint/test-cron-generators-lint.sh ← 同じ cron_render_all を使い、描いた全ての file を check-cron-file.sh と失敗の知らせで照らす（今の手書きの描き方を lib に移す）
```

T2 の一覧が要る時（転換の前）は、同じ試験を手で流し、出した tsv の `transition` と `unknown` の行に台本を当てる（9.3a の写しは作らない。正本は文書の表）。

## 7. 判定の部品（芯の規則 §5.3。入力ごとの欠け・想定外の表）

### 7.1 描いた cron の file の 1 行の分け方（行の保存）

| 行の形 | 出口 |
|---|---|
| 空・空白だけ | `blank`（数だけ） |
| `#` で始まる | `comment`（数だけ） |
| `NAME=value`（`NAME` は `[A-Za-z_][A-Za-z0-9_]*`） | `env`。値は 7.3 で分ける |
| 予定（5 つの欄、または `@reboot`・`@yearly`・`@annually`・`@monthly`・`@weekly`・`@daily`・`@midnight`・`@hourly`）＋ user（cron.d の時。crontab は user 無し。登録の表の `cron_kind` の列（`cron-d`／`crontab`）で決める）＋ 命令 | `cron`。命令は 7.2 で分ける |
| 上のどれでもない | unknown の行（`unknown:not-a-cron-line`） |

- 行の保存: `blank + comment + env + cron + unknown` = file の行の数。違えば終了 3

### 7.2 cron の行の命令の区切りの分け方（区切りの保存）

命令の文字を `shlex.shlex(posix=True, punctuation_chars=True)` で語に分け、`;`・`&&`・`||`・`|`・`&`・`{`・`}`・`(`・`)` で区切る。向け先（`>`・`>>`・`<`・`2>&1` の形とその後の 1 語）は、その区切りに付く物として区切りから外す。各区切りの先頭の `NAME=value`（その場の env）は 7.3 で分けてから外す。

| 区切りの形（上から順に当てる。最初に当たった物） | 出口 |
|---|---|
| `shlex` が例外を出した（引用符の不揃いなど） | 行ごと unknown（`unknown:unparsable`）。他の区切りを見ない |
| 空（`{ }` の間など） | 数えない（区切りに入れない） |
| `echo "=== <name> start …"`・`echo "=== <name> end … rc=$rc ==="` | `frame` |
| `rc=$?` | `frame` |
| `bash`／`sh`／`/bin/bash`／`/bin/sh` ＋ 末尾の語が `notify-cron-rc.sh` の道 ＋ 引数 | `frame`（rc の知らせ。`all-crons` の 1 行に数える。**入り口に数えない**） |
| `cd <dir>` | `harmless` |
| `logger …`（`|` の後の最後の区切りの時だけ） | `harmless`（出口の sink） |
| `bash`／`sh`／`/bin/bash`／`/bin/sh`／`python3`／`/usr/bin/python3` ＋ 旗（`-c` を含まない）＋ 道の語 | 道の語を 7.4 で引く → `entry` か unknown |
| 上の実行の語に `-c` が付く | unknown（`unknown:inline-shell`） |
| 先頭の語が道（`/` を含む）か `$` を含む | 道の語を 7.4 で引く → `entry` か unknown |
| 上のどれでもない（`docker`・`curl`・関数の名など） | unknown（`unknown:unlisted-command`。先頭の語を出す） |

- 区切りの保存: 区切りの数 = `frame + harmless + entry + unknown`。違えば終了 3
- 行の出口: その行の `entry` ごとに 1 行、unknown の区切りごとに 1 行。**両方とも 0 なら `unknown:no-entry` の 1 行**（型 A2 の閉じ方: 枠は別の出口なので、この数に混ざらない）

### 7.3 env の値の分け方（cron の file の env の行と、区切りの先頭のその場の env）

| 値の形 | 出口 |
|---|---|
| `$` を含む（描いた後に変数が残った） | unknown（`unknown:var-path`） |
| 末尾の語（`/` の後）が 7.4 で repo の script に当たる | `entry`（`src=env`。委ね先） |
| 末尾が `.sh`・`.py` で、repo に無い | unknown（`unknown:not-in-repo`） |
| 上のどれでもない（`/bin/bash`・`1`・鍵のファイルの道など） | `setting`（`env-settings.tsv` に 1 行。捨てない） |

### 7.4 道の語を repo の script に引く

| 道の語 | 結果 |
|---|---|
| `$` を含む | unknown（`unknown:var-path`） |
| 末尾の名（basename）が repo の `scripts/`・`bin/` の file に 1 つ当たる | その file |
| 2 つ以上当たる | 当たった全ての file（今の道具と同じ。行は file ごと） |
| 当たらない | unknown（`unknown:not-in-repo`） |

- web host の道（`~/metal-fy-watch/bin/external-watch.sh`）は basename で `scripts/external-watch.sh` に当たる（今の道具と同じ）

### 7.5 script から script への辿り（`fyd_notify` に届くか）

今の道具の 3〜5 章（i・iii の判定と幅優先の辿り）を Python に移す。結論は今と同じにする（目標 4）。変えるのは、当たらない書き方を印に倒す所だけ。**行は論理の行で読む**: `\` で終わる行は次の行とつないで 1 行にしてから下の表を当てる（設計者の判断。builder check の問い 2: `scripts/node-info.sh` 75 行目の `"${url}" 2>/dev/null || …` は curl の続きの行で、行頭の呼びではない。つながずに読むと印が付き、`metal-node-info` が外の一覧から unknown に移る）:

| script の中のコメントでない行の形 | 結果 |
|---|---|
| `bash`／`sh`／`source`／`.`／`exec`／`python3` ＋ 道の語（`-c` 無し） | 7.4 で引けたら辺。`$` を含み、その file の代入で script に引けなければ、その file に印 |
| `bash -c`／`sh -c` | その file に印（`inline-shell`） |
| 行頭の `"${VAR}"`・`$VAR` の呼び | 代入で script に引けたら辺。引けなければ印（今は印も付けない。2.2 の 5） |
| 行頭の `x.sh`（直の実行） | 辺 |

- 入り口から辿って `fyd_notify` に届かず、辿った中に印の file があれば、unknown（`unknown:var-path:<file>` か `unknown:inline-shell:<file>`）。印も無ければ外の一覧（`not-cron-notifiers.tsv`）
- `fyd_notify` の判定: 今と同じ（i = 関数の外の呼び、iii = lib の関数の中の呼びをその関数を呼ぶ file に移す。コメントの行は数えない。`scripts/lib/side-effects.sh` 自身は数えない）

### 7.6 登録の表と、登録の漏れの止め（目標 2）

登録の表 `tests/lib/cron-generators.tsv`（列: 道・種類・cron の名・`cron_kind`・描き方・描く時の値・`lint`・理由）。種類は 4 つ:

| 種類 | 意味 | 描くか |
|---|---|---|
| `generator` | cron の file・crontab の塊を作る（今 11 本） | 描く。描けなければ終了 4 |
| `editor` | 既にある cron の file を直す（`install-cron-audit-markers.sh`・`install-cron-env-headers.sh`・`install-anomalies-web-origin-env.sh`・`scripts/ops/b6-enable-metal-anomalies-cron.py`） | 直す先の generator の描いた物に重ねて描く（今の lint の試験の Group B の最後と同じ）か、描かない理由を書く |
| `periodic` | `/etc/cron.daily` などに script を置く（今は `vps-bootstrap.sh` の `check-validator-period` の 1 つ） | 描かない。置く名ごとに unknown の 1 行（`unknown:periodic-script`）を出す（設計者の判断。builder check の問い 5） |
| `mention` | cron を読む・照らす・名を書くだけ（`audit-cron-dir.sh`・`check-cron-file.sh`・`notify-cron-rc.sh` など） | 描かない（理由の列が必須） |

- `描き方` の列の語は 3 つだけ（設計者の判断。builder check の問い 4）。どれも本物の `/etc/cron.d`・crontab に書かない:
  - `override`: installer を、`描く時の値` の列の env と引数（`FYD_CRON_DIR=<一時の dir>`・`--dry-run` など）で動かし、一時の dir に書かれた file を読む（今の lint の試験の Group B）
  - `heredoc`: installer を動かさず、印の行（`cat > /etc/cron.d/<名> <<EOF` か `<<CRON`）から終わりの語までの本文を抜き、`描く時の値` の列の変数を入れた subshell で `cat <<EOF` として描く（今の Group A・C）。試験の作り物（review-c3・review-c3-2 の install-x・y・a・b）はこれで描く。値の列が無い変数は空になり、予定の欄が空の行は `not-a-cron-line` の unknown に倒れる（黙って消えない）
  - `fake-remote`: web host の installer のように ssh・crontab を呼ぶ物は、試験の偽物の `ssh`・`crontab`（その installer の自前の試験の前例）を PATH の先頭に置いて動かし、偽物が受け取った塊を読む。具体の差し替えは 15 章
- `描く時の値` の列: `NAME=value` を `;` でつないだ物。本物の描きの既定は 9.2 の `CRON_RENDER_*`、予定の変数は installer の既定の値
- `lint` の列（設計者の判断。builder check の問い 1）: `full`（`check-cron-file.sh` と失敗の知らせの照らし。今の 13 行）／`none`（理由の列に「規約 3・7 の形を取らない installer。直すかは別の工程」）。lint の試験は `full` の物だけを照らすので、今の PASS の数は変わらない
- 候補の file = 次の 2 つの見つけ方の和（片方だけに頼らない）: (a) コメントでない行が予定の形（7.1 の形と、`NAME="` の後の形・`${…CRON…}`/`${…SCHEDULE…}` の 1 語）で始まる file (b) `/etc/cron.`（`cron.d`・`cron.daily` など）か `crontab` の語を持つ file。今の repo で 28 本（(a) 11・(b) だけ 17）
- 候補が登録の表に無い → 終了 3（file の名を出す）。登録の表にあって repo に無い → 終了 3（古い登録）
- 描いた generator ごとに「描いた cron の行の数」=「その file の (a) の形の行の数」。違えば終了 3（条件で描かれない行・描き損じを止める。条件で行が変わる installer は、描き方の列で全ての枝を描く）

### 7.7 host だけの cron

`deploy/publication.json` で `cron_installer_in_repo` が `false` の `cron_file` の名（同じ名の重なりと、**描いた cron の名と同じ名を除く**）は、それぞれ unknown の 1 行（`unknown:host-only`）として出す。今は 9 種のうち `metal-node-info`・`metal-server-status` が `vps-bootstrap.sh` で描かれるので 7 行（設計者の判断。builder check の問い 3。`publication.json` の記述を直すかは別の工程）。今は「道具が見ない物」の注で済ませていた物を、表の行にする（見ていない物を見えるようにする。見る手は 13 章の判断 4）。

### 7.8 終了の番号

| 番号 | 意味 |
|---|---|
| 0 | 出力を書いた。全ての保存の照らしが合った（unknown の行があっても 0。unknown は表に載せて人が見る） |
| 2 | 入力が無い（repo・登録の表・描いた dir） |
| 3 | 保存の照らしが合わない・登録の漏れ・古い登録（何が合わないかを標準エラーに 1 行ずつ） |
| 4 | 登録の generator が描けない |

## 8. 守る性質と試験（確認役の確かめ方。指示書にそのまま写す）

試験 `tests/cron-notifiers/test-cron-notifiers.sh`（作り物は `tests/cron-notifiers/fixtures/`）。変異は `tests/cron-notifiers/mutants-cron-notifiers.sh`（道具の写しに入れ、safe-run の中で流す。憲法 6 章 #23）。

| # | 守る性質 | 試験 | 壊して落とす |
|---|---|---|---|
| P1 | 描いた行が全て出口に出る（行の保存） | 作り物の cron の file（全ての行の形を 1 つずつ・知らない形の行を 1 つ） | `not-a-cron-line` を捨てる → 数が合わず 3 にならないので落ちる |
| P2 | 区切りが全て出口に出る（区切りの保存） | 作り物の行（`docker exec …` を含む） | 知らない区切りを `harmless` に倒す → unknown の行が消えて落ちる |
| P3 | 型 A: 変数の道の行が出る | `review-c3.md` の確かめ 1 の作り物（install-x・install-y）を描いて流す → 両方の行が `scripts/cycle-x.sh` に届く行として出る | 描かずに installer の文字を読む／`$` の残る道を捨てる → 落ちる |
| P4 | 型 A2: rc の知らせは入り口に数えない | `review-c3-2.md` の作り物（metal-a: script の無い行、metal-b: `bash` 無しの変数の道）→ metal-a は `unknown:no-entry`、metal-b は `scripts/x.sh` に届く行 | rc の知らせを `entry` に分ける → metal-a が消えて落ちる |
| P5 | `bash -c` は unknown | 作り物 | `-c` の行を `entry` か `harmless` に倒す → 落ちる |
| P6 | 辿りの中の代入の無い行頭の変数は印 | 作り物（届く先が `"${DRIVER}"` だけ） | 印を外す → 外の一覧に移って落ちる |
| P7 | `@daily` の予定の行が cron の行に入る | 作り物 | `@` の形を外す → `not-a-cron-line` に移って落ちる |
| P8 | 登録に無い候補・古い登録で 3 | 作り物の repo に登録の無い installer を 1 本 | 登録の照らしを外す → 0 で終わって落ちる |
| P9 | 静的な数と描いた数が違えば 3 | 条件で 1 行を描かない作り物の installer | 数の照らしを外す → 落ちる |
| P10 | コメントの行の `fyd_notify` を数えない | 今の selftest の e3 と同じ | コメントの除去を外す → 落ちる |
| P11 | 本物の repo で今と同じ結論（目標 4） | 本物の repo に流す: cron の行 15・`notify-anchor-transition.sh` が transition の行に 2 つ・flush の 2 行は外の一覧・`metal-server-status` の env の値は `setting`（描いた後は container の名で、今の `unknown` の 1 行が消える）。今の道具の出力（`64475e0` の 9.3a の表）との差は、この 1 行と 7.7 の host だけの 7 行と 7.6 の `periodic` の 1 行だけ（`metal-node-info` は外の一覧のまま） | 判定の grep を外す → 落ちる |
| P12 | 文書の表と出力が同じ | 出力と `docs/MONITORING_NOTIFY_CALLERS.md` の表を照らす | 表の 1 行を消す → 落ちる |
| P13 | lint の試験は移した後も同じ結論 | `test-cron-generators-lint.sh` の PASS の数と照らした file の名が移す前と同じ（`lint=full` の物だけを照らす。notify-route・web host は描くが lint にかけない） | 描く lib の 1 本を描かないように壊す → 両方の試験が落ちる |
| P14 | host だけの cron が行に出る（描いた名とは重ならない） | 作り物の `publication.json`（描いた名と同じ名を 1 つ含む） | 7.7 を外す／重なりの除きを外す → 落ちる |
| P15 | 続きの行（`\` で終わる）の次の行を行頭の呼びに数えない | 作り物（`curl … \` の次の行が `"${url}" …`） | つなぎを外す → 印が付いて unknown に移り落ちる |
| P16 | `periodic` の置き場が行に出る | 作り物の installer（`/etc/cron.daily/<名>` に置く） | `periodic` の行を出さない → 落ちる |

- 確認役は束の最後に 1 回（段 2・盲検・新しく）。確認役に渡す確かめ方は上の表と、型 A・A2 の 2 つの作り物（確認役が自分で書いた物）

## 9. コーディングの設計の 7 つの節

### 9.1 フレームワーク・既存の部品

| 物 | 使う／使わない | 理由 |
|---|---|---|
| Python 標準の `shlex`（`punctuation_chars=True`） | 使う | 引用符・`{ }`・`;`・`&&`・`|` の区切りを正規の式で書き続けた結果が 2 回の落ちである。標準の字句の区切りで、依存は増えない（CI の ubuntu と Mac に `python3` は既にある。`tests/ops/test_b6_enable_cron.py` が前例） |
| `bashlex`（外のライブラリ） | 使わない | 入っていない。pip の依存を CI に足すほどの要は無い（cron の行の命令は `shlex` の区切りで足りる） |
| `shfmt --to-json` | 使わない | 入っていない。Go の道具を CI に足す |
| `tests/cron-generators-lint/` の描く手 | 使う（`tests/lib/cron-render.sh` に移して共有） | installer を試験の形で動かす手は既に確かめられている。同じ手を 2 か所に書かない |
| `tests/lib/assert.sh` | 使う | 試験の合否の出し方（既にある） |
| 今の道具 `list-cron-notifiers.sh` | 判定（i・iii・辿り）の中身だけ写し、file は消す（repo の外。13 章） | 後方互換を残さない |
| `check-table.sh`（repo の外） | 消す | 照らしは試験の中に入る |

### 9.2 定義の表

| 名前 | 値 | 置き場 |
|---|---|---|
| `REGISTRY_REL` | `tests/lib/cron-generators.tsv` | `list_cron_notifiers.py` の定数（試験は引数で渡す） |
| `CRON_RC_BASENAME` | `notify-cron-rc.sh` | `list_cron_notifiers.py` の定数 |
| `SIDE_EFFECTS_REL` | `scripts/lib/side-effects.sh` | 同 |
| `LIB_DIR_REL` | `scripts/lib` | 同 |
| `SCRIPT_DIRS` | `("scripts", "bin")` | 同 |
| `STEPS_JSON_REL` | `docs/cycle-transition-steps.json` | 同 |
| `PUBLICATION_JSON_REL` | `deploy/publication.json` | 同 |
| `TRANSITION_NAME_RE` | `cycle|anchor|transition|renewal` | 同 |
| `WEB_HOST_INSTALLER_RE` | `web-host` | 同 |
| `CRON_SPECIAL_SCHEDULES` | 7.1 の `@` の 8 語 | 同 |
| `RUN_WORDS`・`PYTHON_WORDS` | 7.2 の実行の語 | 同 |
| `EXIT_OK`・`EXIT_INPUT_MISSING`・`EXIT_NOT_CONSERVED`・`EXIT_RENDER_FAILED` | 0・2・3・4 | 同 |
| 出力の名 `cron-notifiers.tsv`・`not-cron-notifiers.tsv`・`env-settings.tsv`・`counts.txt` | 左の名 | 同 |
| 描く時の仮の値 `CRON_RENDER_REPO`・`CRON_RENDER_USER` | `/home/cronuser/metal.freedom-yield.com`・`cronuser`（今の lint の試験の値） | `tests/lib/cron-render.sh` の頭 |
| 文書の表の囲み | `<!-- cron-notifiers:begin -->`・`<!-- cron-notifiers:end -->` | `docs/MONITORING_NOTIFY_CALLERS.md`（試験の定数に同じ語を 1 か所） |

### 9.3 入口／処理／保存

| 部品 | 役 |
|---|---|
| `tests/cron-notifiers/test-cron-notifiers.sh` | 入口（描く → 道具 → 表と照らす） |
| `tests/lib/cron-render.sh` | 処理（描く）。保存は引数の dir だけ |
| `tests/cron-notifiers/list_cron_notifiers.py` の `main()` | 入口（引数） |
| 同 7.1〜7.7 の関数 | 処理（分ける・引く・辿る・数を照らす） |
| 同 `write_outputs()` | 保存（tsv 4 つ） |

### 9.4 デザインパターン

無し（今 1 つ）。7.2 の分け方は「上から順に当てる表」で、関数 1 つ（`classify_segment`）の中の順の `if` に書く。種類ごとの class は作らない。

### 9.5 命名

- Python の file は snake_case（`tests/ops/test_b6_enable_cron.py` の前例）、関数は動詞から（`classify_cron_file_line`・`split_command_segments`・`classify_segment`・`resolve_script_path`・`find_generator_candidates`・`check_line_conservation`）
- 出口の名は表の語のまま（`frame`・`harmless`・`entry`・`setting`・`unknown:<理由>`）。理由の語は 7 章の表の語だけ
- 行の鍵 `line_key` = `<cron の名>:<描いた file の行の番号>`（tsv の 1 列目に足す）

### 9.6 横断の部品

- 描く手: `tests/lib/cron-render.sh` の `cron_render_all <out-dir>`（lint の試験と新しい試験の 2 か所で使う。描き方を 2 か所に書かない）
- 合否の出し方: `tests/lib/assert.sh`（既にある）
- 道の引き当て（7.4）は Python の中の 1 関数 `resolve_script_path`。cron の行・env の値・辿りの 3 か所がこれだけを使う

### 9.7 部品の大きさとつなぎ目

| 部品 | 1 つの仕事 | つなぎ目 |
|---|---|---|
| `cron_render_all` | 登録の表の generator・editor を描いて、`<out>/<cron の名>.cron` と `<out>/rendered.tsv`（generator の道・cron の名・cron の種類・描いた file）を書く | 引数 = 出す dir。終了 0／4 |
| `find_generator_candidates` | 7.6 の 2 つの見つけ方の和を返す | repo の道 → file の集合 |
| `check_registry_coverage` | 候補と登録の差を返す | 集合 2 つ → 合わない物の一覧 |
| `classify_cron_file_line` | 7.1 の 1 行を分ける | 1 行 → 出口の名と中身 |
| `split_command_segments` | 7.2 の区切りに分ける（向け先を外す） | 命令の文字 → 区切りの一覧（`shlex` の例外は上へ） |
| `classify_segment` | 7.2 の表で 1 区切りを分ける | 区切り → 出口の名と道の語 |
| `resolve_script_path` | 7.4 | 道の語 → file の一覧か unknown の理由 |
| `build_call_graph` | 7.5 の辺と印 | repo → 辺の一覧・印の file |
| `find_notifier_hits` | i・iii | repo → file と届き方 |
| `walk_entry` | 1 つの入り口から幅優先で辿る | 入り口・辺・hits → 行 |
| `check_line_conservation`・`check_segment_conservation`・`check_rendered_count` | 7.1・7.2・7.6 の数の照らし（1 つずつ） | 数 → 合わない物の一覧 |
| `write_outputs` | tsv 4 つを書く | 行 → file |

- 関数は 40 行を目安。今の道具（awk 339 行）と `check-table.sh` は消す（repo の外。後方互換を残さない）
- 出力の列（`cron-notifiers.tsv`）: `line_key`・cron の名・installer・入り口・`fyd_notify` を呼ぶ script・届き方・関わり・走る機械（今の 7 列の前に `line_key` を足す）

## 10. 文書の表（一覧の正本）

- 正本: `docs/MONITORING_NOTIFY_CALLERS.md` に新しい節「Cron entries that reach `fyd_notify`」を置き、囲み（9.2）の中に `transition`・`unknown` の行と `all-crons` の 1 行を表にする。`daily` は数だけ。文書の言葉は今の文書と同じ英語
- 試験 P12 が、出力の行と表の行を照らす（cron の雛形が変わって表が古いと CI が落ちる）
- 転換ごとの設計書（例 9.3a）には表を写さず、この節を指す（同じ一覧を 2 か所に書かない。憲法 §5.4）

## 11. 憲法 6 章 #20 の 5 つの節

無し（外に働きかける口を作らない。repo を読み、一時の dir に書くだけの試験の部品で、鍵・外部のサーバ・お金・外部への送信に触れない）。

## 12. 実装の時の監査の段

| 部品 | 段 | 理由 |
|---|---|---|
| `list_cron_notifiers.py`（7 章の判定と保存の照らし） | 2 | 判定の部品（§5.3）。DB には書かないが、門として CI を止める。7 章の表の試験と 8 章の変異・確認役は束の最後に 1 回（盲検・新しく） |
| `tests/lib/cron-render.sh`・lint の試験の移し | 2 | 移した後に同じ結論か（P13） |
| `docs/MONITORING_NOTIFY_CALLERS.md` の節 | 1 | 説明の表（中身は P12 で機械が照らす） |

- 段 3 には当たらない（マークル・コントラクト・鍵・XPR Agents に触れない）
- 担当の点数（§2.4 の見込み）: 設計の変更 0（この設計書どおり）・複数の部品 +2・前の担当がこの工程で失敗 +2 → 4（sonnet high）。総監督が配る時に決める

## 13. 経営者に聞く判断（設計者は決めない）

1. **置き場: repo に入れて CI で毎回照らす（推奨）か、今のまま repo の外で転換の前に手で流すか**。推奨の理由: cron の雛形は転換のたびに増減し、手で流す道具は 2 回とも確認役が見つけるまで漏れに気づけなかった。CI に入れると、雛形を足した束がその場で止まる。事業への影響: 転換の日の知らせの漏れ（validator の報酬の転換で気づけない）を前もって止める。費用は CI の試験 1 本（数秒〜十数秒の見込み）
2. **一覧の正本: `docs/MONITORING_NOTIFY_CALLERS.md` の新しい節（推奨）か、転換ごとの設計書に写すか**
3. **時期: 12/7 の転換の後に実装（推奨）か、前か**。前にしても凍結の範囲には触れないが、転換の直前に CI の試験を足すと、赤の時に転換の判断が重くなる。12/7 の T2 は今の道具と台本で済んでいる
4. **host の実物の cron を読む手（案 C）を、転換の前の確かめに足すか**（W7 の 1 手。読むだけ）。repo に雛形の無い cron（`metal-renewal-ics`・`metal-cycle-history` など、名前に転換の語を持つ物を含む）は、この設計では unknown の行として「見ていない」と出るだけで、届くかは分からない

## 14. 設計者の判断（読む時に確かめてほしい所）

1. 型の閉じ方は「通り道ごとの直し」でなく「行と区切りの保存の数の照らし」（7 章）。知らない物は全て unknown が既定で、数が合わなければ道具が失敗する
2. 変数の道は推測で引かず、installer を試験の形で動かして描いた後の文字を読む（型 A は起きない形にする）
3. rc の知らせ・目印の `echo`・`rc=$?` は「枠」という別の出口にし、入り口の数に入れない（型 A2 は起きない形にする）
4. lint の試験の登録の漏れ（3 行）は、同じ登録の表と「候補 ⊆ 登録」の照らしで閉じる（同じ型が別の所にあった物）
5. 区切りは標準の `shlex` に任せ、新しい依存は足さない
6. 本物の repo での差は、今の `unknown` の 1 行（`metal-server-status` の env の値）が `setting` に変わることと、host だけの cron の 7 行・`periodic` の 1 行が足されることだけを見込む（P11）。それ以外の差が出たら実装の担当は止まって監督を呼ぶ
7. builder check の答え（全て設計者の判断）: web host の 2 行と flush の 1 行は描いて数えるが lint にはかけない（`lint` の列。installer を規約の形にするのは scripts/ の直しで別の工程）／辿りは論理の行で読む（`\` の続きをつなぐ）／host だけの行は描いた名と重なる名を除く（7 行）／描き方の語は `override`・`heredoc`・`fake-remote` の 3 つ／`/etc/cron.daily` は `periodic` として unknown の行に出す

## 15. 実装に任せる所

- `cron_render_all` で、`install-notify-route.sh` と `install-web-host-external-watch.sh` を描く具体の差し替え（両方に自前の試験があり、`FYD_CRON_DIR`・`--dry-run`・試験の偽物の crontab の前例がある）。描けない時は止めて監督を呼ぶ（描き方を推測で作らない）
- 7.2 の向け先の語の外し方の細部（`2>&1`・`>>` の後の 1 語）。外せない形は unknown に倒す
- 試験の作り物の file の構成
