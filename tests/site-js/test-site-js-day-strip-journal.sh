#!/usr/bin/env bash
# tests/site-js/test-site-js-day-strip-journal.sh — 運用の記録のページの日ごとの帯（day-strip.js の createDayStrip）の試験を流す。
# CHAIN: none。ネットワーク・host への接続なし。偽の SVG と CSS の文字だけを読む。
# 流すもの: (1) day-strip-journal.test.mjs（node:test） (2) day-strip.js と day-strip.css に色の値と innerHTML が無いこと（P1）。
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "${here}/../.." && pwd)"
checked_files=("${root}/site/assets/js/day-strip.js" "${root}/site/assets/css/day-strip.css")

node --test "${here}/day-strip-journal.test.mjs"

fail=0
for file in "${checked_files[@]}"; do
  [[ -f "${file}" ]] || { echo "FAIL: ${file##*/} がありません"; fail=1; continue; }
  # 色の値: #rgb・#rrggbb・#rrggbbaa・rgb(・rgba(・hsl(・hsla(
  hits="$(grep -cE '#[0-9a-fA-F]{3,8}\b|\brgba?\(|\bhsla?\(' "${file}" || true)"
  if [[ "${hits}" != "0" ]]; then echo "FAIL: ${file##*/} に色の値が ${hits} 行"; fail=1; fi
  hits="$(grep -c 'innerHTML' "${file}" || true)"
  if [[ "${hits}" != "0" ]]; then echo "FAIL: ${file##*/} に innerHTML が ${hits} 行"; fail=1; fi
done
if [[ "${fail}" != "0" ]]; then exit 1; fi
echo "PASS: day-strip.js と day-strip.css に色の値・innerHTML が無い（P1）"
