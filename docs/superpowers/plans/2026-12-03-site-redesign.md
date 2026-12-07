# 公開サイトの作り直し Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `public/` の 42 ページを Eleventy で 1 か所の素から組み立て、トップを「触って確かめる毎日の記録」に、機関向けを 4 つの型に作り直す。公開データは 1 バイトも変えない。

**Architecture:** 素は `site/`、出力は `public/`（Eleventy は出力の dir を消さない。`public/api/`・`.well-known/`・`status/`・`llms.txt`・`robots.txt` は素に入れず触らない）。生成した HTML も commit し、CI が「素から作った結果と `public/` が同じ」を確かめる。画面の JS は ES modules をそのまま読み（バンドラー無し）、build でファイル名に中身のハッシュを入れる。

**Tech Stack:** Eleventy 3.1.x（Nunjucks）・subset-font・Node（`.nvmrc` で固定。手元は v26）・`node:test`（Node 内蔵の試験。新しい依存を足さない）・Leaflet（既存）・素の CSS と ES modules

**Spec:** `docs/superpowers/specs/2026-12-03-site-redesign-design.md`（以下「設計書」。章の番号はこの文書の章）

## Global Constraints

- 監査の段: 段 1（設計書 10 章）。確認役・変異の網は置かず、機械の門を毎回走らせる。デプロイの前の監査は 1 回
- CSP: インラインの `style=""`・`<style>`・インラインの `<script>` を書かない。外の CDN から読まない（設計書 C1）
- 公開データ: `public/api/`・`public/.well-known/`・`public/status/`・`public/llms.txt`・`public/robots.txt` の中身を変えない（例外は Task 11 の `llms.txt` の 1 行だけ）
- 既存の URL（HTML のページ・api・.well-known・`/assets/og.svg`・`manifest.json`・`sw.js`）を全て残す。新しいページは `/institutions/`・`/ja/institutions/` だけ
- ブランド名は「Metal Freedom Yield」。最上級・誇張の語を書かない。自己 stake を隠さない
- 英語のページに日本語を 1 字も出さない。`<details>` には必ず `<summary>`
- 開示の文書の文は書き換えない。型に移す時は、見出しの区切りと条の番号だけ
- 定数・パスは設計書 7.2 の置き場だけに書く（coding-design の芯）
- 作業は worktree の枝 `feat/site-redesign` で。push・deploy は 12/7 13:00 JST の転換の後、経営者の 1 行の承認で（憲法 6 章 #1）。host の台本（`scripts/gen-evidence.sh`）の変更も転換の後
- commit の末尾: `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`。`git commit -n`・`--no-verify` を使わない
- `/tmp` に書かない。一時の物は worktree の中の無視されたフォルダかセッションの scratchpad

## Review Focus

1. **観測が古い・JSON が取れない時に「稼働中」と出る** → 「未確認」か「観測が遅れています」に倒れること（Task 5 の `deriveLiveState` の試験）
2. **画面の `data-source-pointer` が JSON に無い項目を指す**（JSON の項目名が変わった時に、数字が空になるのに門が緑） → build の後に全 HTML の file＋pointer の組を、書き手の語彙で照らす門（Task 11）
3. **刻印のアカウント名が引き出しから漏れる**（新しい項目名で入ってきた時を含む） → 伏せる一覧を schema から洗い、`/verify/` 以外で一覧の項目が出ないこと（Task 8 の試験）
4. **英語のページに日本語が出る**（JS が出す言葉・`<summary>` の欠け・日付の書式を含む） → 生成した HTML の門（Task 3）と、`i18n.js`・`format.js` の試験（Task 5）
5. **peer 0 の日・行の欠けた日・想定外の `container_status`** → 重い・データ無し・未確認に分かれること（Task 7 の `classifyDay` の試験）

---

### Task 1: プレビュー（経営者の依頼の 2）

**Files:**
- Create: `docs/superpowers/previews/2026-12-03-site-redesign/home.html`・`policy.html`・`preview.css`・`preview.js`・`data/*.json`（公開の JSON の写し 5 つ）

**Interfaces:**
- Produces: 決め直した色・文字・言葉（Task 2 の `tokens.css` と Task 3 の辞書の元）

- [ ] **Step 1:** `curl` で公開の `validator.json`・`uptime-recent.json`・`uptime-cycles.json`・`node-health-recent.json`・`anchor-history.jsonl` を `data/` に写す（読むだけ。15 分以内に再取得しない）
- [ ] **Step 2:** `home.html`（暗い・設計書 6.4 の配置・記録の帯は本物の写しのデータで描く・なぞると日の値が出る）と `policy.html`（明るい・規程の型。中身は今の `public/ja/pledge/index.html` の文）を作る。色・文字は設計書 6.2・6.3
- [ ] **Step 3:** dataviz の `validate_palette.js` で状態の色を暗い地・明るい地の両方で通す。FAIL は近い値へ寄せる
- [ ] **Step 4:** Playwright で 1440×900 と 390×844 の 2 つの大きさで撮り、自分で見て直す（字の重なり・はみ出し・焦点の枠）。写しは scratchpad へ移し、`.playwright-mcp/` を空にする
- [ ] **Step 5:** 経営者に画像のパスを渡し、決め直す所を聞く。答えを設計書 6.2・6.3・6.10 に反映し、設計書と見える化のページを同じ commit で直す
- [ ] **Step 6:** Commit（preview の dir と設計書）

### Task 2: Eleventy の骨組みと build の一致の門

**Files:**
- Create: `package.json`・`package-lock.json`・`.nvmrc`・`eleventy.config.js`・`site/_data/site.js`・`tests/site-build/test-site-build.sh`
- Modify: `.github/workflows/validate.yml`（`tests` job の前に `site-build` job）・`.github/workflows/ci-main.yml`（同じ job。CI の門は両方に置く決まり）・`.gitignore`（`node_modules/`）

**Interfaces:**
- Produces: `npm run build`（= `eleventy`）・`npm run check:build`（build して `git diff --exit-code -- public` を出す）

- [ ] **Step 1:** `tests/site-build/test-site-build.sh` を書く: `npm ci` → `npm run build` → `git status --porcelain -- public` が空なら PASS。break-to-prove として、試験の中で生成済みの 1 ファイルに 1 字足した写しの作業ツリーで同じ判定を回し、FAIL を見せる（作業ツリーは試験が作る一時の git worktree。後で消す）
- [ ] **Step 2:** 走らせて落ちることを見る（`package.json` が無い）
- [ ] **Step 3:** `@11ty/eleventy@3.1.8` を devDependencies に固定、`eleventy.config.js` は入力 `site`・出力 `public`・`templateFormats: ["njk","md"]`・出力の dir を消す設定を入れない。`site/_data/site.js` は `{ langs: ["en","ja"], origin: "https://metal.freedom-yield.com" }`
- [ ] **Step 4:** 試験が通ることを見る。`public/api/` の `git status` が空であることも見る
- [ ] **Step 5:** workflows に `actions/setup-node`（`node-version-file: .nvmrc`）と `npm ci` と試験を足す。`act` は使わず、yaml の構文を `python3 -c 'import yaml…'` で確かめる
- [ ] **Step 6:** Commit

### Task 3: 型・ナビ・辞書と、英語のページの門

**Files:**
- Create: `site/_data/pages.js`・`site/_data/nav.js`・`site/_data/i18n/en.json`・`ja.json`・`site/_layouts/base.njk`・`theme-instrument.njk`・`theme-paper.njk`・`site/_includes/nav.njk`・`footer.njk`・`tests/site-lang/test-site-lang.sh`・`tests/site-lang/check-site-lang.mjs`

**Interfaces:**
- Produces: `pages.js` は `[{ slug: "pledge", type: "policy", theme: "paper", group: "commitments", urlEn: "/pledge/", urlJa: "/ja/pledge/" }, …]`（設計書 5.4 の表の全行。`type` は `home|guide|record|hub|scorecard|policy|ledger|changelog|document`、`theme` は `instrument|paper`、`group` は `evidence|commitments|risk|contact|null`）。ページの素は front matter に `slug` だけを書き、型・明るさは `pages.js` から引く
- Produces: `base.njk` は `<html lang="{{ lang }}">`・`<body data-theme="{{ theme }}" data-page="{{ slug }}">`

- [ ] **Step 1:** `check-site-lang.mjs` を書く: `public/` の英語の HTML（`/ja/` 以外。`status/` を除く）の本文と属性の値に `[぀-ヿ一-鿿]` が 1 つでもあれば、ファイルと行を出して exit 1。`<details>` の直後の要素が `<summary>` でなければ exit 1。試験の台本は、正しい写しで PASS、`詳細` を足した写しで FAIL、`<summary>` を抜いた写しで FAIL の 3 つを見せる
- [ ] **Step 2:** 走らせて今の `public/` で結果を見る（今の英語のページに混入があれば、それを 1 行ずつ報告に書く。直すのは Task 4 で型に移す時）
- [ ] **Step 3:** 型・ナビ・フッターを書く。ナビは設計書 5.1、フッターは 5.2 の木の全体。言語の切り替えは、同じ `slug` の他の言語の URL へ
- [ ] **Step 4:** `npm run build` で空の型の試しのページを 1 枚作り、門を通す。試しのページは commit 前に消す
- [ ] **Step 5:** Commit

### Task 4: トークン・書体・状態の色の門

**Files:**
- Create: `site/assets/css/tokens.css`・`base.css`・`theme-instrument.css`・`theme-paper.css`・`site/assets/fonts/`（Archivo・BIZ UDPGothic の元と `OFL.txt`）・`scripts/site/build-fonts.mjs`・`scripts/site/check-palette.mjs`・`tests/site-palette/test-site-palette.sh`

**Interfaces:**
- Consumes: Task 1 で決め直した値
- Produces: CSS の変数 `--instrument-*`・`--paper-*`・`--status-good|serious|nodata|unknown`・文字の段 `--step-0`〜`--step-7`（14〜61px）

- [ ] **Step 1:** `check-palette.mjs` は `tokens.css` から状態の色と地の色を読み、dataviz の `validate_palette.js` を暗い地・明るい地で走らせ、FAIL があれば exit 1。試験で、`--status-good` を地と同じ色にした写しで FAIL を見せる
- [ ] **Step 2:** `build-fonts.mjs` は `public/` の生成した HTML の全文字（両言語）を集め、subset-font で `public/assets/fonts/biz-udpgothic-{400,700}.<hash>.woff2` を作る。Archivo は可変の woff2 をそのまま写す。`npm run build` の後に走る（`package.json` の `postbuild`）
- [ ] **Step 3:** トークンを書き、門を通す
- [ ] **Step 4:** Commit

### Task 5: 横断の部品（取得・書式・言葉・計算）

**Files:**
- Create: `site/assets/js/constants.js`・`feed-urls.js`・`feed-client.js`・`format.js`・`i18n.js`・`derived-values.js`・`tests/site-js/test-site-js.sh`・`tests/site-js/*.test.mjs`

**Interfaces:**
- `fetchFeed(name: "validator"|"uptimeRecent"|"uptimeCycles"|"nodeHealthRecent"|"anchorHistory") -> Promise<object|object[]>`（同じページで 1 回だけ取る。`anchorHistory` は JSONL を配列に）
- `readPointer(doc: object, pointer: string) -> unknown`（RFC 6901。`~0`・`~1` を解く。無ければ `undefined`）
- `formatPercent(value: number, lang) -> string`・`formatDate(isoUtc: string, lang) -> string`・`formatAgo(seconds: number, lang) -> string`
- `t(key: string, lang) -> string`（辞書に無い鍵は例外を投げる。英語の時に日本語の辞書を引かない）
- `deriveLiveState(validator: object, nowUnix: number) -> { state: "active"|"unconfirmed"|"stale", reasons: string[] }`（設計書 6.7 の 3 条件。欠け・想定外は `unconfirmed`、`observedAt` が 20 分超は `stale`）
- `deriveCycleNumber(cycles: object[], validator: object) -> number|null`・`deriveDaysLeft(validator: object, nowUnix: number) -> number|null`
- 定数: `LIVE_REFRESH_SECONDS = 60`・`OBSERVATION_STALE_SECONDS = 1200`・`MOBILE_STRIP_DAYS = 30`・`REWARD_UPTIME_PCT = 80.0`・`MASKED_FIELD_NAMES`（Task 8 で埋める）

- [ ] **Step 1:** 試験を書く: `readPointer` の `/stake/self`・`/bootstrap/pChain`・無い道・`~1` の入った鍵／`deriveLiveState` の 5 通り（全て揃う＝active、`cChain` false、`observedAt` 21 分前＝stale、`endTime` を過ぎた、`bootstrap` が無い＝unconfirmed）／`deriveCycleNumber` の合う時と合わない時（null）／`formatDate` の en が ASCII だけであること／`t` の無い鍵で例外
- [ ] **Step 2:** 落ちることを見る
- [ ] **Step 3:** 実装する（各ファイル 1 つの仕事。DOM に触らない）
- [ ] **Step 4:** 通ることを見る。`deriveLiveState` の 3 条件のどれか 1 つを外した写しで、試験が落ちることを見せる（break-to-prove）
- [ ] **Step 5:** Commit

### Task 6: 今の状態の帯（`live-status.js`）

**Files:** Create `site/assets/js/live-status.js`・`site/_includes/live-status.njk`・`site/assets/css/live-status.css`・試験 `tests/site-js/live-status.test.mjs`

**Interfaces:**
- Consumes: `fetchFeed`・`deriveLiveState`・`deriveCycleNumber`・`deriveDaysLeft`・`formatAgo`・`t`
- Produces: `mountLiveStatus(rootElement: HTMLElement, lang) -> { stop(): void }`（60 秒ごとに取り直し、1 秒ごとに「N 秒前」を数える。取れない時は最後の値を「未確認」として残す）

- [ ] **Step 1:** 試験（偽の DOM は `node:test` の中で最小の object を渡す。表示の文字列を返す純関数 `buildLiveStatusText(state, lang)` を分けて試す）: active・stale・unconfirmed の 3 つの文、英語の文に日本語が無い
- [ ] **Step 2〜4:** 落ちる → 実装 → 通る
- [ ] **Step 5:** Commit

### Task 7: 記録の帯（`record-strip.js`）

**Files:** Create `site/assets/js/record-strip.js`・`site/_includes/record-strip.njk`・`site/assets/css/record-strip.css`・試験 `tests/site-js/record-strip.test.mjs`

**Interfaces:**
- `classifyDay(entry: object|undefined) -> "good"|"serious"|"nodata"|"unknown"`（設計書 7.2「日の状態の決め方」: 行が無い・項目が null → `nodata`、`container_status === "running" && peer_count > 0` → `good`、`peer_count === 0` か `running` 以外の既知の値 → `serious`、型が想定外 → `unknown`）
- `buildStripModel({ uptimeCycles, uptimeRecent, nodeHealthRecent, anchorHistory, validator }, nowUnix) -> { cycles: CycleBlock[], days: DayMark[], cumulative: CumulativePoint[], current: { startUnix, endUnix } }`（日の色は `nodeHealthRecent` だけ、累積の線は `uptimeRecent.uptime_pct` を `period_start_unix` ごとに切る。刻印は cycle 3 から、それより前は `anchor: null`）
- `renderRecordStrip(root: HTMLElement, model, { size: "compact"|"full", lang }) -> void`（SVG。矢印のキー・なぞる・cycle を押す・「表で見る」。`aria-live="polite"` の 1 か所に日の値）

- [ ] **Step 1:** 試験: `classifyDay` の 6 通り（running＋peer 261＝good、peer 0＝serious、`stopped`＝serious、行なし＝nodata、peer null＝nodata、`container_status: 42`＝unknown）／`buildStripModel` に 2026-09-25〜09-29 の実データの写し（Task 1 の `data/`）を渡し、09-25〜09-28 が serious、累積の線が 09-29 で 85.195 になる／cycle 1・2 の `anchor` が null／cycle が変わる所で累積の線が切れる
- [ ] **Step 2〜4:** 落ちる → 実装 → 通る。`peer_count === 0` の判定を外した写しで、試験が落ちることを見せる
- [ ] **Step 5:** Playwright で `/journal/` の写しを開き、矢印のキーで日が動き、読み上げの領域が変わることを確かめる（Task 10 の後でもよい）
- [ ] **Step 6:** Commit

### Task 8: 出所の引き出し（`source-drawer.js`）

**Files:** Create `site/assets/js/source-drawer.js`・`site/_includes/source-drawer.njk`・`site/assets/css/source-drawer.css`・`scripts/site/list-masked-fields.mjs`・試験 `tests/site-js/source-drawer.test.mjs`

**Interfaces:**
- `maskFields(doc: unknown, maskedNames: string[]) -> unknown`（深く写し、名が一覧にある項目の値を `t("drawer.maskedValue")` に替える）
- `buildDrawerModel({ fileName, pointer, doc, derived?: { inputs: string[], formula: string } }, { page, lang }) -> { url, observedAt, prettyJson, highlightLine, derived }`（`page === "verify"` の時だけ伏せない）
- `openSourceDrawer(trigger: HTMLElement) -> void`（取り直し → 失敗なら URL だけ／Esc で閉じ、焦点を `trigger` に戻す）
- 数字の要素の形: `<button class="source-value" data-source-file="validator.json" data-source-pointer="/stake/self" data-format="metal">`（中の数字は JS が同じ組から描く。HTML に数字を書かない）

- [ ] **Step 1:** `list-masked-fields.mjs` は `public/api/*.schema.v*.json` を読み、名か説明に刻印のアカウントを表す項目（`signing_actor` など）を一覧にして出す。出力を確かめ、`constants.js` の `MASKED_FIELD_NAMES` に書く（理由を報告に 1 行）
- [ ] **Step 2:** 試験: `anchor-history` の写しで、`page: "home"` の時に一覧の項目の値が全て伏せられ、元の値の文字列が出力のどこにも無い／`page: "verify"` では伏せない／入れ子の配列の中の項目も伏せる／`highlightLine` が pointer の行を指す
- [ ] **Step 3〜5:** 落ちる → 実装 → 通る。伏せる処理を外した写しで落ちることを見せる
- [ ] **Step 6:** Commit

### Task 9: 機関向けのページ（ハブと 4 つの型）

**Files:**
- Create: `site/_layouts/hub.njk`・`scorecard.njk`・`policy.njk`・`ledger.njk`・`changelog.njk`・`document.njk`・`site/assets/css/doc-*.css`・`site/assets/css/print.css`・`site/content/{en,ja}/{institutions,selection-evidence,subnet-readiness,subnet-pilot,reference-architecture,pledge,commitments,decommission,continuity,jurisdiction,risk-disclosure,security-posture,incidents,inquiry,about-metal,data,verify,sitemap}.njk`
- Modify（JS を移す）: `public/assets/incidents.js` の中身 → `site/assets/js/incidents.js`
- Test: `tests/site-content/test-site-content.sh`

**Interfaces:**
- Consumes: `pages.js`・型・辞書・`source-drawer` の数字の形
- Produces: 各ページの front matter `{ slug, updated: "YYYY-MM-DD", version?: "vX.Y", summary }`（ハブが `summary`・`updated` を並べる）

- [ ] **Step 1:** `test-site-content.sh` を書く: 今の main の `public/<page>/index.html` から本文の文（`<main>` の中の文字だけ、空白を詰める）を取り出し、生成した同じページの本文に、その文が全て順に入っていることを照らす（開示の文を書き換えていない証拠）。見出しの英語を日本語にするなど、型に合わせて変えた文は、試験の中の「変えた文の表」に旧と新を並べた時だけ通す
- [ ] **Step 2:** 1 ページ（`pledge` の両言語）を規程の型に移し、試験を通す。今の写真・白い箱の題は持ち込まない
- [ ] **Step 3:** 残りのページを設計書 5.4 の型に移す（同じ試験を全ページに）。条の区切りの細かい当てはめは担当に任せる（設計書 12 章）
- [ ] **Step 4:** ハブ `/institutions/` を作る（4 つのまとまり・型の札・`updated`・`summary`・下に「機械で読む方へ」）
- [ ] **Step 5:** Commit（ページごとでも可）

### Task 10: Metal ユーザー向けのページ（ホーム・委任・記録・ネットワーク・404）

**Files:**
- Create: `site/content/{en,ja}/{index,delegate,journal,network,404}.njk`・`site/assets/js/page-home.js`・`page-delegate.js`・`page-journal.js`・`page-network.js`・`reward-calculator.js`・`peer-map.js`・`network-charts.js`
- Modify（式を変えずに移す）: `public/assets/main.js` の報酬の計算 → `reward-calculator.js`、`public/assets/peer-map.js`・`network.js`・`journal.js` → 同名の新しい部品
- Test: `tests/site-js/reward-calculator.test.mjs`

**Interfaces:**
- `calculateReward(input: { amountMetal: number, periodDays: number, uptimePct: number, feePct: number, … }) -> { … }`（引数と戻り値の形は今の `main.js` の計算をそのまま写す。名前だけ設計書 7.5 に合わせる）
- 入口の JS は「どの部品をどの要素に付けるか」だけ（設計書 7.3）

- [ ] **Step 1:** 試験: 今の `main.js` の計算に 3 通りの入力（10,000 METAL・30 日 など今の画面の既定と、最小 25、最大 3,000,000）を入れた値を先に記録し、`calculateReward` が同じ値を返すこと
- [ ] **Step 2〜4:** 落ちる → 移す → 通る
- [ ] **Step 5:** 5 つのページを書く（ホームは設計書 6.4、委任は手順・計算機・よくある質問）。ホームの 3 つの数字は `source-value` の形で、HTML に数字を書かない
- [ ] **Step 6:** Commit

### Task 11: 届ける形（ハッシュの名・sw・deploy・古いファイル・公開の目録・門）

**Files:**
- Create: `scripts/site/hash-assets.mjs`・`site/sw.njk`・`scripts/site/check-source-pointers.py`・`tests/site-pointers/test-site-pointers.sh`
- Modify: `.github/workflows/deploy.yml`（cache-bust の段を消す）・`public/llms.txt`（Optional に `/institutions/` の 1 行）・`deploy/publication.json`（必要なら。`tests/publication-registry/` の答えに従う）
- Delete: `public/assets/hero-3d/`・`bg-3d.js`・`vendor/three.module.min.js`・`hero-3d-bg.svg`・`hero-images/`・`photos/`・`fonts/montserrat.woff2`・`public/styles.css`・`public/assets/main.js`・移し終えた旧 JS

**Interfaces:**
- `hash-assets.mjs`: `public/assets/{css,js}/` のファイルを `<名>.<sha256 の頭 8 字>.<拡張子>` に替え、HTML の `src`・`href` と JS の `import` の文字列を書き換える（`postbuild`。同じ入力で同じ出力）
- `check-source-pointers.py`: 生成した全 HTML の `data-source-file`＋`data-source-pointer` の組が、`check-field-contracts.py` と同じ書き手の語彙（例のファイル・schema・live の写し）で解けること。解けなければ exit 1

- [ ] **Step 1:** `test-site-pointers.sh`: 正しい組で PASS、`/stake/selff` に変えた写しで FAIL
- [ ] **Step 2〜3:** 落ちる → 実装 → 通る
- [ ] **Step 4:** `hash-assets.mjs` を書き、`npm run build` を 2 回して `public/` の差が無いこと（決定的であること）を見る
- [ ] **Step 5:** `sw.njk` で `sw.js` を作る。事前に読む一覧は build の出力から、`CACHE_VERSION` は中身のハッシュ、`/status/` と `/api/*` の network-only は今の決まりのまま
- [ ] **Step 6:** 消す前に、消すファイルごとに `git grep -n <ファイル名> -- ':!docs'` が 0 件であることを見る。0 件でない物は消さず報告に書く
- [ ] **Step 7:** deploy.yml の cache-bust の段を消す。`tests/deploy/`・`tests/publication-registry/`・`tests/agent-readability/`・`tests/apply-external-link-attrs/`・`scripts/check-field-contracts.py` を走らせて全て通す
- [ ] **Step 8:** Commit

### Task 12: 画面の確かめと、デプロイの前の監査

**Files:** Create `tests/site-pages/check-pages.mjs`（Playwright の MCP で回す手順の一覧。CI には入れない）

- [ ] **Step 1:** worktree の `public/` で `python3 -m http.server --bind 127.0.0.1` を立て、両言語の全ページを 1440×900 と 390×844 で開く。console の error が 0、`<html lang>` が合う、焦点の枠が見える、`prefers-reduced-motion` で動かない。写しは自分で見て、終わったらサーバを止め写しを scratchpad へ移す
- [ ] **Step 2:** `bash tests/run-all-tests.sh` が全て PASS（出力をファイルに残す）
- [ ] **Step 3:** 監査室（`org-auditor`、新しく起こす）に設計書 10 章の 5 項目を事実と場所で照らさせる: ①`git diff main -- public/api public/.well-known public/status public/robots.txt` が空 ②今の main の全 HTML の URL が新しい `public/` にある ③英語のページの門 ④最上級の語の grep ⑤個人の名・host の名・刻印のアカウント名の grep（public-repo-sanitize の検査）
- [ ] **Step 4:** 経営者に画面の写しと監査の結果を渡し、push の可否を 1 行で聞く（12/7 13:00 の転換の後）
- [ ] **Step 5:** 承認の後に push → CI の結果まで見る → 公開のサイトを curl と Playwright で確かめる
- [ ] **Step 6:** 転換の後の別の束: `scripts/gen-evidence.sh` の `public_pages` にハブの 1 行（1 手ずつの承認）
