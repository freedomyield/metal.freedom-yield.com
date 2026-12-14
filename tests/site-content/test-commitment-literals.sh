#!/usr/bin/env bash
# 約束の値の「写し」を落とす門。ページの元（site/content/**/*.njk）と辞書（site/assets/js/i18n/{en,ja}.js の claim. 以外の鍵）に、
# 数＋時間（「N 時間」「N hours」「N-hour」。全角・半角の空白の有無を問わない）・A-Chain・稼働の保証の言い方（語の順・否定の語を問わず。例外の一覧に全文で載せた行だけ通す）を直に書くと落ちる。
# 約束の値の正本は site/_data/commitments.js。ページは {{ "claim.xxx" | t }} か {{ commitments.xxx }} で読む。
# 例外の一覧に無い物は全て落とす。見るファイルが 0 件でも落とす（空振りを緑にしない）。SECURITY.md の受け取りの時間は正本と同じであること。
# 自己試験: ページの元に「48 時間」「24 h」「48 business hours」「稼働の保証」を足す／例外を 1 行消す／SECURITY.md の数を変える、の写しがそれぞれ落ちる。
# 使い方: bash tests/site-content/test-commitment-literals.sh
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
COMMITMENTS_MODULE="site/_data/commitments.js"
SOURCE_DIRS="site/content site/assets/js/i18n"
SECURITY_DOC="SECURITY.md"
CLAIM_KEY_LINE='^[[:space:]]*"claim\.'
DIGIT='([0-9]|０|１|２|３|４|５|６|７|８|９)'
# 数の後に語が 2 つまで挟まってよい（"48 business hours"）。単位は hour(s)・h・hr(s)・-hour・時間
HOURS_PATTERN="${DIGIT}+( |　|\"|'|\\}\\})*(([ぁ-んァ-ヶ一-龠]{1,4}( |　)*)?時間|([A-Za-z]+( |　)+){0,2}(h|hrs?|hours?|-hour)([^A-Za-z]|\$))"
CHAIN_PATTERN='A-Chain'
# 稼働の保証: 「稼働の話の語」と「保証の語」が同じ行に在れば（語の順を問わず・否定の語があっても）落とす
GUARANTEE_SUBJECT='(uptime|availability|稼働)'
GUARANTEE_WORD='(guarantee|保証)'
PASS=0; FAIL=0

# 例外の一覧: 「ファイル|行の中の文字列|理由」。その文字列を行から取り除いた残りを見る（同じ行の別の写しは落ちる）。
# 約束の値（正本の 5 つ）でないものだけ。値なら Task 2 に戻してページを正本から読む形に直す。
EXCEPTIONS=(
  "site/content/ja/incidents.njk|<dt>SEV-1 Critical(重大)</dt><dd>鍵漏洩、validator 24 時間以上ダウン|incident の重さの定義（validator が何時間落ちたら重大か）で、約束の値ではない"
  "site/content/en/incidents.njk|<dt>SEV-1 Critical</dt><dd>Key compromise, validator down ≥ 24 h|同上の英語（重さの定義）"
  "site/content/ja/incidents.njk|<dt>SEV-2 High(大)</dt><dd>サイト完全停止、metalgo 4 時間以上ダウン|同上（大の定義）"
  "site/content/ja/incidents.njk|<dt>SEV-3 Medium(中)</dt><dd>TLS 期限警告、デプロイ連続失敗、一時的性能劣化。一次対応の目標は 2 時間以内|incident の一次対応の目標（記録を出す時間 incidentRecordHours とは別の、一次対応の目標の段）で、正本の 5 つの値ではない"
  "site/content/en/incidents.njk|<dt>SEV-3 Medium</dt><dd>TLS expiry warning, deploy failures, transient performance degradation. Initial response target: within 2 hours|同上の英語（一次対応の目標）"
  "site/content/ja/commitments.njk|<strong>初動 acknowledge</strong>: 検知から JP 営業時間内 2 時間以内、 営業時間外 8 時間以内|incident の初動 acknowledge の目標で、正本の 5 つの値ではない"
  "site/content/ja/commitments.njk|<strong>status update cadence</strong>: incident open 中は 4 時間毎に状況更新|incident open 中の更新の間隔で、正本の 5 つの値ではない"
  "site/content/ja/commitments.njk|<strong>resolve または開示への escalate</strong>: 24 時間以内 (= 上記|incident の解決または開示への escalate の目標で、正本の 5 つの値ではない（記録を出す incidentRecordHours とは別）"
  "site/content/en/commitments.njk|<strong>Acknowledge</strong>: ≤ 2 hours from detection on Japan business hours, ≤ 8 hours otherwise|同上の英語（初動 acknowledge の目標）"
  "site/content/en/commitments.njk|<strong>Status update cadence</strong>: every 4 hours|同上の英語（更新の間隔）"
  "site/content/en/commitments.njk|<strong>Resolve or escalate to disclosure</strong>: ≤ 24 hours|同上の英語（解決または escalate の目標）"
  "site/assets/js/i18n/ja.js|\"page.network.age\": \"データは最大でおよそ 24 時間前|network ページのデータの古さの説明で、約束の値ではない"
  "site/assets/js/i18n/en.js|\"page.network.age\": \"The data can be up to about 24 hours old|同上の英語（データの古さ）"
  "site/content/ja/data.njk|<dt>更新</dt><dd>1 時間ごと|上流 API へのキャッシュ TTL の説明で、約束の値ではない"
  "site/content/en/incidents.njk|<dt>SEV-2 High</dt><dd>Site down, metalgo down ≥ 4 h, uptime score &lt; 80%. Initial response target: within 30 minutes.|同上の英語（大の定義。metalgo が何時間落ちたら大か）で、約束の値ではない"
  "site/content/ja/selection-evidence.njk|<p>運用者は契約的な uptime SLA、 委任報酬の保証、 subnet 受入 commitment は公開しません。|稼働の保証をしない、という否定の開示の文（保証の約束ではない）"
  "site/content/en/selection-evidence.njk|<p>The operator does not publish a contractual uptime SLA, a delegation-reward guarantee, or a subnet-acceptance commitment.|同上の英語（保証をしない、という否定の開示の文）"
)

# scan_literals <root> <例外の一覧の文字列（改行区切り）>: 落ちる写しを「ファイル:行番号: 行」で出す。見たファイルが 0 件なら "none"
scan_literals() {
  local root="$1" exc="$2" dir f rel
  local files=()
  for dir in $SOURCE_DIRS; do
    [ -d "$root/$dir" ] || continue
    while IFS= read -r f; do files+=("$f"); done < <(find "$root/$dir" -type f \( -name '*.njk' -o -name 'en.js' -o -name 'ja.js' \))
  done
  [ "${#files[@]}" -gt 0 ] || { echo none; return; }
  for f in "${files[@]}"; do
    rel="${f#"$root"/}"
    EXC_TEXT="$exc" awk -v rel="$rel" -v claim="$CLAIM_KEY_LINE" -v hours="$HOURS_PATTERN" -v chain="$CHAIN_PATTERN" \
        -v gsubj="$GUARANTEE_SUBJECT" -v gword="$GUARANTEE_WORD" '
      BEGIN { n = split(ENVIRON["EXC_TEXT"], rows, "\n"); for (i = 1; i <= n; i++) { split(rows[i], p, "|"); if (p[1] == rel && p[2] != "") frags[++m] = p[2] } }
      rel ~ /^site\/assets\/js\/i18n\// && $0 ~ claim { next }
      { rest = $0
        for (i = 1; i <= m; i++) { while ((k = index(rest, frags[i])) > 0) rest = substr(rest, 1, k - 1) substr(rest, k + length(frags[i])) }
        # 正本を読む 2 つの形だけ除く（鍵の名前に uptime・guarantee が入る）。{{ }} の中の他の物は写しとして見る
        gsub(/\{\{ *["\047]claim\.[A-Za-z0-9_.]+["\047] *\| *t *\}\}/, "", rest)
        gsub(/\{\{ *commitments\.[A-Za-z0-9_]+ *\}\}/, "", rest)
        low = tolower(rest)
        hit = (low ~ hours) || (index(rest, chain) > 0) || ((low ~ gsubj) && (low ~ gword))
        if (hit) print rel ":" NR ": " $0 }' "$f"
  done
  return 0
}

# check_security_ack <root> <正本の時間>: SECURITY.md の「within **N hours**」の N が正本と同じなら 0。無い・違うなら 1
check_security_ack() {
  local root="$1" want="$2" got
  got="$(grep -oE 'within \*\*[0-9]+ hours?\*\*' "$root/$SECURITY_DOC" 2>/dev/null | grep -oE '[0-9]+' | head -n 1)"
  [ -n "$got" ] && [ "$got" = "$want" ]
}

exceptions_text() { printf '%s\n' "${EXCEPTIONS[@]}"; }

# expect <name> <pass|fail> <root> <exceptions の文字列> <正本の時間>: 門の判定が want のとおりか
expect() {
  local name="$1" want="$2" root="$3" exc="$4" ack="$5" out verdict=pass
  out="$(scan_literals "$root" "$exc")"
  [ -z "$out" ] || verdict=fail
  check_security_ack "$root" "$ack" || verdict=fail
  if [ "$verdict" = "$want" ]; then PASS=$((PASS+1)); echo "PASS: $name"
  else FAIL=$((FAIL+1)); echo "FAIL: $name (判定: $verdict)"; [ -n "$out" ] && printf '%s\n' "$out" | head -n 10; fi
}

ACK_HOURS="$(cd "$ROOT" && node --input-type=module -e "import c from './$COMMITMENTS_MODULE'; console.log(c.securityAckBusinessHours)" 2>/dev/null)"
case "$ACK_HOURS" in ''|*[!0-9]*) echo "FAIL: 正本から securityAckBusinessHours を読めない"; exit 1 ;; esac

expect "本物の木: 約束の値の写しが無く、SECURITY.md の数が正本と同じ" pass "$ROOT" "$(exceptions_text)" "$ACK_HOURS"

SELF="$HERE/.tmp-commitment-literals"
cleanup() { rm -rf "$SELF"; }
trap cleanup EXIT
cleanup
mkdir -p "$SELF/site" "$SELF/empty" || exit 1
cp -R "$ROOT/site/content" "$SELF/site/content"
mkdir -p "$SELF/site/assets/js" && cp -R "$ROOT/site/assets/js/i18n" "$SELF/site/assets/js/i18n"
cp "$ROOT/$SECURITY_DOC" "$SELF/$SECURITY_DOC"

expect "自己: 写した木はそのまま通る" pass "$SELF" "$(exceptions_text)" "$ACK_HOURS"
printf '<p>返信は 48 時間以内</p>\n' >>"$SELF/site/content/ja/pledge.njk"
expect "自己 (a): ページの元に「48 時間」を足すと落ちる" fail "$SELF" "$(exceptions_text)" "$ACK_HOURS"
cp "$ROOT/site/content/ja/pledge.njk" "$SELF/site/content/ja/pledge.njk"
printf '<p>Reply within 24-hour</p>\n' >>"$SELF/site/content/en/pledge.njk"
expect "自己 (a2): 英語の「-hour」の写しも落ちる" fail "$SELF" "$(exceptions_text)" "$ACK_HOURS"
cp "$ROOT/site/content/en/pledge.njk" "$SELF/site/content/en/pledge.njk"
sed -i.bak 's/validator 24 時間以上ダウン、/validator 24 時間以上ダウン、返信は 48 時間以内、/' "$SELF/site/content/ja/incidents.njk"; rm -f "$SELF/site/content/ja/incidents.njk.bak"
expect "自己 (g): 例外の行に別の写しを足すと落ちる" fail "$SELF" "$(exceptions_text)" "$ACK_HOURS"
cp "$ROOT/site/content/ja/incidents.njk" "$SELF/site/content/ja/incidents.njk"
printf '<p>Reply ≤ 24 hours</p>\n' >>"$SELF/site/content/en/commitments.njk"
expect "自己 (h): 例外と同じ数を同じ file の別の所に足すと落ちる" fail "$SELF" "$(exceptions_text)" "$ACK_HOURS"
cp "$ROOT/site/content/en/commitments.njk" "$SELF/site/content/en/commitments.njk"
expect "自己 (b): 例外の 1 行を消すと落ちる" fail "$SELF" "$(exceptions_text | sed '1d')" "$ACK_HOURS"
sed -i.bak 's/within \*\*48 hours\*\*/within **72 hours**/' "$SELF/$SECURITY_DOC"; rm -f "$SELF/$SECURITY_DOC.bak"
expect "自己 (c): SECURITY.md の 48 を 72 にすると落ちる" fail "$SELF" "$(exceptions_text)" "$ACK_HOURS"
cp "$ROOT/$SECURITY_DOC" "$SELF/$SECURITY_DOC"
printf '  "page.x": "A-Chain に刻む",\n' >>"$SELF/site/assets/js/i18n/ja.js"
expect "自己 (d): 辞書の claim 以外の鍵の A-Chain で落ちる" fail "$SELF" "$(exceptions_text)" "$ACK_HOURS"
cp "$ROOT/site/assets/js/i18n/ja.js" "$SELF/site/assets/js/i18n/ja.js"
printf '  "page.y": "uptime guarantee 100%%",\n' >>"$SELF/site/assets/js/i18n/en.js"
expect "自己 (e): 否定の無い稼働の保証の言い方で落ちる" fail "$SELF" "$(exceptions_text)" "$ACK_HOURS"
cp "$ROOT/site/assets/js/i18n/en.js" "$SELF/site/assets/js/i18n/en.js"
printf '  "claim.zzz": "within 48 hours",\n' >>"$SELF/site/assets/js/i18n/en.js"
expect "自己 (f): claim. の鍵の行は見ない（通る）" pass "$SELF" "$(exceptions_text)" "$ACK_HOURS"
# 言い回しを変えた写し・反対の文が、ページの元に 1 行足されると落ちる（落ちる側に倒す。否定の語があっても通さない）
expect_appended_fails() {
  local name="$1" line="$2" target="$SELF/site/content/en/pledge.njk"
  printf '<p>%s</p>\n' "$line" >>"$target"
  expect "自己 (i): $name" fail "$SELF" "$(exceptions_text)" "$ACK_HOURS"
  cp "$ROOT/site/content/en/pledge.njk" "$target"
}
expect_appended_fails "「24 h」（h の略）" "Record within 24 h of resolution."
expect_appended_fails "「24h」（空白なしの h）" "Record within 24h of resolution."
expect_appended_fails "「48 business hours」（数と単位の間に語）" "We acknowledge within 48 business hours."
expect_appended_fails "2026-12-11 の誤った文（No SLA の否定があっても保証の語は落とす）" "No SLA. No uptime guarantee for the endpoints themselves — only for the validator they describe."
expect_appended_fails "「We guarantee 99.9% uptime.」（語の順が逆）" "We guarantee 99.9% uptime."
expect_appended_fails "{{ }} の中の「48 hours」（読む形ではない）" '{{ "48 hours" }}'
expect_appended_fails "{{ }} の中の保証の文" '{{ "We guarantee uptime" }}'
expect_appended_fails "数が {{ }} の中" 'Reply within {{ "48" }} hours'
expect_appended_fails "ja「48 営業時間」（数と時間の間に語）" "48 営業時間以内に返信"
expect_appended_fails "「稼働を保証します。」" "稼働を保証します。"
[ "$(scan_literals "$SELF/empty" "")" = none ] && { PASS=$((PASS+1)); echo "PASS: 自己: 見るファイルが 0 件なら none（空振りを緑にしない）"; } || { FAIL=$((FAIL+1)); echo "FAIL: 自己: 0 件の扱い"; }

cleanup
echo "commitment-literals: $PASS passed, $FAIL failed"
if [ "$FAIL" -eq 0 ]; then echo "RESULT: PASS"; else echo "RESULT: FAIL"; exit 1; fi
