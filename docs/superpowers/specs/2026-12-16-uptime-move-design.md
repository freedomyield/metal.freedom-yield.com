# GitHub の定期の見張り（uptime.yml）を手元と host へ移す — 設計（短い版）

- 日付: 2026-12-16
- 決めた人: 経営者（形まで承認。反映・常駐の登録・試しの知らせは、別に 1 つずつ承認を取る）
- 見える化のページ: `2026-12-16-uptime-move-design.html`
- 監査の段: 2（状態のファイルへ保存する見張り）

## 1. 目的（なぜ）

`uptime.yml` は 30 分ごとに GitHub の中で公開サイトを見ている。GitHub の自動処理は反映だけに使い、定期の見張りはサーバの cron か Mac の launchd に置く、と決まったので移す。見ている中身のうち、今どこにも無い物だけを足す。

**GitHub の月の分数: 移した後は 0**（GitHub に足す処理は無い）。**この流れに AI を呼ぶ段は無い**（cron・launchd・スクリプト・知らせの部品だけ）。

## 2. uptime.yml が見ている物と移し先

| uptime.yml の確かめ | 移し先 |
|---|---|
| トップページが 200・本文に「Freedom Yield」 | 束 1-A（`check-anomalies.sh` に足す） |
| 証明書の残り 7 日未満 | 束 1-A（同上） |
| `validator.json` が取れる・`observedAt` が読める・60 分以内 | 既に在る（`check-anomalies.sh` の api_freshness 15 分・外部見張りの fresh 15 分）。両方の host が黙った時の分だけ束 1-B（Mac） |
| `phase`・`network` の鍵が在る | 移さない。`observedAt` と同じ 1 つの書き手（`node-info.sh`）が 1 回で書くので、片方だけ欠ける形は実際に起きにくい |
| 期間の終わりから 24 時間たっても更新が見えない | 既に在る（`check-anomalies.sh` の validator の脱落と期間の知らせ） |

## 3. 比べた案（Mac の見張りが何を見るか）

| 案 | 良い点 | 弱い点 |
|---|---|---|
| **A. 公開の `validator.json` の新しさだけ（採る）** | 両方の host が黙れば必ず当たる。host の実値が要らない。取得は 1 回 1 つ | どちらの host が悪いかは分からない（文に見る順を書く） |
| B. 外部見張りの写しを Mac でも動かす（p2p・RPC も見る） | 原因に近い | host の実値と RPC の取得が Mac にも要る。同じ知らせが 3 重になる |
| C. `/health` だけを見る | 一番軽い | web host が生きていて validator host だけ黙る形を見逃す |

A を採る。求めているのは原因の切り分けでなく「両方が黙った時の最後の網」で、A が一番小さく満たす。

## 4. 束 1-A: `check-anomalies.sh` に足す 2 つの確かめ

5 分ごとの回で、**`/health` が 200 だった回だけ**見る（`/health` が落ちている回は既にある web の知らせに任せ、重ねて鳴らさない。その回は 2 つの状態を動かさない）。

| 確かめ | 状態の欄（任意） | 異常の理由 | 重さ |
|---|---|---|---|
| 証明書の残り | `web_tls` | `expiring`（残り 604800 秒未満。期限切れを含む）／`unreadable`（期限を読めない） | high |
| トップページの本文 | `web_body` | `token_missing`（200 だが語が無い）／`unreachable`（200 でない・取れない） | high |

- **読めない時は正常と扱わない**: `unreadable`・`unreachable` も異常に数える
- 欄の形: 無い・`null` = 異常なし。在る時は `{"started_at": 数, "runs": 1 以上の整数, "pushed": [知らせ済みの理由]}`。それ以外の形は今と同じく隔離する。**欄の無い今の本番の状態は、そのまま正しい形**（隔離しない・初期化し直さない）
- 知らせる条件: 続けて 2 回以上（`runs` ≥ 2）で、その理由が `pushed` に無い時に 1 回。送れた時（`fyd_notify` が 0）だけ `pushed` に足す。理由ごとに持つのは、「読めない」を知らせた後に本当の期限切れ前が来ても黙らないため
- 復旧: 正常を 1 回見たら、`pushed` が空なら黙って `null`、空でなければ復旧を 1 回知らせ、送れた時だけ `null`
- `WEB_URL` が `https://` でない時（試験だけ）は証明書を見ない（状態を動かさず、stderr に 1 行）
- 1 回の外への取得は 2 つ増える（自分のサイトへの GET 1 つと TLS の接続 1 つ）。上限の時間はそれぞれ 10 秒

## 5. 束 1-B: Mac の見張り `mac-watch.py`

launchd が 15 分ごとに起こす。1 回の判定は 3 つの値。

| 結果 | 条件 | 状態 |
|---|---|---|
| 正常 | 取れて、`observedAt` が 3600 秒以内 | 数を 0 に。知らせ済みなら復旧を 1 回 |
| 異常 | HTTP が 200 でない／JSON でない／`observedAt` が無い・読めない・300 秒より先の時刻／3600 秒より古い（更新の時間帯の外）／通信の失敗で、**かつ Mac の回線は生きている** | 続けて 2 回で 1 回だけ知らせる |
| 分からない | 通信の失敗で Mac の回線も切れている／古いが更新の時間帯の中（`endTime` の 1800 秒前〜21600 秒後。両端を含む） | 何も変えない（数えない・復旧にもしない） |

- **Mac の回線の確かめ**: 通信に失敗した時だけ、macOS 自身が使う確かめのページ（`http://captive.apple.com/hotspot-detect.html`）を 1 回取り、200 で `Success` が在れば「生きている」
- **スリープから起きた直後**: 前の異常から 2400 秒より間が空いていたら、続いているとは数えず 1 回目からやり直す。起きた直後の 1 回の失敗だけでは鳴らない
- **同じ異常で鳴らし続けない**: 知らせ済みの間は黙る。知らせに失敗したら状態を「知らせ済み」にせず、次の回でまた送る
- **保存できない時に鳴り続けない**: 新しい状態を一時のファイルに書けてから知らせを送り、送れたら置き換える。一時のファイルを書けない時は送らず、終了 7
- 状態のファイルが壊れていたら「異常なし・数 0」から始める（記録に 1 行）。同じ異常をもう 1 回知らせることはあるが、黙ることはない
- 間隔を 15 分にする理由: 上限が 60 分なので、15 分刻みで 2 回続けて見ても、最後の更新から約 75〜90 分で気づける（GitHub の定期の処理は実際には数時間おき）。1 日 96 回で、自分のサイトへの負担は無視できる
- 知らせは共通の部品 notify の CLI だけ（`send`。3 つの鍵を標準入力の JSON で）。`ok` と `sent` がどちらも true の時だけ「送れた」
- `FY_LIVE=1` でない時は、知らせも状態の保存もせず、するはずだったことを 1 行出す（この repo の今の決まりと同じ）
- **見られない時**: Mac が止まっている・寝ている・回線が無い間は見ていない。両方の host が黙り、かつ Mac も寝ている間は、誰も気づかない。起きてから約 15〜30 分で気づく

### 入れる・外す

`scripts/operator-local/install-mac-watch.sh`。引数なしは予定を出すだけ。`--apply` で入れる（写しを置き、plist を作り、launchd に登録）、`--uninstall` で外す（登録を外し、plist・写し・状態を消す）、`--test-notice` で試しの知らせを 1 通送る。動くのは repo の外の写しなので、枝を切り替えても動いている見張りは変わらない。直した時は `--apply` をもう 1 回。

## 6. 束 2: `uptime.yml` の削除

束 1 が動き、知らせが届いたのを確かめてから出す。workflow と `tests/uptime-workflow/` を消し、それを指す文書（`MONITORING_OPS.md` 14.1・14.6、`DISASTER_RECOVERY.md`、`INCIDENT_RESPONSE.md`）を揃える。枝だけ先に用意する。

## 7. 7 つの節

1. **フレームワーク・既存の部品**: 足す依存は無い。A は `web-probe.sh`・`fyd_notify`・`candidate_set`、`openssl`・`curl`・`jq`（host に既に在る）。B は Python の標準の部品と macOS の `/usr/bin/curl`、共通の notify。外の監視サービスは、鍵と外部の依存が増え、知らせの道が別になるので使わない
2. **定義の表**: 下の表
3. **入口／処理／保存**: A は 測る・文を作る = `web-probe.sh`、状態と知らせ = `check-anomalies.sh`（今の分け方のまま）。B は 入口 = `main`、判定 = 入出力の無い関数、保存 = 状態の読み書きの関数
4. **デザインパターン**: 無し（種類が増える所が無い）。A の 2 つの確かめは同じ移り方なので関数 1 つを共有する
5. **命名**: 時間は単位を付ける（`STALE_AFTER_SECONDS`）。状態の値は小文字の語
6. **横断の部品**: repo の外の置き場の名前は `scripts/lib/operator-paths.sh` の `FYD_PROJECT_CONFIG_REL` を読む（書き換えない）
7. **大きさとつなぎ目**: A のつなぎ目は「理由の 1 語（空 = 正常）」。B のつなぎ目は、取得の結果・判定・状態の 3 つの小さな形

| 名前 | 値 | 置き場 |
|---|---|---|
| `WEB_TLS_MIN_SECONDS` | 604800（7 日） | `web-probe.sh` |
| `WEB_BODY_TOKEN` | `Freedom Yield` | `web-probe.sh` |
| `VALIDATOR_URL` | 公開の `/api/validator.json` | `mac-watch.py` |
| `REFERENCE_URL`・`REFERENCE_TOKEN` | macOS の確かめのページ・`Success` | 同上 |
| `STALE_AFTER_SECONDS` | 3600 | 同上 |
| `FUTURE_TOLERANCE_SECONDS` | 300 | 同上 |
| `RENEWAL_BEFORE_SECONDS`・`RENEWAL_AFTER_SECONDS` | 1800・21600 | 同上 |
| `ALERT_AFTER_FAILURES` | 2 | 同上 |
| `CONSECUTIVE_MAX_GAP_SECONDS` | 2400 | 同上 |
| `LOG_MAX_BYTES` | 262144（1 世代だけ残す） | 同上 |
| 間隔 | 900 秒 | `install-mac-watch.sh` |
| launchd の名 | `com.freedom-yield.metal.mac-watch` | `install-mac-watch.sh` |
| 写しの置き場 | `~/.config/metal.freedom-yield.com/scripts/mac-watch.py` | `install-mac-watch.sh` |
| 状態と記録 | `~/.local/state/metal.freedom-yield.com/mac-watch/`（700） | `mac-watch.py` と `install-mac-watch.sh` |

## 8. 外に働きかける口の 5 つの節（Mac の見張り）

1. 絞った権限: 鍵を持たない。公開のページを読み、手元の notify を呼ぶだけ
2. 上限: 取得は 15 分に 1〜2 回・1 回 20 秒・1 MiB まで。知らせは 1 つの異常につき 1 回と復旧 1 回（送れなかった時だけ次の回でもう 1 回）
3. 許可の一覧: 行き先は上の 2 つの URL だけ（引数や設定で変えられない）
4. 読まれる記録: `watch.log`（1 回 1 行）。読み手は困った時の経営者と AI。使い方の文書に書く
5. 人の承認: 登録・試しの知らせ・外すのは、1 つずつ経営者の承認の後

## 9. 戻し方

- A: 1 つ前の版へ戻すだけ。前の版は知らない欄を無視するので、状態のファイルを触らなくてよい
- B: `--uninstall` の 1 命令
- 束 2: commit を戻せば workflow が戻る
