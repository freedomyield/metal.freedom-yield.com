# サイトの約束の値と言い方を 1 か所に置く — 設計

- 日付: 2026-12-14
- 決めた人: 経営者（方針「ページ設計が悪いから食い違う。定義を 1 か所に」。2026-12-14）
- 見える化のページ: `2026-12-14-site-commitments-single-source-design.html`
- 監査の段: 1（サイトの表示）。足す門の試験だけは壊して落とす
- 使ったスキル: superpowers:brainstorming・coding-design（芯と design-sections.md）・design-view

## 1. 目的（なぜ）

公開サイトで、同じ約束（稼働を保証するか・返信の時間・incident の記録の期限・刻印の先のチェーンの言い方）が、ページごとに書き写されている。1 か所を直すと他の写しが残り、食い違いが公開に出る（12/11 に llms.txt だけ直して data のページが「保証あり」のまま残った）。
憲法の「コーディングの設計」の芯 1・2（2 か所以上で使う値は定義の場所 1 か所に名前を付けて置き、ページはその名前だけを使う）を、約束の値と言い方に当てはめる。

## 2. 目標・目標でないこと・失敗とみなすこと

- 目標
  - 下の 5 つの約束の値を、正本 1 か所（`site/_data/commitments.js`）に置く
  - 何度も出る約束の言い方は、辞書（`site/assets/js/i18n/{en,ja}.js`）の鍵 1 つに置き、ページはその鍵を引く
  - `llms.txt` を手書きをやめ、サイトの組み立てで同じ正本から作る
  - ページの元に約束の値を直に書いたら、機械の門で落とす
- 目標でないこと
  - サイトの全ての文を辞書に移すこと（今の要件は、食い違いが出た・出うる約束だけ）
  - 約束の中身を新しく作ること（値は経営者が 7 章で決める）
- 失敗とみなすこと
  - 正本を変えても、どこかのページや llms.txt に古い値が残る
  - 門が、直に書いた値を見逃す（壊して落として確かめる）

## 3. 約束の値（正本に置く物）と今の写し

| 名前（正本の鍵） | 値（7 章。経営者が承認） | 今、書かれている所 |
|---|---|---|
| `uptimeGuaranteed` | `false`（稼働は保証しない。稼働率は観測の値） | data（ja・en）は「validator の稼働は保証」、llms.txt（手元の main）は「保証しない」、selection-evidence（ja・en）は「契約の SLA は公開しない」 |
| `inquiryReplyBusinessHours` | `24`（日本の営業日） | commitments・inquiry・selection-evidence・subnet-pilot・sitemap（ja・en）は 24、委任のページの FAQ（辞書 `delegate.faq.a6`）は 48 |
| `incidentRecordHours` と `incidentRecordFrom` | `24`・`"resolution"`（解決から） | commitments（ja・en）は「解決から 24 時間」、data（ja・en）は「発生から 24 時間」 |
| `securityAckBusinessHours` | `48`（脆弱性の報告の受け取りの返事。問い合わせの返信とは別の約束） | security-posture（ja・en）・`SECURITY.md` |
| 刻印の先のチェーンの言い方（辞書の鍵 `claim.anchorChain`） | 「XPR Network（Antelope 系）に刻む。Metallicus は XPR Network を Metal の PulseVM 上の A-Chain へ移す予定で、まだ移っていない」（経営者の承認 2026-12-14） | about-metal・verify（ja・en）。今は「Metallicus は XPR Network を Metal の A-Chain と呼ぶ」（出典が無い） |

## 4. 案

| 案 | 中身 | 得 | 損 |
|---|---|---|---|
| **A（推奨）** | 値は `site/_data/commitments.js`、何度も出る言い方は辞書の鍵。ページは名前を引く。llms.txt も組み立てで作る。直に書いたら門で落とす | 直すのは 1 か所。既にある正本（`site.js`）と辞書の仕組みをそのまま使う。門で再発を止める | ページの文の中に `{{ … }}` が入り、元が少し読みにくくなる |
| B | 今の写しを全部手で直し、門だけ足す | 早い | 値を変える時はまた全部の写しを直す。根が残る |

A は既にあるサイトの作り（`site/_data/` の正本・`t` の辞書の引き方）に足すだけで、新しい仕組みを作らない。

## 5. 作り（7 つの節）

### 5.1 フレームワーク・既存の部品

- 使う: Eleventy の全体の値（`site/_data/*.js` はページから名前で読める）・辞書と `t` の絞り（`eleventy.config.mjs`。無い鍵は組み立てを止める）・`tests/site-build/test-site-build.sh`
- 新しいパッケージは足さない

### 5.2 定義の表

| 名前 | 置き場 |
|---|---|
| 約束の値 5 つ（3 章の表） | `site/_data/commitments.js`（正本。値ごとに 1 行の説明と、決めた日） |
| 何度も出る約束の言い方 | 辞書 `site/assets/js/i18n/{en,ja}.js` の `claim.*` の鍵。数は辞書に書かず `{inquiryReplyBusinessHours}` の形で正本の名前を書く |
| llms.txt の元 | `site/content/llms.txt.njk`（出口 `/llms.txt`） |
| 門が許す例外（約束でない時間の数） | 門の台本の頭の一覧（1 行ずつ理由つき。例: incident の重さの定義「24 時間以上ダウン」） |

### 5.3 Model・View・Controller

- Model: `commitments.js`（値）・辞書の `claim.*`（言い方）
- View: 各ページの `.njk`・`llms.txt.njk`（名前を引いて出すだけ）
- Controller: `eleventy.config.mjs` の絞り（辞書の文の `{名前}` を正本の値で埋める）

### 5.4 デザインパターン

無し（既にある「全体の値」と「辞書」の仕組みに値を足すだけ）

### 5.5 命名

- 値の名前に単位と基準を入れる: `inquiryReplyBusinessHours`・`securityAckBusinessHours`・`incidentRecordHours`・`incidentRecordFrom`・`uptimeGuaranteed`（真偽は `…ed`）
- 辞書の鍵は `claim.` で始める（`claim.anchorChain`・`claim.uptimeGuarantee`・`claim.inquiryReply` など）

### 5.6 横断の部品

- 辞書の文の `{名前}` を正本の値で埋める処理を、`eleventy.config.mjs` の `t` の絞りの中に 1 か所で置く（名前が正本に無ければ組み立てを止める）。埋めるのは `claim.` で始まる鍵だけ（辞書には、ブラウザの JS が埋める `{date}`・`{hours}` などが既にあるため、他の鍵には触らない）
- 門: `tests/site-content/test-commitment-literals.sh`（新。既にある `test-brand-order.sh` と同じ置き場・同じ形）。`site/content`・辞書・`SECURITY.md` を見る

### 5.7 部品の大きさとつなぎ目

| 部品 | 1 つの仕事 | つなぎ目 |
|---|---|---|
| `commitments.js` | 約束の値を持つ | 名前 → 値 |
| `t` の絞り（直す） | 辞書の文を引き、`{名前}` を正本の値で埋める | 鍵 → 文。正本に無い名前・辞書に無い鍵は組み立てを止める |
| `llms.txt.njk`（新） | llms.txt を正本と辞書から作る | 出口 `/llms.txt` |
| `test-commitment-literals.sh`（新） | ページの元に約束の値が直に書かれていないかを見る（数＋時間／hours、「A-Chain」、稼働の保証の言い方）。`SECURITY.md` の受け取りの時間が正本と同じかも見る | 見つけたら場所を出して落ちる。例外の一覧に無い物は全て落とす（安全な側） |

- `eleventy.config.mjs` の頭の「llms.txt は Eleventy が持たない」の注記を直す
- `public/llms.txt` は組み立ての出力になる（今の手書きの文は消える）

## 6. 確かめ方

- 組み立てた `public/` を grep して、3 章の古い言い方（「validator の稼働は保証」「48 時間以内に返信」「発生から 24 時間」「XPR Network を Metal の A-Chain と呼ぶ」）が 0 件
- 正本の値を 1 つ変えて組み立てると、全ての出る所が変わる（試験で 1 回やって戻す）
- 門を壊して落とす: ページの元に「48 時間」を 1 つ足すと門が落ちる・例外の一覧から 1 行消すと落ちる・`SECURITY.md` の数を変えると落ちる
- サイトの組み立ての試験（`tests/site-build`）が通る。見た目は変わらない（文の中身だけ）

## 7. 経営者が決めた値（12/11 の申し送りの 2〜4。2026-12-14 に推奨で承認）

| # | 何か | 決めた値 | 理由 |
|---|---|---|---|
| 2 | 稼働を保証するか | 保証しない（稼働率は観測の値として公開） | 保証の文書は無い。cycle 5 は 87.31%・約 100 時間の Critical の incident がある。無い保証を匂わせない |
| 3 | 問い合わせの返信の時間 | 24 時間（日本の営業日）。委任のページの FAQ の 48 を直す | 約束の正本のページ（commitments）が 24 時間で、営業日で既に土日祝を外している。約束を弱めない向き |
| 4 | incident の記録の期限の起点 | 解決から 24 時間。`docs/INCIDENT_RESPONSE.md` に「サイトの約束の値の正本は `site/_data/commitments.js`」の 1 行を足す | commitments の約束の側。INCIDENT_RESPONSE の SEV-3 の「復旧後」とも向きがそろう |

脆弱性の報告の受け取りの 48 時間（`securityAckBusinessHours`）は、問い合わせの返信とは別の約束なので、今の値のまま正本に置く（食い違いではない）。

## 8. AI の判断（読む時に確かめてください）

1. 正本に置くのは今の要件の 5 つだけ。サイトの他の数（cycle の日数など）は、今回は移さない
2. 数は辞書に書かず、辞書の文には正本の名前を書く（数の正本を 2 つにしない）
3. llms.txt は英語だけ（今と同じ）で、組み立ての出力にする
4. 門は例外の一覧に無い物を全て落とす作り（安全な側）。例外は 1 行ずつ理由を書く

## 9. 組み立てる人に任せる所

- ページの文の中で、名前を引く所と辞書の鍵にする所の切り分け（同じ言い方が 2 か所以上なら辞書の鍵、1 か所だけなら値の名前を文の中で引く）
- 門の正規表現の細かい形と、例外の一覧の中身
