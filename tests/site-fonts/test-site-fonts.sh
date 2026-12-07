#!/usr/bin/env bash
# build-fonts.mjs の試験。fixtures を .tmp-out/ に写して走らせる。出力も .tmp-out/ の中。
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SCRIPT="${BUILD_FONTS_SCRIPT:-$ROOT/scripts/site/build-fonts.mjs}"
FONTS="$ROOT/site/assets/fonts"
OUT="$HERE/.tmp-out"
FAILS=0; PASSES=0
pass() { PASSES=$((PASSES+1)); echo "PASS: $1"; }
fail() { FAILS=$((FAILS+1)); echo "FAIL: $1"; }
cleanup() { rm -rf "$OUT"; }
trap cleanup EXIT
fresh() { rm -rf "$OUT"; mkdir -p "$OUT/html" "$OUT/public/assets/fonts"; cp -R "$HERE/fixtures/." "$OUT/html/"; }
run() { node "$SCRIPT" "$OUT/html" "$FONTS" "$OUT/public/assets/fonts" >/dev/null 2>&1; }
names() { (cd "$OUT/public/assets/fonts" && ls *.woff2 2>/dev/null | sort); }
snapshot() { (cd "$OUT/public" && find . -type f | sort | while read -r f; do echo "$f $(shasum -a 256 < "$f" | cut -c1-16)"; done); }

# 引数が足りないと exit 2
node "$SCRIPT" >/dev/null 2>&1; [ $? -eq 2 ] && pass "no argument exits 2" || fail "no argument exits 2"
node "$SCRIPT" a b >/dev/null 2>&1; [ $? -eq 2 ] && pass "two arguments exit 2" || fail "two arguments exit 2"

# (1) woff2 が 2 つ・名の形・先頭が wOF2
fresh; run; N="$(names)"
if [ "$(echo "$N" | wc -l | tr -d ' ')" = "2" ] \
  && echo "$N" | grep -Eq '^mplus1\.[0-9a-f]{8}\.woff2$' && echo "$N" | grep -Eq '^mplus1-code\.[0-9a-f]{8}\.woff2$' \
  && [ "$(head -c 4 "$OUT/public/assets/fonts/$(echo "$N" | head -1)")" = "wOF2" ] \
  && [ "$(head -c 4 "$OUT/public/assets/fonts/$(echo "$N" | tail -1)")" = "wOF2" ]; then pass "two woff2 files, named with 8-char hash, wOF2 magic"; else fail "two woff2 files, named with 8-char hash, wOF2 magic"; fi

# (2) fonts.css が 2 つの名を指し、定める値が決まりどおり
CSS="$OUT/public/assets/css/fonts.css"
if [ -f "$CSS" ] && grep -q 'font-family: "M PLUS 1"' "$CSS" && grep -q 'font-family: "M PLUS 1 Code"' "$CSS" \
  && grep -q 'font-weight: 100 900' "$CSS" && grep -q 'font-weight: 100 700' "$CSS" \
  && [ "$(grep -c 'font-display: swap' "$CSS")" = "2" ] \
  && for f in $N; do grep -q "/assets/fonts/$f" "$CSS" || exit 1; done; then pass "fonts.css points at both files with the family and weight ranges"; else fail "fonts.css points at both files with the family and weight ranges"; fi

# (3) 同じ入力で 2 回走らせて同じ（2 回目は前回の出力が残っている状態）・新しい物から走らせても同じ
A="$(snapshot)"; run; B="$(snapshot)"; fresh; run; C="$(snapshot)"
[ "$A" = "$B" ] && [ "$A" = "$C" ] && pass "deterministic (rerun and fresh run identical)" || fail "deterministic (rerun and fresh run identical)"

# (4) 日本語の字を 1 字足すとハッシュが変わり、前回の出力は消える
OLD="$(names)"; fresh; run; BASE="$(names)"
printf '<p>醒</p>\n' >> "$OUT/html/ja/index.html"; run; NEW="$(names)"
[ "$BASE" != "$NEW" ] && [ "$(echo "$NEW" | wc -l | tr -d ' ')" = "2" ] && pass "one added Japanese character changes the hashes and stale files are removed" || fail "one added Japanese character changes the hashes and stale files are removed"

# (5) 属性の値にだけある字でも変わる
fresh; run; BASE="$(names)"
printf '<img alt="醒" src="a.png">\n' >> "$OUT/html/index.html"; run; NEW="$(names)"
[ "$BASE" != "$NEW" ] && pass "a character only inside an attribute value changes the hashes" || fail "a character only inside an attribute value changes the hashes"

# (6) api/ と status/ の字は数えない
fresh; run; BASE="$(names)"
printf '<p>醒</p>\n' >> "$OUT/html/api/data.html"; printf '<p>醒</p>\n' >> "$OUT/html/status/index.html"; run; NEW="$(names)"
[ "$BASE" = "$NEW" ] && pass "api/ and status/ pages do not contribute characters" || fail "api/ and status/ pages do not contribute characters"

echo "RESULT: $PASSES passed, $FAILS failed"
[ "$FAILS" -eq 0 ]
