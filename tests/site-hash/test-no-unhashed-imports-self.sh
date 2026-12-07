#!/usr/bin/env bash
# 門 test-no-unhashed-imports.sh の自分の試験（W21B）と、page-home.js が静的 import だけで読むことの確認。
# 門の道は GATE_SCRIPT で替えられる（壊した写しで落ちるのを見るため）。
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
GATE="${GATE_SCRIPT:-$HERE/test-no-unhashed-imports.sh}"
PAGE_HOME="${PAGE_HOME_SCRIPT:-$ROOT/site/assets/js/page-home.js}"
RUN="$HERE/.tmp-noimp"
FAILS=0; PASSES=0
pass() { PASSES=$((PASSES+1)); echo "PASS: $1"; }
fail() { FAILS=$((FAILS+1)); echo "FAIL: $1"; }
trap 'rm -rf "$RUN"' EXIT
fresh() { rm -rf "$RUN"; mkdir -p "$RUN/js"; }

# P1: page-home.js は動的 import を持たず、ART_MODULE_URLS も無い
if [ "$(grep -c 'import(' "$PAGE_HOME")" = "0" ]; then pass "page-home.js has no dynamic import("; else fail "page-home.js has no dynamic import("; fi
if [ "$(grep -c 'ART_MODULE_URLS' "$PAGE_HOME")" = "0" ]; then pass "page-home.js has no ART_MODULE_URLS"; else fail "page-home.js has no ART_MODULE_URLS"; fi

# P3: ハッシュの名だけの写しで PASS
fresh
printf 'import { a } from "./day-strip.0123abcd.js";\nexport * from '"'"'../x.89abcdef.js'"'"';\nconst n = "not a path.js";\n' > "$RUN/js/ok.js"
bash "$GATE" "$RUN/js" >/dev/null 2>&1 && pass "hashed names only: PASS" || fail "hashed names only: PASS"

# ハッシュの無い文字列を 1 つ含む写しで FAIL（ファイル:行 を出す）
fresh
printf 'const x = 1;\nconst u = "./day-strip.js";\n' > "$RUN/js/bad.js"
OUT="$(bash "$GATE" "$RUN/js" 2>&1)"; RC=$?
if [ "$RC" -ne 0 ] && echo "$OUT" | grep -q 'bad.js:2'; then pass "unhashed string: FAIL with file:line"; else fail "unhashed string: FAIL with file:line"; fi

# 単引用符の写しも FAIL
fresh; printf "import('../a.js');\n" > "$RUN/js/q.js"
bash "$GATE" "$RUN/js" >/dev/null 2>&1 && fail "single-quoted unhashed: FAIL" || pass "single-quoted unhashed: FAIL"

# 安全な側: dir が無い・.js が 0 本・読めないファイルは FAIL
bash "$GATE" "$RUN/none" >/dev/null 2>&1 && fail "missing dir: FAIL" || pass "missing dir: FAIL"
fresh; bash "$GATE" "$RUN/js" >/dev/null 2>&1 && fail "zero js files: FAIL" || pass "zero js files: FAIL"
fresh; printf 'const ok = 1;\n' > "$RUN/js/u.js"; chmod 000 "$RUN/js/u.js"
bash "$GATE" "$RUN/js" >/dev/null 2>&1 && fail "unreadable file: FAIL" || pass "unreadable file: FAIL"
chmod 644 "$RUN/js/u.js"

# 一覧を読み落とした時（見た本数 < 数えた本数）は FAIL。sort を「最後の 1 行を落とす」物に差し替えて、読み落としを真似る。
# 悪い文字列は名前順で最後の z-bad.js に置くので、読み落とすと門が見逃す。
fresh; mkdir -p "$RUN/fakebin"
printf 'const ok = 1;\n' > "$RUN/js/a-ok.js"; printf 'const u = "./x.js";\n' > "$RUN/js/z-bad.js"
printf '#!/bin/sh\n/usr/bin/sort "$@" | sed '"'"'$d'"'"'\n' > "$RUN/fakebin/sort"; chmod +x "$RUN/fakebin/sort"
PATH="$RUN/fakebin:$PATH" bash "$GATE" "$RUN/js" >/dev/null 2>&1 && fail "list read short: FAIL" || pass "list read short: FAIL"

echo "passed=$PASSES failed=$FAILS"
[ "$FAILS" -eq 0 ]
