#!/usr/bin/env bash
# tests/site-palette/test-site-palette.sh
# check-palette.mjs: the four state colors vs the dark ground (3:1, WCAG 1.4.11),
# pairwise distinct for normal vision and for protan/deutan simulation.
set -uo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
. "$REPO/tests/lib/assert.sh"
CHECK="${CHECK_PALETTE:-$REPO/scripts/site/check-palette.mjs}"
FX="$REPO/tests/site-palette/fixtures"
OUT="$REPO/tests/site-palette/.out"

run() { node "$CHECK" "$FX/$1" >"$OUT" 2>&1; echo $?; }

rc=$(run tokens-good.css);                   t_assert_eq "good tokens pass" 0 "$rc"
rc=$(run tokens-glow-same-as-ground.css);    t_assert_eq "glow = ground fails" 1 "$rc"
grep -q "FAIL --glow #070914" "$OUT" \
  && t_pass "fail line names name/value" || t_fail "fail line names name/value"
rc=$(run tokens-edge-below.css);             t_assert_eq "glow contrast below 3 fails" 1 "$rc"
rc=$(run tokens-edge-above.css);             t_assert_eq "glow contrast above 3 passes" 0 "$rc"
rc=$(run tokens-missing-unconfirmed.css);    t_assert_eq "missing --unconfirmed fails" 1 "$rc"
rc=$(run tokens-duplicate.css);              t_assert_eq "duplicate state values fail" 1 "$rc"
rc=$(run tokens-normal-close.css);           t_assert_eq "normal-vision near pair fails" 1 "$rc"
grep -q " normal " "$OUT" && ! grep -q "cvd-" "$OUT" \
  && t_pass "normal failure is named normal only" || t_fail "normal failure is named normal only"
rc=$(run tokens-cvd-close.css);              t_assert_eq "protan/deutan near pair fails" 1 "$rc"
grep -q "cvd-deutan" "$OUT" && ! grep -q " normal " "$OUT" \
  && t_pass "cvd failure is named cvd only" || t_fail "cvd failure is named cvd only"
rc=$(run tokens-bad-format.css);             t_assert_eq "non-#RRGGBB fails" 1 "$rc"
rc=$(run tokens-no-ground.css);              t_assert_eq "missing --ground-deep fails" 1 "$rc"
rc=$(run tokens-no-instrument.css);          t_assert_eq "missing instrument block fails" 1 "$rc"
rc=$(run no-such-file.css);                  t_assert_eq "unreadable file fails" 1 "$rc"
rc=$(node "$CHECK" >/dev/null 2>&1; echo $?); t_assert_eq "no argument fails" 1 "$rc"
rm -f "$OUT"
t_summary site-palette
