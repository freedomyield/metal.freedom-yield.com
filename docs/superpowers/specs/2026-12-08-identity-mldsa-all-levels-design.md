# 設計書: identity の ML-DSA を 3 つの水準（44・65・87）の全部で確かめられるようにする

- 日付: 2026-12-08（設計室の監督。コードはまだ書いていない）
- 状態: **承認済み**（2026-12-08、経営者「推奨で」。問い 1 = 公開のページに 1 文足す（PulseVM の名前は出さない）、問い 2 = 確かめる道具は 3 水準とも緑にしてよい（87 の固定は署名する側の試験））。実装の計画: `docs/superpowers/plans/2026-12-08-identity-mldsa-all-levels.md`
- 依頼: 総監督 → 設計室 `.superpowers/sdd/2026-12-08/req-design-mldsa-all.md`
- 前の設計: `docs/superpowers/specs/2026-10-15-identity-pq-signature-design.md`（rev 4）。この設計書は、その §3.1・§5.4・§5.6 の「確かめる側」の部分だけを置き換える。署名する側（鍵・解錠・署名の流れ）は rev 4 のまま
- 監査の段（部品ごと。§9）: 確かめる道具・schema・定数の部品は **段 3**、試験のデータは **段 3**（判定の部品の試験のため）、文書とサイトの文は **段 1**

## 1. 何のためか

経営者の決定（2026-12-08）: 「XPR Network に合わせたい」「PulseVM の仕様に沿って合わせたい」→ **A 案**。

- **確かめる側**（公開の schema・検証の道具・CI・文書・サイトの文・試験）を、FIPS 204 の 3 つの水準 ML-DSA-44 / ML-DSA-65 / ML-DSA-87 の全部に対応させる
- **署名する鍵は今の ML-DSA-87 の 1 本のまま**（ed25519 と並べる形も今のまま）。鍵・パスフレーズ・経営者の手作業は増やさない
- B 案（3 本の鍵で全部署名する）は採らない

なぜ: PulseVM の提案（PR #116）は、口座の鍵に ML-DSA-44 / 65 / 87 を対等に並べている（既定の水準は無い）。今の確かめる道具は「87 以外は全部落とす」作りで、PulseVM の側が 3 つを対等に扱うのとずれている。確かめる側を 3 つ全部にすると、どの水準の署名でも同じ道具で確かめられ、将来の鍵の水準の変更（rotation）も道具の作り直しなしで受けられる。

## 2. 目標・目標でないもの・失敗の形

**目標**

1. `verification_pq.algorithm` が `ML-DSA-44`・`ML-DSA-65`・`ML-DSA-87` のどれでも、schema が受け、`scripts/check-identity-pq.sh` が「宣言された水準・公開鍵の実際の水準・ファイルの名前」の 3 つが揃っている時だけ通す
2. 3 つの水準のそれぞれで、OpenSSL の検証が外の独立の試験データ（Wycheproof）と一致することを CI で毎回確かめる
3. 署名する側（`gen-identity.sh`）は ML-DSA-87 だけを作り続けることを、試験で固定する

**目標でないもの**

- 44・65 の鍵を作る・署名する・公開する（B 案。採らない）
- PulseVM の文字の形（`PUB_MLDSA87_…`・`SIG_…`）で鍵を公開する（§4）
- identity の鍵をチェーンの鍵として使う（憲法 §3.3 の鍵の分離のまま）
- `anchor-source.json` や `identity-history.jsonl` に PQ の項目を足す（rev 4 §8 の段 2。今回も対象外）

**失敗の形（技術的に動いても失敗）**

- 公開の文が、PulseVM で ML-DSA が使えるかのように読める（PR #116 は未マージ。憲法 §7「Plain about absence」）
- 確かめる道具が、宣言と実物の食い違い（「65 と書いて 87 の鍵」など）を通す
- 3 つに広げたせいで、欠け・`null`・大文字小文字の違い・余計な空白などの想定外の値が通る（安全な側に倒れていない）
- 経営者の打鍵や手作業が 1 つでも増える

## 3. 今の作り（2026-12-08、main 989b438 で確かめた）

| 所 | 今 |
|---|---|
| `scripts/lib/identity-pq.sh` | `FYIPQ_ALGORITHM="ML-DSA-87"` が唯一の水準。ファイルの名前と URL は全部ここから作る |
| `scripts/check-identity-pq.sh` | `verification_pq.algorithm` と公開鍵の実際の水準が `FYIPQ_ALGORITHM`（87）と一致しないと exit 3 |
| `public/api/identity.schema.v2.json` | `algorithm` は `enum ["ML-DSA-65", "ML-DSA-87"]`（65 は 2026-10-15 の manifest を有効のまま残すためだけ） |
| CI（`ci-main.yml`・`validate.yml` の `identity-pq` の job、`verify-identity.yml`） | ubuntu-26.04 で `check-identity-pq.sh --require-sig-verify`。`verify-identity.yml` の起動の条件は `mldsa87` のファイルの名前を直に書いている |
| 試験 | `tests/identity-pq-check/test-check-identity-pq.sh` の C9・C10 が「87 以外を落とす」ことを確かめている。鍵は試験の時に作る使い捨て（`tests/lib/pq-test-key.sh`、87 だけ） |
| 公開の面 | `/verify/`・`/data/`・トップ・`llms.txt`・各 `/ja/`・`openapi.json`・`.well-known/README.md` は「ML-DSA-87 の署名を備える」と書き、今のファイル（`mldsa87`）を指す |

手元の OpenSSL は Homebrew の 4.1.0（rev 4 の時点は 3.6.3）。`fyipq__openssl_ok` は 4 以上も受けるので変更は要らない。

## 4. PulseVM（PR #116）に合わせる所・合わせない所

**事実**: PR #116（MetalBlockchain/pulsevm「Add ML-DSA account keys and WASM verification intrinsics」）は **未マージ・OPEN**。最後の更新は 2026-10-10（2026-12-08 に GitHub の API で読んで確かめた）。有効化の高さも決まっていない。PR の中身が変わる余地がある。

| 項目 | PR #116 | この設計 | 理由 |
|---|---|---|---|
| 水準の集合 | ML-DSA-44 / 65 / 87 を対等に | **合わせる**: 3 つ全部を受ける | 経営者の決定の中心 |
| 署名の方式 | 素の ML-DSA（HashML-DSA でない）＋ 文脈の文字列 | **既に同じ**（変えない） | rev 4 から素の ML-DSA ＋ 文脈 |
| 秘密の種 | 32 バイト | **既に同じ**（OpenSSL の seed-only） | 変えない |
| 文脈の文字列 | `PulseVM transaction` | **合わせない**: `freedom-yield/validator-identity` のまま | 用途を分ける（ドメイン分離）。同じにすると、identity の署名がチェーンの取引の署名と取り違えられる余地ができる |
| 公開鍵・署名の文字の形 | `PUB_MLDSA44_`／`65_`／`87_`・`SIG_…`（base58 ＋ RIPEMD-160 の 4 バイト） | **合わせない**: SubjectPublicKeyInfo の PEM と生の署名のまま | (1) PR が未マージで形が変わりうる (2) 合わせるには符号化の道具を自分で書くことになり、rev 4 §3 の「専用の検証の道具を作らない」に反する (3) identity の鍵はチェーンの鍵ではない。PR がマージされた時に見直す（§10 の見張り） |
| 鍵の種類の番号（wire tag 3/4/5） | あり | **合わせない**（持たない） | チェーンの上の形で、identity の文書には無い概念 |
| 水準の名前 | 文字の形の中で `MLDSA44` など | FIPS 204 の名前 `ML-DSA-44` など（今のまま） | schema の値は標準の名前。ファイルの名前の札は今と同じ `mldsa44` 型 |

## 5. 方式の検討（Approaches）

| 案 | 中身 | 得・損 | 判断 |
|---|---|---|---|
| **A1 v2 の enum を広げる**（推奨・採る） | `algorithm` を `enum ["ML-DSA-44","ML-DSA-65","ML-DSA-87"]` に。v2 のまま | 前に有効だった文書は全部有効のまま（緩める変更）。2026-10-16 に 65→65/87 で同じ形を取った前例がある。schema の SHA-256 を固定している読み手は固定し直しが要る（変更の記録に書く） | 採る |
| A2 v3 を出す | `identity.schema.v3.json` を新しく出す | 意味は変わらないのに版だけ増え、manifest の `schema_version`・署名する側・試験・公開の面を全部動かす。署名する側を変えない決定と合わない | 採らない |
| A3 enum を外して `pattern` にする | `^ML-DSA-(44\|65\|87)$` | enum と同じ集合を、読みにくい形で書くだけ | 採らない |

試験のデータの出所:

| 案 | 中身 | 判断 |
|---|---|---|
| **T1 使い捨ての鍵（各水準）＋ Wycheproof の一部**（推奨・採る） | 道具の振る舞いは、試験の時に OpenSSL で作る使い捨ての鍵で 3 水準を確かめる。OpenSSL そのものの正しさは、別の出所（C2SP/wycheproof の `mldsa_{44,65,87}_verify_test.json`）の一部を試験のデータとして置き、CI で毎回照らす | 段 3 の「証拠の出所を変える」（org.md §5.2）に当たる。使い捨ての鍵だけだと、OpenSSL が自分で作って自分で確かめるだけで独立でない |
| T2 使い捨ての鍵だけ | 簡単 | 独立の証拠にならない。採らない |
| T3 Wycheproof の全部を置く | 3 ファイルで約 7 MiB | 公開の repo に重い。一部で足りる。採らない |

Wycheproof が使えることは 2026-12-08 に手元で使い捨てで確かめた: `publicKeyDer` を `openssl pkeyutl -verify -pubin -keyform DER` で直に読める（ASN.1 を自分で組む必要が無い）。文脈つきの試験（`ctx`、16 進）は `-pkeyopt hexcontext-string:` で通る。1 バイト壊した署名は落ちる。確かめたのは手元の OpenSSL 4.1.0 で、CI の ubuntu-26.04（OpenSSL 3.5 系）で同じ指定が通ることは実装の最初の CI で確かめる（通らない時の扱いは §7.3）。

## 6. 決めた中身

### 6.1 定数の部品 `scripts/lib/identity-pq.sh`

- `FYIPQ_ALGORITHM` を **`FYIPQ_SIGNING_ALGORITHM`** に名前を変える（値は `ML-DSA-87` のまま）。受ける水準が 3 つになると「ALGORITHM」だけでは署名の水準か受ける水準か分からないため（設計室の判断）。使っている所は 21 行・9 ファイル（`grep -rln FYIPQ_ALGORITHM --include='*.sh' scripts tests`: lib・`check-identity-pq.sh`・`gen-identity.sh`・`pq-identity-keygen.sh`・`tests/lib/pq-test-key.sh`・`test-identity-pq-lib.sh`・`test-check-identity-pq.sh`・`test-pq-identity-tools.sh`・`test-gen-identity-pq.sh`）。互換のための古い名前は残さない
- **`FYIPQ_ACCEPTED_ALGORITHMS="ML-DSA-44 ML-DSA-65 ML-DSA-87"`** を足す（受ける水準の正本はここ 1 か所。schema の enum と同じ集合であることを試験で比べる。§7.2 の L7）
- 関数を足す:
  - `fyipq__is_accepted_algorithm <名前>` — 集合の中の **文字の完全な一致** の時だけ 0。それ以外（空・`null`・大文字小文字の違い・前後の空白・`ML-DSA-128`・数字）は全部 1
  - `fyipq__file_tag <名前>` — `ML-DSA-44` → `mldsa44`。受ける集合に無い名前は何も出さず 1（空の札からファイルの名前を作らない）
  - `fyipq__pub_rel_for <名前>`・`fyipq__sig_rel_for <名前>`・`fyipq__pub_url_for <名前>`・`fyipq__sig_url_for <名前>` — 水準からファイルの相対パスと URL を作る。どれも `fyipq__file_tag` が失敗したら何も出さず 1
- 署名する側のための `FYIPQ_FILE_TAG`・`FYIPQ_PUB_REL`・`FYIPQ_SIG_REL`・`FYIPQ_PUB_URL`・`FYIPQ_SIG_URL`・`FYIPQ_ENC_BASENAME`・`FYIPQ_UNLOCKED_BASENAME` は、`FYIPQ_SIGNING_ALGORITHM` を上の関数に渡して作る（作り方が 1 か所になる）。値は今と同じ（`mldsa87`）
- `tests/lib/pq-test-key.sh` の `fy_pq_make_master` に、水準を引数で受ける形を足す（引数なしは署名の水準）

### 6.2 確かめる道具 `scripts/check-identity-pq.sh`

流れ（exit の番号は今のまま。0／2／3／4）:

1. schema v1 → 今のまま exit 0。続く OpenSSL の有無の確かめも今の順のまま（`--require-sig-verify` で OpenSSL が無ければ、`algorithm` の値に関わらず exit 4 が先に勝つ。設計室の判断: 今の振る舞いと C7a の期待値を変えない）
2. `CLAIMED = verification_pq.algorithm` を読む。`fyipq__is_accepted_algorithm` が 1 → `FAIL: verification_pq.algorithm is '<値>', expected one of ML-DSA-44 ML-DSA-65 ML-DSA-87`、以降のファイルの確かめは行わず exit 3
3. `CLAIMED` から公開鍵・署名の相対パスと URL を作る（§6.1 の関数）
4. ファイルがあること・`pubkey_url` と `signature_url` が 3 の URL と一致すること・`standard`／`context_string`／`minimum_openssl_version` が定数と一致すること・`pubkey_fingerprint` が公開鍵の DER の SHA-256 と一致すること（今と同じ）
5. OpenSSL ≥ 3.5 がある時: 公開鍵の実際の水準（`fyipq__pub_algorithm`）が `CLAIMED` と一致すること・署名が通ること
6. 成功の行は `OK: schema_version 2, <CLAIMED> identity checks passed`

**`CLAIMED` が署名の水準（87）と同じかは、この道具では見ない**（経営者の決定「確かめる側を 3 つ全部に」をそのまま当てる）。87 だけを作ることは署名する側の試験で固定する（§7.1 の P8）。経営者の答え（2026-12-08）: これでよい。

守りの根拠（rev 4 の C10 の理由「別の水準の鍵の正しい署名は identity の鍵ではない」の置き換え）: identity の鍵が誰のものかを決めるのは、ed25519 の署名が覆う `verification_pq`（`algorithm` と `pubkey_fingerprint`）。宣言・指紋・鍵の実物・ファイルの名前の 4 つが揃わない限り通らないので、水準を広げても鍵のすり替えは通らない。

### 6.3 判定の部品の入力表（org.md §5.3。全て「揃った時だけ通す」）

| 入力 | 欠け | `null` | 想定外 | 振る舞い |
|---|---|---|---|---|
| `schema_version` | 読めない | — | 1・2 以外 | 今のまま（2 か 3 で止まる） |
| `verification_pq` | 無い | `null` | 物でない | 各項目が `null` として読まれ、2 で exit 3 |
| `verification_pq.algorithm` | 無い | `null` | 空・`ml-dsa-87`・`ML-DSA-87 `・`ML-DSA-128`・数字 `87`・配列 | exit 3（完全な一致だけ通す） |
| 公開鍵のファイル | 無い | — | PEM が 2 つ・PEM でない・宣言と違う水準 | exit 3 |
| 署名のファイル | 無い | — | 壊れている・別の文脈で作った | exit 3 |
| `pubkey_url`・`signature_url` | 無い | `null` | 別の水準の名前（例: 65 と宣言して `mldsa87` を指す） | exit 3 |
| OpenSSL | 無い | — | LibreSSL・3.4 以下 | `--require-sig-verify` なら exit 4、無ければ署名は確かめずに印字（今のまま） |

### 6.4 schema `public/api/identity.schema.v2.json`

- `verification_pq.algorithm` を `enum ["ML-DSA-44", "ML-DSA-65", "ML-DSA-87"]` に（A1）
- その `description`: 「FIPS 204 の 3 つの水準を全部受ける。今の鍵は ML-DSA-87（2026-10-16 から）。水準は公開鍵とファイルの名前（`operator-identity-mldsa<NN>.pub`・`identity.json.mldsa<NN>.sig`）と一致する」。PulseVM の名前は schema に書かない（§8）
- `pubkey_url`・`signature_url` の `description` を「今の鍵では …mldsa87…」の形にそろえる
- `x-revision-history` に `2026-12-08`・tag `mldsa-all-levels`・「v2 の中の緩める変更（前に有効だった文書は全部有効のまま。v3 にしない）。schema の SHA-256 を固定した読み手は固定し直しが要る」を足し、`x-baseline-revision` を `2026-12-08-mldsa-all-levels` に
- トップの `description` の「since 2026-10-16 the key is ML-DSA-87」は残し、「the schema accepts ML-DSA-44, -65 and -87」を 1 文足す
- `docs/IDENTITY_SCHEMA_CHANGELOG.md` に同じ日の項目

### 6.5 CI

- `verify-identity.yml` の起動の条件を `public/api/identity.json.mldsa*.sig`・`public/.well-known/operator-identity-mldsa*.pub` の glob に（3 水準のどのファイルの変更でも走る）。段の名前から `ML-DSA-87` を外す（`verify ML-DSA signature (schema v2 manifests)`）
- `ci-main.yml` と `validate.yml` の `identity-pq` の job に新しい試験 `tests/identity-pq-levels/test-identity-pq-levels.sh` を足す（**両方に置く**。`validate.yml` は main への直の push を見ないため）。job の名前から `ML-DSA-87` を外す
- 新しい依存は無い（OpenSSL・jq・xxd は今の job にある。xxd が無い時は `od` で代える判断は担当に任せず、job で `command -v xxd` を最初に確かめて無ければ落とす）

### 6.6 文書とサイトの文（段 1）

- `docs/IDENTITY_VERIFICATION.md`: Step 2b の前に 2 文「水準は `verification_pq.algorithm` に書いてある。ML-DSA-44・65・87 のどれでも同じ命令で確かめられ、ファイルの名前の数字が水準と一致する」。命令の塊（`pq-verify:begin`〜`end`）は今のファイル（`mldsa87`）のまま（今ある物だけを指す）
- 公開のページ（`/verify/`・`/data/`・トップ・各 `/ja/`）と `llms.txt`（文は HTML のほか、名前にハッシュの入った `public/assets/js/i18n/en.*.js`・`ja.*.js` にもある。変えるならファイルの名前とそれを読む所も同じ束で変える。今の作り方は 2026-12-03 のサイトの設計書と、その試験 `tests/site-content/` に従う）: 推奨は 1 文足す（英「The schema accepts all three FIPS 204 levels (ML-DSA-44, -65, -87); the current key is ML-DSA-87.」／日「schema は FIPS 204 の 3 つの水準（ML-DSA-44・65・87）を全部受けます。今の鍵は ML-DSA-87 です。」）。**PulseVM の名前は出さない**（§8）。経営者の答え（2026-12-08）: 足す。文のソースは `site/content/{en,ja}/{verify,data}.njk`・`site/assets/js/i18n/{en,ja}.js`（トップの文）で、`npm run build` が `public/` とハッシュの入った名前を作り直す。`public/llms.txt` は手で直す
- `openapi.json`・`.well-known/README.md`: 今あるファイル（`mldsa87`）だけを載せる。44・65 のファイルの行は足さない（無い物を載せない）
- `docs/superpowers/specs/2026-10-15-identity-pq-signature-design.md` の頭に 1 行「確かめる側は 2026-12-08 の設計（この設計書）で 3 水準に広げた。§3.1・§5.4・§5.6 の確かめる側はそちらが正本」
- `scripts/check-pulsevm-upstream.sh` の T9 の文: 「確かめる側は 2026-12-08 から ML-DSA-44/65/87 を受ける。マージされたら、マージされた PR の水準の集合と文字の形をこの設計書の §4 と照らす」に直す（判定は変えない）

## 7. 試験

### 7.1 守る性質と、壊して落とす項目（全部 safe-run の中で流す。憲法 6 章 #23・org.md §5.8）

| # | 性質 | 壊し方（試験が落ちること） |
|---|---|---|
| P1 | 3 水準のどれでも、揃っていれば通る | `FYIPQ_ACCEPTED_ALGORITHMS` から 1 つ外す |
| P2 | 宣言と鍵の実物の水準が違えば落ちる | 道具の 5 の水準の比べを外す |
| P3 | 集合に無い値は全部落ちる | 完全な一致を「前方一致」「大文字小文字を無視」に変える |
| P4 | 宣言とファイルの名前・URL が違えば落ちる | URL を宣言でなく署名の水準から作る |
| P5 | 指紋の不一致で落ちる | 指紋の比べを外す |
| P6 | OpenSSL の検証が Wycheproof の判定と一致する（3 水準） | L5 の中の検証の呼び出しの関数を、常に成功（`true`）／常に失敗（`false`）にする |
| P7 | schema の enum と `FYIPQ_ACCEPTED_ALGORITHMS` が同じ集合 | どちらか一方に 1 つ足す |
| P8 | 署名する側は ML-DSA-87 だけを作る | `FYIPQ_SIGNING_ALGORITHM` を `ML-DSA-65` に変える |
| P9 | 文脈が違えば落ちる（今の性質を 3 水準で） | 道具の文脈の文字列を変える |

### 7.2 試験の置き場

- 新しい `tests/identity-pq-levels/test-identity-pq-levels.sh`:
  - L1: 3 水準それぞれで、使い捨ての鍵・その水準の名前のファイル・その水準を宣言した manifest の偽の repo を作り、`check-identity-pq.sh --require-sig-verify` が 0（P1）
  - L2: 宣言と鍵の水準の 6 つの食い違いの全部で 3（P2）
  - L3: §6.3 の `algorithm` の想定外の値の全部で 3（P3）
  - L4: 65 と宣言して URL は `mldsa87` を指す・その逆で 3（P4）
  - L5: Wycheproof の一部（§7.3）を 3 水準で照らす。L5 が確かめるのは **OpenSSL そのもの**（CI の OpenSSL が 3 水準で外の標準と同じ判定をすること）で、道具の通り道（`fyipq__verify`。PEM の鍵・固定の文脈）は L1・L2・L6 が確かめる（設計室の判断。lib に鍵の形と文脈を引数で受ける検証の関数は足さない: 署名・確かめの本番の通り道に試験のためだけの形を入れないため）。L5 の中の openssl の呼び出しは試験の中の小さな関数 1 つにまとめ、P6 の壊し方はその関数に当てる。`valid` は通り、`invalid` は落ちる。同じ実行の中に「通るはずの物が通った」正の対照が 1 つ以上無ければ試験全体を落とす（OpenSSL が動いていないのに `invalid` が全部「落ちた」と数えられるのを防ぐ）（P6）
  - L6: 3 水準それぞれで、別の文脈で作った署名が落ちる（P9）
  - L7: schema の enum と `FYIPQ_ACCEPTED_ALGORITHMS` を jq で比べる。さらに、`algorithm` が 44・65・87 の例の文書が schema を通り、`ML-DSA-128` が落ちる（今の schema の検査の道具 `scripts/setup-schema-validator.sh` のものを使う）（P7）
- 直す試験:
  - `tests/identity-pq-check/test-check-identity-pq.sh` の C9（65 と宣言・ファイルと URL は `mldsa87`）は消す。新しい道具では 65 は受ける集合の中なので、落ちる理由は「宣言とファイルの名前・URL の食い違い」になり、L4 と同じ物を確かめることになるため（設計室の判断。同じ性質を 2 か所で確かめない）。C10（87 と宣言・65 の鍵 → 3 のまま）は残し、文の理由を §6.2 の守りの根拠に直す
  - `tests/gen-identity-pq/test-gen-identity-pq.sh` に P8（作られた manifest の `algorithm` が `ML-DSA-87`、公開鍵の実物も 87）が無ければ足す
  - `FYIPQ_ALGORITHM` の名前の変更を全ての試験に当てる

### 7.3 Wycheproof の一部（試験のデータ）

- 出所: `C2SP/wycheproof` の `testvectors_v1/mldsa_{44,65,87}_verify_test.json`、commit `20b256949ea8f21a11375619b1825027ca0668bd`（2026-10-12）。Apache-2.0
- 置き場: `tests/identity-pq-levels/fixtures/wycheproof-mldsa-verify-subset.json`。頭に出所の URL・commit・元のファイルごとの SHA-256・選び方を書く
- 選び方: 水準ごとに、`result` と旗（`flags`）の組ごとに 1 つ ＋ 文脈つき（`ctx`）の `valid` と `invalid` を全部。合計の大きさの上限 1 MiB
- 作り方: 一度だけ流す取り出しの台本 `tests/identity-pq-levels/extract-wycheproof-subset.sh` を置く（元のファイルの SHA-256 が書いた値と違えば止まる）。CI は取り出しを流さず、置いたデータだけを読む（試験の中でネットに出ない）
- CI の OpenSSL 3.5 系で `-keyform DER` か `hexcontext-string` が使えなかった時: その指定が要る試験だけを外して「何を外したか」を試験の出力と報告に書き、設計室に戻す（黙って減らさない）。`valid` の正の対照が 3 水準それぞれに 1 つ以上残らないなら試験全体を落とす
- 2026-12-08 総監督の決定: OpenSSL 3.x の `pkeyutl -rawin` は空のメッセージを読めない（`Could not allocate 0 bytes`。4.x では起きない）。メッセージの長さが 0・その文が出た・OpenSSL の主の版が 3、の 3 つが揃った試験だけを `SKIPPED-WP` で外し、水準ごとに 2 件を上限とする（超えたら赤）

## 8. 公開の文で「対応」と書ける範囲

- 書ける: 「identity.json は ML-DSA-87（FIPS 204）の署名を備える」「schema は FIPS 204 の 3 つの水準を全部受ける」— どちらも今の事実で、読み手が schema と OpenSSL で確かめられる（憲法 §7）
- 書かない: 「PulseVM 対応」「XPR Network の耐量子の鍵に対応」「量子に強い validator」— PR #116 は未マージで、どのネットワークも ML-DSA の鍵を受けていない（憲法 §3.2・§7「Plain about absence」）。PulseVM に揃えたことは、この設計書と `IDENTITY_SCHEMA_CHANGELOG.md`（repo の中の記録）にだけ書く
- PR #116 がマージされ有効化の高さが告知されたら、公開の文を見直す（§10 の見張りの T9 が知らせる）

## 9. コーディングの設計の 7 つの節

### 9.1 フレームワーク・既存の部品

- 使う（既にある）: OpenSSL ≥ 3.5（`pkeyutl`・`pkey`）、jq、`scripts/lib/identity-pq.sh`、`tests/lib/pq-test-key.sh`・`tests/lib/assert.sh`、`scripts/setup-schema-validator.sh` の schema の検査、safe-run
- 試験のデータとして使う: Wycheproof（C2SP。Google から引き継がれ手入れが続く暗号の試験データの標準）。コードではなくデータなので依存のパッケージは増えない
- 使わない: `@noble/post-quantum`（PulseVM の SDK の実装）・liboqs・RustCrypto `ml-dsa` — 検証は OpenSSL の 1 本で足り、2 つ目の暗号の実装を repo に入れると保つ物が増える。独立の証拠は Wycheproof で得る
- 自分で書く物: §6.1 の 5 つの小さな関数（名前 → 札 → パス・URL）だけ。表の引きで、暗号の処理は書かない

### 9.2 定義の表

| 名前 | 値 | 置き場 |
|---|---|---|
| `FYIPQ_SIGNING_ALGORITHM` | `ML-DSA-87` | `scripts/lib/identity-pq.sh`（`FYIPQ_ALGORITHM` から名前を変える） |
| `FYIPQ_ACCEPTED_ALGORITHMS` | `ML-DSA-44 ML-DSA-65 ML-DSA-87` | 同上（新） |
| `FYIPQ_STANDARD`・`FYIPQ_CONTEXT`・`FYIPQ_MIN_OPENSSL`・`FYIPQ_SITE_URL` | 今のまま | 同上 |
| 公開鍵の相対パスの形 | `public/.well-known/operator-identity-<札>.pub` | 同上の `fyipq__pub_rel_for`（形はここだけに書く） |
| 署名の相対パスの形 | `public/api/identity.json.<札>.sig` | 同上の `fyipq__sig_rel_for` |
| schema の enum | `ML-DSA-44`・`ML-DSA-65`・`ML-DSA-87` | `public/api/identity.schema.v2.json`（公開の契約。L7 で上の集合と比べる） |
| Wycheproof の出所の commit・元のファイルの SHA-256 | §7.3 | `tests/identity-pq-levels/fixtures/wycheproof-mldsa-verify-subset.json` の頭（取り出しの台本はそこを読む） |
| 試験のデータの大きさの上限 | 1 MiB | `tests/identity-pq-levels/extract-wycheproof-subset.sh` の定数 |

### 9.3 MVC の分け方（CLI のため「入口／処理／保存」）

| 部品 | 役 |
|---|---|
| `scripts/check-identity-pq.sh` | 入口（引数・exit の番号）と処理の呼び出し。判定の材料は lib から |
| `scripts/lib/identity-pq.sh` | 処理（定数・水準の判定・パスの組み立て・OpenSSL の呼び出し） |
| `public/api/identity.schema.v2.json` | 保存の形（公開の契約） |
| 試験のデータの JSON | 保存（試験の入力） |

### 9.4 デザインパターン

無し。3 つの水準の違いは名前の値だけで、処理（読み込み・検証の命令）は同じ。表（集合 1 つ）と関数で足りる。Strategy などの層は作らない。

### 9.5 命名

- 水準を表す変数は `*_ALGORITHM`／`algorithm`（FIPS 204 の名前 `ML-DSA-NN`）、ファイルの名前の札は `*file_tag`（`mldsaNN`）で、2 つを混ぜない
- 署名の水準は `SIGNING`、受ける水準は `ACCEPTED` を名前に入れる
- 道具の中の宣言された水準は `claimed_algorithm`、鍵の実物の水準は `key_algorithm`
- 関数は今の lib の型（`fyipq__` ＋ 動詞か `is_`）

### 9.6 横断の部品（Utility）

- 水準 → 札 → パス・URL は `scripts/lib/identity-pq.sh` の §6.1 の関数だけ。この設計で触るファイルは必ずこれを呼び、`mldsa` の文字を自分で組み立てない（確かめ: 触ったファイルに限って `grep -n "mldsa[0-9]" <触ったファイル>` の当たりが lib・試験のデータ・文書の命令の比べの所だけ）
- 範囲の外（触らない）: `scripts/cycle-transition.sh` とその試験・`scripts/operator-local/test-gen-identity.sh`・`install-rehearsal-preflight.sh`・`check-pulsevm-upstream.sh` の `mldsa87`・`mldsa-` の文字。どれも署名する側（今の 87 のファイル）を指す物で、署名の水準は変えないので直さない。転換の台本は次の転換（cycle 8→9）の前の束で扱うかを総監督が決める（台帳の「次の工程」）。ただし `check-pulsevm-upstream.sh` の T9 の文だけは §6.6 のとおり直す
- 使い捨ての鍵は `tests/lib/pq-test-key.sh` だけで作る

### 9.7 部品の大きさとつなぎ目

| 部品 | 1 つの仕事 | つなぎ目 |
|---|---|---|
| `fyipq__is_accepted_algorithm` | 名前が受ける集合にあるかを答える | 引数 1 → 0／1 |
| `fyipq__file_tag` | 水準の名前を札にする | 引数 1 → 札を印字、失敗は 1 |
| `fyipq__pub_rel_for` ほか 3 つ | 水準からパス・URL を作る | 引数 1 → 印字、失敗は 1 |
| `check-identity-pq.sh` | repo の manifest の PQ の部分を確かめる | 引数 `--require-sig-verify`、環境 `FYD_REPO_ROOT`・`FY_OPENSSL` → exit 0／2／3／4（今のまま） |
| `extract-wycheproof-subset.sh` | 元のファイルから試験のデータを取り出す | 引数: 元のファイルのある dir → 試験のデータを書く。SHA-256 の不一致・上限の超えで止まる |
| `test-identity-pq-levels.sh` | §7.2 の L1〜L7 | `FY_REQUIRE_PQ=1` で OpenSSL が無ければ落ちる（今の試験と同じ） |

古くなる物: `FYIPQ_ALGORITHM` の名前（残さず消す）、C9・C10 の「87 以外は identity の鍵でない」の文。

## 10. AI が外に働きかける口の 5 つの節

この設計は、鍵・外部のサーバとの接点・お金・外部への送信の口を新しく作らない。

1. 絞った権限: 無し（新しい鍵・権限を作らない。署名の鍵は今の 1 本のまま）
2. 上限: 無し（額・回数の生じる操作が無い）
3. 許可の一覧: 無し（新しい送り先が無い。公開は今の git の deploy の道のまま）
4. 読まれる記録とその読み手: 無し（新しい記録を作らない。CI の出力は今のまま）
5. 人の承認の所: 無し（新しい不可逆な一手は無い。push と deploy は今までどおり経営者の 1 行の承認）

見張り: `scripts/check-pulsevm-upstream.sh` の T9（PR #116 の状態の変化）を今のまま使う。マージを知らせたら、§4 の表をマージされた中身と照らし直す（水準の集合・文字の形・文脈の文字列）。

## 11. 実装の工程の切り方（監督への手がかり）

依存の無い 3 本に分けられる（つなぎ目は §6.1 の関数の名前と形。先にこの設計書で決めた）:

1. lib と道具: `scripts/lib/identity-pq.sh`・`scripts/check-identity-pq.sh`・名前の変更を当てる全ての `.sh`・C9／C10 の直し・P8
2. 3 水準の試験: `tests/identity-pq-levels/`（台本・試験のデータ・試験）・`tests/lib/pq-test-key.sh` の水準の引数・CI の 3 つの workflow
3. schema と文書: schema・`IDENTITY_SCHEMA_CHANGELOG.md`・`IDENTITY_VERIFICATION.md`・前の設計書の 1 行・T9 の文・公開のページと `llms.txt`

2 は 1 の関数を呼ぶので、合流は 1 → 2 の順。3 は独立。担当の指示書には「vault を引いた結果」と「機械化した道具か、しない理由」の 2 行を必ず書く（憲法 6 章 #18）。

## 12. 設計室の判断（経営者が読む時に確かめる所）

- `FYIPQ_ALGORITHM` を `FYIPQ_SIGNING_ALGORITHM` に名前を変える（§6.1）
- 確かめる道具は「宣言が署名の水準（87）か」を見ない。87 に固定するのは署名する側の試験（§6.2・P8）
- PulseVM の文字の形（`PUB_MLDSA…`）には合わせない（§4）
- Wycheproof の一部を公開の repo に試験のデータとして置く（上限 1 MiB）（§7.3）
- 公開の文に PulseVM の名前を出さない（§8）
- Wycheproof の照らし（L5）は OpenSSL そのものを確かめ、道具の通り道は使い捨ての鍵の試験で確かめる（§7.2）
- 試験 C9 を消し L4 に寄せる（§7.2）
- 転換の台本の `mldsa87` の文字は今回の範囲に入れない（§9.6）
- OpenSSL が無い時の exit 4 が先に勝つ今の順を変えない（§6.2）

## 13. 担当に任せる所

- Wycheproof の一部の具体的な選び（§7.3 の選び方と上限の中で）
- 試験の出力の文の言い回し（§6.2 の FAIL の行の形は守る）
- 文書の文の細かい言い回し（§6.6・§8 の範囲の中で）
