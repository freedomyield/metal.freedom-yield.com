#!/usr/bin/env bash
# tests/site-palette/test-site-palette.sh
# check-palette.mjs: status colors vs surface contrast (WCAG 1.4.11, 3:1) in both themes.
set -uo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
. "$REPO/tests/lib/assert.sh"
CHECK="${CHECK_PALETTE:-$REPO/scripts/site/check-palette.mjs}"
FX="$REPO/tests/site-palette/fixtures"

run() { node "$CHECK" "$FX/$1" >"$REPO/tests/site-palette/.out" 2>&1; echo $?; }

rc=$(run tokens-good.css);                   t_assert_eq "good tokens pass" 0 "$rc"
rc=$(run tokens-good-same-as-surface.css);   t_assert_eq "status-good = surface fails" 1 "$rc"
grep -q "instrument --status-good #0E1726" "$REPO/tests/site-palette/.out" \
  && t_pass "fail line names theme/name/value" || t_fail "fail line names theme/name/value"
rc=$(run tokens-paper-low.css);             t_assert_eq "paper low contrast fails" 1 "$rc"
rc=$(run tokens-edge-below.css);            t_assert_eq "contrast 2.9 fails" 1 "$rc"
rc=$(run tokens-edge-above.css);            t_assert_eq "contrast 3.4 passes" 0 "$rc"
rc=$(run tokens-missing-unknown.css);        t_assert_eq "missing status-unknown fails" 1 "$rc"
rc=$(run tokens-duplicate.css);              t_assert_eq "duplicate status values fail" 1 "$rc"
rc=$(run tokens-bad-format.css);             t_assert_eq "non-#RRGGBB fails" 1 "$rc"
rc=$(run tokens-no-paper.css);               t_assert_eq "missing paper block fails" 1 "$rc"
rc=$(run no-such-file.css);                  t_assert_eq "unreadable file fails" 1 "$rc"
rc=$(node "$CHECK" >/dev/null 2>&1; echo $?); t_assert_eq "no argument fails" 1 "$rc"
rm -f "$REPO/tests/site-palette/.out"
t_summary site-palette
