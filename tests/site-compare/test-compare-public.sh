#!/usr/bin/env bash
# compare-public.mjs の試験。台本は自分の dir の中で完結する。
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SCRIPT="${COMPARE_SCRIPT:-$ROOT/scripts/site/compare-public.mjs}"
TMP="$HERE/.tmp-compare"
rm -rf "$TMP"; mkdir -p "$TMP/built/assets" "$TMP/built/sub"
trap 'rm -rf "$TMP"' EXIT
PASS=0; FAIL=0
ok() { PASS=$((PASS+1)); echo "PASS $1"; }
ng() { FAIL=$((FAIL+1)); echo "FAIL $1"; }

printf 'public/index.html\npublic/old.txt\npublic/assets/a.css\npublic/zz/only-old.js\n' > "$TMP/tracked.txt"
: > "$TMP/built/index.html"; : > "$TMP/built/assets/a.css"; : > "$TMP/built/new.html"; : > "$TMP/built/sub/b.js"

# (A) 3 つの分け方・名の順
OUT="$(node "$SCRIPT" "$TMP/tracked.txt" "$TMP/built" 2>/dev/null)"; RC=$?
EXPECT='{"both":["public/assets/a.css","public/index.html"],"oldOnly":["public/old.txt","public/zz/only-old.js"],"newOnly":["public/new.html","public/sub/b.js"]}'
GOT="$(printf '%s' "$OUT" | node -e 'const j=JSON.parse(require("fs").readFileSync(0,"utf8"));process.stdout.write(JSON.stringify(j))' 2>/dev/null)"
[ "$RC" = 0 ] && [ "$GOT" = "$EXPECT" ] && ok "A: both/oldOnly/newOnly split and order" || { ng "A: split (rc=$RC got=$GOT)"; }

# (B) 引数が欠ける・読めない → exit 2
node "$SCRIPT" >/dev/null 2>&1; [ $? = 2 ] && ok "B1: no args exit 2" || ng "B1: no args"
node "$SCRIPT" "$TMP/tracked.txt" >/dev/null 2>&1; [ $? = 2 ] && ok "B2: one arg exit 2" || ng "B2: one arg"
node "$SCRIPT" "$TMP/missing.txt" "$TMP/built" >/dev/null 2>&1; [ $? = 2 ] && ok "B3: unreadable list exit 2" || ng "B3: unreadable list"
node "$SCRIPT" "$TMP/tracked.txt" "$TMP/missing-dir" >/dev/null 2>&1; [ $? = 2 ] && ok "B4: unreadable built dir exit 2" || ng "B4: unreadable dir"

echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" = 0 ]
