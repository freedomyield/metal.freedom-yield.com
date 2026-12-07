#!/usr/bin/env bash
# lane W14L (design 6.7): the live status line uses words only. No record-light variable, no
# state color, no raw color value, no animation in live-status.css. LIVE_CSS may point at a copy
# (used to show the checks fail on broken copies).
# CHAIN: none (reads one file as text).
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CSS="${LIVE_CSS:-$ROOT/site/assets/css/live-status.css}"
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "PASS $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL $1"; }
check() { if "${@:2}"; then ok "$1"; else bad "$1"; fi; }

uses_var() { grep -qE -- "var\(--$1\)" "$CSS" 2>/dev/null; }
check "P3-0 css exists" test -s "$CSS"
for name in live live-dot unconfirmed glow glow-hot glow-cold ember nodata ground-deep; do
  check "P3-1 does not use var(--$name)" bash -c "! grep -qE -- 'var\\(--$name\\)' '$CSS'"
done
check "P3-2 no hex color" bash -c "! grep -qE '#[0-9A-Fa-f]{3,8}\\b' '$CSS'"
check "P3-3 no rgb( / rgba( / hsl(" bash -c "! grep -qE '(rgba?|hsla?)\\(' '$CSS'"
check "P3-4 no animation or keyframes" bash -c "! grep -qE '@keyframes|animation:' '$CSS'"
check "P3-5 added text uses --color-text-secondary" uses_var color-text-secondary
check "P3-6 state word uses --color-text-primary" uses_var color-text-primary
check "P3-7 every var() names a token that tokens.css defines" bash -c '
  missing=0
  for name in $(grep -oE "var\(--[a-z0-9-]+\)" "'"$CSS"'" | sed -E "s/var\(--(.*)\)/\1/" | sort -u); do
    grep -qE "^\s*--${name}:" "'"$ROOT"'/site/assets/css/tokens.css" || missing=1
  done
  exit $missing'

echo "PASS=$PASS FAIL=$FAIL"
test "$FAIL" = 0
