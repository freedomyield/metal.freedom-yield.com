#!/usr/bin/env bash
# tests/site-palette/test-site-tokens.sh
# site/assets/css: the real tokens pass the palette gate, the gate stops broken copies,
# the three theme/base files carry no literal colors, every name of design 6.2 is defined once, old names are gone.
set -uo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
. "$REPO/tests/lib/assert.sh"
CHECK="${CHECK_PALETTE:-$REPO/scripts/site/check-palette.mjs}"
CSS="$REPO/site/assets/css"
TMP="$REPO/tests/site-palette/.tmp-site-tokens"
mkdir -p "$TMP"
trap 'rm -rf "$TMP"' EXIT

# (A) the real tokens pass
node "$CHECK" "$CSS/tokens.css" >/dev/null 2>&1; t_assert_eq "real tokens.css passes the gate" 0 "$?"

# (B) --glow made the same as --ground-deep fails
ground=$(grep -E '^[[:space:]]*--ground-deep:' "$CSS/tokens.css" | head -1 | sed -E 's/.*:[[:space:]]*([^;]+);.*/\1/')
sed -E "s/^([[:space:]]*--glow:[[:space:]]*)[^;]+;/\1${ground};/" "$CSS/tokens.css" >"$TMP/glow-eq-ground.css"
node "$CHECK" "$TMP/glow-eq-ground.css" >/dev/null 2>&1; t_assert_eq "glow = ground-deep copy fails" 1 "$?"

# (C) removing any one state name fails
for name in glow ember nodata unconfirmed; do
  grep -vE "^[[:space:]]*--${name}:" "$CSS/tokens.css" >"$TMP/no-$name.css"
  node "$CHECK" "$TMP/no-$name.css" >/dev/null 2>&1; t_assert_eq "copy without --$name fails" 1 "$?"
done

# (D) no literal color outside tokens.css
for f in base.css theme-instrument.css theme-paper.css; do
  n=$(grep -cE '#[0-9A-Fa-f]{3,8}\b|rgba?\(' "$CSS/$f" 2>/dev/null)
  t_assert_eq "$f has no literal color" 0 "${n:-missing}"
done

# (E) every name of design 6.2 (8 names) and the 7 kept names are defined exactly once in tokens.css;
# the 15 old names are not defined (design 6.2 / brief-s5-lanes 1: no alias is kept).
NAMES="color-bg-page color-bg-quiet color-text-primary color-text-secondary color-line color-bar
color-accent-solid color-accent-text
ground-deep glow glow-hot glow-cold ember nodata unconfirmed"
OLD_NAMES="ground-lift ink ink-soft ink-faint hairline glass live focus live-dot
paper paper-raised paper-ink paper-ink-2 paper-rule paper-accent"
for name in $NAMES; do
  n=$(grep -cE "^[[:space:]]*--${name}:" "$CSS/tokens.css")
  t_assert_eq "--$name defined once" 1 "$n"
done
for name in $OLD_NAMES; do
  n=$(grep -cE "^[[:space:]]*--${name}:" "$CSS/tokens.css")
  t_assert_eq "--$name not defined" 0 "$n"
done
rm -rf "$TMP"
t_summary site-tokens
