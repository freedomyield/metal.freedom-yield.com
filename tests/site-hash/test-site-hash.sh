#!/usr/bin/env bash
# hash-assets.mjs の試験。fixtures を .tmp-run/ に写して走らせる。
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SCRIPT="${HASH_ASSETS_SCRIPT:-$ROOT/scripts/site/hash-assets.mjs}"
RUN="$HERE/.tmp-run"
FAILS=0; PASSES=0
pass() { PASSES=$((PASSES+1)); echo "PASS: $1"; }
fail() { FAILS=$((FAILS+1)); echo "FAIL: $1"; }
cleanup() { rm -rf "$RUN"; }
trap cleanup EXIT
fresh() { rm -rf "$RUN"; mkdir -p "$RUN"; cp -R "$HERE/fixtures/." "$RUN/"; }
snapshot() { (cd "$1" && find . -type f | sort | while read -r f; do echo "$f $(shasum -a 256 < "$f" | cut -c1-16)"; done); }

# 引数なしは exit 2
node "$SCRIPT" >/dev/null 2>&1; [ $? -eq 2 ] && pass "no argument exits 2" || fail "no argument exits 2"

# (1) 名と参照が書き換わる
fresh; node "$SCRIPT" "$RUN" >/dev/null 2>&1
MAIN="$(cd "$RUN/assets/js" && ls main.*.js 2>/dev/null | head -1)"
if [ -n "$MAIN" ] && [ ! -e "$RUN/assets/js/main.js" ] \
  && grep -q "/assets/js/$MAIN" "$RUN/index.html" && grep -q "/assets/js/$MAIN" "$RUN/ja/index.html" \
  && grep -Eq '/assets/css/site\.[0-9a-f]{8}\.css' "$RUN/index.html" \
  && grep -Eq "from '\./util\.[0-9a-f]{8}\.js'" "$RUN/assets/js/$MAIN" \
  && grep -Eq "from '/assets/js/format\.[0-9a-f]{8}\.js'" "$RUN/assets/js/$MAIN" \
  && [ -e "$RUN/assets/js/vendor/lib.js" ]; then pass "names and references rewritten (vendor untouched)"; else fail "names and references rewritten (vendor untouched)"; fi

# (2) 2 回走らせて結果が同じ（2 回目は Eleventy が出力を消さずに素を書き直した状態＝前回の出力が残る上に素が戻る）
A="$(snapshot "$RUN")"
fresh; node "$SCRIPT" "$RUN" >/dev/null 2>&1; cp -R "$HERE/fixtures/." "$RUN/"; node "$SCRIPT" "$RUN" >/dev/null 2>&1
B="$(snapshot "$RUN")"
fresh; node "$SCRIPT" "$RUN" >/dev/null 2>&1; C="$(snapshot "$RUN")"
[ "$A" = "$B" ] && [ "$A" = "$C" ] && pass "deterministic (second run and fresh run identical)" || fail "deterministic (second run and fresh run identical)"

# (3) import される側の中身の変化で、import する側のハッシュが変わる
fresh; echo "// changed" >> "$RUN/assets/js/util.js"; node "$SCRIPT" "$RUN" >/dev/null 2>&1
MAIN2="$(cd "$RUN/assets/js" && ls main.*.js 2>/dev/null | head -1)"
[ -n "$MAIN2" ] && [ "$MAIN2" != "$MAIN" ] && pass "importer hash changes when imported file changes" || fail "importer hash changes when imported file changes"

# (4) 参照の無い古いハッシュの名が残らない
fresh; echo "old" > "$RUN/assets/js/util.deadbeef.js"; echo "old" > "$RUN/assets/css/site.0badf00d.css"
node "$SCRIPT" "$RUN" >/dev/null 2>&1
LEFT="$(cd "$RUN/assets" && find . -name '*deadbeef*' -o -name '*0badf00d*' | wc -l | tr -d ' ')"
COUNT="$(cd "$RUN/assets" && ls js/util.*.js | wc -l | tr -d ' ')"
[ "$LEFT" = "0" ] && [ "$COUNT" = "1" ] && pass "stale hashed outputs removed" || fail "stale hashed outputs removed"

# (5) 写真の webp もハッシュの名になり、src と srcset（カンマ区切りの複数）が書き換わる。素の名は残らない
fresh; node "$SCRIPT" "$RUN" >/dev/null 2>&1
P8="$(cd "$RUN/assets/photos" && ls demo-800.*.webp 2>/dev/null | head -1)"
P16="$(cd "$RUN/assets/photos" && ls demo-1600.*.webp 2>/dev/null | head -1)"
if [ -n "$P8" ] && [ -n "$P16" ] && [ ! -e "$RUN/assets/photos/demo-800.webp" ] && [ ! -e "$RUN/assets/photos/demo-1600.webp" ] \
  && grep -q "src=\"/assets/photos/$P16\"" "$RUN/index.html" \
  && grep -q "srcset=\"/assets/photos/$P8 800w, /assets/photos/$P16 1600w\"" "$RUN/index.html" \
  && cmp -s "$HERE/fixtures/assets/photos/demo-800.webp" "$RUN/assets/photos/$P8"; then pass "photos hashed, src and srcset rewritten, bytes unchanged"; else fail "photos hashed, src and srcset rewritten, bytes unchanged"; fi

# (6) 写真の中身が変わるとハッシュの名が変わる／参照の無い古い写真のハッシュの名が残らない
fresh; echo "x" >> "$RUN/assets/photos/demo-800.webp"; echo "old" > "$RUN/assets/photos/demo-800.deadbeef.webp"
node "$SCRIPT" "$RUN" >/dev/null 2>&1
Q8="$(cd "$RUN/assets/photos" && ls demo-800.*.webp 2>/dev/null | head -1)"
N8="$(cd "$RUN/assets/photos" && ls demo-800.*.webp 2>/dev/null | wc -l | tr -d ' ')"
[ -n "$P8" ] && [ -n "$Q8" ] && [ "$Q8" != "$P8" ] && [ "$Q8" != "demo-800.deadbeef.webp" ] && [ "$N8" = "1" ] && pass "photo hash follows content, stale photo outputs removed" || fail "photo hash follows content, stale photo outputs removed"

# 循環は exit 1
fresh; echo "import './main.js';" >> "$RUN/assets/js/util.js"; node "$SCRIPT" "$RUN" >/dev/null 2>&1
[ $? -eq 1 ] && pass "import cycle exits 1" || fail "import cycle exits 1"

echo "passed=$PASSES failed=$FAILS"
[ "$FAILS" -eq 0 ]
