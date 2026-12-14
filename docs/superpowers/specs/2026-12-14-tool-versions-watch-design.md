# 道具の版の見張り（metalgo・proton CLI・XPR）— 設計（短い版）

- 日付: 2026-12-14（同日、research との受け持ちの分け方を反映）
- 決めた人: 経営者（A 案を選んだ。見張りと知らせの一元管理を research に渡すと決めた。2026-12-14）
- 見える化のページ: `2026-12-14-tool-versions-watch-design.html`
- 監査の段: 2（台本が状態のファイルを書く。DB は無い）

## 1. 目的（なぜ）

この PJ の道具の版上げを、PJ の決まった仕事（ルーティン）として毎日確かめ、新しい版が出たら最短で最新に上げる。
版の知らせは、全ての PJ の分を research で一元管理する（経営者の決定）。

## 2. 目標・目標でないこと・失敗とみなすこと

- 目標
  - metalgo と proton CLI の新しい版は、research の見張りが毎日見て知らせる。Metal はそのために「今の版」と「取得元」を申告する
  - XPR mainnet のノードが名乗る版（`get_info` の `server_version_string`）は、Metal が毎日見て、変わったら知らせる
  - 知らせの後は、12/9 に決めた流れ（AI がその日に用意 → 経営者の 1 行の承認 → Metal の AI が上げる → 上がったことを確かめる）で上げる
- 目標でないこと
  - 自動で上げること（A 案。metalgo は憲法 §5 で 1 回ずつの承認、proton CLI は署名の道具なので）
  - Metal が metalgo と proton CLI の見張りの台本を作ること（research が持つ）
  - PulseVM の見張りの作り直し（T1〜T5・T7〜T9 はそのまま）
- 失敗とみなすこと
  - 毎日同じ知らせが鳴り続けて、見られなくなる（狼少年）
  - 見張りが黙って止まっている（取れない日が続いても知らせが無い）
  - metalgo の見張りに空白の期間ができる（research の見張りが動く前に T6 を消す）
  - 流れの途中で AI を呼ぶ（憲法「流れに AI を入れない」）
  - host の識別子・鍵・アカウント名が Metal の外（申告）に出る

## 3. 制約

- host への変更は 1 回ずつ経営者の承認（`docs/CONSTITUTION.md` §5・W7）。見張りは読むだけで、host の設定を変えない
- 外への問い合わせは 1 日 1 回・各元 1 回（polite access）
- broadcast の道は一切持たない（PRIME DIRECTIVE）。proton のコマンドは打たない
- 流れに AI を呼ぶ段は無い（台本と cron だけ）
- research への申告には、道具の名前・取得元・今の版を書いたファイルだけを書く。host の識別子・鍵・アカウント名を含めない

## 4. 案（会話で決めた）

| 案 | 中身 | 得 | 損 |
|---|---|---|---|
| **A（選んだ）** | 毎日見て、新しい版を知らせ、1 行の承認で上げる | 今の metalgo の流れとそろう。憲法の改正が要らない | 上げるたびに承認が 1 行要る |
| B | A ＋ proton CLI だけ毎晩自動で上げる | 承認が 1 つ減る | 署名の道具がサプライチェーン攻撃で黙って差し替わる。署名の前の門が読む出力が黙って変わる |

見張りの置き場（経営者の決定）: metalgo と proton CLI は research（全 PJ の知らせの一元管理）。XPR のノードの版は Metal（チェーンの状態で、Metal のノードの一覧を読むため）。

## 5. 受け持ちの分け方

| 物 | 見張る | 知らせる | 上げる |
|---|---|---|---|
| metalgo | research（GitHub の release） | research（notify の毎日の知らせに 1 行・保守の画面に行。未対応なら 7 日ごと） | Metal（§5 の承認） |
| proton CLI | research（npm の単体の道具） | 同上 | Metal（承認） |
| XPR のノードの版 | Metal（この設計書の台本） | Metal（notify） | 上げる物ではない。AI が proton CLI と署名の前の門への影響を確かめる |
| PulseVM | Metal（今の `check-pulsevm-upstream.sh`） | Metal | 上げる物ではない |

つなぎ目: Metal の repo の根の `maintenance.yaml`（新しく作る）。形は research の追補の設計書（research の `docs/superpowers/specs/2026-12-14-tool-versions-watch-addendum.md` の 4 章。経営者の承認 2026-12-14）のとおり:

```yaml
version: 1
tools:
  - source: github_release
    upstream: MetalBlockchain/metalgo
    current: { json: config/tool-versions.json, key: metalgo }
  - source: npm
    upstream: "@proton/cli"
    current: { json: config/tool-versions.json, key: proton_cli }
```

- 自由に書ける文字の欄は無い（host の識別子・鍵・アカウント名は書けない形）
- research は、GitHub に push 済みの Metal の main から `maintenance.yaml` と `config/tool-versions.json` を読む（経営者の決定 2026-12-14。手元の作業ツリーは読まない。開発の環境の状態で挙動が変わらないため）。申告は push の後から効き、版を上げた後の知らせは push されるまで止まらない。だから版上げの commit は早めに push する（push は毎回経営者の承認）
- 版を上げたら、同じ commit で `config/tool-versions.json` を直す。次の確かめで research の知らせが止まる

## 6. 作り（7 つの節。Metal が作る分）

### 6.1 フレームワーク・既存の部品

- 使う: `scripts/lib/fetch-retry.sh`（取得と再試行）・`scripts/lib/side-effects.sh` の `fyd_notify`（知らせ。notify の唯一の道）・`config/a-chain-profiles.json` の `xpr-mainnet.node_hosts`（XPR のノードの一覧の正本）・`scripts/lib/cron-filename-guard.sh`・`jq`
- 倣う: `scripts/check-pulsevm-upstream.sh`（状態のファイル・取れない時の扱い・終了コード）と `scripts/install-metal-pulsevm-watch-cron.sh`（cron の入れ方）
- 足さない: 新しいパッケージ

### 6.2 定義の表

| 名前 | 値 | 置き場 |
|---|---|---|
| 今動かしている版の記録 | `config/tool-versions.json`（`{"schema_version":1,"metalgo":"v1.14.2","proton_cli":"0.1.100"}`） | repo（正本。版を上げる commit で一緒に直す。research への申告はこのファイルを指す） |
| research への申告 | `maintenance.yaml` の `tools:` | repo の根（形は 5 章。research の追補の設計書の 4 章） |
| XPR のノードの一覧 | `config/a-chain-profiles.json` の `.profiles["xpr-mainnet"].node_hosts` | 既存の正本を読むだけ |
| 状態のファイル | `logs/xpr-node-versions-state.json` | 台本の頭の定義（`XPR_NODE_VERSIONS_STATE` で上書き） |
| 取れない日が続いた時に知らせる回数 | 3 回続けて | 台本の頭の定数 `XPR_NODE_VERSIONS_FAILURE_ALERT_AFTER` |
| cron の時刻 | 02:10 UTC（11:10 JST。PulseVM の見張り 02:00 の 10 分後） | 入れる台本の定義 |
| cron のファイル | `/etc/cron.d/metal-xpr-node-versions-watch` | 入れる台本の定義 |

### 6.3 入口／処理／保存

- 入口: `scripts/check-xpr-node-versions.sh`（cron が毎日呼ぶ）
- 処理: XPR mainnet の各ノードの版を集め、前回と比べる
- 保存: `logs/xpr-node-versions-state.json`（前回の版の集合・取れない回数）

### 6.4 デザインパターン

無し（今 1 つ。素直な台本 1 つ）

### 6.5 命名

- 台本は `check-xpr-node-versions.sh`、cron を入れる台本は `install-xpr-node-versions-watch-cron.sh`（既存の `check-*`・`install-*-cron.sh` の形）
- 関数は動詞から: `fetch_xpr_server_versions`・`decide_notice`・`write_state`

### 6.6 横断の部品

既存の `fetch-retry.sh`・`fyd_notify`・`cron-filename-guard.sh` を使う。新しい横断の部品は作らない。

### 6.7 部品の大きさとつなぎ目

| 部品 | 1 つの仕事 | つなぎ目 |
|---|---|---|
| `fetch_xpr_server_versions` | XPR mainnet の各ノードの `/v1/chain/get_info` の `server_version_string` を集める | 出力: 版の集合（重複を除いて並べた物）。全部取れない時だけ失敗。一部取れないのは記録だけ |
| `decide_notice` | 前回の集合と比べ、知らせるかを決める | 入力: 今の集合・前回の状態。出力: 知らせ 1 つか無し |
| `write_state` | 状態のファイルを書く（一時のファイルに書いて `mv`） | — |

知らせる規則（安全な側に倒す）:

1. ノードの版の集合が前回と変わった時に 1 回知らせる（チェーンの側で版上げが進んでいる合図）。初めての実行は基準を取り、「見張りを始めた」を 1 回だけ知らせる
2. 全てのノードが取れない日が 3 回続いたら 1 回知らせる。取れない日は前回の状態を消さない
3. 知らせの中身は「プロジェクト名・題名・内容」の 3 つ（憲法 #21）。内容に、前の版の集合・今の版の集合を入れる

## 7. 変える所・消す所

- 足す（今すぐ作れる）: `scripts/check-xpr-node-versions.sh`・`scripts/install-xpr-node-versions-watch-cron.sh`・`config/tool-versions.json`・試験 `tests/xpr-node-versions/`・手順書 `docs/PROTON_CLI_UPGRADE.md`（短い。npm で版を指定して入れる → 署名の前の門の試験を流す → `config/tool-versions.json` を直す）
- 足す（形は決まった）: repo の根の `maintenance.yaml`（5 章の形のまま）
- 直す: `docs/METALGO_UPGRADE.md` の 1.1 の入口を T6 から research の知らせへ。上げた後の手順に「`config/tool-versions.json` の札を直す」を 1 行足す。`TOOLKIT.md` に 2 行
- 消す（research の見張りが動いたと確かめてから）: `scripts/check-pulsevm-upstream.sh` の T6 と S6（metalgo の release の見張り）と状態の鍵 `metalgo_mainnet_tags`。目的だった「PulseVM が要る v1.14 の正式版」は 12/9 に済んでいる。research の見張りより先に消すと空白ができるので、順を守る。互換の層は残さない
- host への反映: cron を入れる台本の実行は host への変更なので、その時に 1 行の承認を取る

## 8. 経営者が決めたこと

- A 案（毎日見張って知らせ、1 行の承認で上げる。自動では上げない）
- 見張る物に proton CLI と XPR を足す
- 版の知らせの一元管理を research に渡す（metalgo と proton CLI は research が見張り、知らせる）

## 9. AI の判断（読む時に確かめてください）

1. XPR の見張りは validator の host で走らせる（Mac はスリープで止まるため。今の PulseVM の見張りと同じ場所）
2. 「今の版」の正本は repo の `config/tool-versions.json`。上げる時に Metal の AI がこのファイルも直し、research はこのファイルを読む
3. T6 は research の見張りが動いたと確かめてから消す（空白を作らない）
4. 試験: XPR のノードの応答を手元の偽の応答に差し替え、「集合が変わったら鳴る」「同じなら鳴らない」「3 回取れなかったら鳴る」「取れない日に状態を消さない」をそれぞれ壊して落とす

## 10. 組み立てる人に任せる所

- 偽の応答の置き場と試験の細かい形（`tests/pulsevm-upstream/` の形に倣う）
- 知らせの文の言い回し
