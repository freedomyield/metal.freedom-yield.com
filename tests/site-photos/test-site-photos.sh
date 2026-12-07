#!/usr/bin/env bash
# tests/site-photos/test-site-photos.sh — 写真の門（設計書 9 章）。表（site/_data/photos.js）と置き場のファイルを照らす。
# 重い処理なし（node の 1 検査）。CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../.." && pwd)"
pass=0; fail=0
if node "$here/check-site-photos.mjs" "$root"; then echo "PASS: 写真の表と置き場"; pass=$((pass+1)); else echo "FAIL: 写真の表と置き場"; fail=$((fail+1)); fi
echo "test-site-photos summary: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
