#!/usr/bin/env bash
# 出所の引き出しの描く部品の試験（node:test）と、引き出しの CSS の決まりの検査
set -euo pipefail
cd "$(dirname "$0")/../.."

readonly VIEW_TEST="tests/site-js/source-drawer.test.mjs"
readonly DRAWER_CSS="site/assets/css/source-drawer.css"
readonly DRAWER_JS="site/assets/js/source-drawer.js"

node --test "$VIEW_TEST"

fail() { echo "FAIL: $1"; exit 1; }
count() { grep -cE "$1" "$2" || true; }

[ "$(count '#[0-9A-Fa-f]{3,8}\b|rgba?\(|hsla?\(' "$DRAWER_CSS")" = 0 ] || fail "$DRAWER_CSS has a color literal"
[ "$(count '^[[:space:]]*--drawer-transition:' "$DRAWER_CSS")" = 1 ] || fail "--drawer-transition must be defined exactly once"
[ "$(count '[0-9]ms' "$DRAWER_CSS")" = 1 ] || fail "240ms must appear only in the one definition"
grep -q 'transition: transform var(--drawer-transition)' "$DRAWER_CSS" || fail "the drawer must use var(--drawer-transition)"
grep -q 'min(440px, 100vw)' "$DRAWER_CSS" || fail "drawer width"
grep -q 'prefers-reduced-motion: reduce' "$DRAWER_CSS" || fail "no reduced-motion rule"
grep -q 'source-drawer__line--hit' "$DRAWER_CSS" || fail "no hit-line rule"
grep -q 'var(--glow-cold)' "$DRAWER_CSS" || fail "hit line must use --glow-cold"
[ "$(count 'style=|<style|<script' "$DRAWER_JS")" = 0 ] || fail "inline style or script in $DRAWER_JS"
[ "$(count '[0-9]+ ?ms|setTimeout' "$DRAWER_JS")" = 0 ] || fail "$DRAWER_JS must not use a time value"
echo "PASS: drawer css and js rules"
