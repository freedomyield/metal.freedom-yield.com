# metalgo の版を上げる手順書

> 対象: 本番の validator host の metalgo を、新しい版（以下 `<新版>`。例: `v1.14.2`）へ上げ、必要なら前の版へ戻す手順。
> 守るもの: NodeID（staker の鍵と /data の volume）・稼働率（報酬の条件の 80%）。
> 公開 repo の文書なので、host の識別子・IP・provider・ログインのユーザ名・作業機の道・本人の値は書かない。伏せ字は `<deploy_path>`・`<current-container>` など（`docs/DISASTER_RECOVERY.md` の形）。台本の中の host の値は、作業機の repo の外に在る 1 か所の定義だけ。

## 0. 原則（経営者の決定。2026-12-09）

- metalgo の版は、必ず host の `<deploy_path>/.env` の `METAL_IMAGE_TAG` に**札で指定する**。`latest` に頼らない。
- 新しい版が出たら早く追いかける。流れは「見張りが知らせる → その日のうちに AI が用意する → 経営者の 1 行の承認で AI が host で上げる」。**経営者の手作業は増やさない**（経営者の手が要るのは、これまでどおり proton の鍵の解錠・施錠と wallet の画面だけ。版上げには無い）。
- host への変更は、1 つの手ごとに経営者のチャットでの承認を取り、AI が打つ（`docs/CONSTITUTION.md` §5・`docs/OPERATING_MODEL.md` W7）。承認は、その手だけに効く。
- 本番の metalgo は、repo より前の compose の名前で動いている（`docs/DISASTER_RECOVERY.md` の警告）。作り直しの前に必ず `scripts/check-compose-naming.sh` → `--dry-run` → 本番の順。確認の旗（`-y`・`--yes`）は付けない・stdin は `/dev/null`。台本はこの順を機械で守る。

## 1. 新しい版が出た時の回し方

### 1.1 見張りの知らせから始まる

`scripts/check-pulsevm-upstream.sh` の T6（metalgo の新しい release を見つけた知らせ）など、見張りの知らせが入口。知らせを見た AI は、同じ日のうちに 1.2〜1.4 を済ませて、経営者に 1.4 の 1 行を出す。

### 1.2 release の本文の確かめ（読むだけ）

GitHub の `MetalBlockchain/metalgo` の release（`gh api repos/MetalBlockchain/metalgo/releases/tags/<新版>`）の本文と、前の版との差分（`config/keys.go`・`version/constants.go`・`upgrade/upgrade.go`・`RELEASES.md`）を読み、次の項目を表にして残す。**一次ソースに書いてない項目は「一次ソースに無い」と書き、当日の確かめ（手 0・手 4）で読む手にする。推測で埋めない。**

| 項目 | 見る所 | 当たった時 |
|---|---|---|
| 必須の期限（有効化の日時） | release 本文の「must upgrade before …」・`upgrade/upgrade.go` の有効化の時刻 | 台本の定義に書く（1.3）。無い版は空にする（戻しは打たない。§4） |
| 旗の削除・改名 | release 本文・`config/keys.go` の差分 | 今の起動の旗（`docker-compose.metalgo.prod.yml` の `command`）が使っていれば、上げる前に compose と host の `.env` を直す。使っていなければ「該当なし」と書く |
| DB の移行・再 bootstrap | `version/constants.go` の DB の版・`RELEASES.md` | DB の版が変わる・再同期が要る旨があれば、止まる時間の見積もり（§6）を取り直し、経営者の判断（§7）に出す |
| 空き容量の既定 | `config/flags.go` の既定 | 台本の手 0 の空きの下限（定義 `FYMG_MIN_FREE_PERCENT`・`FYMG_MIN_FREE_GIB`）より厳しければ定義を直す |
| plugin の version | release 本文・`version/compatibility.json` | subnet の VM を使う構成の時だけ関係する。使っていなければ「該当なし」 |
| image の在りか | Docker Hub に `<新版>` の札が実在するか（手 1 の pull で確かめる） | 無ければ手 1 が止まる（host は無傷） |
| health の項目 | release 本文 | 新しい check が増えていれば、手 4 の後の `health.health` の応答を 1 回見る |

### 1.3 版の書き換え

台本の版と期限は、lib の頭の 2 行だけ（`FYMG_NEW_VERSION`・`FYMG_ACTIVATION_UTC`）。他の所に版や日時を書かない。期限が一次ソースに無い版は `FYMG_ACTIVATION_UTC` を空にする。加えて repo の中の「今の本番の版」の写し（`scripts/dr-drill.sh` の既定の image など）は、版上げの完了の後に別の束で揃える。

### 1.4 承認の 1 行（経営者に見せる形。値は例）

> 「metalgo を `<新版>`（例: v1.14.2）へ上げます。期限は `<期限>`（例: 12/21 10:00 UTC）、止まる見込みは 1〜5 分（幅は最大 15 分）、戻しは前の札か digest で、期限の前だけ。手 0（読むだけ）から 1 つずつ承認をお願いします。」

手ごとの承認の 1 行（例）: 「手 3（metalgo を作り直す。ここで validator が止まる）を打ってよいですか」。経営者に打たせる命令は無い（AI が 1 行 `bash <台本> --real` を打つ）。

### 1.5 上げる → 確かめ → 戻し

§3 の手の表のとおり。手 0 → 1 → 2 → 3 → 4。手 4 が OK で終わり。戻すのは手 9（期限の前だけ）。

## 2. 台本（repo の外・コミットしない）

置き場: 作業機の `~/.config/metal.freedom-yield.com/scripts/`（mode 700）。名は `fy-mg-<番号>-<動詞>.sh` と共通の部品 `fy-mg-lib.sh`。host の値（接続先・鍵・checkout の場所）は既存の `fy-vh-lib.sh` の 1 か所を読むだけ。

- 引数なし（または `--dry`）: 「今からすること」を表示するだけで、host に何も打たない。`--real` の時だけ打つ。
- 各手の出力の記録: `~/.config/metal.freedom-yield.com/backup/fy-mg-<番号>-<動詞>-<版>-<日時>.log`（mode 600）。鍵・`.env` の他の行・host の識別子・NodeID の値は書かない。
- 手と手のつなぎ目は 3 つだけ:
  1. 前の手の記録の**最後の行**が `fy-mg-<番号>: OK …` であること（古すぎない。既定 4 時間以内）。次の手は最初にこれを読み、違えば何も打たずに止まる
  2. 手 0 が控える NodeID のファイル（`fy-mg-nodeid.txt`。1 行・mode 600。画面にだけ値を出し、記録には書かない。違う値が来たら上書きしない）
  3. 手 1 と手 2 が控える状態のファイル（`fy-mg-<版>-state.txt`。戻しの値・前の image の id・新しい image の id と digest・`.env` の写しの名など。鍵ではなく、値の形を検査してから書く）

## 3. 手の表

| 手 | 台本 | する事 | 期待・止まる条件 |
|---|---|---|---|
| 0 | `fy-mg-0-precheck.sh` | 読むだけ。後の手が中で見る前提を**全部先に**見る（全項目を見て、PASS／FAIL を 1 行ずつ出す） | 版（まだ新版でない）・NodeID（控える）・bootstrapped P/X/C・health・peers・uptime（表示）・label のコンテナがちょうど 1 つ Up・その image と digest・`.env` の `METAL_IMAGE_TAG` の 1 行だけ（他の行は読まない）・docker の空き（割合と絶対量）・checkout の HEAD・`check-compose-naming.sh` が 10 項目 MATCH・`<新版>` の image が既に host にあるか・Mac の staker の暗号化 backup の在りか（名前だけ。開かない）。1 つでも FAIL なら NG |
| 1 | `fy-mg-1-pull.sh` | 止める前に `docker pull`。戻し用に今の値を控える。コンテナ・今の image・`.env` には触れない（prune しない） | 新しい image の id・digest を控える。戻しの値を決めて控える（§4）。決められなければ止まる（止める前なので害は無い） |
| 2 | `fy-mg-2-set-tag.sh` | `.env` を同じ dir へ日付つきで写し（権限を保つ）、`METAL_IMAGE_TAG` の 1 行だけを `<新版>` の札に替える | 差分がちょうど 1 行（2 行の diff）・mode と owner が不変。`check-compose-naming.sh` が **image の 1 行だけ MISMATCH**（compose=新・running=今）・他の 9 項目 MATCH。`--dry-run up -d` が `Recreate / Recreated / Starting / Started` の 4 行だけ（`Volume` の行・`data will be lost`・`not found` が出たら NG）。どれか NG・信号などで止まる時は、`.env` の行を**手 1 が控えた前の値**（手 2 の前の値）へ戻してから止まる（`up` は打たない）。やり直しで `.env` が既に新しい札の時も同じ（書き換えたかどうかでなく、止まる時に行の値を読んで、違えば 1 行だけ戻す） |
| 3 | `fy-mg-3-recreate.sh` | **ここで validator が止まる。** 前提を全部先に確かめ直してから `up -d metalgo </dev/null` | 全て通った時だけ打つ。OK の行は「up が終わった」だけで、健全の判定ではない。直後に手 4 |
| 4 | `fy-mg-4-verify.sh` | 実際の API の応答で判定（読むだけ・何度でも打てる） | コンテナ 1 つ Up・**NodeID が手 0 の控えと一致**・版が `<新版>`・bootstrapped P/X/C が全て true・health が healthy・peers が 1 以上・`check-compose-naming.sh` が 10 項目 MATCH・動いている image の id が手 1 の控え。待つのは 5 秒ごと・全体で最大 60 回（足りなければ NG で終わるので、もう 1 回打つ） |
| 9 | `fy-mg-9-rollback.sh` | 戻し（§4。期限の前だけ） | 手 2 と同じ確かめ（今度は戻す方向）→ `up` → 手 4 と同じ確かめ（版は戻した版・image の id は前の image） |

NodeID が違う・空の時、手 4 は OK を出さず、止める手（`docker stop`）を画面に出して止まる。**自動では止めない**: コンテナを止めること自体が本番の変更で、別の承認が要るため（別の NodeID は新しい空の volume の兆しで、元の鍵の入った volume は無傷のまま残る）。

## 4. 戻し

戻しは**いつも前の版の札か digest で**書く。`latest` は書かない（台本が拒む）。

- 戻しの値の決め方（手 1 が決めて控える。決められなければ手 1 が止まる）:
  1. 今の `.env` の値が `latest` でない → その札（前の札）。host にその札の image があり、id が今動いている image と同じ時だけ
  2. 今の値が `latest`（初回だけの想定）、または 1 が通らない → 今動いている image の repo digest がちょうど 1 つなら、`v<今の版>@sha256:<digest>` で戻す（実際に動いていた image そのもの。札の付け替わりに影響されず、通信も要らない）。digest が無い・2 つ以上なら止まる
- 戻しは `.env` の `METAL_IMAGE_TAG` の 1 行を戻しの値に替えるだけ（他の行は触らない）。写しは手ごとに別名で残る。
- **期限（`FYMG_ACTIVATION_UTC`）の後は戻さない**（有効化の後に前の版を動かすと、新しい規則を知らない node になる。release 本文に書かれた「戻せない」ではなく「期限の前に上げよ」から導いた安全な側の判断。戻しの可否は一次ソースに無い）。台本は、Mac の今と host の今の**両方**が期限の前で、両方読めた時だけ進む。読めない・期限の定義が空なら打たない。
- **期限が一次ソースに無い版では、戻しの日時の止めを「なし」とはしない**: その版の release の本文で確かめて `FYMG_ACTIVATION_UTC` に書く。書かなければ戻しは打たない。
- **手 9 が `up` の前に止まる時**（確かめが NG・2 回目の日時の門・信号）は、`.env` の行を手 9 の始めの値（手 2 が書いた新しい札。今動いているコンテナに合う値）へ戻してから止まる。`up` を打った後は戻さない（コンテナが何で動いているかを手 4 と同じ確かめで見てから判断する）。

### 4.1 作り直しの前の取りやめ（手 8 `fy-mg-8-cancel.sh`）

手 3 の前に上げをやめる時（手 2 か手 3 が NG で止まり、その日は上げないと決めた時など）は、手 9 ではなく手 8 を打つ。手 9 は作り直しの後の戻しで、コンテナが前の image のままなら打てない。

- する事: `.env` の `METAL_IMAGE_TAG` の 1 行を、手 1 が控えた前の値へ戻す（違う時だけ 1 行を書く。他の行は読まない・書かない）。`up` は打たない（validator は止まらない）。
- 前提: コンテナが手 1 の控えと同じで、前の image のまま動いていること。違えば何も書かずに止まる（作り直しの後なので手 9）。手 1 の控え（前の値・コンテナ・image）が欠け・空・形違いなら、host に何も打たずに止まる。
- 前の値が `latest` の時（初回だけの想定）は `latest` に戻す。作り直しをしないので、今動いているコンテナと `.env` を合わせるだけで、`latest` の札の付け替わりの影響は受けない（`latest` を書かないのは作り直しを伴う手 9 の決まり）。
- 確かめ: 戻した後に `check-compose-naming.sh` が 10 項目 MATCH。最後の行が `fy-mg-8: OK …`。取りやめの後に手 3 を打っても、`.env` の行が新しい札でないので手 3 が止まる。
- 上げをやり直す時は、手 2 から打ち直す（手 2 は手 1 の記録が 4 時間以内でないと止まるので、古ければ手 1 から）。

## 5. 止めている時間と、稼働率への影響

### 5.1 見積もり（手 3 から手 4 の健全まで）

| 材料 | 値 | 出典 |
|---|---|---|
| 過去の OS 再起動（metalgo は restart policy で上がる） | 起動から、bootstrapped P/X/C が true・peers 186 と読めるまで、結果の記入の時刻まで数分以内（読んだ正確な時刻は記録に無い） | `docs/tasks/validator-renew-cycle-8.md`（operator-local。M2・M3 の結果） |
| 過去のコンテナの作り直し（2026-10-07 の保守枠） | 手順は通った（4 行のみ）が、所要時間は**記録に無い** | `docs/tasks/validator-renew-cycle-6.md` |
| 当日の計画値（実測ではない） | 再起動 2〜5 分・bootstrap 5〜15 分 | `docs/tasks/validator-renew-cycle-8.md` |
| 新版の起動の余計な時間 | **一次ソースに無い**（DB の移行が無いことだけが分かっている） | 研究 U1 の Q2 |
| docker の停止の待ち | docker の既定の 10 秒（metalgo 自身の終了の時間は記録に無い） | docker の既定 |
| **実測: v1.14.2 への作り直し（2026-12-09）** | 作り直しから健全まで **42 秒**（NodeID 不変・healthy） | 手 4 の経過秒（§7 の実施の記録） |

見積もり: **1〜5 分を想定、幅は最大 15 分**。根拠は、過去の再起動が数分以内に bootstrapped になっていたこと（上の表の 1 行目）。DB の移行が無い版なら、再 bootstrap は要らない見込み。ただし、新版の実際の起動の時間は記録に無いので、手 4 の「経過秒」の出力（手 3 の開始から）を、次の版上げの根拠として残す。15 分を超えたら手 4 を重ね、30 分たっても bootstrapped にならなければ止まって経営者に報告する（戻しは §4）。

### 5.2 稼働率への影響（数字は例。cycle の長さは公開の validator の記録から）

稼働率の条件は 80%。止めている間は、そのまま稼働率に入る（前の cycle の枠の間に上げる前例の方法は、cycle の途中では使えない）。

- 例: cycle 8 の長さは約 35 日（約 838.8 時間）。80% の条件の許容は、その 20% ＝ 約 167.8 時間。
- 例: 止めた時間が 1 分なら 0.0020%、5 分なら 0.0099%、15 分なら 0.030%、30 分なら 0.060%。許容の 167.8 時間に対して、30 分は約 0.3%。
- 参考: cycle 7 の最終は 99.9920%（記録。内訳は記録に無い）。

## 6. 経営者の判断が要る所

1. **実施日と時間帯**: 日付は決め打ちしない。推奨は、期限の前の平日の稼働時間（例: 期限が 12/21 なら、その前の週の 12/14〜12/18）。止まる見込みは 1〜5 分で、cycle の途中の稼働率に入る。
2. 手ごとの承認（1 手につき 1 行。§1.4）。手 3 だけは「ここで validator が止まる」を添える。
3. **戻すかどうか**: 手 4 が NG のまま 30 分続いた時、または NodeID が違う時。AI は止めて報告し、戻す（手 9）かどうかを 1 行で聞く。期限の後は戻さない（§4）。作り直しの前に止まった時、validator は前の版のまま動いている（手 2 の NG なら台本が `.env` を前の値へ戻している。手 3 が `up` の前に NG なら `.env` は新しい札のまま。手 3 は `.env` を書かない手なので戻さない）。その日の上げをやめるなら取りやめ（手 8。`up` なし。`.env` が既に前の値なら何も書かない）、続けるなら手 2 から打ち直す（手 1 の記録が古ければ手 1 から）、のどちらかを 1 行で聞く。
4. DB の移行・旗の削除など、1.2 の表で「当たった」項目がある版: 上げる前に、その内容と見積もりを 1 行で出して可否を聞く。

経営者の手作業は無い。

## 7. 今回（v1.14.2）の値

研究 U1 の調べ（一次ソースは `MetalBlockchain/metalgo` の release と tag）。

- **期限**: 2026-12-21（月）10:00 UTC（Mainnet）。release 本文に「All Mainnet nodes must upgrade before 10 AM UTC, December 21st 2026」。台本の `FYMG_ACTIVATION_UTC` にこの値。上げないと何が起きるかの具体的な記述は一次ソースに無い（強い方の「must」に従う）。
- **tag**: v1.14.0・v1.14.1 の tag は無い。v1.13.5 の次は v1.14.2 の 1 段。tag `v1.14.2` の `RELEASES.md` は上流の文章を含み、そこにある日付は Metal の日付ではない。
- **削除された旗**: `--benchlist-fail-threshold`・`--benchlist-min-failing-duration`。今の起動の旗は 7 つ（`network-id`・`public-ip`・`http-host`・`http-port`・`staking-port`・`log-level`・`data-dir`）で、v1.13.5 と v1.14.2 の両方に在る。削除された旗は使っていない（compose の `command` を読んだ。host の実際の起動の旗は手 0 が `check-compose-naming.sh` の command の MATCH で照らす）。
- **DB の版**: v1.4.5 のまま。DB の移行・再 bootstrap の記述は無い。例外は Firewood（場所が変わり再同期が要る）。この構成は Firewood を有効にしていない前提（host の設定での確認は、手 0 の command の MATCH に頼る。直接は確かめていない）。
- **空き容量**: 既定が絶対量から割合に変わった。空き 3% 未満で node が止まり、10% 未満で unhealthy。手 0・手 1 が、10% 以上と 10 GiB 以上を確かめる。
- **Go の版・plugin の version 45**: build 時の要件・subnet の VM を使わない構成では関係しない見込み（plugin の影響は推測で、原文の記述ではない）。
- **image**: Docker Hub。`v1.14.2` の実在と digest は GitHub に無く、手 1 の pull で確かめる。
- **戻し**: 初回は `.env` の値が `latest`（2026-10-05 時点）の見込みなので、digest で戻す形になる（手 1 が、動いている image の digest を控える）。
- **実施の記録（次の版のための型）**: 2026-12-09 に実施済み。v1.14.2 へ、手 0〜4 で上げた。作り直し（手 3 の開始）から手 4 の健全まで **42 秒**。NodeID は手 0 の控えと同じ（不変）、health は healthy。次の版も同じ手順で回し、手 4 の経過秒をこの行の形で足す。

## 8. 付録: 台本の試し方

台本は本物の host に向けて試さない。試験は、偽の `ssh`（PATH の先頭に置き、受けた命令を記録して、偽の host の中だけで流す）で、共通の道具 `safe-run`（`00_INFRA_TOOLS/safe-run` の `USAGE.md`）の中で流す。

- 試験の台本の置き場: 作業した AI のセッションの scratchpad の `u3/test-fy-mg.sh`（repo の外。台本の中身は repo に入れない）。
- 打ち方: `safe-run --write <worktree> -- bash <試験の台本> [台本の dir]`（台本の dir を省くと `~/.config/metal.freedom-yield.com/scripts/` を使う）。
- 中身: 守る性質 P1〜P8 ごとに、通る形と、台本の守りを外した写し（変異）で落ちる形を流す。

守る性質: P1 引数なしは host に何も打たない／P2 前提が欠け・空・想定外なら止まり次の手を打たない／P3 手 2 の確かめが期待の形でなければ `.env` を写しから戻し `up` を打たない／P4 手 4 は NodeID が違う・空なら OK を出さない／P5 手 9 は期限の後は打たない／P6 `.env` の `METAL_IMAGE_TAG` の行の外を読まない・書かない／P7 確認の旗が無く stdin は `/dev/null`／P8 戻しは `latest` を書かない・控えが欠け／空なら打たない。

## 9. 確かめられなかった所

- 新版の実際の起動の時間（記録に無い。手 4 の経過秒で初めて分かる）
- Docker Hub 上の `<新版>` の実在（手 1 の pull が確かめる）
- host の `.env` の実際の `METAL_IMAGE_TAG` の値（読んでいない。手 0 が読む）
- 実際の `docker compose --dry-run` の出力の形（4 行の形は `docs/DISASTER_RECOVERY.md` と過去の保守枠の記述による。台本は `DRY-RUN MODE -` の接頭辞と行末の秒数だけを許す。形が違って NG になったら、台本を通さず監督に見せる）
- 台本は偽の host でしか流していない（本物の host には 1 度も接続していない）
