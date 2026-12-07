#!/usr/bin/env bash
# site-nav.js・site-nav.css の試験（lane W13N）。
# P1: node:test の site-nav.test.mjs。P2: 色の値（16 進・rgb(）と innerHTML が 0（grep）。
# CHAIN: none（ネットワークに出ない）。
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../.." && pwd)"
css="${SITE_NAV_CSS:-$root/site/assets/css/site-nav.css}"
js="${SITE_NAV_JS:-$root/site/assets/js/site-nav.js}"

node --test "$here/site-nav.test.mjs"

fail=0
count_in() { grep -cE "$1" "$2" || true; }
hex=$(count_in '#[0-9A-Fa-f]{3,8}\b|rgba?\(|hsla?\(' "$css")
hexjs=$(count_in '#[0-9A-Fa-f]{3,8}\b|rgba?\(|hsla?\(' "$js")
inner=$(count_in 'innerHTML|outerHTML|insertAdjacentHTML' "$js")
if [ "$hex" = "0" ] && [ "$hexjs" = "0" ]; then echo "PASS: P2 色の値が site-nav.css・site-nav.js に 0"; else echo "FAIL: P2 色の値が css $hex 行・js $hexjs 行"; fail=1; fi
if [ "$inner" = "0" ]; then echo "PASS: P2 innerHTML が site-nav.js に 0"; else echo "FAIL: P2 innerHTML が $inner 行"; fail=1; fi
exit "$fail"
