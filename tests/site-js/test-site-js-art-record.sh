#!/usr/bin/env bash
# tests/site-js/test-site-js-art-record.sh — ホームの絵（日の目盛り・cycle の棒・届かなかった網・validator の点）の試験を流す。
# CHAIN: none。ネットワーク・host への接続なし。偽の SVG と CSS の文字だけを読む。
# 流すもの: (1) art-record.test.mjs（node:test） (2) 4 つの JS と CSS に色の値（16 進・rgb()・hsl()）と innerHTML が無いこと（P5）。
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "${here}/../.." && pwd)"
js_dir="${root}/site/assets/js"
css_file="${root}/site/assets/css/home-art-record.css"
art_files=("${js_dir}/day-strip.js" "${js_dir}/cycle-bars.js" "${js_dir}/art-outage-net.js" "${js_dir}/art-validator-field.js")

node --test "${here}/art-record.test.mjs"

fail=0
for file in "${art_files[@]}" "${css_file}"; do
  [[ -f "${file}" ]] || { echo "FAIL: ${file##*/} がありません"; fail=1; continue; }
  # 色の値: #rgb・#rrggbb・#rrggbbaa・rgb(・rgba(・hsl(・hsla(
  hits="$(grep -cE '#[0-9a-fA-F]{3,8}\b|\brgba?\(|\bhsla?\(' "${file}" || true)"
  if [[ "${hits}" != "0" ]]; then echo "FAIL: ${file##*/} に色の値が ${hits} 行"; fail=1; fi
  hits="$(grep -c 'innerHTML' "${file}" || true)"
  if [[ "${hits}" != "0" ]]; then echo "FAIL: ${file##*/} に innerHTML が ${hits} 行"; fail=1; fi
done
if [[ "${fail}" != "0" ]]; then exit 1; fi
echo "PASS: 4 つの JS と CSS に色の値・innerHTML が無い（P5）"
