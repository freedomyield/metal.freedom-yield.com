#!/usr/bin/env bash
# /incidents/（変更の履歴の型）: 入口の試験・build した生成物の試験・文の守り・門の表（lane W09C）。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
OUT_DIR="$HERE/.tmp-out-incidents"
PASS=0; FAIL=0
ok()  { echo "PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "FAIL: $1"; FAIL=$((FAIL+1)); }
cleanup() { rm -rf "$OUT_DIR" "$HERE/.tmp-build-incidents.log"; }
trap cleanup EXIT
cleanup

# 重い処理（build）。呼ぶ側が loadavg と時刻を見る。public/ には書かない。
if (cd "$ROOT" && npx @11ty/eleventy --config=eleventy.config.mjs --output="tests/site-pages/.tmp-out-incidents" >"$HERE/.tmp-build-incidents.log" 2>&1); then ok "build"; else bad "build"; tail -5 "$HERE/.tmp-build-incidents.log"; fi

if OUT_DIR="$OUT_DIR" node --test "$HERE/page-incidents.test.mjs" >"$HERE/.tmp-node.log" 2>&1; then ok "入口と生成物の node:test"; else bad "入口と生成物の node:test"; grep -E "^not ok|Error" "$HERE/.tmp-node.log" | head -5; fi
rm -f "$HERE/.tmp-node.log"

if (cd "$ROOT" && python3 scripts/check-field-contracts.py --strict >/dev/null 2>&1); then ok "門 check-field-contracts --strict"; else bad "門 check-field-contracts --strict"; fi

cleanup
if [ -z "$(git -C "$ROOT" status --porcelain -- public)" ] && [ ! -e "$OUT_DIR" ]; then ok "public と一時の dir が空"; else bad "public か一時の dir が汚れている"; fi

echo "site-pages incidents: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
