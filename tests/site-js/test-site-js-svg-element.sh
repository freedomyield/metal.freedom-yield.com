#!/usr/bin/env bash
# tests/site-js/test-site-js-svg-element.sh — ホームの絵の共通の SVG の道具（svg-element.js）の試験を流す。
# CHAIN: none。ネットワーク・host への接続なし。
# P1: svg-element.test.mjs（4 関数と 2 定数）。P3: 絵の 7 つの部品に createElementNS が 0 件・svg-element.js だけが持つ。
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "${here}/../.." && pwd)"
js_dir="${root}/site/assets/js"
tool_file="${js_dir}/svg-element.js"
art_files=("${js_dir}/day-strip.js" "${js_dir}/cycle-bars.js" "${js_dir}/art-outage-net.js" "${js_dir}/art-validator-field.js" "${js_dir}/art-anchor-tree.js" "${js_dir}/art-anchor-chain.js" "${js_dir}/art-stake-layers.js")

fail=0
for file in "${art_files[@]}"; do
  [[ -f "${file}" ]] || { echo "FAIL: ${file##*/} がありません"; fail=1; continue; }
  hits="$(grep -c 'createElementNS' "${file}" || true)"
  if [[ "${hits}" != "0" ]]; then echo "FAIL: ${file##*/} に createElementNS が ${hits} 行"; fail=1; fi
done
if [[ -f "${tool_file}" ]]; then
  hits="$(grep -c 'createElementNS' "${tool_file}" || true)"
  if [[ "${hits}" != "1" ]]; then echo "FAIL: svg-element.js の createElementNS が ${hits} 行（1 行のはず）"; fail=1; fi
else
  echo "FAIL: svg-element.js がありません"; fail=1
fi
if [[ "${fail}" == "0" ]]; then echo "PASS: 絵の 7 つの部品に createElementNS が 0 件・svg-element.js が 1 行だけ持つ（P3）"; fi

node --test "${here}/svg-element.test.mjs" || fail=1
[[ "${fail}" == "0" ]] || exit 1
