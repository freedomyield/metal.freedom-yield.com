#!/usr/bin/env bash
# tests/site-layout/test-long-link-wrap.sh — 方針の型の本文のリンクは、切れない長い語でも折り返す（lane W17P・性質 P1）。
# 壊しの試しは POLICY_CSS に壊した写しの道を渡す（本物は変えない）。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../.." && pwd)"
. "$root/tests/lib/assert.sh"
policy_css="${POLICY_CSS:-$root/site/assets/css/doc-policy.css}"

# 規則 `.policy__body a { … }`（行頭から始まる物だけ。@media の中の字下げした物は数えない）の宣言の塊を取り出す
block="$(awk '
	/^\.policy__body a[[:space:]]*\{/ { grab = 1 }
	grab { print }
	grab && /\}/ { exit }
' "$policy_css")"

if [ -n "$block" ]; then t_pass "本文のリンクの規則（.policy__body a）が在る"; else t_fail "本文のリンクの規則（.policy__body a）が在る"; fi
if printf '%s' "$block" | grep -qE 'overflow-wrap:[[:space:]]*anywhere'; then
	t_pass "本文のリンクに overflow-wrap: anywhere"
else
	t_fail "本文のリンクに overflow-wrap: anywhere"
fi
# 全体の base.css には広げない
if grep -qE 'overflow-wrap:[[:space:]]*anywhere' "$root/site/assets/css/base.css" 2>/dev/null; then
	t_fail "base.css に overflow-wrap: anywhere を広げていない"
else
	t_pass "base.css に overflow-wrap: anywhere を広げていない"
fi

t_summary long-link-wrap
