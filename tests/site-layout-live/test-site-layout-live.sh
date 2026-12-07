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
check "A2 exactly 5 fields" test "$(grep -oE "${attr_name}=\"" "$NJK" 2>/dev/null | wc -l | tr -d ' ')" = "5"
check "A3 default state is unconfirmed" has 'data-live-state="unconfirmed"'
check "A4 root is p.live-status with data-live-status" has '<p class="live-status" data-live-status '
check "A5 first sentence from dictionary key" has '\{\{ "live\.unconfirmed" \| t \}\}'
check "A6 no dot element (state is words only, design 6.7)" test "$(grep -c 'live-status__dot' "$NJK" 2>/dev/null)" = "0"
check "A6b no marker glyph (circle) in the markup" test "$(grep -cE '[●○◯]' "$NJK" 2>/dev/null)" = "0"
check "A7 role=status once" test "$(grep -oE 'role="status"' "$NJK" 2>/dev/null | wc -l | tr -d ' ')" = "1"
check "A8 aria-live=polite once" test "$(grep -oE 'aria-live="polite"' "$NJK" 2>/dev/null | wc -l | tr -d ' ')" = "1"

# aria-live region: only the state and delay fields sit inside it; ago, cycle and days-left stay outside
# (they are rewritten every second or minute and must not be read out). The region closes at the
# first line that is exactly "  </span>" (two-space indent) after the opening tag.
live_region_text() {
  python3 -I - "$NJK" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
start = re.search(r'<span[^>]*aria-live="polite"[^>]*>', text)
if not start:
    sys.exit(1)
end = text.find("\n  </span>", start.end())
if end < 0:
    sys.exit(1)
sys.stdout.write(text[start.end():end])
PY
}
region_has() { live_region_text | grep -qE -- "$1"; }
region_lacks() { live_region_text >/dev/null && ! live_region_text | grep -qE -- "$1"; }
check "A9 aria-live region holds the state field" region_has "${attr_name}=\"state\""
check "A10 aria-live region holds the delay field" region_has "${attr_name}=\"delay\""
check "A11 aria-live region excludes ago, cycle and daysLeft" region_lacks "${attr_name}=\"(ago|cycle|daysLeft)\""
check "A12 aria-live sits on the inner span, not the root p" test "$(grep -cE '<p[^>]*aria-live' "$NJK" 2>/dev/null)" = "0"

# --- (B) css
css_has() { grep -qE -- "$1" "$CSS" 2>/dev/null; }
not_css_has() { test -s "$CSS" && ! grep -qE -- "$1" "$CSS" 2>/dev/null; }
check "B0 css exists" test -s "$CSS"
check "B1 no hex colors" test "$(grep -cE '#[0-9A-Fa-f]{3,8}\b' "$CSS" 2>/dev/null)" = "0"
check "B2 no rgba(" test "$(grep -cE 'rgba?\(' "$CSS" 2>/dev/null)" = "0"
# design 6.7 / 6.2: the state is words only; the live-status CSS reads no state-color variable.
# (--unconfirmed is no longer used by this CSS; the palette gate keeps its definition in tokens.css.)
for v in color-text-secondary; do
  check "B3 uses var(--$v)" css_has "var\(--${v}\)"
  check "B4 tokens.css defines --$v" grep -qE -- "^\s*--${v}:" "$TOKENS"
done
for v in live live-dot unconfirmed glow glow-hot glow-cold ember nodata; do
  check "B3 does not use var(--$v)" not_css_has "var\(--${v}\)"
done
# B5-B7 (state selectors) removed in W14L: the state is words only, so the CSS has no state selector.
check "B8 class names are live-status or live-status__x" test "$(grep -oE '\.live-status[A-Za-z_-]*' "$CSS" 2>/dev/null | grep -vcE '^\.live-status(__[a-z-]+)?$')" = "0"

# --- (C) no animation at all (state is words only; nothing pulses)
check "C1 no keyframes" test "$(grep -c '@keyframes' "$CSS" 2>/dev/null)" = "0"
check "C2 no animation property" test "$(grep -c 'animation:' "$CSS" 2>/dev/null)" = "0"

echo "PASS=$PASS FAIL=$FAIL"
test "$FAIL" = 0
