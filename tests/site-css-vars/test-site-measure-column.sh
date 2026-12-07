#!/usr/bin/env bash
# tests/site-css-vars/test-site-measure-column.sh
# The text-column width has one source: --measure-column in tokens.css.
#  (1) tokens.css defines it exactly once, as a rem value
#  (2) the three users read it through var(); the old name is gone
#  (3) the value is written as a literal in no width declaration outside tokens.css
#  (4) the sizes attribute in photo-band.njk (HTML cannot read a css variable) carries the same value
# SITE_CSS_DIR / PHOTO_BAND_NJK point at copies, so a broken copy can be tried.
set -uo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
. "$REPO/tests/lib/assert.sh"
CSS="${SITE_CSS_DIR:-$REPO/site/assets/css}"
NJK="${PHOTO_BAND_NJK:-$REPO/site/_includes/photo-band.njk}"
NAME="--measure-column"
USERS="base.css doc-document.css page-home.css"

defs=$(grep -hE "^[[:space:]]*${NAME}[[:space:]]*:" "$CSS/tokens.css")
count=$(printf '%s\n' "$defs" | grep -c .)
t_assert_eq "tokens.css defines $NAME once" 1 "$count"
value=$(printf '%s\n' "$defs" | head -1 | sed -E 's/^[^:]*:[[:space:]]*([0-9.]+rem)[[:space:]]*;.*$/\1/')
case "$value" in *rem) t_pass "$NAME is a rem value ($value)" ;; *) t_fail "$NAME is a rem value" "got=$value"; value="" ;; esac

for f in $USERS; do
	grep -qE "var\(${NAME}\)" "$CSS/$f" && t_pass "$f reads $NAME" || t_fail "$f reads $NAME"
done
grep -rq "photo-column-inline-size" "$CSS" && t_fail "old name --photo-column-inline-size is gone" || t_pass "old name --photo-column-inline-size is gone"

if [ -n "$value" ]; then
	lit=$(grep -rlE "(max-inline-size|max-width|inline-size|width)[[:space:]]*:[^;]*${value//./\\.}" "$CSS" | grep -v '/tokens.css$' | tr '\n' ' ')
	[ -z "$lit" ] && t_pass "$value is not hand-written outside tokens.css" || t_fail "$value is not hand-written outside tokens.css" "$lit"
	grep -qF "(min-width: 48rem) $value," "$NJK" \
		&& t_pass "photo-band sizes carries $value" || t_fail "photo-band sizes carries $value"
fi
t_summary site-measure-column
