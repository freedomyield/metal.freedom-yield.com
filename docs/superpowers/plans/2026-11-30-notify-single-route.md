# Metal の知らせを 1 つの関数・notify の put だけに通す Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Metal の全ての知らせを `fyd_notify <優先度> <題名> <内容>` の 1 つの関数・1 つの呼び方にし、ops の put だけで送り、204 で終わらない物は host の中に溜めて送り直す。直の ntfy・topic・写しの包み・委ね先の env を全て消す。

**Architecture:** `scripts/lib/side-effects.sh` の `fyd_notify` が唯一の入口。同じ process の中で `scripts/lib/notify-send.sh` の `notify_send` を呼び、`notify-text.sh`（文を組む）・`notify-put.sh`（札と URL を読み put を 1 回）・`notify-spool.sh`（溜め・送り直し）・`notify-config.sh`（定義の表だけ）を使う。cron の `scripts/notify-flush.sh` が 15 分ごとに溜めを送り直す。

**Tech Stack:** bash（macOS の bash 3.2 でも試験が通ること）・curl・jq・logger・mktemp・mv。新しい依存は足さない。

**Spec:** `docs/superpowers/specs/2026-11-30-notify-single-route-design.md`（commit `7160c33`。経営者が承認済み。正本）。この計画は spec の 5〜8・11 章を task に割った物で、値と語は spec から写す。食い違えば spec が勝つ。

## Global Constraints

- 呼び口は `fyd_notify <優先度> <題名> <内容>` だけ。引数ちょうど 3 つ・旗なし。3 つでなければ（live でも dry でも）終了 64 と記録 1 行
- 終了の番号は 0（put 204・溜めた・live でない）・2（溜められない）・64（引数が 3 つでない）だけ
- `fyd_notify` は同じ shell の変数 `FYD_NOTIFY_SENT_COUNT`（204 か溜めた数）・`FYD_NOTIFY_LOST_COUNT`（2 か 64 の数）に 1 を足す
- live の判定は `fyd_is_live`（`FY_LIVE` がちょうど `1`）の 1 つだけ。dry の時は `DRY: would notify …` の 1 行（`fyd_dry_note`）で 0
- 値は spec 6.2 の定義の表の名と値をそのまま `scripts/lib/notify-config.sh` に置き、他のファイルは名だけを使う（パスの文字列をコードに直に書かない）
- 残す env は `FYD_NOTIFY_CONF_DIR`・`FYD_NOTIFY_SPOOL_DIR` の 2 つだけ（置き場の上書き）。委ね先の env（`FYD_NOTIFY`・`ANCHOR_NOTIFY`・`WATCH_NOTIFY`・`NOTIFY`）・`NTFY_TOPIC_FILE`・`NTFY_TAGS`・`NOTIFY_STRICT_EXIT`・`NOTIFY_UPTIME_SUFFIX`・`WATCH_LIVE`・`NOTIFY_RETRY_SLEEP`・`WATCH_NOTIFY_RETRY_SLEEP` は読む所も書く所も残さない
- 記録の 1 行は `metal-notify: <動き> <語>`（動き = `put`・`spooled`・`flushed`・`dropped`・`lost`）を stderr と `logger -t metal-notify` に同じ行。本文・題名・札・URL を入れない（14 日超で捨てた物だけ題名を入れる）
- 札は argv・env・記録・溜めのファイルに出さない（`curl -K <(…)` で渡す今の形）
- 後方互換を残さない。消す物は spec 8 章の表のとおり消す（互換の層・旧の名の別名を作らない）
- 公開の repo: topic・札・ops の名と URL・host の名と IP・host のアカウント名と群の名を、コード・試験・コミットの文に書かない。試験の URL は `https://ops.example.invalid/notify-relay/put` を使う
- 変異の試し（壊して落とす）は `~/htdocs/00_INFRA_TOOLS/safe-run/bin/safe-run --write <worktree の絶対の道> -- bash <変異の台本>` で包む（憲法 6 章 #23）。変異の台本の名は `mutants-*.sh`（`test-*.sh` にしない。全体の試験に拾わせない）

## Review Focus

1. **同じ shell の数の変数が `$( … )` の中で失われる** — 呼ぶ側が `fyd_notify` を `$(…)` や pipe の中で呼ぶと `FYD_NOTIFY_SENT_COUNT`・`LOST_COUNT` が親に戻らず、check-anomalies の `rc_priority_set 6`・external-watch の exit 6 が黙る。Task 3a の試験で「溜めの dir 無しで 2 → 呼ぶ側の終わりの番号が 6」を pin する
2. **macOS の bash 3.2 と `set -u`** — 空の配列・`${var,,}`・`mapfile`・`declare -A` が試験の Mac で落ちる。Task 1・2 は `/bin/bash`（3.2）でも試験を流す
3. **溜めの dir がリンク・dir でない・書けない** — `lost no_spool_dir`・終了 2。Task 2 の試験で symlink・通常のファイル・書けない dir の 3 通りを pin する
4. **同時に 2 つの flush が走る**（cron と 204 直後）— 鍵の dir が二重送りを防ぐ。Task 2 の試験で「新しい鍵があれば何もせず 0・put 0 回」を pin する
5. **本文が空・改行だけ・2000 字ちょうど** — 空の本文は題名にする（今の決まり）、2000 字ちょうどは切らない、2001 字は切って印。Task 1 の試験で 3 つを pin する

---

## 共通の試験の部品（Task 1 が作り、Task 2〜4 が使う）

`tests/lib/notify-fakes.sh`（source する物。実行しない）:

| 関数・変数 | 形 |
|---|---|
| `notify_fake_setup <親の dir>` | 一時の dir を作り、`FYD_NOTIFY_CONF_DIR`（札と URL の 2 つのファイル・dir 750・ファイル 640）と `FYD_NOTIFY_SPOOL_DIR`（空・700）を export。`NOTIFY_FAKE_PATH`（偽の `curl`・`logger`・`stat` の dir を先頭に持つ PATH の値）・`NOTIFY_FAKE_REC`（記録の dir）を set。偽の `stat` は `FYD_NOTIFY_CONF_DIR` の下の `%u %g` の問いに uid 0 を返す（試験の user は chown できないため。旧 `tests/notify-relay/lib-fakes.sh` の型を移す） |
| 偽の `curl` | stdin の本文を `$NOTIFY_FAKE_REC/puts.jsonl` に 1 行で足す。argv を `argv.log`・`-K` の中身を `config.log`・env を `env.log` に足す。答えの番号は `$NOTIFY_FAKE_REC/codes` の先頭の 1 行を取り出して使い（1 回ごとに 1 行消費）、無ければ `NOTIFY_FAKE_CODE`（既定 204）。終了の番号は `NOTIFY_FAKE_CURL_RC`（既定 0） |
| 偽の `logger` | 引数を `$NOTIFY_FAKE_REC/logger.log` に 1 行で足す |
| `notify_fake_queue_codes <番号>...` | `codes` に番号を順に足す |
| `notify_fake_put_count` | `puts.jsonl` の行の数を出す |
| `notify_fake_put_field <n> <鍵>` | n 番目（1 から）の put の `project`・`title`・`body` の値を出す |
| `notify_fake_spool_count` | 溜めの dir の直下の `^[0-9]{10}-[0-9a-f]{16}\.json$` の数を出す |
| `notify_fake_cleanup` | 一時の dir を消す |

呼ぶ側の試験は `PATH="$NOTIFY_FAKE_PATH:$PATH" FY_LIVE=1 bash <script>` の形で流し、届いた知らせを `notify_fake_put_*` で見る。委ね先の env の stub は作らない。

---

### Task 1: 定義の表・文の組み立て・put の 1 回（`notify-config.sh`・`notify-text.sh`・`notify-put.sh`）と試験の部品

**Files:**
- Create: `scripts/lib/notify-config.sh`・`scripts/lib/notify-put.sh`・`tests/lib/notify-fakes.sh`・`tests/notify-lib/test-notify-config.sh`・`tests/notify-lib/test-notify-text.sh`・`tests/notify-lib/test-notify-put.sh`・`tests/notify-lib/mutants-notify-lib.sh`
- Modify（作り直す）: `scripts/lib/notify-text.sh`
- 触らない: `scripts/notify.sh`・`scripts/notify-relay-put.sh`・`tests/notify-relay/`（Task 4a が消す。この task の間は旧のまま動いてよい。ただし `notify-text.sh` を作り直すので `tests/notify-relay/test-notify-text.sh` などが落ちるのは許す。報告に名を書く）

**Interfaces:**
- Produces:
  - `notify-config.sh`: spec 6.2 の全ての名（関数を持たない。`readonly` にしない）。`FYD_NOTIFY_SPOOL_DIR_MODE`・`FYD_NOTIFY_SPOOL_FILE_UMASK` は host ごとに 2 値なので、`FYD_NOTIFY_SPOOL_DIR_MODE_VALIDATOR_HOST=2770`・`FYD_NOTIFY_SPOOL_DIR_MODE_WEB_HOST=700`・`FYD_NOTIFY_SPOOL_FILE_UMASK_VALIDATOR_HOST=007`・`FYD_NOTIFY_SPOOL_FILE_UMASK_WEB_HOST=077` の 4 つの名にする（監督の裁定）。足す名: `FYD_NOTIFY_VALIDATOR_JSON_REL=public/api/validator.json`（脚の元）
  - `notify-text.sh`（config を source する）:
    - `notify_text_normalize_priority <p>` → 5 語のどれか、他は `default`（stdout）
    - `notify_text_priority_word <p>` → `緊急`・`高`・`通常`・`低`・`最低`
    - `notify_text_build_title <p> <title>` → `【語】title`（空・空白だけの題名は `FYD_NOTIFY_TITLE_DEFAULT`）
    - `notify_text_build_body <title> <body>` → 空・空白だけの本文は題名（題名も空なら `FYD_NOTIFY_TITLE_DEFAULT`）。他はそのまま
    - `notify_text_uptime_footer <repo_root>` → `[Uptime] N%` か空（`.uptime.network`。suffix は無い）
    - `notify_text_format_jst <epoch>` → `YYYY-MM-DD HH:MM`（`FYD_NOTIFY_DISPLAY_TZ`。GNU date と BSD date の両方）
    - `notify_text_backlog_note <件数> <最も古い epoch> <捨てた数>` → spec 5.3 の 2 つの添え書きの行（件数 0 かつ捨てた数 0 なら空）
    - `notify_text_late_line <queued epoch> <repeat_count> <last epoch> <maybe_delivered true|false>` → spec 5.3 の「（遅れ: 元は …）」の 1 行
    - `notify_text_compose <p> <title> <body> <前に足す行> <後に足す行> <repo_root>` → 変数 `NOTIFY_TEXT_TITLE`・`NOTIFY_TEXT_BODY` を set（`printf -v`。末尾の改行を失わないため）。本文 = [前の行\n]本文[\n後の行][\n\n脚]。その後 `notify_text_fit_limits` を呼ぶ。0 か 1（`too_long`）
    - `notify_text_fit_limits` → `【FYD_NOTIFY_PROJECT】TITLE\nBODY` が 2000 字以下かつ JSON（`{project,title,body}`）が 8192 バイト以下になるまで、元の本文の後ろだけを縮め `…（長すぎるため切りました・元は N 字）` を付ける（前の行・後の行・脚は切らない）。決まった回数（上限 16 回）で入らなければ 1
  - `notify-put.sh`（config と text を source する）:
    - `notify_put_load_conf` → 変数 `NOTIFY_PUT_TOKEN`・`NOTIFY_PUT_URL` を set して 0。だめなら語 1 つを stdout に出して 1。語: `no_token`・`no_url`・`bad_token`・`bad_url`・`bad_conf_perms`。dir は `${FYD_NOTIFY_CONF_DIR:-$FYD_NOTIFY_CONF_DIR_DEFAULT}`。権限の照合は spec 6.2 の「実行の時の権限の照合」（dir もファイルも持ち主 0・他人の読み書き無し・群の書き無し・ファイルの群 = dir の群）。dir が無い・読めない → `no_token`
    - `notify_put_build_json <title> <body>` → `{project,title,body}` の 1 行の JSON（jq。往復で同じであることを照らす）を stdout。だめなら 1
    - `notify_put_send_once <json>` → 語 1 つを stdout。0 は 204 の時だけ。語: spec 7 章（`http_<3 桁>`・`curl_<番号>`・`no_curl`・`no_jq`・conf の語）。conf を読むのはこの関数の中（呼ぶたびに読む）
    - `notify_put_is_ambiguous <語>` → 0 = 「置かれたか分からない」（`http_` のうち 400・401・404・405・413・503・507 以外・`curl_28`・`curl_52`・`curl_56`・spec 7 章の表に無い `curl_` の番号）。`curl_6`・`curl_7`・`curl_35`・`curl_60`・`no_curl`・conf の語・`no_jq`・`bad_text`・`too_long` は 1
    - `notify_put_is_item_specific <語>` → 0 = その 1 件の中身に依る型（`http_400`・`http_413`）

- [ ] **Step 1: 試験の部品 `tests/lib/notify-fakes.sh` を上の表の形で書く**（旧 `tests/notify-relay/lib-fakes.sh` の偽の curl・logger・stat を移す。topic のファイルは作らない）
- [ ] **Step 2: 落ちる試験を書く** — `test-notify-config.sh`（spec 6.2 の全ての名と値が一致・関数が 0 個）、`test-notify-text.sh`（題名の【語】5 つと未知の語 → 通常・空の本文 → 題名・脚の有無・`format_jst` の 1 例（epoch 0 → `1970-01-01 09:00`）・添え書きの 2 行の正確な文・遅れの行の 4 通り（repeat 1/2 × maybe true/false）・2000 字ちょうどは切らない・2001 字は切って印・前後の行は切られない・8192 バイトの照合（3 バイトの字で 2000 字以下でもバイトで切る））、`test-notify-put.sh`（204 → 0・語なし ／ 400・401・404・405・413・500・503・507 → `http_…`・1 ／ curl の rc 6・28 → `curl_6`・`curl_28` ／ curl 無し → `no_curl` ／ 札が無い・空・形違い・URL が無い・形違い（`http://`・道違い）／ 権限 644・群の書き・群の違い → `bad_conf_perms` ／ 札が argv・env・記録（stderr と logger）に出ない（偽の curl の argv.log・env.log を grep）／ put の本文の鍵がちょうど 3 つ・`project` が `Metal` ／ `is_ambiguous`・`is_item_specific` の表）
- [ ] **Step 3: 流して落ちるのを見る** — `bash tests/notify-lib/test-notify-text.sh` 等。期待: 関数が無いので FAIL
- [ ] **Step 4: 3 つの lib を書く**（旧 `notify-relay-put.sh` の `relay_put_read_value`・`relay_put_perms_ok`・`relay_put_write_config`・`relay_put_send` の作りを関数ごと移し、名を spec 6.5 に替える。`RELAY_URL_PATTERN_BENCH`・topic の関数は持ち込まない）
- [ ] **Step 5: 流して通るのを見る** — 3 本とも PASS。`/bin/bash`（3.2）でも流す
- [ ] **Step 6: 壊して落とす** — `mutants-notify-lib.sh` を safe-run で包んで流す。最低限: (a) 権限の照合を外す → 権限の試験が落ちる (b) `-K` をやめ `-H "Authorization: Bearer $t"` にする → 札が argv に出る試験が落ちる (c) 切り詰めを外す → 2001 字の試験が落ちる (d) 204 以外を 0 にする → 番号の試験が落ちる (e) `curl_28` を曖昧でないにする → `is_ambiguous` の試験が落ちる
- [ ] **Step 7: Commit** — `git add` は名を挙げて。文 `feat(notify): config, text and one-put libs for the single notify route`

### Task 2: 溜め・送り直し・唯一の呼び口（`notify-spool.sh`・`notify-send.sh`・`fyd_notify`・`notify-flush.sh`・`notify-report.sh`）

**Files:**
- Create: `scripts/lib/notify-spool.sh`・`scripts/lib/notify-send.sh`・`scripts/notify-flush.sh`・`scripts/notify-report.sh`・`tests/notify-send/test-notify-spool.sh`・`tests/notify-send/test-notify-send.sh`・`tests/notify-send/test-notify-flush.sh`・`tests/notify-send/test-notify-report.sh`・`tests/notify-send/mutants-notify-send.sh`
- Modify: `scripts/lib/side-effects.sh`（`fyd_notify` を作り直す。`fyd__resolve_env` は他に使う所が無ければ消す）・`tests/side-effects/test-side-effects.sh`（`fyd_notify` の部分だけ新しい形に）
- 消す: `scripts/notify-relay-count.sh`（`notify-report.sh` に置き換える。その試験 `tests/notify-relay/test-notify-relay-count.sh` も消す）

**Interfaces:**
- Consumes: Task 1 の全ての関数と `tests/lib/notify-fakes.sh`
- Produces:
  - `notify-spool.sh`:
    - `notify_spool_dir` → `${FYD_NOTIFY_SPOOL_DIR:-$FYD_NOTIFY_SPOOL_DIR_DEFAULT}`
    - `notify_spool_is_usable` → 0 = dir があり、リンクでなく、書ける
    - `notify_spool_store <priority> <title> <body> <語>` → 0 置いた ／ 1 置けない（dir がだめ・500 件・jq 無し）。spec 5.3 のとおり（束ねの鍵・`mktemp` → `mv`・`repeat_count`・`attempts`・`maybe_delivered` は `notify_put_is_ambiguous` で）。umask は溜めの dir に setgid があれば `FYD_NOTIFY_SPOOL_FILE_UMASK_VALIDATOR_HOST`、無ければ `…_WEB_HOST`（監督の裁定: env を足さず dir の形で決める）。500 件の時は `dropped_count` を 1 上げて 1
    - `notify_spool_count` → 件数（spec 5.5 の 5 の数え方）
    - `notify_spool_oldest_epoch` → 最も古い `queued_at_utc` の epoch（0 件なら空）
    - `notify_spool_dropped_count`・`notify_spool_reset_dropped`
    - `notify_spool_take_lock`・`notify_spool_release_lock`（`mkdir`。600 秒より古い鍵は消して取り直す）
    - `notify_spool_drop_expired` → 14 日より古い物を消し、`dropped_count` を上げ、`metal-notify: dropped expired <題名>` の行
    - `notify_spool_flush <最大件数> <送る関数の名>` → 送った数を stdout。鍵が取れなければ 0 を出して 0。古い順に、`<送る関数> <ファイルの道>` を呼び、0 なら消す。1 件の中身に依る型（`notify_put_is_item_specific`）は `rejected/` へ移して次へ、JSON・schema が壊れた物は `corrupt/` へ移して次へ、他の失敗は `attempts`・`last_failure`・`maybe_delivered` を書き直して止まる。送る関数は stdout の最後の行に語を出す約束
  - `notify-send.sh`（config・text・put・spool を source する）:
    - `notify_send <priority> <title> <body>` → 0 / 2。spec 5.2 の「組む → 数える → 送る → 溜める → 送り直す」。未知の優先度は `default` にして記録 1 行。204 で送れたら `dropped_count` を 0 にし、`notify_spool_flush "$FYD_NOTIFY_INLINE_FLUSH_MAX" notify_send_spooled_file`
    - `notify_send_spooled_file <ファイルの道>` → 溜めの 1 件を遅れの行付きで組んで put を 1 回。語を stdout の最後の行に。0 は 204 だけ
  - `side-effects.sh`:
    - `fyd_notify <priority> <title> <body>` → spec 6.7 のつなぎ目 1。lib の source は side-effects.sh を読む時に 1 回（`${FYD_SIDE_EFFECTS_LIB_DIR}/notify-send.sh`）。読めなかった時は、live の `fyd_notify` が `metal-notify: lost no_lib` の 1 行で 2（監督の裁定: spec に無い型を安全な側（数える・状態を進めない）に倒す）
  - `scripts/notify-flush.sh` → `side-effects.sh` を読み、live でなければ `DRY: would flush …` で 0。live なら `notify_spool_drop_expired` の後 `notify_spool_flush "$FYD_NOTIFY_CRON_FLUSH_MAX" notify_send_spooled_file`。終了 0（引数があれば 64）
  - `scripts/notify-report.sh` → 読むだけ。spec 5.4 の項目（溜めの件数・最も古い時刻（JST）・`last_failure` の語ごとの数・`dropped_count`・`rejected/`・`corrupt/` の数・journal の `metal-notify` の行の数を動きごと。journalctl が無ければ「journal: 無し」）を出す。何も書かない・送らない

- [ ] **Step 1: 落ちる試験を書く**（spec 11 章の 2〜7・11〜13 と 64）:
  - `test-notify-spool.sh`: 置く 1 件の JSON の鍵と型が spec 5.3 の表のとおり ／ 同じ物（脚の違いだけ）を 3 回で 1 件・`repeat_count` 3（性質 5）／ 500 件で置かず `dropped_count` 1・終了 1 ／ dir がリンク・通常のファイル・書けない（性質 3）／ 鍵: 新しい鍵があれば flush は put 0 回で 0、601 秒前の鍵は取り直す（性質 12。時刻は `touch -t` で）／ 14 日 + 1 秒の物は送らず消え `dropped_count` が上がり記録に題名（性質 11）
  - `test-notify-send.sh`: 204 → 溜め 0・終了 0（性質 2）／ spec 7 章の 204 以外の全ての型（400・401・404・405・413・500・503・507・curl 6・28・52・no_curl・札無し・URL 無し・権限違い）で 1 件溜まり終了 0（性質 2）／ 溜めの dir 無し → 終了 2・記録 `lost no_spool_dir`（性質 3）／ 2 件溜めて 1 通 204 → その本文に添え書きの行（件数 2・最も古い時刻）、続けて 2 件送り直し（性質 7）／ `dropped_count` 1 で 204 → 添え書き「捨てた 1 件」・送った後 0 ／ 曖昧な失敗（curl 28・52・http 500）の送り直しに「・重複の恐れ」（性質 6）／ `FY_LIVE` 無し → put 0 回・溜め 0・`DRY: would notify` の 1 行・終了 0（性質 13）／ 引数 2 つ・4 つ → 64（live でも dry でも）／ `FYD_NOTIFY_SENT_COUNT`・`LOST_COUNT` の増え方 ／ 記録の行に本文・題名・札・URL が出ない
  - `test-notify-flush.sh`: 3 件溜めて 2 件目で 503 → 1 件送り 2 件残る ／ 2 件目で 400 → 2 件目は `rejected/`・3 件目まで進む ／ 壊れた JSON → `corrupt/`（性質 4）／ 送り直しの本文の頭が `（遅れ: 元は …）` ／ cron の 50 件の上限 ／ live でない → 何もしない
  - `test-notify-report.sh`: 項目が全て出る・何も書かない（実行の前後で溜めの dir の中身の sha が同じ）
- [ ] **Step 2: 流して落ちるのを見る**
- [ ] **Step 3: 2 つの lib・`fyd_notify`・2 つの入口を書く**
- [ ] **Step 4: 流して通るのを見る**（`/bin/bash` でも）。`tests/side-effects/test-side-effects.sh` も通す
- [ ] **Step 5: 壊して落とす** — `mutants-notify-send.sh` を safe-run で: 「503 なら捨てる」・2 を 0 にする・失敗でも消す・503 で止まらない・400 で止まる・束ねの鍵に脚を入れる・重複の印を外す・添え書きを外す・日数の照合を外す・鍵を見ない・dry でも溜める、の 11 通りが全て落ちる
- [ ] **Step 6: Commit** — `feat(notify): spool, flush and the single fyd_notify entry`

### Task 3a: 状態を進める呼ぶ側（check-anomalies・check-watch-validators・notify-anchor-transition・external-watch）

**Files:**
- Modify: `scripts/check-anomalies.sh`・`scripts/check-watch-validators.sh`・`scripts/notify-anchor-transition.sh`・`scripts/external-watch.sh`
- Modify（試験）: `tests/anomalies/`・`tests/watch-validators/`（`test-install-watch-cron.sh` を除く）・`tests/notify-anchor-transition/`・`tests/external-watch/`・`tests/side-effects-callers/test-monitoring-side-effects.sh`
- Create: `tests/notify-callers/test-state-only-after-notify.sh`・`tests/notify-callers/mutants-state-only-after-notify.sh`

**Interfaces:**
- Consumes: `fyd_notify`（Task 2）・`FYD_NOTIFY_SENT_COUNT`・`FYD_NOTIFY_LOST_COUNT`・`tests/lib/notify-fakes.sh`

直し方（spec 5.2 の「呼ぶ側の直し方」の表をそのまま）:
- `notify_or_keep "$p" "$t" "$b" && <状態を書く>` → `if fyd_notify "$p" "$t" "$b"; then <状態を書く>; fi`。`notify_or_keep`・`attempt_notify`・`retryable_notify_rc` の定義と 5 秒のやり直しを消す
- check-anomalies の `--strict`・`--tags=`・`NTFY_TAGS` を消す。「落ちたら `rc_priority_set 6`」は、終わりに 1 回 `[ "$FYD_NOTIFY_LOST_COUNT" -gt 0 ] && rc_priority_set 6` の形（今の番号の意味を保つ）
- notify-anchor-transition: `fyd_notify high "$TITLE" "$MSG" || exit 5`
- external-watch: `side-effects.sh` を `"$SELF_DIR/lib/side-effects.sh"` から読み、`fyd_notify` を直に呼ぶ。`notify.sh` の直の実行・`NOTIFY`・`WATCH_NOTIFY`・`NTFY_TOPIC_FILE`・設定の鍵の topic・`WATCH_LIVE`・`PUSH_FAILED` を消す。`PUSHES` は `FYD_NOTIFY_SENT_COUNT`、exit 6 は `FYD_NOTIFY_LOST_COUNT > 0`。頭の説明の env の一覧を直す
- 呼ぶ側の試験の stub（`NOTIFY=…`・`FYD_NOTIFY=…`・`WATCH_NOTIFY=…`・flaky の stub・`NOTIFY_RETRY_SLEEP`）は全て `notify-fakes.sh` に替える。flaky の stub の試験（2・4・5 で 1 回やり直す）は、やり直しが消えたので消し、「put が 503 → 溜めて 0 → 状態を進める」と「溜めの dir 無し → 2 → 状態を進めない」の 2 本に替える

- [ ] **Step 1: 落ちる試験** `test-state-only-after-notify.sh`（性質 16）: 3 つの呼ぶ側（check-anomalies・check-watch-validators・external-watch）それぞれで、(a) 204 → 状態のファイルが進む (b) 503 → 溜まって状態が進む (c) 溜めの dir 無し → 状態のファイルが前と同じ bytes・呼ぶ側の終わりの番号（check-anomalies 6・external-watch 6・check-watch-validators は今の非 0 の番号）。notify-anchor-transition は (c) で exit 5
- [ ] **Step 2: 流して落ちるのを見る**
- [ ] **Step 3: 4 つの script を直す**。呼ぶ側の試験の stub を替える
- [ ] **Step 4: 流して通るのを見る** — `tests/anomalies/`・`tests/watch-validators/`・`tests/notify-anchor-transition/`・`tests/external-watch/`・`tests/side-effects-callers/test-monitoring-side-effects.sh`・`tests/notify-callers/`
- [ ] **Step 5: 壊して落とす** — safe-run で: `if` を外して常に状態を書く（3 つの呼ぶ側それぞれ）→ (c) が落ちる ／ 終わりの `LOST_COUNT` の照合を外す → 番号の試験が落ちる
- [ ] **Step 6: Commit** — `refactor(notify): state-advancing callers call fyd_notify directly`

### Task 3b: 残りの呼ぶ側（写しの `alert` 7 つ・旗の呼び方・CI の 1 本）

**Files:**
- Modify: `scripts/append-anchor-history.sh`・`scripts/check-pulsevm-upstream.sh`・`scripts/check-host-drift.sh`・`scripts/check-identity-pins.sh`・`scripts/check-anchor-publish-health.sh`・`scripts/advance-host-checkout.sh`・`scripts/run-anchor-pipeline.sh`・`scripts/cycle-transition.sh`・`scripts/daily-status.sh`・`scripts/lib/cycle-context.sh`・`scripts/notify-evidence-health.sh`・`scripts/reward-tracker.sh`・`scripts/duplicate-functions.allow`（`alert`・`attempt_notify`・`retryable_notify_rc` の行を消す）・`.github/workflows/deploy.yml`（258 の語・270 の `FYD_NOTIFY=…` を消す）
- Modify（試験）: 上の script を流す試験（`tests/append-anchor-history/`・`tests/pulsevm-upstream/`・`tests/host-drift/`・`tests/identity-pins/`・`tests/anchor-publish-health/`・`tests/host-advance/`・`tests/anchor-pipeline/`・`tests/anchor-history/`・`tests/cycle-transition/`・`tests/daily-status/`・`tests/reward-tracker/`・`tests/side-effects-callers/test-anchor-cycle-side-effects.sh`・`tests/side-effects-callers/test-feed-side-effects.sh`・`tests/gen-evidence/`・`tests/gen-anchor-receipt/`・`tests/gen-identity-pq/`・`tests/watch-anchor-events/`・`tests/anchor-watch/`・`tests/deploy/`・`tests/check-duplicate-functions/`）。この一覧の外の試験を直す要があれば、止めて監督に 1 行

直し方:
- `alert "$p" "$t" "$m"` → `fyd_notify "$p" "$t" "$m" || true`、`alert` の定義を消す（7 ファイル）
- advance-host-checkout: spec 5.2 の最後の行の形（`if [ "$FYD_LIB_LOADED" -eq 1 ]; then fyd_notify …; else log …; fi`）。包みの関数を作らない
- 内容を何個もの引数で渡す所 → 呼ぶ側で 1 つに組む（`fyd_notify p t w1 w2` を 0 件に）
- reward-tracker の `--tags=tada` を消す（絵文字は題名にそのまま残してよい）
- daily-status: `NOTIFY_UPTIME_SUFFIX` を消し、「予定」の値（`$UPTIME_SUFFIX`）を本文の中に 1 行で書く（例 `予定の Uptime:${UPTIME_SUFFIX}`）。頭の説明の「notify.sh auto-appends」を `fyd_notify` に直す
- 各 script の頭の説明の `notify.sh`・委ね先の env の名を `fyd_notify`（ops の put）に直す

- [ ] **Step 1: 落ちる試験** — 各試験の stub を `notify-fakes.sh` に替え、届いた put の題名・本文を `notify_fake_put_field` で見る形にする（旧 stub が記録した argv の形の照合は、put の `title`・`body` の照合に替える）。daily-status は本文に「予定」の値の行があり `[Uptime]` の脚に suffix が無いこと
- [ ] **Step 2: 流して落ちるのを見る**
- [ ] **Step 3: script を直す**
- [ ] **Step 4: 流して通るのを見る**（上の試験の dir 全て）
- [ ] **Step 5: 壊して落とす** — safe-run で: `alert()` を 1 つ戻しても試験は通るので、これは Task 6 の門 15 で落とす（ここでは daily-status の suffix を脚に戻す → 試験が落ちる、advance-host-checkout の `if` を外す → lib が無い時の試験が落ちる、の 2 通り）
- [ ] **Step 6: Commit** — `refactor(notify): remaining callers call fyd_notify directly; drop alert copies`

### Task 4a: validator host の installer と古い送り手の削除（`install-notify-route.sh`）

**Files:**
- Create: `scripts/install-notify-route.sh`・`tests/install-notify-route/test-install-notify-route.sh`・`tests/install-notify-route/mutants-install-notify-route.sh`
- 消す: `scripts/notify.sh`・`scripts/notify-relay-put.sh`・`scripts/install-notify-relay.sh`・`tests/notify/`（4 本）・`tests/notify-relay/`（残り全部。fixtures を含む）
- Modify: `scripts/install-watch-cron.sh`・`scripts/install-anchor-watch-alert-only.sh`・`scripts/ops/b6-enable-metal-anomalies-cron.py`・`scripts/vps-bootstrap.sh`・`scripts/operator-local/backup-host-config.sh`・`scripts/operator-local/make-notify-relay-token.sh`・`scripts/lib/operator-paths.sh`（ntfy の名残だけ）・`scripts/install-cron-env-headers.sh`・`scripts/install-*-cron.sh` のうち `NTFY_TOPIC_FILE`・`FYD_NOTIFY` を雛形に持つ物
- Modify（試験）: `tests/watch-validators/test-install-watch-cron.sh`・`tests/anchor-watch/`（alert-only の照合）・`tests/ops/`・`tests/vps-bootstrap/`・`tests/backup-host-config/`・`tests/operator-paths/`・`tests/install-cron-env-headers/`・`tests/cron-generators-lint/`・`tests/fixtures/`・`tests/field-contracts/`・`tests/run-all-tests-roster/`（消した試験の登録があれば）・`tests/scripts-freshness/`・`tests/cycle-transition-steps/`（消した script の名があれば）。この一覧の外は止めて監督に 1 行

**Interfaces:**
- Consumes: `notify-config.sh` の名（`FYD_NOTIFY_CONF_DIR_DEFAULT`・`FYD_NOTIFY_SPOOL_DIR_DEFAULT`・`FYD_NOTIFY_FLUSH_CRON_FILE`・`FYD_NOTIFY_FLUSH_CRON_SCHEDULE`・mode の名）・`scripts/lib/cron-filename-guard.sh`・`scripts/check-cron-file.sh`
- Produces: `install-notify-route.sh` の 1 回に 1 つのモード: `--install-secrets`（札と URL を置く。旧 installer の秘密の置き方を移す。群は checkout の dir の群から数で読む。群 0 なら止める）・`--install-spool`（溜めの dir を `FYD_NOTIFY_SPOOL_DIR_MODE_VALIDATOR_HOST`・群 = checkout の群で作る）・`--install-flush-cron`（`/etc/cron.d/$FYD_NOTIFY_FLUSH_CRON_FILE`。user は checkout の持ち主・env の頭に `FY_LIVE=1`・`install-metal-host-drift-cron.sh` の型・`check-cron-file.sh` を通す）・`--strip-old-env`（`metal-*`・`freedom-yield-*` の cron のファイルから `FYD_NOTIFY=` と `NTFY_TOPIC_FILE=` の行だけを消す。他のバイトは同じ）・`--remove-topic-file`（`/etc/freedom-yield/ntfy-topic` を消す。この名は installer の中だけに置く）。全てのモードに `--dry-run`。root の照合・退避の dir・試験用の根の上書き（今の `install-notify-relay.sh` の試験の型）を移す

- [ ] **Step 1: 落ちる試験**（性質 14）: 各モードの dry-run が何も変えない ／ `--strip-old-env` が 2 種の行だけを消し他のバイトが同じ（前後の sha）／ `--install-flush-cron` のファイルが `check-cron-file.sh` を通る ／ 群 0 で止まる ／ 溜めの dir の mode が 2770
- [ ] **Step 2: 流して落ちるのを見る**
- [ ] **Step 3: installer を書き、古い送り手と試験を消し、雛形を直す**（`vps-bootstrap.sh` の topic の段は「札と URL を `install-notify-route.sh --install-secrets` で置く」案内に替える。`install-anchor-watch-alert-only.sh` の `notify.sh` の照合は `scripts/lib/notify-send.sh` の有無に替える。`make-notify-relay-token.sh` は札の形を `lib/notify-config.sh` から読む）
- [ ] **Step 4: 流して通るのを見る**（上の試験の dir 全て）
- [ ] **Step 5: 壊して落とす** — safe-run で: `--strip-old-env` で 1 行多く消す → 落ちる ／ dry-run で書く → 落ちる ／ 群 0 の照合を外す → 落ちる
- [ ] **Step 6: Commit** — `feat(notify): install-notify-route replaces the relay installer; remove notify.sh and the relay put`

### Task 4b: web host の見張りの installer

**Files:**
- Modify: `scripts/install-web-host-external-watch.sh`・`tests/install-web-host-external-watch/test-install-web-host-external-watch.sh`
- Create: `tests/install-web-host-external-watch/mutants-install-web-host-external-watch.sh`（無ければ）

**Interfaces:**
- Consumes: Task 2・3a の script の名
- 直し方（spec 5.2 の表の行・spec 8 章）: 見張りの bin に置く物は `external-watch.sh`・`notify-flush.sh`・`lib/side-effects.sh`・`lib/notify-config.sh`・`lib/notify-text.sh`・`lib/notify-put.sh`・`lib/notify-spool.sh`・`lib/notify-send.sh`（spec 5.2 の「5 つ」は lib の 5 つを 1 つに数えた物で、spec 8 章の `notify.sh` は消す物なので置かない。監督の裁定）。cron の塊は「見張り（`FY_LIVE=1` と `FYD_NOTIFY_CONF_DIR=$WATCH_HOME/etc/notify-relay`・`FYD_NOTIFY_SPOOL_DIR=$WATCH_HOME/state/notify-spool`）＋送り直し（`FYD_NOTIFY_FLUSH_CRON_SCHEDULE`）」の 2 行。溜めの dir を `FYD_NOTIFY_SPOOL_DIR_MODE_WEB_HOST` で作る。`--relay-secrets` は残し、群の照合を「ファイルの群 = 見張りの dir の群」に替える。消す: topic の生成・`--copy-topic`・`--notify-relay`・`bin/notify.sh`・直の cron の行・`etc/ntfy-topic` の置き方と照合・`WATCH_NOTIFY`・`WATCH_LIVE`

- [ ] **Step 1: 落ちる試験** — 置いた bin の 8 つのファイル・cron の塊がちょうど 2 行で上の env を持つ・塊の外の crontab の行が同じ・溜めの dir 700・topic の語が installer の出力にもファイルにも出ない・`--copy-topic`・`--notify-relay` は未知の旗として止まる
- [ ] **Step 2: 流して落ちるのを見る**
- [ ] **Step 3: installer を直す**
- [ ] **Step 4: 流して通るのを見る**
- [ ] **Step 5: 壊して落とす** — safe-run で: 塊の外の行を 1 行変える → 落ちる ／ lib を 1 つ置き忘れる → 落ちる
- [ ] **Step 6: Commit** — `feat(notify): web host watch installs the single notify route and its flush`

### Task 5: 説明と公開の頁（段 1。別の worktree で Task 1 と並べてよい）

**Files:**
- Modify: `docs/MONITORING_NOTIFY_CALLERS.md`・`docs/MONITORING_OPS.md`（§6・§14）・`TOOLKIT.md`・`docs/CRON_CONVENTIONS.md`・`docs/OPERATING_MODEL.md`（42 行）・`docs/DISASTER_RECOVERY.md`・`docs/HOST_CHECKOUT_AUTO_ADVANCE.md`・`docs/VALIDATOR_RENEWAL.md`・`docs/DEPLOY_OWNERSHIP_MATRIX.md`・`docs/OPERATOR_IDENTITY_SETUP.md`・`README.md`・`README.ja.md`・`public/continuity/index.html`・`public/ja/continuity/index.html`
- 触らない: `docs/CONSTITUTION.md`・`docs/CYCLE_GATE.md`（12/7 の後）・`public/security-posture/`・`public/commitments/`・`public/assets/main.js`・`docs/archive`・`docs/superpowers`・`docs/audits`・`docs/postmortems`

- [ ] **Step 1**: spec 8 章の「説明」「公開の頁」の行のとおり語を直す。`OPERATING_MODEL.md` 42 行は「各送り手は自分の札だけを持ち、topic を持たない」へ。continuity の英は `a separate alert pipeline → operator phone`、日はその訳。`MONITORING_NOTIFY_CALLERS.md` は呼び口 `fyd_notify <優先度> <題名> <内容>` の 1 つ・終了の番号 0/2/64・溜めと送り直し・`notify-report.sh` の見方を書く
- [ ] **Step 2: 確かめ** — `git grep -n -i -E "ntfy|notify\.sh|notify-relay-put|NTFY_TOPIC_FILE" -- <上の Modify のファイル>` の残りが、spec 8 章の「残す物」の語だけであること（残した行と理由を報告に）。公開の頁は `tests/` の公開の頁の試験（`git grep -l continuity -- tests/` の物）を流して通る
- [ ] **Step 3: Commit** — `docs(notify): describe the single notify route; public pages say alert pipeline`

### Task 6: 門（門 1・門 15）と全体

**Files:**
- Create: `tests/notify-route-gates/test-no-ntfy.sh`・`tests/notify-route-gates/test-one-notify-function.sh`・`tests/notify-route-gates/no-ntfy.allow`・`tests/notify-route-gates/mutants-gates.sh`
- Modify: 門が見つけた残り（`scripts/`・`bin/`・`.github/` の注釈の `notify.sh` の語など）だけ。見つけた所と直しを報告に 1 行ずつ

- 門 1（性質 1）: `git grep -n -E "ntfy\.sh/|https://ntfy|NTFY_TOPIC_FILE|ntfy-topic" -- scripts/ bin/ tests/ .github/` の命中が、許しの一覧の物だけ。許しの一覧は「ファイルの道 + その行に含まれる固定の文字列」の組で、`scripts/publish-guard.sh` の A5 の検出と、その試験と、`scripts/install-notify-route.sh` の `--remove-topic-file` の 1 行と、この門の試験自身だけを置ける。一覧に無い命中は FAIL、一覧の行で命中しない物も FAIL（古い許しを残さない）
- 門 15（性質 15）: spec 1.2 の命令を `scripts/`・`bin/`・`tests/`（試験の偽物の中も）に流し、(a) 知らせを出す関数の定義が `fyd_notify` の 1 つだけ (b) `alert`・`notify_or_keep`・`attempt_notify`・`retryable_notify_rc` の定義 0 (c) `fyd_notify` の直後に `--` で始まる語 0 (d) 送り手の CLI を直に実行する所 0 (e) `FYD_NOTIFY`・`ANCHOR_NOTIFY`・`WATCH_NOTIFY`・`NOTIFY=` を読む・書く所 0（`FYD_NOTIFY_` で始まる定義の名は除く）(f) `fyd_notify` に引数 2 つ・4 つで 64。数を 1 行ずつ出す
- [ ] **Step 1: 2 本の門の試験を書き、流す**。残りを直して緑にする
- [ ] **Step 2: 壊して落とす** — safe-run で: worktree の写し（一時の dir に `git worktree` ではなく `cp -R` した物）に `alert() { :; }` を 1 つ足す・`fyd_notify --strict` を 1 つ足す・`notify.sh` に ntfy の URL を 1 行戻す → それぞれ門が落ちる
- [ ] **Step 3: 全体の試験** `bash tests/run-all-tests.sh`。出力をファイルに。落ちた物は名を全て報告に（この束で落ちた物は直す。束の前から落ちていた物は main の `7160c33` の上でも落ちることを見せる）
- [ ] **Step 4: spec 1.2 の数え** — 1.2 の 4 つの命令を流し、出力をファイルに（定義 1・呼び方 1 種・CLI の直の実行 0・委ね先の env 0）
- [ ] **Step 5: Commit** — `test(notify): gates for no direct ntfy and one notice function`

## 順と並べ方（監督の裁定）

- Task 1 → 2 → 3a → 3b → 4a → 4b → 6 は順に（前の task の関数を使い、同じ試験の部品を触るため）。Task 5 は別の worktree（branch `impl/notify-single-route-docs`・`7160c33` から）で Task 1 と同時に回し、Task 6 の前に監督が束の branch へ cherry-pick する（docs と public だけなので、ぶつからない）
- Task 2 の後、3a・3b が終わるまでは呼ぶ側の試験が落ちてよい（`fyd_notify` の形が変わるため）。全体の緑は Task 6 で見る
- 確認役は束の最後に 1 回（段 2）。Task ごとの確認は置かず、監督が各 task の報告を記録（commit・試験の出力・変異の出力）で確かめる
