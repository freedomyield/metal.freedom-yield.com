#!/usr/bin/env bash
# tests/site-css-vars/test-site-css-vars.sh
# check-css-vars.mjs: every var(--name) is defined in tokens.css or in the same file.
set -uo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
. "$REPO/tests/lib/assert.sh"
CHECK="${CHECK_CSS_VARS:-$REPO/scripts/site/check-css-vars.mjs}"
FX="$REPO/tests/site-css-vars/fixtures"
OUT="$REPO/tests/site-css-vars/.out"

run() { node "$CHECK" "$@" >"$OUT" 2>&1; echo $?; }

# (A) good fixture (tokens name, spaced var(), comment ignored)
rc=$(run --tokens "$FX/tokens.css" "$FX/good.css"); t_assert_eq "good css passes" 0 "$rc"
# (B) undefined name fails and the line names file:line and the name
rc=$(run --tokens "$FX/tokens.css" "$FX/bad.css"); t_assert_eq "undefined name fails" 1 "$rc"
grep -q "bad.css:3 --no-such-name" "$OUT" \
  && t_pass "fail line names file:line name" || t_fail "fail line names file:line name"
grep -q "bad.css:1" "$OUT" \
  && t_fail "defined name is not reported" || t_pass "defined name is not reported"
# (C) a name defined inside the same file passes; defined in another file does not
rc=$(run --tokens "$FX/tokens.css" "$FX/local.css"); t_assert_eq "same-file definition passes" 0 "$rc"
rc=$(run --tokens "$FX/tokens.css" "$FX/unrelated-local.css" "$FX/uses-gap.css")
t_assert_eq "definition in another css file does not count" 1 "$rc"
# (D) unreadable tokens / unreadable css fail
rc=$(run --tokens "$FX/no-such-tokens.css" "$FX/good.css"); t_assert_eq "missing tokens fails" 1 "$rc"
rc=$(run --tokens "$FX/tokens.css" "$FX/no-such.css"); t_assert_eq "missing css fails" 1 "$rc"
rc=$(run --tokens); t_assert_eq "tokens flag without a path fails" 1 "$rc"
# (E) the real site css passes (no arguments = site/assets/css/*.css)
rc=$(cd "$REPO" && node "$CHECK" >"$OUT" 2>&1; echo $?); t_assert_eq "real site css passes" 0 "$rc"
rm -f "$OUT"
t_summary site-css-vars
