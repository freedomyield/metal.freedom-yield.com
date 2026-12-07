#!/usr/bin/env bash
# tests/site-pages/test-page-delegate.sh — 委任（/delegate/）と 404 のページ（lane W10D）。
# build して生成物を照らし、入口の JS の node --test を回す。一時の物は tests/site-pages/.tmp-delegate-out（最後に消す）。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../.." && pwd)"
out="$here/.tmp-delegate-out"
pass=0; fail=0
ok()  { echo "PASS: $1"; pass=$((pass+1)); }
bad() { echo "FAIL: $1"; fail=$((fail+1)); }
cleanup() { rm -rf "$out" "$here/.tmp-delegate-build.log"; }
trap cleanup EXIT
cleanup

if (cd "$root" && npx @11ty/eleventy --config=eleventy.config.mjs --output="tests/site-pages/.tmp-delegate-out" >"$here/.tmp-delegate-build.log" 2>&1); then ok "build が通る"; else bad "build が通らない"; tail -5 "$here/.tmp-delegate-build.log"; fi

if DELEGATE_OUT="$out" node --test "$here/page-delegate.test.mjs" >"$here/.tmp-delegate-build.log" 2>&1; then ok "入口の試験と生成物の検査"; else bad "入口の試験と生成物の検査"; grep -E "^not ok|^✖|^ℹ (pass|fail)|Error" "$here/.tmp-delegate-build.log" | head -20; fi
grep -E "^ℹ (pass|fail|skipped)" "$here/.tmp-delegate-build.log"

if node "$root/tests/site-lang/check-site-lang.mjs" "$out" >/dev/null 2>&1; then ok "英語のページの門（site-lang）"; else bad "英語のページの門"; fi

if (cd "$root" && python3 scripts/check-field-contracts.py --strict >/dev/null 2>&1); then ok "check-field-contracts --strict"; else bad "check-field-contracts --strict"; fi

if (cd "$root" && node scripts/site/check-css-vars.mjs >/dev/null 2>&1); then ok "check-css-vars"; else bad "check-css-vars"; fi

cleanup
if [ -z "$(git -C "$root" status --porcelain -- public site/content | grep -v '^?? site/content/\(en\|ja\)/\(delegate\|404\)\.njk$')" ]; then ok "public と site/content（自分の 4 ファイル以外）が汚れていない"; else bad "public か site/content が汚れている"; fi

echo "site-pages delegate: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
