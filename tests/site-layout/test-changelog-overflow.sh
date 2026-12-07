#!/usr/bin/env bash
# tests/site-layout/test-changelog-overflow.sh — 変更の履歴の型は、切れない長い語（API の道など）で 390 の幅からはみ出さない（lane W21A・性質 P2）。
# 原因: 日ごとの項目の列 .doc-changelog__items が grid で、列の幅が auto だと最小の内容の幅（長い語）まで広がる。
# 直し: 列を minmax(0, 1fr) にし、項目の中の長い語を overflow-wrap: anywhere で折る。
# 壊しの試しは CHANGELOG_CSS に壊した写しの道を渡す（本物は変えない）。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../.." && pwd)"
. "$root/tests/lib/assert.sh"
css="${CHANGELOG_CSS:-$root/site/assets/css/doc-changelog.css}"

# 行頭から始まる規則 `<selector> { … }` の宣言の塊を取り出す
rule_block() {
	awk -v sel="$1" '
		index($0, sel " {") == 1 { grab = 1 }
		grab { print }
		grab && /\}/ { exit }
	' "$css"
}

items="$(rule_block ".doc-changelog__items")"
item="$(rule_block ".doc-changelog__item")"

if [ -n "$items" ]; then t_pass "項目の列の規則（.doc-changelog__items）が在る"; else t_fail "項目の列の規則（.doc-changelog__items）が在る"; fi
if printf '%s' "$items" | grep -qE 'grid-template-columns:[[:space:]]*minmax\(0,[[:space:]]*1fr\)'; then
	t_pass "項目の列が minmax(0, 1fr)（長い語で列が広がらない）"
else
	t_fail "項目の列が minmax(0, 1fr)（長い語で列が広がらない）"
fi
if [ -n "$item" ]; then t_pass "項目の規則（.doc-changelog__item）が在る"; else t_fail "項目の規則（.doc-changelog__item）が在る"; fi
if printf '%s' "$item" | grep -qE 'overflow-wrap:[[:space:]]*anywhere'; then
	t_pass "項目に overflow-wrap: anywhere（長い語は折り返す）"
else
	t_fail "項目に overflow-wrap: anywhere（長い語は折り返す）"
fi
# 全体の base.css には広げない
if grep -qE 'overflow-wrap:[[:space:]]*anywhere' "$root/site/assets/css/base.css" 2>/dev/null; then
	t_fail "base.css に overflow-wrap: anywhere を広げていない"
else
	t_pass "base.css に overflow-wrap: anywhere を広げていない"
fi

t_summary changelog-overflow
