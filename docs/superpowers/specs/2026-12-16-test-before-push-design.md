# 全体の試験を push の前に移す — 設計

日付: 2026-12-16 ／ 起点: main 41917ea ／ 監査の段: 2
決定: 経営者（2026-12-16）。順番は「変更をまとめる → 手元で試験 1 回 → 監査 1 回 → 経営者の承認 → push」。push の後は、本番に届いて動いているかの短い確かめだけ。

## 0. 何を変えるか

- 今: 全体の試験（約 22〜32 分）は、push の後に GitHub の `ci-main.yml` で流れる。`deploy.yml` はその結果を待たない（約 1 分で終わる）ので、赤が分かるのは本番に出た後
- 後: `bash scripts/check-commit.sh run <commit>` が、その commit の中身だけを使い捨ての Linux コンテナで検査し、記録を残す。`verify <commit>` が記録を判定する。GitHub には `deploy.yml`（gitleaks → publish-guard → 反映）と `uptime.yml`（今回は触らない）だけが残る
- この流れに AI を呼ぶ段は無い（bash・git・docker だけ）

### 比べた案

| 案 | 中身 | 採否 |
|---|---|---|
| A | 検査の名前と命令の一覧 1 つと、それを流す台本をコンテナで動かす | **採る**。検査は今ある命令そのまま。新しい道具は無し |
| B | workflow を手元で真似る道具（`act` など）で yml を流す | 採らない。yml が残り、`docker.sock` を渡す必要もある |
| C | GitHub の試験の合格を反映の条件にする | 採らない。試験が push の後のまま（#27 に反する） |

文書だけの push（gitleaks・publish-guard の穴を開けない）:

| 案 | 中身 | 採否 |
|---|---|---|
| A | `deploy.yml` の `paths-ignore` を外して 1 本にする | **採る**。検査の定義が 1 か所で、push ごとに必ず 1 回流れる。文書だけの push でも反映が流れるが、`public/` が同じなら配る物は `build.json` だけで、host の checkout が翌朝の cron を待たずに進む。増えるのは 1 回約 1 分 |
| B | 文書用の小さい workflow を別に置く | 採らない。同じ検査の写しが 2 つになり、両方に当たる push では 2 回流れる |

## 1. フレームワーク・既存の部品

- 使う: `tests/run-all-tests.sh`（名簿の照合つき）・`scripts/setup-schema-validator.sh`・`scripts/check-identity-pins.sh`・`scripts/check-identity-pq.sh`・`scripts/apply-external-link-attrs.sh`・`deploy/feed-excludes.txt`
- コンテナの道具は、公式の像から `COPY --from` で取る（node 26・docker の CLI と compose・gitleaks v8.30.1・shellcheck v0.9.0）。Caddy は `caddy/Dockerfile` と同じ作り（rate-limit の部品入り）を像の中で build する。素の `caddy:2-alpine` はこの repo の Caddyfile の `rate_limit` を読めず、元の `caddy` の job は赤だった。repo に新しいパッケージは足さない
- 箱の中身は GitHub の箱に合わせる。最初の全体の検査で足りなかった物を足した: `bc`・`python3-venv`・補助のグループ（adm・users）・`python3-jsonschema`（GitHub の箱が使っていた検査の道具。`ajv` は判定が厳しく、この repo のスキーマを受け付けない）
- 土台は `ubuntu:26.04`（今の `tests` の job と同じ版）。Mac の CPU に合わせて arm64 で動く（GitHub は x64。違いは残る）

## 2. 定義の表

| 名前 | 値 | 置き場 |
|---|---|---|
| 検査の一覧 | 1 行に「名前・タブ・命令」 | `scripts/commit-check/checks.list`（正本は 1 つ。流す側も判定する側もこれを読む） |
| 記録の置き場 | `<本体の checkout>/.local/commit-checks/<commit>/` の `record.json`・`run.log` | `scripts/check-commit.sh` の先頭の定数。`.local/` は git の外 |
| コンテナと像の名前 | `metal-commit-check-<commit の先頭 12 字>`・`metal-commit-check` | 同上 |
| 既存の shellcheck の指摘 | ファイル・規則・件数・理由 | `scripts/commit-check/shellcheck-baseline.tsv` |
| 道具の版 | 上の節のとおり | `scripts/commit-check/Dockerfile` だけ |

## 3. 入口／処理／保存

- 入口: `scripts/check-commit.sh`（Mac。`run` と `verify`）
- 処理: `scripts/commit-check/run-checks.sh`（コンテナの中）と `scripts/commit-check/checks/*.sh`（今 yml に直に書いてある検査を、同じ中身で 1 つずつファイルに出した物）
- 保存: `record.json` を書くのは `check-commit.sh` だけ

## 4. デザインパターン

無し（どの部品も種類は今 1 つ）。

## 5. 命名

検査の名前は「見る物」で付ける小文字とハイフン（`internal-links`）。台本は動詞から（`check-commit.sh`・`run-checks.sh`）。時刻は `_utc`、秒は `_seconds` を付ける。

## 6. 横断の部品

新しく作らない。

## 7. 部品とつなぎ目

| 部品 | 1 つの仕事 | つなぎ目 |
|---|---|---|
| `check-commit.sh run <commit>` | commit を束（git bundle）にし、コンテナで流し、記録を書く | 終了 0 は、書いた記録が `verify` に通った時だけ |
| `check-commit.sh verify <commit>` | 記録が合格かを判定する | 0 合格／1 不合格／2 使い方の誤り |
| `run-checks.sh <commit>` | 束から clone し、一覧の検査を順に 1 回ずつ流す | `results.tsv`（名前・終了の番号・秒）を書き、最後まで来たら最終行に `COMPLETE` |

渡す物は、一時の dir に作った束 1 つを読むだけで mount する。本体の作業ツリー・鍵の dir・`docker.sock` は渡さない。書ける mount は無く、結果は `docker cp` で取り出す。

### 検査の一覧

| 検査 | 元 | 備考 |
|---|---|---|
| repo-tests | 3 つの job | `run-all-tests.sh`。site-build と ML-DSA の 8 本は中に入っているので 1 回だけ。`CI=true`・`FY_REQUIRE_PQ=1` で、道具の不足を赤にする |
| identity-pins・identity-mldsa・identity-ed25519 | tests・identity-pq・verify-identity | ML-DSA は `--require-sig-verify` の 1 回（構造だけの検査を含む）。ed25519 の 3 ファイルが無い時は赤（公開済みなので、飛ばす条件は古い） |
| external-links・json・html・internal-links | tests・json・html・links | internal-links は、`deploy/feed-excludes.txt` に載る「サーバが作るファイル」だけを除く。元の形は今の main で赤（15 件、全てこの一覧の物）。ファイルの行は完全一致、末尾 `/` の行は公開の根からのパスの先頭が一致する物だけ（一覧を使う rsync と同じ意味）。`..` を含むリンクは除かず赤。除いたリンクは件数とパスを出力に出す。一覧が読めない・空なら赤 |
| compose・caddyfile | compose・caddy | `docker compose config` は CLI だけで動く。Caddyfile は rate-limit 入りの Caddy で確かめる |
| shellcheck | shellcheck | `-S warning`。warning 以上は、既存の分を「ファイル・規則・件数・理由」の一覧に固定し、無い物・増えた物・理由の無い行は赤。shellcheck が無い・途中で落ちた・出力が読めない時も赤 |

落とす検査: shellcheck の note の段（元の検査は note も赤にしていた）。main では一度も流れておらず、今の main に 243 件ある（0.9.0 での実測。warning は 12 件、error は 0 件）。一覧で抱えると小さな直しのたびに手入れが要るため、門は warning 以上にする（2026-12-16 総監督の決定）。

コンテナに入れない検査: gitleaks の全履歴と publish-guard。`.githooks/pre-push` が push する commit を 1 つずつ見ており、GitHub でも反映の直前に 1 回流れるため。

### 合格にする条件（全て揃った時だけ。それ以外は不合格）

| 入力 | 不合格にする時 |
|---|---|
| 記録 | 無い・JSON でない |
| `commit` | 判定する commit と違う・無い |
| `complete` | `true` でない（途中で切れた） |
| `container_exit_code` | 数の 0 でない・無い |
| `checks` | `checks.list`（判定する commit の中の物）と名前の列が違う（欠け・余り・重なり）・一覧が空 |
| 各 `exit_code` | 数の 0 でない・無い・NULL |

- 未コミットの変更: コンテナに入るのは束だけなので混ざらない。流す台本の側（`scripts/check-commit.sh`・`scripts/commit-check/`）が commit と違う時は、流さずに止まる
- 前の記録は流す前に消す。途中で切れた時に古い合格が残らない。合格の記録が既にある commit は流し直さない
- 直しの時: `run <commit> --only=<名前>` で落ちた検査だけを流せる。結果は画面に出すだけで、記録には書かない（合格に数えない）

## 8. 運用

1. 変更を 1 本にまとめ、**push する commit そのもの**で `run` を 1 回流す。合流で新しい commit ができると記録は使えないので、合流を先にするか、早送り（`--ff-only`）で入れる
2. 監査の項目に「合格の記録があるか（`verify`）」と「GitHub の自動処理が、反映とその直前の検査だけか」を足す。置き場は `docs/OPERATING_MODEL.md` の W6
3. 承認 → push → 反映が届いたかの短い確かめ
- 平日 9:30・12:00 の Docker の再起動の 30 分前からは始めない。切れたら不合格になり、流し直す
- 1 回にかかる時間は約 18 分（2026-12-16 の実測。`repo-tests` が約 16 分、`shellcheck` が約 1 分）
- `.githooks/` は変えない。記録の無い push を機械では止めない（監査で見る）

### 残る弱点

- 合格の記録が無くても push はできる。止めるのは監査と経営者の承認で、機械の門は無い。`.githooks/pre-push` で止める案は別に出す（門のファイルの変更は経営者の承認が要る）
- main 以外の枝への push と PR では、GitHub で gitleaks と publish-guard が流れなくなる。手元の `.githooks/pre-push` は枝を問わず両方を流す（`tests/pre-push-scan` の case 2 と 2b）。hook を入れていない clone から枝へ push すると、どこでも検査されない。main に入る時は `deploy.yml` の 2 つの門が必ず見るが、公開の repo なので、枝に出た時点で中身は見える
- 検査の一覧は、判定する commit の中の物を使う。一覧を短くする変更は `tests/commit-check` が落とすが、試験ごと書き換える変更は監査で見る
- 手元は arm64、以前の GitHub は x64。違いで落ちる物はここでは見つからない

## 9. GitHub の使用量

公開の repo なので、月の分数の計算は免除（#27 の (3) の例外）。push 1 回の実測は、今が約 25 分＋約 1 分、後は約 1 分。

PR と main 以外の枝の push では、何も流れなくなる。このプロジェクトは PR を使っていない（`gh pr list --state all` が 0 件）。
