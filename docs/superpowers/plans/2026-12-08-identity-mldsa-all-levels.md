# identity の ML-DSA を 3 水準で確かめる — 実装の計画

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 確かめる側（schema・`check-identity-pq.sh`・CI・試験・文書・公開の文）を ML-DSA-44 / 65 / 87 の全部に対応させる。署名する鍵は ML-DSA-87 の 1 本のまま。

**Architecture:** 水準の正本は `scripts/lib/identity-pq.sh` の `FYIPQ_ACCEPTED_ALGORITHMS` だけにし、水準 → 札 → パス・URL を lib の小さな関数で作る。道具は宣言・鍵の実物・ファイルの名前・指紋の 4 つが揃った時だけ通す。OpenSSL そのものの正しさは Wycheproof の一部で別に照らす。

**Tech Stack:** bash 3.2 互換・OpenSSL ≥ 3.5・jq・xxd・ajv（`scripts/setup-schema-validator.sh`）・Eleventy（`npm run build`）・safe-run。

**Spec:** `docs/superpowers/specs/2026-12-08-identity-mldsa-all-levels-design.md`（承認済み 2026-12-08）。担当は計画と設計書の両方を読む。

## Global Constraints

- 監査の段: 工程 1・2 は **段 3**（判定の部品・鍵の確かめ）、工程 3 の schema は **段 3**、工程 3 の文書とサイトの文は **段 1**
- 署名の水準 `FYIPQ_SIGNING_ALGORITHM="ML-DSA-87"`。受ける水準 `FYIPQ_ACCEPTED_ALGORITHMS="ML-DSA-44 ML-DSA-65 ML-DSA-87"`
- `FYIPQ_STANDARD="FIPS 204"`・`FYIPQ_CONTEXT="freedom-yield/validator-identity"`・`FYIPQ_MIN_OPENSSL="3.5"` は変えない
- `check-identity-pq.sh` の exit の番号 0／2／3／4 と、その意味は変えない。`--require-sig-verify` で OpenSSL が無ければ、`algorithm` に関わらず exit 4 が先
- 水準の名前の一致は **文字の完全な一致** だけ（大文字小文字・空白・前方一致を許さない）
- 互換のための古い名前（`FYIPQ_ALGORITHM`）を残さない
- 新しいパッケージを足さない。Wycheproof はデータとして置く（commit `20b256949ea8f21a11375619b1825027ca0668bd`、Apache-2.0、合計 1 MiB 以下）
- 公開の文に PulseVM・XPR の名前を出さない。44・65 のファイルの行を `openapi.json`・`.well-known/README.md` に足さない
- 触らない: `scripts/cycle-transition.sh`・`tests/cycle-transition/`・`scripts/operator-local/test-gen-identity.sh`・`scripts/install-rehearsal-preflight.sh`（署名する側の 87 のファイルを指す物）
- 変異の試し（壊して落とす）は全部 `/Users/admin/htdocs/00_INFRA_TOOLS/safe-run/bin/safe-run --write <自分の worktree> -- <命令>` で流す
- 鍵・proton・broadcast に当たる命令は打たない。鍵は試験の中の使い捨てだけ（`tests/lib/pq-test-key.sh`）
- push・main への合流はしない（統合の担当と経営者の承認の範囲）
- 手元の機械の操作の規則: `.superpowers/sdd/mac-operations-rules.md`

## Review Focus

1. `verification_pq` 自体が `null`・文字列・配列の manifest → exit 3（クラッシュや exit 2 にしない）。工程 1 の C12 に足す
2. 宣言 65・ファイルは `mldsa65`・指紋も合うが、中の署名は別の文脈で作った物 → exit 3。工程 2 の L6
3. 試験のデータの元のファイルの SHA-256 が記録と違う → 取り出しの台本が止まり、何も書かない。工程 2 の台本の試験
4. CI の OpenSSL で Wycheproof の一部の指定（`-keyform DER`・`hexcontext-string`）が使えない → 外した試験の数を出力に書き、3 水準それぞれに `valid` の正の対照が 1 つ以上残らなければ落ちる。工程 2 の L5
   - 2026-12-08 総監督の決定: OpenSSL 3.x の `pkeyutl -rawin` は空のメッセージを読めない（`Could not allocate 0 bytes`。4.x では起きない）。メッセージの長さが 0・その文が出た・OpenSSL の主の版が 3、の 3 つが揃った試験だけを `SKIPPED-WP` で外し、水準ごとに 2 件を上限とする（超えたら赤）
5. `site/` を直したのに `npm run build` をせず `public/` が古いまま → `npm run check:build` が落ちる。工程 3 の最後

---

## 工程の並べ方

- 工程 1 → 工程 2 の順に合流する（2 は 1 の関数を呼ぶ）。工程 2 の担当は、工程 1 の **Interfaces の名前と形** を前提に並行して書いてよい（試験は 1 の合流の後に通す）
- 工程 3 は独立（schema の enum の比べ L7 は工程 2 が持つので、3 の schema の値は §Global の集合と同じにする）
- 触ってよいファイルは工程ごとに重ならない。合流の前の門で「差分のファイル ⊆ 触ってよいファイル」を確かめる
- 見込み: 工程 1 = 2 時間・工程 2 = 3 時間・工程 3 = 2 時間（同じ型の 10-16 の 87 への切り替えの束から。上限は各 1.5 倍）。上限に当たったら止めて監督に報告

---

### Task 1: lib の水準の関数と確かめる道具（段 3）

**Files:**
- Modify: `scripts/lib/identity-pq.sh`
- Modify: `scripts/check-identity-pq.sh`
- Modify（名前の変更だけ）: `scripts/operator-local/gen-identity.sh`・`scripts/operator-local/pq-identity-keygen.sh`・`tests/lib/pq-test-key.sh`・`tests/identity-pq-lib/test-identity-pq-lib.sh`・`tests/pq-identity-tools/test-pq-identity-tools.sh`・`tests/gen-identity-pq/test-gen-identity-pq.sh`
- Modify: `tests/identity-pq-check/test-check-identity-pq.sh`

**Interfaces:**
- Produces（lib。全て bash 3.2 互換、成功で印字して 0、失敗は何も印字せず 1）:
  - `FYIPQ_SIGNING_ALGORITHM="ML-DSA-87"`
  - `FYIPQ_ACCEPTED_ALGORITHMS="ML-DSA-44 ML-DSA-65 ML-DSA-87"`
  - `fyipq__is_accepted_algorithm <name>` → 0／1（印字なし）
  - `fyipq__file_tag <name>` → `mldsa44` など
  - `fyipq__pub_rel_for <name>` → `public/.well-known/operator-identity-<tag>.pub`
  - `fyipq__sig_rel_for <name>` → `public/api/identity.json.<tag>.sig`
  - `fyipq__pub_url_for <name>`・`fyipq__sig_url_for <name>` → `${FYIPQ_SITE_URL}/` ＋ 上の `public/` を外した物
  - `FYIPQ_FILE_TAG`・`FYIPQ_PUB_REL`・`FYIPQ_SIG_REL`・`FYIPQ_PUB_URL`・`FYIPQ_SIG_URL`・`FYIPQ_ENC_BASENAME`・`FYIPQ_UNLOCKED_BASENAME` は `FYIPQ_SIGNING_ALGORITHM` から上の関数で作る（値は今と同じ）
  - `tests/lib/pq-test-key.sh`: `fy_pq_make_master <dir> [<algorithm>]`（省略時は署名の水準）。`fy_pq_install` は今のまま

守る性質と壊して落とす項目（設計書 §7.1）: P2・P3・P4・P5・P8・P9（87 の水準での今の性質）。

- [ ] **Step 1: lib の試験を書く**（`tests/identity-pq-lib/test-identity-pq-lib.sh` に足す）
  - `fyipq__is_accepted_algorithm` が `ML-DSA-44`・`ML-DSA-65`・`ML-DSA-87` で 0、`""`・`null`・`ml-dsa-87`・`ML-DSA-87 `・` ML-DSA-87`・`ML-DSA-8`・`ML-DSA-128`・`87` で 1
  - `fyipq__file_tag ML-DSA-65` が `mldsa65`、`fyipq__file_tag ML-DSA-128` は出力が空で 1
  - `fyipq__pub_url_for ML-DSA-44` が `https://metal.freedom-yield.com/.well-known/operator-identity-mldsa44.pub`、`fyipq__sig_url_for ML-DSA-65` が `https://metal.freedom-yield.com/api/identity.json.mldsa65.sig`
  - `FYIPQ_SIG_REL` が `public/api/identity.json.mldsa87.sig` のまま（署名する側が変わっていない）
- [ ] **Step 2: 流して落ちるのを見る** — `bash tests/identity-pq-lib/test-identity-pq-lib.sh` → 新しい項目が FAIL
- [ ] **Step 3: lib を実装し、`FYIPQ_ALGORITHM` を 9 ファイルで `FYIPQ_SIGNING_ALGORITHM` に置き換える**
  - 確かめ: `grep -rn "FYIPQ_ALGORITHM\b" scripts tests --include='*.sh'` が 0 件
- [ ] **Step 4: 道具の試験を直す**（`tests/identity-pq-check/test-check-identity-pq.sh`）
  - C9 を消す（L4 が持つ。設計書 §7.2）
  - C10（87 と宣言・65 の鍵）は exit 3 のまま、期待する文を `is a 'ML-DSA-65' key, expected 'ML-DSA-87'` の形のまま残し、コメントの理由を設計書 §6.2 の守りの根拠に直す
  - 足す C11（設計書 §7.2 の L3 をここで持つ。§6.3 の想定外の値の全部 `""`・`null`・欠け・`"ml-dsa-87"`・`"ML-DSA-87 "`・`"ML-DSA-128"`・数字 `87`・配列 を 1 つずつ）: どれも exit 3。代表で `"ml-dsa-87"` の時、出力に `expected one of ML-DSA-44 ML-DSA-65 ML-DSA-87` を含む
  - 足す C12: `verification_pq` を `null`／`"x"`／`[]` にして、それぞれ exit 3（Review Focus 1）
  - 足す C13: `algorithm` が不正 ＋ `FY_OPENSSL` に存在しない道 ＋ `--require-sig-verify` → exit 4（今の順のまま）
- [ ] **Step 5: 流して落ちるのを見る** — C11・C12 が FAIL
- [ ] **Step 6: `check-identity-pq.sh` を設計書 §6.2 の流れで実装する**
  - 変数の名前は `claimed_algorithm`・`key_algorithm`
  - FAIL の行は `FAIL: verification_pq.algorithm is '<値>', expected one of ML-DSA-44 ML-DSA-65 ML-DSA-87`
  - 成功の行は `OK: schema_version 2, <claimed_algorithm> identity checks passed`
  - 頭のコメントの exit 3 の説明を「宣言・鍵の実物・ファイルの名前・指紋のどれかが揃わない」に直す
  - `mldsa` の文字を道具の中で組み立てない（lib の関数を呼ぶ）
- [ ] **Step 7: 流して通るのを見る**
  - `FY_REQUIRE_PQ=1 bash tests/identity-pq-lib/test-identity-pq-lib.sh`
  - `FY_REQUIRE_PQ=1 bash tests/identity-pq-check/test-check-identity-pq.sh`
  - `FY_REQUIRE_PQ=1 bash tests/gen-identity-pq/test-gen-identity-pq.sh`（R4 = 署名する側は 87 以外の鍵を断る、が P8）
  - `FY_REQUIRE_PQ=1 bash tests/pq-identity-tools/test-pq-identity-tools.sh`
  - 期待: 各 `RESULT: PASS`
- [ ] **Step 8: 壊して落とす（safe-run の中）**。1 つずつ壊し、試験が落ちるのを見て、戻す
  - 完全な一致を `case "$1" in ML-DSA-*)` の前方一致に → C11 か lib の試験が落ちる（P3）
  - 道具の「鍵の実物の水準 = 宣言」の比べを外す → C10 が落ちる（P2）
  - 指紋の比べを外す → 今の指紋の試験が落ちる（P5）
  - lib の `FYIPQ_SIGNING_ALGORITHM` を `ML-DSA-65` に → `test-gen-identity-pq.sh` が落ちる（P8）
  - lib の `FYIPQ_CONTEXT` を別の文字に（試験側の署名は元の文脈のまま） → 署名の試験が落ちる（P9）
  - 報告に壊した所・落ちた試験の名前の一覧
- [ ] **Step 9: コミット** — `git commit -m "feat(identity-pq): verifier accepts ML-DSA-44/65/87; signing stays ML-DSA-87"`（触ってよいファイルだけを `git add`）

---

### Task 2: 3 水準の試験・Wycheproof の一部・CI（段 3）

**Files:**
- Create: `tests/identity-pq-levels/test-identity-pq-levels.sh`
- Create: `tests/identity-pq-levels/extract-wycheproof-subset.sh`
- Create: `tests/identity-pq-levels/fixtures/wycheproof-mldsa-verify-subset.json`
- Modify: `.github/workflows/ci-main.yml`・`.github/workflows/validate.yml`（`identity-pq` の job）・`.github/workflows/verify-identity.yml`

**Interfaces:**
- Consumes: Task 1 の lib の名前と形（上の Produces）と `fy_pq_make_master <dir> [<algorithm>]`
- Produces:
  - 試験のデータの JSON の形: `{"source":{"repo":"C2SP/wycheproof","commit":"20b2569…","files":{"ML-DSA-44":{"path":"testvectors_v1/mldsa_44_verify_test.json","sha256":"<64hex>"},…}},"selection":"<選び方の文>","levels":{"ML-DSA-44":[{"tcId":N,"publicKeyDer":"hex","msg":"hex","sig":"hex","ctx":"hex か無し","result":"valid|invalid","flags":[…]}],…}}`
  - `extract-wycheproof-subset.sh <元のファイルのある dir> <書く先のファイル>`: 元のファイルの SHA-256 が台本の定数と違う・書く物が 1 MiB を超える → 何も書かず exit 1
  - 定数（台本の頭）: `WYCHEPROOF_COMMIT`・3 つの元のファイルの SHA-256・`SUBSET_MAX_BYTES=1048576`

守る性質と壊して落とす項目: P1・P2・P4・P6・P7・P9（設計書 §7.1）。

- [ ] **Step 1: 取り出しの台本と試験のデータを作る**
  - 元のファイル 3 つは担当が scratchpad の自分の lane の dir に取り、SHA-256 を台本の定数に書く（commit を固定した raw の URL。User-Agent は一般の名前）
  - 選び方: 水準ごとに `(result, flags)` の組ごとに 1 つ ＋ `ctx` のある試験を全部（設計書 §7.3）
  - 台本の試験（同じ試験のファイルの中の T0）: 元のファイルを 1 バイト変えた写しを渡すと exit 1 で書く先のファイルが作られない（Review Focus 3）
- [ ] **Step 2: `test-identity-pq-levels.sh` を書く**（今の試験の型: `tests/lib/assert.sh`・`fy_pq_prereq_or_skip`・最後に `RESULT: PASS`）
  - L1: 3 水準それぞれで、`fy_pq_make_master` でその水準の鍵、`fyipq__pub_rel_for`／`fyipq__sig_rel_for` の名前のファイル、その水準を宣言した manifest の偽の repo を作り、`check-identity-pq.sh --require-sig-verify` が 0、出力に `OK: schema_version 2, <水準> identity checks passed`
  - L2: 宣言 × 鍵の実物の食い違い 6 通り全部で exit 3
  - L4: 宣言 65・URL とファイルは `mldsa87`、宣言 87・URL とファイルは `mldsa65` で exit 3
  - L5: 試験のデータを 3 水準で照らす。openssl の呼び出しは試験の中の関数 1 つ `wp_verify <der> <msg> <sig> [<ctxhex>]` にまとめる。`valid` は 0、`invalid` は 0 以外。水準ごとの `valid` で通った数が 0 なら試験全体を FAIL。CI の OpenSSL で指定が使えずに外した試験は `SKIPPED-WP: <水準> tcId=<N> reason=<…>` と印字して数え、外した数を最後に印字（Review Focus 4）
  - L6: 3 水準それぞれで、別の文脈（`other/context`）で作った署名に差し替えて exit 3（Review Focus 2・P9）
  - L7: `jq -r '.properties.verification_pq.properties.algorithm.enum | join(" ")' public/api/identity.schema.v2.json` が `FYIPQ_ACCEPTED_ALGORITHMS` と同じ。さらに `public/api/identity.example.json` の `algorithm` を 44・65・87 に変えた写しが ajv を通り、`ML-DSA-128` が落ちる（ajv の呼び方は `tests/anchor-history/test-ten-mandatory.sh` の `ajv_validate` に倣う。ajv が無い時は `FY_REQUIRE_PQ=1` なら FAIL）
  - 注: L7 は工程 3 の schema の変更が合流するまで落ちる。工程 2 の担当は L7 だけ落ちることを報告に書き、統合の後に全体で確かめる
- [ ] **Step 3: 流して見る** — `FY_REQUIRE_PQ=1 bash tests/identity-pq-levels/test-identity-pq-levels.sh` → Task 1 が入った枝の上で L1〜L6 が通る（L7 は工程 3 の後）
- [ ] **Step 4: CI を直す**
  - `ci-main.yml` と `validate.yml` の `identity-pq` の job: 試験の列に `bash tests/identity-pq-levels/test-identity-pq-levels.sh || rc=1` を足す。job と段の名前から `ML-DSA-87` を外す（`identity ML-DSA suites (ubuntu-26.04)`）。試験の前に `command -v xxd` を確かめ、無ければ落とす段を足す
  - `verify-identity.yml`: 起動の条件を `public/api/identity.json.mldsa*.sig`・`public/.well-known/operator-identity-mldsa*.pub` に。段の名前を `verify ML-DSA signature (schema v2 manifests)` に。頭のコメントの `ML-DSA-87` を「ML-DSA（3 水準）」に
- [ ] **Step 5: 壊して落とす（safe-run の中）**
  - lib の `FYIPQ_ACCEPTED_ALGORITHMS` から `ML-DSA-44` を外す → L1 と L7 が落ちる（P1・P7）
  - `wp_verify` を常に `return 0` に → L5 の `invalid` が落ちる。常に `return 1` に → L5 の正の対照が落ちる（P6）
  - 道具の URL を宣言でなく `FYIPQ_PUB_URL`（署名の水準）から作る形に → L4 が落ちる（P4）
  - schema の enum に `ML-DSA-128` を足す → L7 が落ちる（P7）
- [ ] **Step 6: コミット** — `git commit -m "test(identity-pq): all three ML-DSA levels with a Wycheproof subset; CI runs it"`

---

### Task 3: schema・文書・公開の文（schema は段 3、文書とサイトは段 1）

**Files:**
- Modify: `public/api/identity.schema.v2.json`
- Modify: `docs/IDENTITY_SCHEMA_CHANGELOG.md`・`docs/IDENTITY_VERIFICATION.md`・`docs/superpowers/specs/2026-10-15-identity-pq-signature-design.md`（頭に 1 行）
- Modify: `scripts/check-pulsevm-upstream.sh`（T9 の文だけ）
- Modify: `site/content/en/verify.njk`・`site/content/ja/verify.njk`・`site/content/en/data.njk`・`site/content/ja/data.njk`・`site/assets/js/i18n/en.js`・`site/assets/js/i18n/ja.js`
- Modify: `public/llms.txt`
- Regenerate（`npm run build` の出力だけ）: `public/` の該当の HTML・`public/assets/js/i18n/*.js`（名前が変わる）・`public/assets/js/i18n.*.js`・`public/sw.js`
- Modify（必要な時だけ）: `deploy/publication.json`（i18n のファイルの名前が変わり登録の試験が求める時）

**Interfaces:**
- Consumes: 無し（工程 1・2 と独立）
- Produces: schema の `verification_pq.algorithm.enum` = `["ML-DSA-44","ML-DSA-65","ML-DSA-87"]`（工程 2 の L7 がこれと lib を比べる）

- [ ] **Step 1: schema を直す**（設計書 §6.4）
  - enum を 3 つに。`algorithm` の `description` を「FIPS 204 の 3 つの水準を全部受ける。今の鍵は ML-DSA-87（2026-10-16 から）。水準は公開鍵とファイルの名前（`operator-identity-mldsa<NN>.pub`・`identity.json.mldsa<NN>.sig`）と一致する」の英文に
  - `x-revision-history` に `{"date":"2026-12-08","tag":"mldsa-all-levels","summary":"Compatible relaxation within v2 … no v3 … consumers that pinned the schema bytes by SHA-256 must re-pin …"}`、`x-baseline-revision` を `2026-12-08-mldsa-all-levels`
  - トップの `description` に「The schema accepts ML-DSA-44, -65 and -87 (all FIPS 204 parameter sets).」を 1 文。PulseVM の名前は書かない
  - 確かめ: `bash tests/anchor-history/test-ten-mandatory.sh` の T4 が通る（例の文書が新しい schema を通る）
- [ ] **Step 2: 文書を直す**（設計書 §6.6）
  - `IDENTITY_SCHEMA_CHANGELOG.md` に 2026-12-08 の項目（PulseVM の PR #116 に揃えた理由と、それが未マージである事実はここに書いてよい）
  - `IDENTITY_VERIFICATION.md`: Step 2b の前に 2 文。`pq-verify:begin`〜`end` の塊は変えない
  - 前の設計書の頭に「確かめる側は 2026-12-08 の設計（`2026-12-08-identity-mldsa-all-levels-design.md`）で 3 水準に広げた。§3.1・§5.4・§5.6 の確かめる側はそちらが正本」
  - `check-pulsevm-upstream.sh` の T9 の文: 設計書 §6.6 の文。判定は変えない
  - 確かめ: `bash tests/identity-pq-docs/test-documented-pq-command.sh`・`bash tests/pulsevm-upstream/test-pulsevm-upstream.sh` が通る
- [ ] **Step 3: 公開の文を足す**（経営者の答え 2026-12-08: 足す）
  - 英: `The schema accepts all three FIPS 204 levels (ML-DSA-44, -65, -87); the current key is ML-DSA-87.`
  - 日: `schema は FIPS 204 の 3 つの水準（ML-DSA-44・65・87）を全部受けます。今の鍵は ML-DSA-87 です。`
  - 置く所: `verify.njk`・`data.njk`（英日）の ML-DSA の検証の段落の中、トップは `i18n/{en,ja}.js` の `home.identity.lede` の後ろに足す。`public/llms.txt` の identity の段落（41 行の辺り）に英文
  - 置かない所: `openapi.json`・`.well-known/README.md`（44・65 のファイルは無いため）
  - 確かめ: `grep -rn -i "pulsevm\|xpr" <足した行>` が 0 件
- [ ] **Step 4: 組み立てる** — `npm run build` → `npm run check:build` が差分なしで通る（Review Focus 5）
- [ ] **Step 5: サイトの試験を流す** — `tests/site-content/`・`tests/agent-readability/`・`tests/publication-registry/` の試験の台本を流し、全部 `RESULT: PASS`（落ちたら、文の追加に合わせて試験の期待を直すのは「文の比べ」の所だけ。判定を緩めない）
- [ ] **Step 6: 目で見る（段 1）** — `/verify/`・`/ja/verify/`・`/data/`・`/ja/data/`・トップの英日を Playwright で開き、足した 1 文が段落の中に出ていて字が重なっていないことを写しで見る。写しは消し、コミットに入れない
- [ ] **Step 7: コミット** — `git commit -m "docs(identity): schema v2 accepts ML-DSA-44/65/87; one sentence on the public pages"`

---

## 最後に（統合の担当・監督）

- 合流の順: 工程 1 → 工程 2 → 工程 3（3 は独立だが、L7 を通すため 2 の後でもよい）
- 合流の後に全体で: `FY_REQUIRE_PQ=1 bash tests/identity-pq-levels/test-identity-pq-levels.sh`（L7 を含めて PASS）、`bash scripts/check-identity-pq.sh --require-sig-verify` → `OK: schema_version 2, ML-DSA-87 identity checks passed`（今の本物の manifest が通る）
- 確認役（盲検・新しく）は束の最後に 1 回（段 3）。渡すのは計画・設計書・差分のハッシュ・Step 8／Step 5 の壊して落とす一覧だけ
- デプロイの前の監査 1 回は段 3 のまま（org.md §5.1）
- push・deploy は経営者の 1 行の承認。push の後は CI の結果まで見る（ubuntu-26.04 の `identity-pq` の job で L5 の `SKIPPED-WP` の数を報告に書く）
