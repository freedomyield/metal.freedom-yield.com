#!/usr/bin/env bash
# tests/site-js/test-site-js-art-anchor.sh — ホームの絵（記録の根の木・刻印の鎖・預けられた量の層）の試験を流す。
# CHAIN: none。ネットワーク・host への接続なし。偽の svg だけで動く。
# P5: 3 つの JS と CSS に色の値（16 進・rgb(・hsl(）が 0・innerHTML が 0・64 字の 16 進の並びが 0（JS）を grep で守る。
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "${here}/../.." && pwd)"
js_files=("${root}/site/assets/js/art-anchor-tree.js" "${root}/site/assets/js/art-anchor-chain.js" "${root}/site/assets/js/art-stake-layers.js")
css_file="${root}/site/assets/css/home-art-anchor.css"

fail=0
check_zero() { # 説明 パターン ファイル...
  local label="$1" pattern="$2"; shift 2
  local count
  count="$( { grep -cE "${pattern}" "$@" || true; } | awk -F: '{s+=$NF} END {print s+0}')"
  if [ "${count}" != "0" ]; then echo "FAIL: ${label}: ${count} 件"; fail=1; else echo "PASS: ${label}: 0 件"; fi
}
check_zero "色の値（16 進）が JS・CSS に無い" '#[0-9a-fA-F]{3,8}([^0-9a-zA-Z_-]|$)' "${js_files[@]}" "${css_file}"
check_zero "色の関数（rgb・hsl・oklch）が JS・CSS に無い" '(rgba?|hsla?|oklch|oklab)\(' "${js_files[@]}" "${css_file}"
check_zero "innerHTML が JS に無い" 'innerHTML' "${js_files[@]}"
check_zero "64 字の 16 進の並びが JS に無い" '[0-9a-fA-F]{64}' "${js_files[@]}"
[ "${fail}" = "0" ] || exit 1
exec node --test "${here}/art-anchor.test.mjs"
