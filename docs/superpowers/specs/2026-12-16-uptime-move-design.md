# GitHub の定期の見張り（uptime.yml）を手元と host へ移す — 設計（短い版）

- 日付: 2026-12-16
- 取り消し（2026-12-18）: 束 1-B（Mac の見張り）は経営者が頼んでいないため取り消し → 見張りは web host と validator host が互いを見る形だけ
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
| `validator.json` が取れる・`observedAt` が読める・60 分以内 | 既に在る（`check-anomalies.sh` の api_freshness 15 分・外部見張りの fresh 15 分） |
| `phase`・`network` の鍵が在る | 移さない。`observedAt` と同じ 1 つの書き手（`node-info.sh`）が 1 回で書くので、片方だけ欠ける形は実際に起きにくい |
| 期間の終わりから 24 時間たっても更新が見えない | 既に在る（`check-anomalies.sh` の validator の脱落と期間の知らせ） |

## 3. 束 1-A: `check-anomalies.sh` に足す 2 つの確かめ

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

## 4. 束 2: `uptime.yml` の削除

束 1 が動き、知らせが届いたのを確かめてから出す。workflow と `tests/uptime-workflow/` を消し、それを指す文書（`MONITORING_OPS.md` 14.1・14.6、`DISASTER_RECOVERY.md`、`INCIDENT_RESPONSE.md`）を揃える。枝だけ先に用意する。

## 5. 7 つの節

1. **フレームワーク・既存の部品**: 足す依存は無い。A は `web-probe.sh`・`fyd_notify`・`candidate_set`、`openssl`・`curl`・`jq`（host に既に在る）。外の監視サービスは、鍵と外部の依存が増え、知らせの道が別になるので使わない
2. **定義の表**: 下の表
3. **入口／処理／保存**: A は 測る・文を作る = `web-probe.sh`、状態と知らせ = `check-anomalies.sh`（今の分け方のまま）
4. **デザインパターン**: 無し（種類が増える所が無い）。A の 2 つの確かめは同じ移り方なので関数 1 つを共有する
5. **命名**: 時間は単位を付ける（`STALE_AFTER_SECONDS`）。状態の値は小文字の語
6. **横断の部品**: repo の外の置き場の名前は `scripts/lib/operator-paths.sh` の `FYD_PROJECT_CONFIG_REL` を読む（書き換えない）
7. **大きさとつなぎ目**: A のつなぎ目は「理由の 1 語（空 = 正常）」

| 名前 | 値 | 置き場 |
|---|---|---|
| `WEB_TLS_MIN_SECONDS` | 604800（7 日） | `web-probe.sh` |
| `WEB_BODY_TOKEN` | `Freedom Yield` | `web-probe.sh` |

## 6. 戻し方

- A: 1 つ前の版へ戻すだけ。前の版は知らない欄を無視するので、状態のファイルを触らなくてよい
- 束 2: commit を戻せば workflow が戻る
