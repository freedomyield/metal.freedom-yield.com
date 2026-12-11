#!/usr/bin/env bash
# tests/site-css-vars/test-site-css-vars-refs.sh
# W13C: the 14 component css files use only the new token names (S5 table), no old names,
# no hex or rgb colours, and no hard-coded font-family names.
set -uo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
. "$REPO/tests/lib/assert.sh"
CSS="${W13C_CSS_DIR:-$REPO/site/assets/css}"
FILES="doc-changelog doc-document doc-hub doc-ledger doc-policy doc-scorecard journal live-status page-delegate page-journal page-network reward-calculator source-drawer"
# the one place that lists the names
OLD_NAMES="ground-lift glass paper-raised paper ink paper-ink live live-dot ink-soft ink-faint paper-ink-2 hairline paper-rule focus paper-accent step-0 step-1 step-2 step-3 step-4 step-5 step-6 step-7 step-8"
NEW_NAMES="color-bg-page color-bg-quiet color-text-primary color-text-secondary color-line color-bar color-accent-solid color-accent-text font-sans font-mono text-label text-body text-lead text-section-title text-hero-title figure-hero figure-side line-heading line-body line-lead tracking-heading tracking-figure weight-heading weight-figure weight-body weight-button ease-standard enter-duration enter-step focus-ring-width focus-ring-offset measure measure-column gutter page-wrap page-head-top page-title-gap page-head-bottom page-body-top section-title-gap weight-number unit-scale space-1 space-2 space-3 space-4 space-5 space-6 space-7 space-8 space-9 space-10 space-12 space-16 space-20 weight-light weight-medium weight-strong weight-bold"
KEPT_NAMES="ground-deep glow glow-hot glow-cold ember nodata unconfirmed"

ALLOWED=" $NEW_NAMES $KEPT_NAMES "

for f in $FILES; do
	file="$CSS/$f.css"
	if [ ! -r "$file" ]; then t_fail "$f readable"; continue; fi
	# (P1) old names, hex, rgb(a)
	old=""
	for n in $OLD_NAMES; do
		grep -qE "var\(--$n[,)[:space:]]" "$file" && old="$old $n"
	done
	[ -z "$old" ] && t_pass "$f: no old names" || t_fail "$f: no old names" "$old"
	if grep -nE '#[0-9a-fA-F]{3,8}\b|rgba?\(' "$file" | grep -v '^[0-9]*:/\*' >/dev/null; then
		t_fail "$f: no hex or rgb colour"
	else t_pass "$f: no hex or rgb colour"; fi
	# (P2) every var(--x) is a new name, a kept name or defined in the same file
	bad=""
	for n in $(grep -oE 'var\(--[a-z0-9-]+' "$file" | sed 's/var(--//' | sort -u); do
		case "$ALLOWED" in *" $n "*) continue ;; esac
		grep -qE "^[[:space:]]*--$n[[:space:]]*:" "$file" || bad="$bad $n"
	done
	[ -z "$bad" ] && t_pass "$f: every var() name is allowed" || t_fail "$f: every var() name is allowed" "$bad"
	# font-family only through the two font variables
	if grep -E 'font-family' "$file" | grep -vE 'font-family:[[:space:]]*var\(--font-(sans|mono)\)' >/dev/null; then
		t_fail "$f: font-family uses the font variables"
	else t_pass "$f: font-family uses the font variables"; fi
done
t_summary site-css-vars-refs
