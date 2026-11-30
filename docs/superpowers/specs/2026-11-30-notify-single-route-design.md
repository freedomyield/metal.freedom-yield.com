# 設計書: Metal の知らせを Infra の notify だけに通す（直の ntfy を全部なくす）

- 日付: 2026-11-30（設計室の監督。コードは書かない・書かせない）
- 状態: 設計（2026-11-30 09:46 経営者が承認。同日、戻す道を作らない決定を 9.5 などに入れた）。実装・host の変更・送信は一切していない。2026-11-30 に経営者が 3 つの問いに答えた版（問い 1 = (c) 受け入れる・問い 2 = 今して（凍結より優先）・問い 3 = 溜めの本文を受け入れる）に、同じ日の経営者の指摘「知らせの仕組みが煩雑。1 の知らせ → 関数(); 2 の知らせ → 関数(); の形のはず」を入れた版（呼び方を 1 つにする。1.2・5 章・14 章）
- 監査の段: **段 2**（状態をファイルに残す動的な部品。溜めのファイル）。鍵・刻印・broadcast には触れない。部品ごとの段は 12 章
- 正本のつなぎ目: 00_INFRA_TOOLS の `notify/USAGE.md`・`notify/README.md`・`notify/ops/DEPLOY.md`（develop `6eb2683` の版）。put の形・番号の意味はそちらが正本で、この設計書は呼ぶ側
- 公開の repo なので次を書かない: topic・札・ops の名と URL・host の名と IP・host のアカウント名と群の名。この文書では `<ops>`・`<validator host>`・`<web host>`・`<送り手の群>`（validator host で cron と CI の ssh が共に使う群）・`<見張りの持ち主>`（web host の見張りのアカウント）の記号で書く
- 使ったスキル: research-vault-first・superpowers:brainstorming・coding-design（芯 ＋ design-sections.md）
- vault を引いた結果: `~/claude-obsidian` を `outbox`・`spool`・`store-and-forward`・`送り直し`・`ntfy` で引いた。この設計に関わる記録は 0 件（`ntfy` の命中 1 件は予見の note で、通知の作りに関わらない）。vault に無い。Web は引いていない
- 機械化した道具か、しない理由: 洗い出しは `git grep` の命令 1 本（1 章。命令と出力を貼った）。部品そのものは cron が呼ぶ台本で AI を呼ばない（10 章）。溜まりの数え上げは道具 `notify-report.sh` にする（5.4）

## 0. 何をするか（1 文）

Metal の全ての知らせ（validator host の cron・CI の ssh の 1 本・手で打つ script・web host の外部の見張り）を、**1 つの関数 `fyd_notify <優先度> <題名> <内容>` の直の呼び出しだけ** にし、その関数が **ops の put** で notify に渡し、204 で終わらなかった物は **その host の中に溜めて後で put し直す**。写しの包み（`alert`・`notify_or_keep`・`attempt_notify`・`retryable_notify_rc`）・委ね先を切り替える env・`notify.sh` と `notify-relay-put.sh` の段・ntfy の topic・ntfy への直の送信は、全て消す。

## 1. 洗い出し（機械で）

命令（repo の根で。archive・設計書・計画・監査の記録は外した）:

```sh
P='ntfy|NTFY_|notify\.sh|notify-relay|RELAY_|FYD_NOTIFY|WATCH_NOTIFY|NOTIFY_STRICT_EXIT|--tags=|fyd_notify --strict'
git grep -c -i -E "$P" -- scripts/ bin/ .github/
git grep -c -i -E "$P" -- tests/ | wc -l
git grep -c -i -E "$P" -- docs/ README.md README.ja.md TOOLKIT.md ':!docs/archive' ':!docs/superpowers' ':!docs/audits' ':!docs/postmortems'
git grep -c -i -E "ntfy" -- public/
git grep -n -E "ntfy\.sh/|https://ntfy" -- scripts/ bin/ .github/ | cut -d: -f1,2
git grep -n -E "NTFY_TOPIC_FILE|ntfy-topic" -- scripts/ bin/ .github/ | cut -d: -f1 | sort | uniq -c
git grep -n -E "(FYD|WATCH|ANCHOR)_NOTIFY=|NOTIFY=\"\\$\{" -- scripts/ .github/ | cut -d: -f1,2
```

出力（2026-11-30、main `99affb9`。件数は命中の行の数）:

```
## code (scripts/ bin/ .github/)          45 ファイル
.github/workflows/deploy.yml:2            .github/workflows/uptime.yml:1
scripts/advance-host-checkout.sh:5        scripts/append-anchor-history.sh:8
scripts/check-anchor-publish-health.sh:14 scripts/check-anomalies.sh:10
scripts/check-cron-file.sh:4              scripts/check-host-drift.sh:6
scripts/check-identity-pins.sh:12         scripts/check-pulsevm-upstream.sh:3
scripts/check-watch-validators.sh:5       scripts/cycle-gate.sh:1
scripts/cycle-transition.sh:1             scripts/daily-status.sh:11
scripts/external-watch.sh:12              scripts/gen-renewal-ics.sh:1
scripts/install-anchor-watch-alert-only.sh:9  scripts/install-cron-env-headers.sh:4
scripts/install-metal-anchor-publish-health-cron.sh:8  scripts/install-metal-host-advance-cron.sh:4
scripts/install-metal-host-drift-cron.sh:5  scripts/install-metal-identity-pins-cron.sh:1
scripts/install-metal-pulsevm-watch-cron.sh:3  scripts/install-notify-relay.sh:204
scripts/install-reward-tracker-cron.sh:5  scripts/install-watch-cron.sh:5
scripts/install-web-host-external-watch.sh:65  scripts/lib/cycle-context.sh:2
scripts/lib/notify-text.sh:52             scripts/lib/operator-paths.sh:4
scripts/lib/side-effects.sh:34            scripts/notify-anchor-transition.sh:10
scripts/notify-evidence-health.sh:9       scripts/notify-relay-count.sh:10
scripts/notify-relay-put.sh:122           scripts/notify.sh:35
scripts/operator-local/backup-host-config.sh:1  scripts/operator-local/make-notify-relay-token.sh:36
scripts/ops/b6-enable-metal-anomalies-cron.py:7  scripts/publish-guard.sh:3
scripts/reward-tracker.sh:9               scripts/run-anchor-pipeline.sh:6
scripts/uptime-expected.py:3              scripts/vps-bootstrap.sh:9
scripts/watch-anchor-events.sh:1
## tests   54 ファイル・867 行
## docs    README.ja.md:2 README.md:3 TOOLKIT.md:24 docs/CONSTITUTION.md:3 docs/CRON_CONVENTIONS.md:5
           docs/CYCLE_GATE.md:3 docs/DEPLOY_OWNERSHIP_MATRIX.md:2 docs/DISASTER_RECOVERY.md:2
           docs/HOST_CHECKOUT_AUTO_ADVANCE.md:6 docs/MONITORING_NOTIFY_CALLERS.md:34 docs/MONITORING_OPS.md:29
           docs/OPERATING_MODEL.md:1 docs/OPERATOR_IDENTITY_SETUP.md:1 docs/VALIDATOR_RENEWAL.md:3
## public  public/assets/main.js:1 public/commitments/index.html:1 public/continuity/index.html:1
           public/ja/commitments/index.html:1 public/ja/continuity/index.html:1
           public/ja/security-posture/index.html:1 public/security-posture/index.html:1
### ntfy.sh の URL を持つ所
scripts/notify.sh:121
### topic のファイルを読む・置く所
   8 scripts/external-watch.sh            1 scripts/install-anchor-watch-alert-only.sh
   8 scripts/install-notify-relay.sh       1 scripts/install-watch-cron.sh
  12 scripts/install-web-host-external-watch.sh  3 scripts/lib/notify-text.sh
   2 scripts/notify.sh                    1 scripts/operator-local/backup-host-config.sh
   4 scripts/ops/b6-enable-metal-anomalies-cron.py  1 scripts/publish-guard.sh
   5 scripts/vps-bootstrap.sh
### 委ね先を直に決める所
.github/workflows/deploy.yml:270   scripts/external-watch.sh:57   scripts/install-anchor-watch-alert-only.sh:51
scripts/install-notify-relay.sh:10 scripts/install-web-host-external-watch.sh:218   scripts/install-web-host-external-watch.sh:741
```

読み方（分けた結果）:

| 型 | 所 | 数 |
|---|---|---|
| ntfy へ直に送る所 | `scripts/notify.sh` の 1 か所だけ（121 行の URL）。他の全ては `notify.sh` を呼ぶ | 1 |
| 直の ntfy へ戻る道 | `scripts/notify-relay-put.sh`（204 以外は `exec notify.sh`）。web host では installer の `--notify-relay` で置いた同じ物 | 2 |
| topic を読む・作る・置く所 | 上の「topic のファイル」の 11 ファイル | 11 |
| 委ね先を切り替える所 | cron の `FYD_NOTIFY=…/notify-relay-put.sh` の行（host の上。installer が足した）・web host の cron の `WATCH_NOTIFY=`・CI の ssh の `FYD_NOTIFY=…/notify.sh`（deploy.yml 270） | 6 |
| ntfy の決まりの名残（タグ・strict の番号） | `NTFY_TAGS`・`--tags=`（check-anomalies・reward-tracker・side-effects）、`NOTIFY_STRICT_EXIT`・`--strict`（check-anomalies・check-watch-validators・notify-anchor-transition・external-watch・side-effects） | 5 ファイル |
| 説明だけ（`notify.sh` の名を書いた注釈） | 上の code の残り。`notify.sh` は消すので、注釈は「`fyd_notify`（ops の put）」に直す | 約 25 |
| Mac の launchd | Metal の物は無い（`~/Library/LaunchAgents` に Metal の名の plist は無い。notify の 2 つは Infra の物） | 0 |

### 1.2 呼ぶ側の呼び方の種類と数（直す前 → 直した後）

命令（repo の根で）:

```sh
# 知らせを出す関数の定義（fyd_notify と、その写しの包み・再試行）
git grep -n -E "^[[:space:]]*(fyd_notify|notify_or_keep|attempt_notify|retryable_notify_rc|alert)[[:space:]]*\(\)" -- scripts/ \
  | awk -F'[:(]' '{print $3}' | sed 's/[[:space:]]//g' | sort | uniq -c
# 呼び方の形（side-effects.sh の外）
git grep -h -o -E "^[^#]*\b(fyd_notify( --strict)?( --tags=[^ ]+)?|notify_or_keep|attempt_notify|alert) [\"a-z\$]" -- scripts/ ':!scripts/lib/side-effects.sh' \
  | sed -E 's/^[[:space:]]*//; s/ ["a-z$]$//; s/.*(fyd_notify|notify_or_keep|attempt_notify|alert)/\1/' | sed -E 's/--tags=[^ ]+/--tags=…/' | sort | uniq -c
# 送り手の CLI を直に実行する所・委ね先の env の名
git grep -n -E '^[^#]*"\$NOTIFY"|^[^#]*bash[^#]*notify\.sh' -- scripts/ | cut -d: -f1,2
git grep -n -E "fyd__resolve_env FYD_NOTIFY" -- scripts/ | cut -d: -f1,2
```

出力（2026-11-30、main `99affb9`）:

```
### 定義
   7 alert                 （append-anchor-history・check-pulsevm-upstream・check-host-drift・check-identity-pins・
                             check-anchor-publish-health・advance-host-checkout・run-anchor-pipeline の写し）
   4 attempt_notify        （check-anomalies・check-watch-validators・external-watch・notify-anchor-transition）
   1 fyd_notify            （side-effects.sh）
   3 notify_or_keep        （check-anomalies:572・check-watch-validators:129・external-watch:311）
   3 retryable_notify_rc   （check-anomalies・check-watch-validators・notify-anchor-transition）
### 呼び方の形
  48 alert
   6 attempt_notify
   5 fyd_notify
   3 fyd_notify --strict
   1 fyd_notify --strict --tags=…
   1 fyd_notify --tags=…
  25 notify_or_keep
### CLI を直に実行
scripts/external-watch.sh:307          （fyd_notify を通らず notify.sh を直に。自分の topic を渡す）
scripts/install-anchor-watch-alert-only.sh:66   （notify.sh の有無の照合）
### 委ね先の env
scripts/lib/side-effects.sh:434        （FYD_NOTIFY・ANCHOR_NOTIFY・WATCH_NOTIFY・NOTIFY の 4 つの名）
```

| 数えた物 | 直す前 | 直した後（目標。11 章の門 15 で数える） |
|---|---|---|
| 知らせを出す関数の定義 | 18（fyd_notify 1・alert 7・attempt_notify 4・notify_or_keep 3・retryable_notify_rc 3） | **1**（`fyd_notify`） |
| 呼び方の形 | 7 種（alert・attempt_notify・notify_or_keep・fyd_notify の 4 つの旗の組） | **1 種**（`fyd_notify <優先度> <題名> <内容>`。旗なし・引数ちょうど 3 つ） |
| 送り手の CLI を直に実行する所 | 2 | **0** |
| 委ね先を切り替える env の名 | 4 | **0** |
| 段 | 呼ぶ側 → 包み → fyd_notify → notify.sh → notify-relay-put.sh → 直の ntfy（6 段） | **呼ぶ側 → fyd_notify → put（失敗なら溜め）（3 段）** |

## 2. 経営者が決めたこと（変えない）

1. 流れ: 各プロジェクト（知らせ）→ Infra の notify → notify が機器を振り分ける。Metal は道を選ばず、ntfy・Signal を直に呼ばず、topic を持たない
2. 案 1: Metal から直の ntfy の道を全部なくす。送り先は ops の put だけ。put が失敗したら host の中に溜めて後で put し直す。溜まりは、次に通った知らせの本文に「◯件遅れ」と添える
3. 却下: 案 2（直の道を残して印を付けるだけ）
4. notify の説明書の誤り（503 → 直の ntfy）は `6eb2683` で直った（503 = 送り手は溜めて put し直す）
5. 憲法 6 章 #21 の例外「VPS から出る知らせは、Mac の Signal が安定するまで今のまま」は、Metal については上の 1〜3 で経営者が置き換えた（2026-11-30）
6. 札が壊れた時（401・札の欠けなど、その host から 1 通も通らない型）の見せ方は **(c) 受け入れる**（2026-11-30）。notify の側の見張りも、状態の頁への表示も足さない。毎日の状態の知らせが来ないことで経営者が気づき、`notify-report.sh` で確かめる
7. 時期は **今して**（2026-11-30）。12/8 以降に回さず、main への合流と host への反映を今から進める。11/23 からの凍結より、この経営者の決定が優先する。host の手は 1 手ずつ経営者の承認（W7）のまま。12/7（月）13:00:21 JST の転換より前に、転換の日に使う知らせの道（`fyd_notify` から先）が新しい道で動くことを確かめる（9 章）
8. 溜めのファイルに本文（残高などの数）が一時的に残ることを **受け入れる**（2026-11-30）。溜めは host の中の非公開の dir に置き、送れたら消し、記録（journal・cron.err）には本文を写さない

## 3. 目標・非目標・反目標

- 目標
  1. Metal の repo・validator host・web host のどこにも、ntfy の topic と ntfy への送信が無い（機械の門で 0 を数える。11 章）
  2. put が 204 で終わらない知らせは、1 通も黙って消えない（溜まる。溜められない時は呼んだ側に非 0 を返し、記録に 1 行残す）
  3. 溜まった物は、ops が戻れば人の手なしで送り直される。経営者には「遅れて届いた」と分かる
  4. 知らせを出す関数は `fyd_notify` の 1 つだけ。全ての呼ぶ側はそれを直に、同じ 1 つの形で呼ぶ（1.2 の表の「直した後」）
- 非目標
  - 振り分け・ops の箱・Mac の取り・ntfy の topic そのもの（notify の持ち物）
  - ops の側で「送り手から put が来ない」を見張る仕組み・状態の頁への溜まりの表示（経営者の決定 6 で足さない）
  - 12/7 の転換の手順の変更
- 反目標（動いても失敗とみなす）
  - 1 通でも ntfy へ直に送る道が残る（予備・非常の名目でも）
  - 溜めが黙って溢れる・黙って捨てる（捨てた時は数を数え、次に通った知らせに書く）
  - 札・ops の名・URL が repo・記録・process の引数・cron の log・溜めのファイルに出る
  - 溜めの本文が記録（journal・cron.err）に写る
  - 流れの途中で AI を呼ぶ（憲法 6 章 #13）

## 4. 制約（今の repo と憲法から）

| 制約 | 中身 | この設計への効き |
|---|---|---|
| W6（OPERATING_MODEL・憲法 §5 v0.8） | main への push で CI が validator host の checkout を進める。script の変更は **cron の次の tick で効く** | main への合流 = validator host の差し替え。合流の前後の host の手の順が要る（9 章） |
| 凍結（`docs/CYCLE_GATE.md`「Script freeze around a rehearsed transition」） | 転換の手順の script と `scripts/lib/side-effects.sh` などは 12/7 まで変えない。転換の日に手で打つ script（`append-anchor-history.sh` など）は `fyd_notify` → `notify.sh` を通る | 経営者の決定 7 で凍結より「今して」が優先する。ただし凍結の決まりの中身（稽古した物と当日に走る物を同じにする）は守る: 合流の後、転換の前に、新しい道で稽古と空打ちをやり直す（9.3） |
| `fyd_notify`（`side-effects.sh` 357〜） | 委ね先を 4 つの env の名で決め、無ければ `<scripts>/notify.sh` を子の process で呼ぶ。旗 `--strict`・`--tags=` を持つ | 経営者の指摘で作り直す: `fyd_notify` が送り手そのものになり（同じ process の中で lib の関数を呼ぶ）、委ね先・旗・CLI を消す（5 章） |
| 呼ぶ側の再試行 | check-anomalies・check-watch-validators・notify-anchor-transition・external-watch は、番号 2・4・5 なら 5 秒後に 1 回やり直し、それでも非 0 なら状態を進めない（次の tick で再び検知） | 溜めがあるので、put の失敗は全て「溜めて 0」になり、呼ぶ側でやり直す物が無くなる。非 0（2）は溜めの dir の不具合だけで、5 秒で直らない。だから 5 秒のやり直しの包みは全て消し、「知らせが 0 の時だけ状態を進める」は各呼ぶ側の `if fyd_notify …; then <状態を書く>; fi` の 1 行にする（5.2） |
| 憲法 §5 | 単方向。host の変更は 1 つずつ承認 → AI が実行 → AI が確かめる。web host は `caddy-static` とこのプロジェクトの物だけ | 9 章の host の手は全て 1 手ずつ。web host の見張りの dir はこのプロジェクトの物 |
| 憲法 §3.3 | 壊す操作は、その操作ごとに承認 | topic のファイルを消す手は単独の 1 手（9.2・9.4） |
| 憲法 §4.1 S5・S9 | topic・札は秘密。秘密の置き場のパスの型も S9 | 新しいパスの文字は足さない。validator host の札の dir `/etc/freedom-yield/notify-relay` は、既に repo にある 2 つの部品（`/etc/freedom-yield`・`notify-relay`）を繋いだだけで、新しい事実を出さない。web host の `etc/notify-relay` は installer の頭に既にある |
| 憲法 §6・§7（概念の変更を全ての面へ） | 公開の頁に「ntfy → operator phone」がある（continuity の英・日） | 公開の頁の語を「警報の道 → 運営者の電話」に直す（段 1。6.4） |
| Metal の memory「残高の数を log・repo に残さない」 | 残高の知らせ（wallet の push）は数を本文に持つ | 溜めのファイルには本文が要る。経営者が受け入れた（決定 8）。記録には本文を写さず、送れたら溜めのファイルを消す |
| ops の put の形（USAGE 3） | 本文は鍵がちょうど 3 つ（`project`・`title`・`body`）。204 以外は置かれていないか、置かれたか分からない。重複を消す鍵は無い | 重複は Metal の側で減らす（5.3）。曖昧な失敗の送り直しには「重複の恐れ」を付ける |

## 5. 部品の作り

### 5.1 今の形と新しい形

```
今:   呼ぶ側 → alert／notify_or_keep／attempt_notify（写し 14 個）→ fyd_notify → (4 つの env) notify-relay-put.sh
                                                               → put → 204 なら終わり
                                                               └─ それ以外 → exec notify.sh → ntfy（直）
      external-watch → notify.sh を直に実行（自分の topic）
新:   全ての呼ぶ側 → fyd_notify <優先度> <題名> <内容>      （同じ process の中の関数。CLI を挟まない）
                       → put → 204 なら終わり（溜まりがあれば続けて最大 5 件送り直す）
                       └─ それ以外 → 溜めに 1 件置く → 0 を返す（置けなければ 2）
      cron（15 分ごと） → notify-flush.sh → 溜めを古い順に put → 204 の物だけ消す
```

### 5.2 部品の一覧（入口／処理／保存。3 章の MVC の置き換え）

| 部品 | 役 | 1 つの仕事 |
|---|---|---|
| `fyd_notify`（`scripts/lib/side-effects.sh` の中。作り直す） | 入口（唯一の呼び口） | 引数ちょうど 3 つ（優先度・題名・内容）を受け、live でなければ `DRY: would notify …` の 1 行で 0。live なら `notify-send.sh` の `notify_send` を同じ process で呼び、その番号を返す。旗・委ね先の env・子の process は持たない |
| `scripts/lib/notify-send.sh`（新） | 処理 | 1 通を組み（`notify-text.sh`）、put を 1 回試し（`notify-put.sh`）、だめなら溜めに置き（`notify-spool.sh`）、204 なら溜まりを最大 5 件送り直す。記録の 1 行を書き、送れた数・落ちた数を 2 つの変数（6.7）に足す |
| `scripts/lib/notify-text.sh`（作り直す） | 処理 | 題名・本文・[Uptime] の脚・遅れの添え書き・長さの切り詰めを組む（網に出ない） |
| `scripts/lib/notify-put.sh`（新。`notify-relay-put.sh` の札・URL の読みと送りを移す） | 処理 | 札と URL を権限を確かめて読み、put を 1 回送り、答えを 7 章の語 1 つに分ける |
| `scripts/lib/notify-spool.sh`（新） | 保存 | 溜めに置く・同じ物を束ねる・古い順に並べる・消す・鍵（lock）・上限 |
| `scripts/lib/notify-config.sh`（新） | 定義 | 6.2 の定義の表だけ（関数を持たない） |
| `scripts/notify-flush.sh`（新） | 入口（cron だけ） | `side-effects.sh` を読み、溜めを古い順に送り直す。知らせを新しく出す入口ではない |
| `scripts/notify-report.sh`（`notify-relay-count.sh` を作り直す。旧は消す） | 入口（読むだけ） | 溜めの数・最も古い時刻・失敗の語ごとの数・捨てた数・journal の put の数を 1 画面に出す。何も書かない・送らない |
| `scripts/install-notify-route.sh`（新。`install-notify-relay.sh` を作り直す。旧は消す） | 入口（host の上で root） | validator host: 札と URL を置く／溜めの dir を作る／cron の古い行（`FYD_NOTIFY=…`・`NTFY_TOPIC_FILE=…`）を消す／送り直しの cron を置く／topic のファイルを消す。1 回に 1 つのモード |
| `scripts/install-web-host-external-watch.sh`（直す） | 入口（Mac から） | 見張りの bin に `external-watch.sh`・`notify-flush.sh`・`lib/side-effects.sh`・`lib/notify-*.sh` の 5 つを置き、cron の塊を「見張り＋送り直し」の 2 行にし、溜めの dir を作る。topic の生成・`--copy-topic`・`--notify-relay`・`bin/notify.sh`・直の cron の行を消す |
| `scripts/external-watch.sh`（直す） | 処理 | `side-effects.sh` を読み、`fyd_notify` を直に呼ぶ。`attempt_notify`・`notify_or_keep`・`NOTIFY` の変数・`NTFY_TOPIC_FILE`・設定の鍵の topic・`WATCH_LIVE` を消す（live の判定は `fyd_is_live` 1 つ。cron の行は `FY_LIVE=1`） |
| 消す: `scripts/notify.sh`・`scripts/notify-relay-put.sh` | ― | 送り手は `fyd_notify` の中の lib だけになり、CLI の送り手は要らない（14 章の B） |

呼ぶ側の直し方（全ての呼ぶ側で同じ。写しを残さない）:

| 今の形 | 直した後 |
|---|---|
| `alert "$p" "$t" "$m"`（7 つの写し。中で `fyd_notify … \|\| log WARN`） | `fyd_notify "$p" "$t" "$m" \|\| true`。落ちた時の記録は `fyd_notify` の中で 1 行書くので、呼ぶ側は書かない。`alert` の定義は消す |
| `notify_or_keep "$p" "$t" "$b" && <状態を書く>`（3 つの定義） | `if fyd_notify "$p" "$t" "$b"; then <状態を書く>; fi`。5 秒のやり直しと `attempt_notify`・`retryable_notify_rc` は消す |
| check-anomalies の「落ちたら `rc_priority_set 6`」・external-watch の `PUSH_FAILED`・`PUSHES` | 呼ぶ側の終わりに 1 回、`fyd_notify` が足す 2 つの変数 `FYD_NOTIFY_SENT_COUNT`・`FYD_NOTIFY_LOST_COUNT` を読む（6.7） |
| notify-anchor-transition の「やり直して、だめなら exit 5」 | `fyd_notify high "$TITLE" "$MSG" \|\| exit 5`（溜めた時は 0 で、出し済みとして扱う） |
| `fyd_notify --strict …`・`--tags=…`・`NTFY_TAGS`・`NOTIFY_STRICT_EXIT`・`NOTIFY_UPTIME_SUFFIX` | 旗と env を全て消す。daily-status の「予定」の値は、自分の内容の中に 1 行で書く（脚は `[Uptime] N%` だけになる） |
| 内容の語を何個もの引数で渡す（`fyd_notify p t w1 w2 …`） | 内容は 1 つの引数（呼ぶ側で組んでから渡す）。引数が 3 つでなければ `fyd_notify` は 64 を返し、記録に 1 行（試験と門 15 で 0 件に保つ） |
| `advance-host-checkout.sh` の「lib が読めない時は記録だけ」 | その 1 か所の呼び出しの所に `if [ "$FYD_LIB_LOADED" -eq 1 ]; then fyd_notify …; else log …; fi` を残す（CI の `bash -s` で lib が読めない時でも、checkout を進める決まりのため。包みの関数は作らない） |

### 5.3 溜め（spool）の形

- 1 件 = 1 つの JSON のファイル。名は `<置いた時刻の epoch 秒 10 桁>-<束ねの鍵の先頭 16 字>.json`（並べると古い順）
- 中身（`schema: "metal.notify.spool"`, `schema_version: 1`）:

| 項目 | 型 | 意味 |
|---|---|---|
| `queued_at_utc` | 文字列（ISO 8601・Z） | 最初に置いた時刻 |
| `last_at_utc` | 文字列 | 同じ物が最後に来た時刻 |
| `repeat_count` | 整数 ≥ 1 | 同じ物が来た回数 |
| `priority` | `urgent`・`high`・`default`・`low`・`min` | 正規化した優先度 |
| `title` | 文字列 | 【語】の付く前の題名 |
| `body` | 文字列 | [Uptime] の脚の付く前の本文 |
| `attempts` | 整数 ≥ 1 | put を試した回数 |
| `last_failure` | 7 章の語 | 最後の失敗の語 |
| `maybe_delivered` | 真偽 | 一度でも「置かれたか分からない」失敗をした（送り直しに「重複の恐れ」を付ける） |

- 束ねの鍵 = `sha256(priority + "\n" + title + "\n" + body)`（脚は入れない。[Uptime] の数は毎回変わるため）。同じ鍵のファイルが既にあれば、新しいファイルを作らず `repeat_count`・`last_at_utc` を上げて置き直す（一時のファイル → `mv`）
- 書き方: 溜めの dir の中に `mktemp` で書いてから `mv`（同じ dir の中なので途中の物が見えない）。送る側は鍵を取らない。送り直しの最中に同じ物が来て、消した直後に置き直される時は、重複が 1 通増えるだけで消えない（**消えるより重複**。7 章）
- 送り直しの鍵: 溜めの dir の中の `.flush.lock` の dir（`mkdir` で取る。flock は試験の macOS に無いため）。600 秒より古い鍵は残骸として消して取り直す。取れなければ何もせず 0 で終わる
- 上限: 件数 500・日数 14（6.2）。
  - 置く時に 500 件あれば、新しい物は置かず、捨てた数のファイル `dropped_count` を 1 上げ、記録に 1 行、終了 2（呼んだ側は状態を進めない）
  - 送り直しの時に 14 日より古い物は送らずに消し、`dropped_count` を上げ、題名だけを記録に 1 行（本文は書かない）
- 次に通った知らせへの添え書き（経営者の決定 2）: put の前に溜めの数を数え、1 件以上なら本文の末尾（[Uptime] の脚の前）に 1 行足す:
  `（送れずに溜まっている知らせ N 件・最も古いもの YYYY-MM-DD HH:MM JST。続けて送り直します）`。`dropped_count` が 1 以上なら `（溜めが一杯か古すぎて捨てた知らせ M 件）` も足し、その知らせが 204 で終わった時だけ `dropped_count` を 0 に戻す
- 送り直しの 1 通: 題名は元のまま、本文の頭に 1 行 `（遅れ: 元は YYYY-MM-DD HH:MM JST）`。`repeat_count ≥ 2` なら `・同じ知らせ N 回・最後 HH:MM`、`maybe_delivered` なら `・重複の恐れ` を同じ行に足す

### 5.4 送り直しのきっかけ（2 つ。どちらも同じ関数 `notify_spool_flush`）

1. 次の呼び出し: `fyd_notify` の put が 204 で終わった直後に、最大 5 件（6.2 の `FYD_NOTIFY_INLINE_FLUSH_MAX`）
2. cron: `notify-flush.sh` を 15 分ごと（validator host は installer が置く cron のファイル 1 つ・web host は見張りの cron の塊の 2 行目）。1 回で最大 50 件

- 2 つとも、古い順に put し、204 の物だけ消す。204 以外が 1 つでも返ったらそこで止める（ops が受けない時に 500 件を叩かない）
- 理由（設計者の判断）: 「次の呼び出し」だけだと、web host の見張りは何週間も知らせを出さないことがあり、溜まりが残る。cron だけだと、ops が戻った直後の知らせで溜まりが一緒に流れない。どちらも同じ関数なので部品は増えない
- `notify-report.sh`: 溜めの件数・最も古い時刻・`last_failure` の語ごとの数・`dropped_count`・journal の `metal-notify` の行の数（put 204・spooled の語ごと・flushed・dropped）を 1 画面に出す。W7 の確かめと、経営者が host を見る時に使う

### 5.5 builder check の後に決めた細部（設計者の判断）

1. **Mac の上で打つ script**: Mac には札も溜めの dir も置かない。Mac で `FY_LIVE=1` で打った知らせは `fyd_notify` が 2 を返し、記録に `lost no_spool_dir` の 1 行が出る。今も Mac には topic のファイルが無く（`/etc/freedom-yield` が無い。2026-11-30 に確かめた）、知らせは出ていない（終了 1）ので、届かないことは今と同じ（呼ぶ側は状態を進めない・`|| true` の所は先へ進む。止まる手は無い）
2. **送り直しの cron の user と env**: `install-metal-host-drift-cron.sh` の型に倣う。user は host の上の checkout の持ち主（root でない。`<送り手の群>` に入る）、env の頭に `FY_LIVE=1` を置き、`check-cron-file.sh` を通す。root でない user が札（640・群の読み）を読み、溜め（2770・umask 007）に書ける
3. **同時に置く時の数のずれ**: `repeat_count`・`dropped_count` は読んで書き直すだけで鍵を取らない。同時に同じ物が来た時、数が 1 つ少なく出るか、1 件が 2 件になることがあるのを許す（数は見せるためだけで、送る・消すの判断に使わない）。試験は順に呼ぶので決まった数になる
4. **長さの切り詰めの所**: 溜めには切る前の本文を残し、**送る直前に毎回**、添え書き・脚・「（遅れ…）」の行を全て組んだ後の文で 2000 字・8192 バイトを測って切る。切り詰めは本文の後ろだけで、添え書きの行と遅れの行は切らない
5. **溜めの dir の中の数え方**: 数えて送るのは、溜めの dir の直下の `^[0-9]{10}-[0-9a-f]{16}\.json$` の名のファイルだけ。一時のファイルは `.tmp.` で始め、`.flush.lock`・`corrupt/`・`rejected/`・`dropped_count` は数えない
6. **今の host の札の dir は新しい権限の決まりに合うか**: 旧の installer は dir もファイルも「持ち主 0・群 = topic のファイルの群」で置いたので、新しい決まり（ファイルの群 = dir の群）を満たす。9.2 の手 0 でそれを `stat` で確かめ、合わなければ手 1 へ進まずに止まる

## 6. coding-design の 7 つの節

### 6.1 フレームワーク・既存の部品

- repo に既にある物を使う: `bash`・`curl`（`-K <(…)` で札を argv に出さない今の形）・`jq`（JSON の組み立てと往復の照合）・`logger`・`sha256sum`／`shasum`（試験は macOS）・`mktemp`・`mv`。新しい依存は足さない
- 既にある部品から移す: `notify-relay-put.sh` の札・URL の読み（権限の照合・NUL の拒み・形の照合）、`relay_put_send` の答えの分け方、`notify-text.sh` の題名・本文・脚の組み方。作り直さず、関数ごと新しい lib に移す
- 外のライブラリ（nullmailer・postfix の queue・systemd-cat の journal）: 使わない。理由: 溜めは 1 件 1 ファイル・古い順・204 で消すだけで、メールの queue の再試行の段・宛先ごとの queue は要らない。host に package を足すのは W7 の package の変更（§5）になり、重さに見合わない
- 先人の型: メールの MTA の queue（1 件 1 ファイル・置く時は一時のファイルから `rename`・送れたら消す・古すぎる物は差し戻す）と、Maildir の「tmp に書いて mv」の型に倣う

### 6.2 定義の表（全て `scripts/lib/notify-config.sh` に置く。他はこの名だけを使う）

| 名 | 値 | 意味 |
|---|---|---|
| `FYD_NOTIFY_CONF_DIR_DEFAULT` | `/etc/freedom-yield/notify-relay` | validator host の札と URL の dir（今と同じ場所。web host は env `FYD_NOTIFY_CONF_DIR` で `$WATCH_HOME/etc/notify-relay`） |
| `FYD_NOTIFY_SPOOL_DIR_DEFAULT` | `/var/lib/freedom-yield/notify-spool` | validator host の溜めの dir（web host は env `FYD_NOTIFY_SPOOL_DIR` で `$WATCH_HOME/state/notify-spool`） |
| `FYD_NOTIFY_TOKEN_FILE_NAME` | `token` | 札のファイルの名 |
| `FYD_NOTIFY_URL_FILE_NAME` | `url` | put の URL のファイルの名 |
| `FYD_NOTIFY_TOKEN_PATTERN` | `^[A-Za-z0-9_-]{43}$` | 札の形 |
| `FYD_NOTIFY_URL_PATTERN` | `^https://[A-Za-z0-9.-]+(:[0-9]{1,5})?/notify-relay/put$` | 許す URL の形（今の HTTPS の形のまま。試し台の `http://127.0.0.1` の形は消す） |
| `FYD_NOTIFY_PROJECT` | `Metal` | put の `project`（今と同じ） |
| `FYD_NOTIFY_TITLE_DEFAULT` | `Freedom Yield ops` | 題名が無い時 |
| `FYD_NOTIFY_PRIORITY_WORDS` | `urgent=緊急 high=高 default=通常 low=低 min=最低` | 題名の頭の【語】 |
| `FYD_NOTIFY_PUT_TIMEOUT_SECONDS` | `10` | put の締め切り |
| `FYD_NOTIFY_TEXT_MAX_CHARS` | `2000` | `【project】title\nbody` の字数の上限（USAGE 3 の 413） |
| `FYD_NOTIFY_PUT_MAX_BYTES` | `8192` | JSON のバイトの上限（同） |
| `FYD_NOTIFY_SUCCESS_HTTP_CODE` | `204` | 唯一の成功 |
| `FYD_NOTIFY_SPOOL_MAX_FILES` | `500` | 溜めの件数の上限 |
| `FYD_NOTIFY_SPOOL_MAX_AGE_DAYS` | `14` | 溜めの日数の上限 |
| `FYD_NOTIFY_INLINE_FLUSH_MAX` | `5` | 204 の直後に送り直す件数 |
| `FYD_NOTIFY_CRON_FLUSH_MAX` | `50` | cron の 1 回で送り直す件数 |
| `FYD_NOTIFY_FLUSH_LOCK_NAME` | `.flush.lock` | 送り直しの鍵の dir の名 |
| `FYD_NOTIFY_FLUSH_LOCK_STALE_SECONDS` | `600` | 鍵を残骸とみなす古さ |
| `FYD_NOTIFY_DROPPED_FILE_NAME` | `dropped_count` | 捨てた数のファイル |
| `FYD_NOTIFY_SPOOL_SCHEMA` | `metal.notify.spool` | 溜めの 1 件の schema の名（版は 1） |
| `FYD_NOTIFY_DISPLAY_TZ` | `Asia/Tokyo` | 添え書きの時刻の表し方 |
| `FYD_NOTIFY_LOG_TAG` | `metal-notify` | journal の tag |
| `FYD_NOTIFY_FLUSH_CRON_FILE` | `metal-notify-flush` | validator host の送り直しの cron のファイルの名（`/etc/cron.d` の下。`metal-` で始まり、cron の名の決まりに合う） |
| `FYD_NOTIFY_FLUSH_CRON_SCHEDULE` | `*/15 * * * *` | 送り直しの間隔 |
| `FYD_NOTIFY_CONF_DIR_MODE`・`FYD_NOTIFY_CONF_FILE_MODE` | `750`・`640` | 札の dir とファイル（持ち主 0・群は下の決まり） |
| `FYD_NOTIFY_SPOOL_DIR_MODE` | validator host `2770`・web host `700` | 溜めの dir（validator host は root と `<送り手の群>` の両方が書くため群に setgid。web host は `<見張りの持ち主>` だけ） |
| `FYD_NOTIFY_SPOOL_FILE_UMASK` | validator host `007`・web host `077` | 溜めのファイルの umask |

- 群の決まり（設計者の判断）: 札の dir と溜めの dir の群は、**host の上の repo の checkout の dir の群**（validator host）・**見張りの dir の群**（web host）から installer が数で読む。群の名を repo に書かない。群が 0（root）なら installer は止める
- 実行の時の権限の照合（札・URL）: dir もファイルも持ち主 0・他人の読み書き無し・群の書き無し、かつファイルの群 = dir の群。どれか 1 つでも違えば `bad_conf_perms`（7 章）。今の「topic のファイルの群と同じ」の決まりは topic と一緒に消す
- 消す名: `FYD_NTFY_TOPIC_FILE_DEFAULT`・`RELAY_URL_PATTERN_BENCH`・`RELAY_DIR_NAME` からの導き（`fyd_relay_dir`）・`NTFY_TOPIC_FILE`・`NTFY_TAGS`・`NOTIFY_STRICT_EXIT`・`NOTIFY_UPTIME_SUFFIX`・`RELAY_FALLBACK_REASONS`・`RELAY_NOTIFY_SH_NAME`・委ね先の env の 4 つの名（`FYD_NOTIFY`・`ANCHOR_NOTIFY`・`WATCH_NOTIFY`・`NOTIFY`）・`WATCH_LIVE`・`NOTIFY_RETRY_SLEEP`・`WATCH_NOTIFY_RETRY_SLEEP`
- 残す env は 2 つの置き場だけ（`FYD_NOTIFY_CONF_DIR`・`FYD_NOTIFY_SPOOL_DIR`。web host と試験で場所が違うため）。委ね先（どの送り手を使うか）を切り替える env は 1 つも置かない。試験は偽の `curl` を `PATH` の先に置き、2 つの置き場を一時の dir に向けて差し替える（今の `tests/notify-relay/lib-fakes.sh` の型）

### 6.3 MVC の分け方

5.2 の表の「役」の列のとおり（入口／処理／保存）。入口は `fyd_notify` の 1 つ（cron の `notify-flush.sh` と読むだけの `notify-report.sh` は知らせを新しく出さない）。1 つの部品に 2 つの役を混ぜない: `fyd_notify` は live の判定と `notify_send` の呼び出しだけ。`notify-send.sh` は溜めのファイルの形を知らない（`notify-spool.sh` の関数だけを呼ぶ）。`notify-put.sh` は溜めを知らない。`notify-spool.sh` は網を知らない（送りは引数で渡された関数で行う）

### 6.4 デザインパターン

- 無し（送り先は ops の put の 1 つだけ。今つなぐ外の規格は 1 つ）。Strategy・Adapter を作らず、素直な関数にする
- 送り直しは、MTA の queue の型（6.1）を関数で書くだけ

### 6.5 命名

- 唯一の呼び口は今の名 `fyd_notify` のまま（呼ぶ側の 15 か所が既にこの名で、意味も「知らせる」で合う）。lib の中の 1 通を出す関数は `notify_send`
- 関数は部品の名を頭に付けた動詞: `notify_text_build_title`・`notify_text_build_body`・`notify_text_append_backlog_note`・`notify_text_fit_limits`／`notify_put_load_conf`・`notify_put_send_once`・`notify_put_classify`／`notify_spool_store`・`notify_spool_count`・`notify_spool_oldest_epoch`・`notify_spool_flush`・`notify_spool_take_lock`・`notify_spool_drop_expired`。真偽を返す物は `is_`・`has_`（例 `notify_spool_has_room`）
- 単位を名に入れる: `*_SECONDS`・`*_DAYS`・`*_BYTES`・`*_CHARS`・`*_utc`・`*_epoch`
- 語を揃える: 「溜め」= spool、「送り直し」= flush、「束ね」= repeat。relay の語は ops の道の名（`/notify-relay/put`・札の dir の名）だけに残し、Metal の部品の名からは消す

### 6.6 横断の部品（Utility）

- 既にある物を使う: `scripts/lib/side-effects.sh` の `fyd_is_live`（溜めへの書き込みも送りも live の時だけ。dry なら `DRY: would …` の 1 行で 0）。external-watch も同じ `fyd_is_live` を使い、自分の `WATCH_LIVE` を消す、`scripts/lib/cron-filename-guard.sh`（installer が cron のファイルの名を照らす）
- 新しく置く横断の物は無い。時刻の表し（JST の `YYYY-MM-DD HH:MM`）は `notify-text.sh` の 1 関数だけで、他の lib は呼ぶだけ
- 記録の 1 行は `notify-config.sh` の tag で、stderr と `logger` に同じ行（今の `relay_put_log` の形を移す）。行の形は `metal-notify: <動き> <語>`（動き = `put`・`spooled`・`flushed`・`dropped`・`lost`）。本文・題名・札・URL を入れない（`dropped` の古すぎる物だけ題名を入れる。5.3）

### 6.7 部品の大きさとつなぎ目

- つなぎ目 1（全ての呼ぶ側 → `fyd_notify`）: `fyd_notify <優先度> <題名> <内容>`（引数ちょうど 3 つ・旗なし）。優先度が 5 つの語でなければ `default` にして記録に 1 行（落とさない）。終了の番号: **0** = put 204、または溜めに置いた、または live でない ／ **2** = 溜めに置けなかった ／ **64** = 引数が 3 つでない。呼ぶ側は stdout を読まない。`fyd_notify` は同じ shell の変数 `FYD_NOTIFY_SENT_COUNT`（put 204 か溜めた数）・`FYD_NOTIFY_LOST_COUNT`（2 か 64 の数）に 1 を足す（check-anomalies・external-watch が終わりに読む）
- つなぎ目 2（`notify-put.sh`）: `notify_put_send_once <JSON の本文>` → 7 章の語 1 つを stdout に、0 は 204 の時だけ
- つなぎ目 3（`notify-spool.sh`）: `notify_spool_store <priority> <title> <body> <語>`（0 置いた／1 置けない）・`notify_spool_flush <最大件数> <送る関数の名>`（送った数を stdout）
- 1 関数 40 行の目安。`notify_send` は「組む → 数える → 送る → 溜める → 送り直す」の 5 つの呼び出しで足りる
- 古くなる物は互換の層を残さず消す（8 章）

## 7. 失敗の型ごとの振る舞い（欠け・想定外は「溜める」側に倒す。org.md §5.3）

「置かれた」= ops の箱に入った。「曖昧」= 入ったか分からない（送り直しに「重複の恐れ」を付ける）。

| 型 | 語 | 置かれたか | 溜める | 送り直しで止まるか | 経営者の目に入る所 |
|---|---|---|---|---|---|
| 204 | ― | 置かれた | ― | ― | 届く |
| 400（形の外） | `http_400` | 置かれない | 溜める | その 1 件だけ `rejected/` へ移して次へ進む（同じ物は何度でも 400。先頭で詰まらせない） | 送り手の誤り（Metal の不具合）。次に通った知らせの添え書き・`notify-report.sh`・決定 6（毎日の知らせが来ないことで気づく） |
| 401（札が無い・違う） | `http_401` | 置かれない | 溜める | 止まる | 札の誤り。この host の知らせは 1 通も通らないので、添え書きも届かない → 決定 6（毎日の知らせが来ないことで気づく） |
| 404（道の名が違う） | `http_404` | 置かれない | 溜める | 止まる | URL の誤り。同上 |
| 405（方法が違う） | `http_405` | 置かれない | 溜める | 止まる（全ての物で同じく 405 になる型） | Metal の不具合。同上 |
| 413（大きすぎる） | `http_413` | 置かれない | 溜める | その 1 件だけ `rejected/` へ移して次へ進む | 送る前に Metal の側で切り詰めるので、出るのは ops の上限が変わった時だけ（6.2 の上限を直す）。添え書き・決定 6（毎日の知らせが来ないことで気づく） |
| 503（今は受けられない） | `http_503` | 置かれない | 溜める | 止まる（後で再び試す） | ops が戻れば自動で届く。添え書きで「◯件遅れ」 |
| 507（箱に置けない） | `http_507` | 置かれない | 溜める | 止まる（後で再び試す） | 同上 |
| その他の 3 桁（200・500・502・504 など） | `http_<3 桁>` | 曖昧 | 溜める（`maybe_delivered`） | 止まる | 「重複の恐れ」付きで届く |
| curl: 名を引けない・繋がらない・TLS の失敗（6・7・35・60 など） | `curl_<番号>` | 置かれない | 溜める | 止まる | ops が戻れば届く |
| curl: 締め切り・空の応答・受けの途中の切断（28・52・56） | `curl_<番号>` | 曖昧 | 溜める（`maybe_delivered`） | 止まる | 「重複の恐れ」付きで届く |
| curl の番号が上の他・curl が無い | `curl_<番号>`・`no_curl` | 曖昧／置かれない | 溜める（番号が分からない物は `maybe_delivered`） | 止まる | 添え書き |
| 札・URL のファイルが無い・空 | `no_token`・`no_url` | 置かれない | 溜める（put を試さない） | 止まる | 401 と同じく、この host から 1 通も通らない → 決定 6（毎日の知らせが来ないことで気づく） |
| 札・URL の形・権限が違う | `bad_token`・`bad_url`・`bad_conf_perms` | 置かれない | 溜める（put を試さない） | 止まる | 同上 |
| jq が無い・文が組めない | `no_jq`・`bad_text` | 置かれない | 溜める（溜めの JSON は jq で書くので、jq が無ければ溜められない → 下の「溜めの dir が無い」と同じ扱い） | 止まる | 同上 |
| 長すぎる（送る前の照合） | ― | ― | 溜めない。本文の後ろを切り、`…（長すぎるため切りました・元は N 字）` を付けて送る。切っても上限を超える時だけ `too_long` で溜める | ― | 届く（切った印付き） |
| 溜めの dir が無い・dir でない・書けない・リンク | `lost no_spool_dir` | ― | 溜められない | ― | 記録に 1 行・終了 2（呼んだ側はやり直す。状態を進める呼ぶ側は進めない） |
| 溜めが上限（500 件） | `lost spool_full` | ― | 置かない・`dropped_count` を上げる | ― | 記録に 1 行・終了 2・次に通った知らせの添え書き「捨てた M 件」 |
| 溜めのファイルが壊れている（JSON でない・schema が違う） | `corrupt` | ― | 送らず、溜めの dir の `corrupt/` へ移す（消さない） | 止まらない（次の物へ） | `notify-report.sh` の数・添え書きの数に入れる |
| 送り直しの鍵が取れない | ― | ― | ― | 何もせず 0 | ― |
| live でない（`FY_LIVE` が 1 でない） | ― | ― | 送らない・溜めない | ― | `DRY: would …` の 1 行・終了 0（今の `fyd_notify` の決まりのまま） |

- 溜めても直らない型（400・401・404・405・413 と札・URL の欠け）の見せ方: 401・404・札の欠けは、その host から 1 通も通らないので、Metal の中だけでは経営者に届けられない（直の道を残さない決定の帰結）。Metal の側でできるのは (1) 次に通った知らせへの添え書き（400・413 のように一部だけ落ちる型には効く）(2) `notify-report.sh` (3) 毎日の状態の知らせ（`daily-status.sh`）が届かないことで経営者が気づく、の 3 つ。経営者はこの 3 つで受け入れると決めた（決定 6。notify の側の見張り・状態の頁への表示は足さない）

- 送り直しで止まる型と進む型（builder check の後の設計者の判断）: その 1 件の中身に依る型（400・413・壊れたファイル）は、その 1 件を `rejected/`・`corrupt/` へ移して次へ進む（消さない。`notify-report.sh` と添え書きの数に入れる）。送り手の全てに効く型（401・404・405・札・URL の欠け・503・507・curl・想定外の番号）は、そこで止まる

## 8. 古い物を消す一覧（後方互換を残さない）

| 消す物 | 置き場 | 消し方 |
|---|---|---|
| ntfy への直の送信と CLI の送り手 | `scripts/notify.sh` | ファイルを消す（送り手は `fyd_notify` の中の lib） |
| 写しの包み・再試行 | `alert`（7 ファイル）・`notify_or_keep`（3）・`attempt_notify`（4）・`retryable_notify_rc`（3） | 定義を消し、呼ぶ側を 5.2 の表の形に直す。`scripts/duplicate-functions.allow` の `retryable_notify_rc` の 3 行（C-notify）も消す |
| 委ね先を切り替える env | `side-effects.sh` の `fyd__resolve_env FYD_NOTIFY ANCHOR_NOTIFY WATCH_NOTIFY NOTIFY`・各 script の頭の説明・試験の stub | 消す（試験は偽の curl と 2 つの置き場で差し替える） |
| 直の ntfy へ戻る委ね先 | `scripts/notify-relay-put.sh` | ファイルを消す（札の読みと送りは `lib/notify-put.sh` へ移す） |
| relay の数え上げ | `scripts/notify-relay-count.sh` | 消す（`notify-report.sh` に置き換える） |
| relay の installer（`--enable-cron`・`--disable-cron`・topic の群からの導き） | `scripts/install-notify-relay.sh` | 9.2 の手 1 で旧の `--disable-cron` を使った後、合流で消す（`install-notify-route.sh` に置き換える） |
| `RELAY_ENABLED` の切り替え | repo には無い（`git grep` で 0）。notify の `ops/DEPLOY.md` 9 章の 1 にだけ名がある | Metal の側は何もしない。DEPLOY の 9 章の 1 は Infra の側の直し（10 章の bench と同じ通達で頼む） |
| topic の既定・試し台の URL の形・topic の群の照合 | `scripts/lib/notify-text.sh` | 消す |
| `fyd_notify` の `--strict`・`--tags=`・`NTFY_TAGS`・`NOTIFY_STRICT_EXIT`・`NOTIFY_UPTIME_SUFFIX` | `scripts/lib/side-effects.sh`・呼ぶ側 | 消す（5.2 の表） |
| external-watch の直の `notify.sh`・`NTFY_TOPIC_FILE`・設定の鍵の topic・`WATCH_LIVE` | `scripts/external-watch.sh` | 消す。`side-effects.sh` を読み `fyd_notify` を呼ぶ |
| web host の topic の生成・`--copy-topic`・`--notify-relay`・直の cron の行・`etc/ntfy-topic` の置き方と照合 | `scripts/install-web-host-external-watch.sh` | 消す。新しい送り手のファイル（`notify-flush.sh`・`lib/side-effects.sh`・`lib/notify-config.sh`・`lib/notify-text.sh`・`lib/notify-put.sh`・`lib/notify-spool.sh`・`lib/notify-send.sh`。`notify.sh` は消す物なので置かない。2026-11-30 監督の裁定で 5.2 に合わせた）と溜めの dir を、印の付いた塊の中に置く |
| cron の雛形の `NTFY_TOPIC_FILE=` の行 | `install-watch-cron.sh`・`install-anchor-watch-alert-only.sh`・`ops/b6-enable-metal-anomalies-cron.py`・`vps-bootstrap.sh`（topic の生成の段） | 行を消す。`vps-bootstrap.sh` の topic の段は「札と URL を `install-notify-route.sh --install-secrets` で置く」案内に替える |
| 退避の名の一覧の `ntfy-topic`・alert-only の installer の `notify.sh` の照合 | `scripts/operator-local/backup-host-config.sh`・`scripts/install-anchor-watch-alert-only.sh` 51・66 | 名を消す。照合は `scripts/lib/notify-send.sh` の有無に替える |
| 札の作り方が読む lib | `scripts/operator-local/make-notify-relay-token.sh` | 札の形を `lib/notify-config.sh` から読むように替える（札を作る仕事は残す） |
| CI の注釈「on-host ntfy」と委ね先の env | `.github/workflows/deploy.yml` 258・270 | 258 は語だけ直す。270 の `FYD_NOTIFY='$DEPLOY_PATH/scripts/notify.sh'` を消す（`advance-host-checkout.sh` は `FYD_REPO_DIR` から lib を読み、`fyd_notify` を直に呼ぶ） |
| host の `ntfy-topic` | validator host `/etc/freedom-yield/ntfy-topic` | 9.2 の手 5（壊す操作。単独の承認） |
| host の cron の古い行 | validator host の `metal-*`・`freedom-yield-*` の cron の `FYD_NOTIFY=…notify-relay-put.sh`・`NTFY_TOPIC_FILE=…` | 手 1（旧 installer）と手 4（新 installer） |
| web host の見張りの専用 topic と委ね先 | `<web host>` の `$WATCH_HOME/etc/ntfy-topic`・cron の `WATCH_NOTIFY=` | 9.4 の手 W1〜W4 |
| 経営者のスマホの ntfy の購読（Metal の 2 つの topic） | 経営者の手 | 全部の手の後に、経営者が購読を外す（AI は topic を読まない・出さない） |
| 試験 | `tests/notify/`（4 本）・`tests/notify-relay/`（8 本）ほか 42 本の命中 | 消す・作り直す（11 章）。topic を作る fixture は全て消す |
| 説明 | `docs/MONITORING_NOTIFY_CALLERS.md`・`docs/MONITORING_OPS.md`（§6・§14）・`TOOLKIT.md`・`docs/CRON_CONVENTIONS.md`・`docs/OPERATING_MODEL.md` 42 行・`docs/DISASTER_RECOVERY.md`・`docs/HOST_CHECKOUT_AUTO_ADVANCE.md`・`docs/VALIDATOR_RENEWAL.md`・`docs/CYCLE_GATE.md`（3 か所。12/7 の後）・`README.md`・`README.ja.md` | 直の ntfy の語を「notify（ops の put）」へ。`OPERATING_MODEL.md` 42 行の「validator host keeps its own ntfy topic … separate, dedicated topic」は「各送り手は自分の札だけを持ち、topic を持たない」へ |
| 公開の頁 | `public/continuity/index.html`・`public/ja/continuity/index.html` の「ntfy → operator phone」 | 「a separate alert pipeline → operator phone」へ（段 1。概念の変更を全ての面へ。憲法 §6） |
| 残す物（設計者の判断） | 憲法の本文の S5 の行・2026-09-29 の再分類の記録・`publish-guard.sh` の A5（topic の形の検出）・`security-posture`・`commitments` の頁の「ntfy topic を秘密に分ける」の語 | S5 と A5 は「漏らさない」ための守りで、topic が他（notify）に残る限り効く。記録は経緯なので書き換えない。憲法の本文は変えない |

## 9. 反映の順と時期（経営者の決定 7「今して」の版）

### 9.1 凍結との関係

- 経営者の決定 7 で、11/23 からの凍結より「今して」が優先する。`fyd_notify` の作り直し・新しい 5 つの lib・`notify-flush.sh`・`notify.sh` と `notify-relay-put.sh` の削除・全ての呼ぶ側の書き換え（写しの包みの削除を含む。凍結の範囲の script も避けない）は、12/7 を待たずに合流する
- ただし凍結が守っていた事実（転換の日に走るのは稽古した物と同じ）は捨てない。`docs/CYCLE_GATE.md` の決まりのとおり、凍結の範囲（`side-effects.sh` を含む）を変えたら影響する手を稽古し直す。だから **合流の後・転換の前に、新しい道で testnet の稽古と、転換の日に知らせを出す手の空打ちをやり直す**（9.3 の手 T1〜T3）。これが間に合わなければ止める（9.5）
- 束は割らない: `fyd_notify` の作り直しと、全ての呼ぶ側の書き換えは同じ合流で入れる（片方だけだと、引数の形の違いで `fyd_notify` が 64 を返すか、消えた包みを呼ぶ）
- topic を消す 2 手（validator host の手 5・web host の W4）も、合流と同じ日の host の手に入れる（2026-11-30 経営者の決定。戻す道と直の ntfy への道は作らず消す。基本原則 1）。合流の後に問題が出た時は、戻さずに前へ直す（9.5）。取り消し（2026-11-30）: 「topic を消す 2 手は 12/7 の転換の後に回し、戻しのために topic を残す」→ この行

### 9.2 validator host の手（1 手ずつ。承認 → AI が実行 → AI が確かめる）

| 手 | いつ | 何を | 確かめ |
|---|---|---|---|
| 0 | 合流の前 | 読むだけ: `/etc/cron.d` の `FYD_NOTIFY` の行の数・札の dir とファイルの持ち主・群・mode・`/var/lib/freedom-yield` の有無と群（旧の `notify-relay-count.sh` と `stat`） | 数が 11/25 の記録（18 本）と合う・札が 5.5 の 6 の決まりを満たす（満たさなければ止まる） |
| 2 | 手 0 の後 | 経営者が push（統合の担当が束を合流）。CI が checkout を進め、次の cron の tick から新しい `fyd_notify` | `git -C <checkout> rev-parse HEAD` が合流のコミット |
| 3 | 手 2 の直後 | 新の `install-notify-route.sh --dry-run --install-spool` → `--install-spool`（溜めの dir を作る）・`--install-flush-cron`（送り直しの cron を置く） | dir の mode・群・cron のファイルの形（`check-cron-file.sh` を通る） |
| 4 | 手 3 の後 | `install-notify-route.sh --strip-old-env`（`FYD_NOTIFY=` と `NTFY_TOPIC_FILE=` の行を消す。新しい `fyd_notify` はどちらも読まないので、消す前も動きは同じ） | その 2 つの行を持つ cron が 0 本・他のバイトは同じ |
| 6 | 手 4 の後 | 試しの 1 通（`FY_LIVE=1 bash -c '. <checkout>/scripts/lib/side-effects.sh && fyd_notify default <題名> <本文>'`。命令は折れない長さの台本にして `~/.config/metal.freedom-yield.com/scripts/` に置く）・`notify-report.sh` | `notify: put 204`・スマホに届く・溜め 0 件 |
| 7 | 手 6 の後 | 溜めの道の試し（本物の溜めに触れない）: 札の dir を空の一時の dir に、溜めの dir を別の一時の dir に env で向けて、手 6 と同じ台本で `fyd_notify` を 1 回 → `notify-flush.sh` を 1 回（札が無いので put は試さない） | 記録が `metal-notify: spooled no_token`・終了 0・一時の溜めに 1 件。flush が止まり 1 件のまま。一時の dir を消す |
| 5 | 手 7 の後（合流と同じ日。単独の承認。憲法 §3.3） | `install-notify-route.sh --remove-topic-file`（`/etc/freedom-yield/ntfy-topic` を消す） | ファイルが無い |

- 前の版の手 1（合流の前に旧の installer で `FYD_NOTIFY` の行を外す）は要らなくなった: 新しい `fyd_notify` は委ね先の env を読まないので、合流の瞬間から cron の古い `FYD_NOTIFY` の行は効かない。だから直の ntfy が出る間も、消えたファイルを指す間も無い。古い行は手 4 で片付ける
- 手 2 と手 3 の間は溜めの dir が無いので、put が 204 で終わらない知らせは「溜められない・終了 2」になる（呼ぶ側の多くは状態を進めず次の tick でやり直す）。手 3 を手 2 の直後に置いて間を短くする
- 手の番号は前の版のまま（1 は欠番）。手 5 は中身を変えず、時期を手 7 の後（合流と同じ日）にした（2026-11-30 経営者の決定）

### 9.3 転換の前の確かめ（新しい道で、転換の日の知らせの道が動くこと）

| 手 | 何を | 確かめ | 誰が |
|---|---|---|---|
| T1 | 機械の門: 合流した main で 11 章の門 15（関数の定義 1・呼び方 1 種・CLI の直の実行 0・委ね先の env 0）と門 1（ntfy 0）。転換の手順の script（`docs/cycle-transition-steps.json` の `steps[].scripts` と `CYCLE_GATE.md` の凍結の範囲の名）が全て門 15 の数に入っていること。全体の試験 | 門が緑・全体の試験が緑 | AI（Mac） |
| T2 | 空打ち: 転換の日に知らせを出す手（`append-anchor-history.sh` など、T1 の一覧のうち `fyd_notify` を呼ぶ物）を、それぞれが当日に走る機械の上で `FY_LIVE` 無しで 1 回ずつ通し、知らせの所まで届くこと（`fyd_notify` の `DRY: would notify …` の 1 行）と終了の番号を見る。broadcast・書き込みの手は既にある `--dry-run`・空打ちの入口だけを使い、無い手は T3 に任せる | 全ての手で `DRY: would notify` の 1 行が出て、終了 64（引数が 3 つでない）が 0 件 | AI（validator host は W7 の 1 手。Mac は手元） |
| T3 | testnet の稽古のやり直し（`scripts/run-testnet-rehearsal.sh`。凍結の決まりの「影響する手の稽古のやり直し」。PRIME DIRECTIVE の testnet の手のとおり、testnet の鍵の解錠は経営者） | 稽古の全ての手が前回（11/27・`99affb9`）と同じ期待どおり。知らせの段は新しい `fyd_notify` を通る（Mac の上は 5.5 の 1 のとおり `lost no_spool_dir`・終了 2 になり得る。稽古の判定はその番号で止まらないことも見る） | AI が起動し、経営者が解錠 |

- T1〜T3 は手 7 の後、W3 の後に行う。T3 は経営者の稼働帯の中で、前回の稽古と同じ手順書で行う

### 9.4 web host の手（1 手ずつ。§5 v0.9 のこのプロジェクトの物だけ）

| 手 | いつ | 何を | 確かめ |
|---|---|---|---|
| W0 | 合流の後 | 読むだけ（今の `fy-ew-0-check.sh` をそのまま使う） | bash・perl・hardlink の守り・Mac の札と URL のファイルの有無 |
| W1 | W0 の後 | 新の installer の install（`--dry-run` → 本番）。新しい送り手と溜めの dir を置き、cron の塊を「見張り＋送り直し」の 2 行にする | 塊の外の crontab の行が同じ（installer の照合）・bin の mode |
| W2 | W1 の後 | 札と URL を置く（`--relay-secrets`。群の決まりだけ 6.2 に替わる） | dir 750・ファイル 640・持ち主 0・群 = 見張りの dir の群 |
| W3 | W2 の後 | 試しの 1 通（見張りの持ち主として、置いた `lib/side-effects.sh` を読んで `fyd_notify`） | 記録が `metal-notify: put 204`・スマホに届く |
| W4 | W3 の後（合流と同じ日。単独の承認） | `etc/ntfy-topic` を消す | ファイルが無い・見張りの自己試験が通る |

- 11/27 の手 0〜3（`~/.config/metal.freedom-yield.com/scripts/fy-ew-*.sh`）の扱い:

| 手 | 扱い | 理由 |
|---|---|---|
| `fy-ew-0-check.sh` | そのまま使う（W0） | 読むだけで、送り手の形に依らない |
| `fy-ew-1-relay.sh` → `fy-ew-1-install.sh` | 作り直す（W1。名を替えた） | `--notify-relay` の旗と `WATCH_NOTIFY` の cron の行が消える |
| `fy-ew-2-secrets.sh` | 少し直して使う（W2） | 旗の名と退避の形は残る。群の照合だけ替わる |
| `fy-ew-3-test.sh` | 作り直す（W3） | `NTFY_TOPIC_FILE` を渡し、`notify-relay: fallback` の行を読む形が消える |
| `fy-ew-9-rollback.sh` | 使わず消す（消す一覧に入れる） | 戻す道は作らない（2026-11-30 経営者の決定。取り消し: 「12/8 の W4 までは手元に残す」→ この行） |
| 新しく足す | `fy-ew-4-remove-topic.sh`（W4） | topic を消す手は単独の承認 |
| `fy-ew-lib.sh` | `FYEW_TOPIC_FILE` を W4 で消し、溜めの dir を足す | 値の置き場は 1 か所のまま |

### 9.5 時期と止める条件（平日だけ。日付と曜日は `date` で確かめた）

| 日 | すること | 締め |
|---|---|---|
| 12/1（火）〜12/2（水） | branch の worktree で実装・試験・確認役（束の最後に 1 回） | 12/2（水）17:00 JST に確認役の MERGE |
| 12/3（木） | 手 0 → 合流（経営者の push）→ 手 3・4・6・7・5 → W0〜W4 | 12/3（木）17:00 JST に手 5・W4 まで |
| 12/4（金） | T1 → T2 → T3 | **12/4（金）15:00 JST に T3 まで緑** |
| 12/5（土）〜12/6（日） | 何も変えない（経営者は不在） | ― |
| 12/7（月） | 転換。notify の側も Metal の側も変えない | ― |
| 手 5・W4 の後 | 経営者がスマホの ntfy の購読を外す | ― |

止める条件（どれか 1 つで止め、総監督へ 1 行。総監督が経営者に 1 行で可否を取る）:

1. 12/2（水）17:00 JST に確認役の MERGE が出ていない → 合流しない。この束は 12/8（火）以降の合流に回す（前の版の時期）。転換は今の道（直の ntfy と relay）で迎える
2. 手 0 の確かめが合わない（cron の数・札の権限）→ 合流へ進まない（1 と同じく 12/8 以降へ）
3. 合流の後、12/4（金）15:00 JST に T1〜T3 のどれかが緑でない・終わっていない → **戻さずに前へ直す**: 新しい束で直し、確認役 1 回 → 合流（経営者の 1 行）。`git revert` の戻しと、そのために旧の部品・topic を残す決まりは作らない（2026-11-30 経営者の決定。基本原則 1）
4. 合流の後、新しい道で知らせが 1 通でも黙って消えた（溜めに無く、届かず、記録にも `lost` が無い）→ 3 と同じく前へ直す
5. 3・4 の直しが 12/7（月）13:00 JST の転換に間に合わない見込み → 総監督へ 1 行（経営者が転換の日に状態の頁を見て見張る形を取る）
- 取り消し（2026-11-30）: 前の版の 3〜5（`git revert` で戻す・旧の `install-notify-relay.sh --enable-cron` と `fy-ew-9-rollback.sh` で戻す・topic を 12/8 まで残す）→ この 3〜5。1・2 は戻しでなく門なので残す

## 10. Infra の試し台（`notify/ops/tests/bench/`）の扱い

- 事実: Metal の試験は試し台に頼っていない。`tests/notify-relay/lib-fakes.sh` は偽の `curl` で答えを作る。試し台を指すのは `notify-text.sh` の `RELAY_URL_PATTERN_BENCH`（URL の形の許し）だけで、試験はそれを使って試し台を起こしていない（`git grep -n -i "bench\|00_INFRA_TOOLS" -- tests/ scripts/` の命中は URL の形の 2 行だけ）
- 試し台の古い点: README の「204 の時だけ直の ntfy を送らない・他は全て直の ntfy」と、put の本文の例（`schema`・`text` の形。今の put は 3 つの鍵）

| 案 | 中身 | 費用・危うさ |
|---|---|---|
| **A（推奨）** | Metal は試し台に頼らず、偽の `curl` の試験を続ける。`RELAY_URL_PATTERN_BENCH` を消す（本番の URL の許しに試しの穴を残さない）。試し台の README と router.php の古い前提（直の ntfy・本文の形）は Infra の側で直してもらう（総監督から RF への通達。DEPLOY 9 章の `RELAY_ENABLED` の行も同じ通達で） | Metal は変えるだけで減る。Infra の直しは小さい |
| B | Metal の試験で試し台を起こす（php の `-S`） | Metal の試験に別 repo と php の依存が入る。試し台が変わると Metal の試験が落ちる。今の偽の curl で 7 章の型を全て作れるので、得が無い |

## 11. 試験と門（段 2）

守る性質と、壊して落とす項目（確認役が使う。指示書に最初から全部書く）:

| # | 守る性質 | 試験 | 壊して落とす |
|---|---|---|---|
| 1 | repo に ntfy への送信と topic が無い | 門: `git grep -n -E "ntfy\.sh/|https://ntfy|NTFY_TOPIC_FILE|ntfy-topic" -- scripts/ bin/ tests/ .github/` が 0（`publish-guard.sh` の A5 の検出の形だけは許しの一覧に 1 行） | `notify.sh` に ntfy の URL を 1 行戻すと門が落ちる |
| 2 | 204 の時だけ溜めに残らない。204 以外の 7 章の全ての型で 1 件溜まり、終了 0 | 偽の curl で 7 章の行を 1 つずつ | 「503 なら捨てる」に壊すと落ちる |
| 3 | 溜められない時は終了 2 と記録 1 行 | 溜めの dir 無し・リンク・500 件 | 2 を 0 に壊すと落ちる |
| 4 | 送り直しは 204 の物だけ消し、送り手の全てに効く型で止まり、1 件の中身に依る型（400・413）はその 1 件を `rejected/` へ移して進む | 3 件溜めて 2 件目で 503／2 件目で 400 | 失敗でも消すように壊す・503 で止まらないように壊す・400 で止まるように壊す |
| 5 | 同じ物は 1 件に束ねる（脚の違いは同じ物） | 同じ題名・本文を [Uptime] を変えて 3 回 | 鍵に脚を入れると 3 件になって落ちる |
| 6 | 曖昧な失敗の送り直しに「重複の恐れ」 | curl 28・52 と 500 | 印を外すと落ちる |
| 7 | 次に通った知らせに「◯件遅れ」・捨てた数 | 2 件溜めて 1 通 204 | 添え書きを外すと落ちる |
| 8 | 札・URL が argv・記録・溜めのファイルに出ない | 今の `test-topic-not-in-argv.sh` の型を札に替える（偽の curl が自分の argv を記録） | 札を `-H` で渡すと落ちる |
| 9 | 権限が緩い札は使わず、溜める | 644・群の書き・群の違い | 照合を外すと落ちる |
| 10 | 長すぎる本文は切って送る（印付き） | 2100 字 | 切らずに送ると落ちる |
| 11 | 14 日より古い物は送らず数える | 時刻を差し替えた溜め | 日数の照合を外すと落ちる |
| 12 | 鍵の残骸（600 秒より古い）を取り直す・新しい鍵があれば何もしない | 鍵の dir の時刻を差し替え | 鍵を見ないように壊すと二重に送る |
| 13 | live でない時は送らず溜めない | `FY_LIVE` 無し | 溜めるように壊すと落ちる |
| 14 | installer は塊・cron の外のバイトを変えない | 今の installer の試験の型を移す | 1 行多く消すと落ちる |
| 15 | 知らせを出す関数は 1 つ・呼び方は 1 種 | 門: 1.2 の命令を `scripts/` と `bin/` に流し、定義が `fyd_notify` の 1 つだけ・`alert`・`notify_or_keep`・`attempt_notify`・`retryable_notify_rc` の定義 0・`fyd_notify` の後に `--` で始まる語 0・CLI の送り手の直の実行 0・`FYD_NOTIFY`・`ANCHOR_NOTIFY`・`WATCH_NOTIFY`・`NOTIFY=` を読む所 0（試験の偽物の中も含む）。`fyd_notify` に引数 2 つ・4 つで 64 | どこかに `alert()` を 1 つ戻す・`--strict` を 1 つ戻すと門が落ちる |
| 16 | 「知らせが 0 の時だけ状態を進める」を守る（check-anomalies・check-watch-validators・external-watch） | 溜めの dir を無くして 2 を返させ、状態のファイルが変わらないこと | `if` を外して常に状態を書くと落ちる |

- 変異の試しは safe-run の中だけで流す（憲法 6 章 #23）。指示書に包み方を書く
- 確認役は束の最後に 1 回（段 2）。実物の門は 9.2 の手 6 と 9.4 の W3・9.3 の T3（testnet の稽古）（本物の put の 1 通）

## 12. 部品ごとの監査の段

| 部品 | 段 | 理由 |
|---|---|---|
| `fyd_notify`・`notify-flush.sh`・lib の 5 つ・`notify-report.sh`・呼ぶ側の書き換え | 2 | 状態（溜めのファイル）を書く |
| `install-notify-route.sh`・web host の installer | 2 | host の cron と秘密の置き場を書く（鍵の管理ではない。札は送り先への札で、資金・権限に触れない） |
| 公開の頁の語 | 1 | 見た目と表示 |
| docs | 1 | 説明 |

## 13. 憲法 6 章 #20 の 5 つの節（AI が外に働きかける口）

| 節 | 中身 |
|---|---|
| ① 絞った権限 | 札は送り手ごとに 1 つ（`metal-validator`・`metal-external-watch`）で、ops が許すのは `put` だけ（箱を読めない・取れない）。札のファイルは持ち主 0・群の読みだけ（640・dir 750）。札は argv・env・記録に出さず `curl -K <(…)` で渡す。web host の札は validator host に何もできない（§5） |
| ② 上限 | 1 通 = put 1 回（やり直しは呼ぶ側の 1 回まで。今のまま）。送り直しは 204 の直後に最大 5 件・cron（15 分ごと）で最大 50 件・最初の失敗で止める。溜めは 500 件・14 日。本文 2000 字・8192 バイト。締め切り 10 秒 |
| ③ 許可の一覧 | 行き先は `FYD_NOTIFY_URL_PATTERN`（HTTPS・道は `/notify-relay/put` だけ）に合う URL のファイルの 1 つだけ。方法は POST だけ。本文は鍵 3 つの JSON だけ。他の行き先（ntfy を含む）は repo に無い（11 章の門 1） |
| ④ 読まれる記録と読み手 | journal の `metal-notify` の行（動きと語だけ。本文・札・URL を入れない）と溜めの dir。読み手は `notify-report.sh` を打つ AI（W7 の確かめ）と経営者。ops の側の箱の記録は notify の持ち物（USAGE 5 の 4） |
| ⑤ 人の承認の所 | 合流（push）は経営者の 1 行。host の手（9.2・9.3・9.4）は 1 手ずつ経営者の承認。topic を消す 2 手は壊す操作として単独の承認で、合流と同じ日。testnet の稽古の鍵の解錠は経営者。合流の後の直しの束の合流も経営者の 1 行（戻す手は作らない）。札を作って ops に登録するのは Mac の上で経営者の手（DEPLOY 5）。流れの中に AI は入らない（cron と台本だけ） |

## 14. やり方の検討（Approaches）

| 案 | 中身 | 得 | 失 | 採否 |
|---|---|---|---|---|
| A: 呼び方をそのまま残す（前の版） | `notify.sh` の名のまま送り手を作り直し、呼ぶ側・写しの包み・委ね先の env・旗を変えない | 触る所が少ない | 経営者の指摘のとおり煩雑なまま: 関数の定義 18・呼び方 7 種・委ね先の env 4・6 段が残る。溜めがあると 5 秒のやり直しは意味を失うのに、写しの包みが残る（芯 3・4・6・後方互換を残さない、に反する） | 見送る（2026-11-30 の経営者の指摘） |
| **B（採る）: 呼び方を 1 つにする** | `fyd_notify <優先度> <題名> <内容>` を唯一の呼び口にし、送り手そのもの（同じ process の lib）にする。包み 14 個・委ね先の env・旗・`notify.sh`・`notify-relay-put.sh` を消す | 定義 1・呼び方 1 種・3 段。試験の差し替えは偽の curl と 2 つの置き場だけ。合流の前の手 1（直の ntfy が数分出る）が要らなくなる | 呼ぶ側の約 15 ファイルと試験の stub（委ね先の env で偽物を差していた試験）を全て直す。凍結の範囲の script も直す（経営者の決定 7 で凍結より優先。9.3 の T1〜T3 で確かめる） | 採る |
| C: 呼び口を新しい名の CLI 1 本（`notify.sh`）にし、全ての呼ぶ側が子の process で呼ぶ | `fyd_notify` を消し、全員が `bash <scripts>/notify.sh …` | 呼び方は 1 種になる | 呼ぶ側の全てがパスを知る（芯 1 のパスの散らばり）。live の判定を CLI に移すか呼ぶ側に写すかの二択になり、どちらも今の `side-effects.sh` の 1 か所の決まりを崩す。CI の `bash -s` の 1 本は lib の場所からパスを組む必要が残る | 見送る |
| D: 送り直しを常駐の小さな部品（systemd の timer と service）にする | 溜めの見張りを systemd で | 間隔を細かくできる | host に unit を足す（W7 の重さ・同居の host の決まり）。web host では使えない。cron で足りる | 見送る |

- 送り直しのきっかけの案（5.4）: 「次の呼び出しだけ」「cron だけ」「両方」 → 両方（同じ関数・部品が増えない）

## 15. 設計者の判断（経営者が読む時に確かめてほしい所）

1. 唯一の呼び口は `fyd_notify <優先度> <題名> <内容>`（14 章の B）。送り手は同じ process の lib で、`notify.sh`・`notify-relay-put.sh`・写しの包み 14 個・委ね先の env 4 つを消す。名は今の `fyd_notify` のまま
2. 送り直しは「204 の直後に最大 5 件」と「15 分ごとの cron で最大 50 件」の両方
3. 溜めの上限は 500 件・14 日。上限で新しい物を置かない（古い物を残す。嵐の最初の知らせの方が原因に近いため）。捨てた数は次の知らせに書く
4. 同じ物（優先度・題名・本文が同じ）は 1 件に束ね、送り直しに回数を書く
5. 長すぎる本文は後ろを切って印を付けて送る（11/24 の設計の「切らない」は、直の ntfy へ倒せた時の決まり。倒す先が無くなったので、落とすより切って送る）
6. 曖昧な失敗（締め切り・空の応答・想定外の番号）も溜めて送り直し「重複の恐れ」を付ける（消えるより重複）
7. 終了の番号は 0（put 204 か溜めた）・2（溜められない）・64（引数が 3 つでない）だけ。5 秒のやり直しは全て消す（溜めがあるので、やり直して直る失敗が無い）。状態を進める呼ぶ側は `if fyd_notify …; then …; fi` の 1 行。落ちた数は 2 つの変数で読む
8. タグ（ntfy の絵文字）と `NOTIFY_UPTIME_SUFFIX` は消す。タグは put に項目が無いため（11/24 の put でも既に効いていない）。daily-status の「予定」の値は自分の内容に書く
8a. external-watch の live の判定は `fyd_is_live`（`FY_LIVE`）の 1 つに揃え、`WATCH_LIVE` を消す。web host に `side-effects.sh` を置く
8b. `advance-host-checkout.sh` の「lib が読めない時は記録だけ」は、その 1 か所の呼び出しの所に `if` で残す（包みの関数は作らない）
9. 合流の前の手 1 は要らない（新しい `fyd_notify` は委ね先の env を読まない）。古い env の行は合流の後の手 4 で片付ける。直の ntfy が出る間は無い
9a. 時期は経営者の決定 7（今して）。合流は 12/3（木）、転換の前の確かめ（T1〜T3）の締めは 12/4（金）15:00 JST、止める条件は 9.5 の 5 つ（設計者が置いた締めの時刻）
9b. topic を消す 2 手も合流と同じ日に行う。戻す道は作らず、問題は前へ直す（2026-11-30 経営者の決定。取り消し: 「転換の後に回し、戻す道を残す」→ この行）
9c. 札が壊れた時の見せ方は経営者の決定 6（受け入れる）。Metal の側は添え書き・`notify-report.sh` だけで、新しい見張りは作らない
9d. 溜めに本文を置くのは経営者の決定 8（受け入れる）
10. 憲法の本文・S5・A5・`security-posture`・`commitments` の語は変えない。`continuity` の「ntfy →」と `OPERATING_MODEL.md` 42 行は直す
11. 札の dir と溜めの dir の群は、host の上の checkout（validator host）と見張りの dir（web host）の群から数で読む（群の名を repo に書かない）
12. 試し台は Metal で使わない（10 章の A）
13. 5.5 の 6 つ（Mac・cron の user・数のずれ・切る所・数え方・札の権限）と、7 章の「1 件の中身に依る型は `rejected/` へ移して進む」

## 16. 実装の担当に任せる所

- 関数の中の書き方（jq の式・`printf` の形）・試験のファイルの分け方と名
- `notify-report.sh` の画面の並び（5.4 の項目が全て出ること）
- 長さの切り詰めの手順（字数とバイトの両方が上限の中に入るまで、決まった回数で縮める。入らなければ `too_long` で溜める）
- installer の各モードの退避の dir の名（今の installer の形に倣う）
