# サイトの約束の値と言い方を 1 か所に置く — 実装の計画

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 公開サイトの約束の値 5 つを `site/_data/commitments.js` に、何度も出る言い方を辞書の `claim.*` の鍵に置き、全てのページと llms.txt がそこから出るようにし、直に書いた写しを門で落とす。

**Architecture:** Eleventy の全体の値（`site/_data/`）と辞書の `t` の絞り（`eleventy.config.mjs`）に足すだけ。`t` は `claim.` で始まる鍵の文の `{名前}` を `commitments.js` の値で埋める。llms.txt は `site/content/en/llms.txt.njk` から組み立てる。門は `tests/site-content/test-commitment-literals.sh`。

**Tech Stack:** Eleventy 3.1.8（Nunjucks）・Node の `node:test`・bash

**Spec:** `docs/superpowers/specs/2026-12-14-site-commitments-single-source-design.md`

## Global Constraints

- 監査の段 1（サイトの表示）。門の試験は壊して落とす（break-to-prove）
- 約束の値（経営者の承認 2026-12-14）: `uptimeGuaranteed: false`・`inquiryReplyBusinessHours: 24`・`incidentRecordHours: 24`・`incidentRecordFrom: "resolution"`・`securityAckBusinessHours: 48`
- 刻印の先のチェーンの言い方（経営者の承認 2026-12-14）: 日本語「XPR Network（Antelope 系）に刻む。Metallicus は XPR Network を Metal の PulseVM 上の A-Chain へ移す予定で、まだ移っていない」。英語は同じ意味（「The anchor is inscribed on the XPR Network (an Antelope-family chain). Metallicus plans to move the XPR Network onto PulseVM on Metal as its A-Chain; that move has not happened yet.」）
- 数は辞書に書かない。辞書の `claim.*` の文には `{正本の名前}` を書く
- `{名前}` を埋めるのは `claim.` で始まる鍵だけ。他の鍵の `{date}`・`{hours}` などはブラウザの JS が埋める物なので触らない
- 新しいパッケージは足さない。既存の lint・試験の設定ファイルは書き換えない（hook が止める）
- `public/` は組み立ての出力で、commit に含める（`npm run build` の後に `tests/site-build/test-site-build.sh` が通ること）
- インラインの `style="..."` は使わない（CSP）
- 公開 repo。本人の値・host の識別子を書かない
- 使うスキル: coding-design（芯）・break-to-prove（門の試験）

## Review Focus

1. 英語と日本語で同じ約束が違う数になる（片方の辞書だけ数を直に書く）→ 両言語とも `{名前}` で、組み立ての出力で両方同じ数が出ること（Task 2 の確かめ）
2. `claim.*` の文に正本に無い名前（打ち間違い `{inquiryReplyHours}` など）→ 組み立てが止まること（Task 1 の試験）
3. `claim.` 以外の鍵の `{date}` が埋められて壊れる → そのまま残ること（Task 1 の試験）
4. llms.txt の他の文（API・上限の数など）が組み立てで変わる → 稼働の保証の文と A-Chain の言い方以外は今の llms.txt と同じ（Task 3 の差分の確かめ）
5. 門が例外の一覧の外の「24 時間」を見逃す・例外を 1 行消しても通る → 壊して落とす（Task 4）

---

### Task 1: 約束の値の正本と、`t` の絞りで埋める

**Files:**
- Create: `site/_data/commitments.js`
- Modify: `eleventy.config.mjs`（`translateKey` の隣に `fillClaimText` を足し、`t` の絞りで `claim.` の鍵の時だけ使う）
- Modify: `site/assets/js/i18n/en.js`・`site/assets/js/i18n/ja.js`（`claim.*` の鍵を足す）
- Test: `tests/site-layout/commitments.test.mjs`（新）・`tests/site-layout/test-commitments.sh`（新。`node --test` の包み。`test-document-entry.sh` の形）

**Interfaces:**
- Produces: `site/_data/commitments.js` の default export（Global Constraints の 5 つの名前と値。各行に日本語の 1 行の説明と「2026-12-14 経営者」）
- Produces: `export function fillClaimText(text: string, commitments: object, key: string): string` — `{名前}` を値で埋める。名前が `commitments` に無ければ `Error`（メッセージに鍵と名前）。真偽の値は埋めない（真偽を文にするのは辞書の言い方の側）
- Produces: 辞書の鍵（en・ja の両方）: `claim.uptimeGuarantee`（稼働は保証しない。稼働率は観測の値）・`claim.inquiryReply`（日本の営業日 `{inquiryReplyBusinessHours}` 時間以内に初回の返信）・`claim.incidentRecord`（SEV-1・SEV-2 は解決から `{incidentRecordHours}` 時間以内に記録）・`claim.securityAck`（日本の営業日 `{securityAckBusinessHours}` 時間以内に受け取りを返す）・`claim.anchorChain`（Global Constraints の言い方）。短い形が要るページ（sitemap の注など）のために `claim.inquiryReplyShort` を足してよい

- [ ] **Step 1: 失敗する試験を書く** — `tests/site-layout/commitments.test.mjs`:
  - `fillClaimText('営業日 {inquiryReplyBusinessHours} 時間', {inquiryReplyBusinessHours: 24}, 'claim.x')` が `'営業日 24 時間'`
  - `fillClaimText('{nope}', {}, 'claim.x')` が例外で、メッセージに `nope` と `claim.x`
  - 本物の辞書で: en・ja の全ての `claim.*` の鍵を `fillClaimText` に通して例外が出ず、結果に `{` が残らない
  - 本物の辞書で: `claim.` 以外の鍵の値は `t` を通しても変わらない（`{date}` を含む鍵を 1 つ選んで比べる）
  - 本物の正本で: 5 つの名前と値が Global Constraints と同じ
- [ ] **Step 2: 流して落ちるのを見る** — `bash tests/site-layout/test-commitments.sh` → FAIL（`fillClaimText` が無い）
- [ ] **Step 3: 作る** — `commitments.js`・`fillClaimText`・`t` の絞りの直し（`key.startsWith("claim.")` の時だけ埋める）・辞書の鍵
- [ ] **Step 4: 流して通るのを見る** — `bash tests/site-layout/test-commitments.sh` → `RESULT: PASS`。`node --test tests/site-layout/translate.test.mjs` も PASS
- [ ] **Step 5: 壊して落とす** — `t` の絞りの `startsWith` の条件を外す（全ての鍵を埋める）と「`claim.` 以外は変わらない」の試験が落ちることを 1 回見て戻す。報告に書く
- [ ] **Step 6: commit**

### Task 2: ページを正本と辞書から出す

**Files:**
- Modify（ja・en の両方）: `site/content/{ja,en}/commitments.njk`・`inquiry.njk`・`selection-evidence.njk`・`subnet-pilot.njk`・`sitemap.njk`・`data.njk`・`security-posture.njk`・`about-metal.njk`・`verify.njk`
- Modify: 辞書の `delegate.faq.a6`（en・ja）→ 返信の時間を `claim.inquiryReply` に寄せる（48 を消す）。ページが `delegate.faq.a6` を引いている所はそのまま
- Modify: `docs/INCIDENT_RESPONSE.md`（開示の節に 1 行: 「公開サイトの約束の値の正本は `site/_data/commitments.js`（incident の記録は SEV-1・SEV-2 とも解決から 24 時間以内）」）
- Modify: `public/`（`npm run build` の出力）

**Interfaces:**
- Consumes: Task 1 の `commitments`（ページから `{{ commitments.inquiryReplyBusinessHours }}` で引ける）と `claim.*` の鍵（`{{ "claim.inquiryReply" | t }}`）

- [ ] **Step 1: 古い言い方が今の出力にあることを数える**（直した後に 0 になる物）:
  `grep -rlE "validator の稼働は保証|only for the validator they describe|validator 本体の uptime のみ保証|48 時間以内に返信|within 48 hours on Japanese business days|発生から 24 時間|within 24 hours of an incident|Metal の A-Chain と呼|calls the XPR Network Metal's A-Chain" public --include=*.html` の件数を控える
- [ ] **Step 2: ページの直し** — 約束の数・言い方の写しを、同じ言い方が 2 か所以上なら `claim.*` の鍵、1 か所だけの文の中の数なら `{{ commitments.名前 }}` に替える。data のページの稼働の文は `claim.uptimeGuarantee` の向き（保証しない）、data の incident の更新の文は「解決から」に、about-metal・verify の A-Chain の文は `claim.anchorChain` に。incident の重さの定義（「24 時間以上ダウン」）と開示の 15 分は約束の値ではないので触らない
- [ ] **Step 3: 組み立てる** — `npm run build`
- [ ] **Step 4: 確かめる** — Step 1 の grep が 0 件。`grep -c "24" ` ではなく、ja と en の commitments・inquiry・delegate の出力に同じ数（24）が出ていることを目で 1 回ずつ見る。`bash tests/site-build/test-site-build.sh`・`bash tests/site-content/test-site-content.sh`・`bash tests/site-pages/` の該当の試験が通る
- [ ] **Step 5: 正本を変えて全部変わるかを 1 回見る** — `inquiryReplyBusinessHours` を一時的に 25 にして組み立て、`grep -rl "25 時間\|25-hour\|25 hours" public --include=*.html` が直したページ全てに当たることを見て、24 に戻して組み立て直す。報告に書く
- [ ] **Step 6: commit**（ソースと `public/` を一緒に）

### Task 3: llms.txt を組み立てで作る

**Files:**
- Create: `site/content/en/llms.txt.njk`（front matter: `permalink: /llms.txt`・レイアウト無し・collections に入れない。本文は今の `public/llms.txt` の文を写し、稼働の保証の文を `claim.uptimeGuarantee` に、A-Chain の言い方があれば `claim.anchorChain` に替える）
- Modify: `eleventy.config.mjs` の頭の注記（「llms.txt は Eleventy が持たない」を外す）
- Modify: `public/llms.txt`（組み立ての出力になる）
- 確かめが要るなら: `en.11tydata.js` の既定（`buildPageData("en")`）が llms.txt に HTML の値を足さないこと

**Interfaces:**
- Consumes: Task 1 の `claim.uptimeGuarantee`・`claim.anchorChain`

- [ ] **Step 1: 今の llms.txt を控える** — `cp public/llms.txt <scratchpad>/llms.before.txt`
- [ ] **Step 2: 作る**
- [ ] **Step 3: 組み立てて差分を見る** — `npm run build` の後、`diff <scratchpad>/llms.before.txt public/llms.txt` の違いが、稼働の保証の文（と A-Chain の文があればそれ）だけであること。文字コード・改行・末尾の改行も同じ
- [ ] **Step 4: 試験** — `bash tests/site-build/test-site-build.sh` と `tests/site-pages/test-page-institutions.sh`（llms.txt への link を見る）が通る
- [ ] **Step 5: commit**

### Task 4: 写しを落とす門

**Files:**
- Create: `tests/site-content/test-commitment-literals.sh`（`test-brand-order.sh` と同じ形: 頭の注記・`CHAIN: none`・自己試験つき）

**Interfaces:**
- Consumes: Task 1 の `commitments.js`（`securityAckBusinessHours` の値を `node -e` で読む）

- [ ] **Step 1: 門の規則を書く**（台本の頭の定数と例外の一覧）:
  - 見る所: `site/content/**/*.njk` と辞書 `site/assets/js/i18n/{en,ja}.js` の `claim.` 以外の鍵の値
  - 落とす形: 数＋「時間」／「hours」／「-hour」（全角・半角の空白の有無を問わず）・`A-Chain` の文字・稼働の保証の言い方（`uptime 保証`・`稼働は保証`・`uptime guarantee` で否定の語を伴わない物）
  - 例外の一覧: 1 行ずつ「ファイル:合う文字列: 理由」。少なくとも incident の重さの定義（`incidents.njk` の「24 時間以上ダウン」と en の同じ所）。他は実際に流して出た物を 1 件ずつ見て、約束の値でない物だけ理由つきで足す（約束の値なら Task 2 に戻して直す）
  - `SECURITY.md` の受け取りの時間の数が `securityAckBusinessHours` と同じこと
  - 例外の一覧に無い物は全て落とす。見る所のファイルが 0 件なら落とす（空振りを緑にしない）
- [ ] **Step 2: 流して通るのを見る** — `bash tests/site-content/test-commitment-literals.sh` → `RESULT: PASS`
- [ ] **Step 3: 壊して落とす（自己試験に入れる）** — 写しの dir で次の 3 つがそれぞれ FAIL になる: (a) ページの元に「48 時間」を 1 つ足す (b) 例外の一覧から incident の重さの行を消す (c) `SECURITY.md` の 48 を 72 にする。期待どおりに落ちたら PASS と数える
- [ ] **Step 4: 全体の試験の名簿に入ることを確かめる** — `bash tests/run-all-tests.sh --pattern='test-commitment-literals.sh'` で 1 件走って PASS
- [ ] **Step 5: commit**

## 終わりの確かめ（統合の時に 1 回）

- 全体の試験は CI の 1 回だけ（memory の決まり）。手元では各 Task の試験と `test-site-build.sh` まで
- 設計書の 6 章の 4 項目が全て済んでいること
