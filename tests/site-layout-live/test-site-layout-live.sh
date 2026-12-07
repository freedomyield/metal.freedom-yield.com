#!/usr/bin/env bash
# lane W06V: live-status badge markup (njk) and CSS. Reads files as text; no build.
# LIVE_NJK / LIVE_CSS may point at copies (used to show the checks fail on broken copies).
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
NJK="${LIVE_NJK:-$ROOT/site/_includes/live-status.njk}"
CSS="${LIVE_CSS:-$ROOT/site/assets/css/live-status.css}"
TOKENS="$ROOT/site/assets/css/tokens.css"
JS="$ROOT/site/assets/js/live-status.js"
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "PASS $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL $1"; }
check() { if "${@:2}"; then ok "$1"; else bad "$1"; fi; }

# --- (A) njk
has() { grep -qE -- "$1" "$NJK" 2>/dev/null; }
attr_name=$(node --input-type=module -e "import('$JS').then(m=>process.stdout.write(m.LIVE_STATUS_FIELD_ATTRIBUTE))")
field_names=$(node --input-type=module -e "import('$JS').then(m=>process.stdout.write(m.LIVE_STATUS_FIELD_NAMES.join(' ')))")
check "A0 attribute name read from live-status.js" test -n "$attr_name"
for f in $field_names; do
  check "A1 field $f uses the JS attribute" has "<span[^>]*${attr_name}=\"${f}\""
done
check "A2 exactly 4 fields" test "$(grep -oE "${attr_name}=\"" "$NJK" 2>/dev/null | wc -l | tr -d ' ')" = "4"
check "A3 default state is unconfirmed" has 'data-live-state="unconfirmed"'
check "A4 root is p.live-status with data-live-status" has '<p class="live-status" data-live-status '
check "A5 first sentence from dictionary key" has '\{\{ "live\.unconfirmed" \| t \}\}'
check "A6 dot is aria-hidden" has 'class="live-status__dot"[^>]*aria-hidden="true"|aria-hidden="true"[^>]*class="live-status__dot"'
check "A7 role=status once" test "$(grep -oE 'role="status"' "$NJK" 2>/dev/null | wc -l | tr -d ' ')" = "1"
check "A8 aria-live=polite once" test "$(grep -oE 'aria-live="polite"' "$NJK" 2>/dev/null | wc -l | tr -d ' ')" = "1"

# --- (B) css
css_has() { grep -qE -- "$1" "$CSS" 2>/dev/null; }
not_css_has() { test -s "$CSS" && ! grep -qE -- "$1" "$CSS" 2>/dev/null; }
check "B0 css exists" test -s "$CSS"
check "B1 no hex colors" test "$(grep -cE '#[0-9A-Fa-f]{3,8}\b' "$CSS" 2>/dev/null)" = "0"
check "B2 no rgba(" test "$(grep -cE 'rgba?\(' "$CSS" 2>/dev/null)" = "0"
# design 6.7 / 6.2: the state is words only; the live-status CSS reads no state-color variable.
# (--unconfirmed stays: the CSS still uses it and the palette gate keeps its definition.)
for v in color-text-secondary unconfirmed; do
  check "B3 uses var(--$v)" css_has "var\(--${v}\)"
  check "B4 tokens.css defines --$v" grep -qE -- "^\s*--${v}:" "$TOKENS"
done
for v in live live-dot glow glow-hot glow-cold ember nodata; do
  check "B3 does not use var(--$v)" not_css_has "var\(--${v}\)"
done
check "B5 active selector" css_has '\[data-live-state="active"\]'
check "B6 stale selector" css_has '\[data-live-state="stale"\]'
check "B7 unconfirmed selector" css_has '\[data-live-state="unconfirmed"\]'
check "B8 class names are live-status or live-status__x" test "$(grep -oE '\.live-status[A-Za-z_-]*' "$CSS" 2>/dev/null | grep -vcE '^\.live-status(__[a-z-]+)?$')" = "0"

# --- (C) animation only in active, stopped under reduced motion
check "C1 keyframes exist" css_has '@keyframes'
check "C2 animation property used" css_has 'animation:'
check "C3 reduced-motion block" css_has '@media \(prefers-reduced-motion: reduce\)'
reduced_stops() { awk '/@media \(prefers-reduced-motion: reduce\)/{f=1} f' "$CSS" | grep -qE 'animation: *none'; }
check "C4 reduced-motion block sets animation none" reduced_stops
# every animation: line outside the reduced block must sit in a rule whose selector mentions active
anim_only_active() {
  awk '/@media/{m=1} !m && /^[^ ].*\{/{sel=$0} !m && /animation:/ && sel !~ /data-live-state="active"/{bad=1} END{exit bad}' "$CSS"
}
check "C5 animation only under active" anim_only_active

echo "PASS=$PASS FAIL=$FAIL"
test "$FAIL" = 0
