#!/usr/bin/env bash
# tests/site-layout/test-policy-head.sh — 規程の型の明るい頭（設計書 6.8・W14P）。
# (P1) 型の頭: version / publishedOn が無い時は欄ごと出ない（nunjucks で型を読む。Eleventy は走らせない）
# (P2) 暗い地の前提と色の値が css に 0。明るい頭の決まり（薄い灰の地・罫・焦点・44px・印刷）が在る
# 第 1 引数（任意）= 型 policy.njk の写し、第 2・3・4・5 引数 = doc-policy.css・theme-paper.css・page-head.css・page-toc.css の写し（壊しの試し用）。
# 頭と目次は全ての型で共通の部品（page-head.css・page-toc.css。2026-12-11）。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../.." && pwd)"
. "$root/tests/lib/assert.sh"
layout="${1:-$root/site/_layouts/policy.njk}"
policy_css="${2:-$root/site/assets/css/doc-policy.css}"
paper_css="${3:-$root/site/assets/css/theme-paper.css}"
head_css="${4:-$root/site/assets/css/page-head.css}"
toc_css="${5:-$root/site/assets/css/page-toc.css}"

# (P1)
if node "$here/check-policy-head.mjs" "$layout"; then t_pass "P1 型の頭（欠けた項目は欄ごと出ない）"; else t_fail "P1 型の頭"; fi

# コメントの行を除いた css の本文
body() { grep -v '^[[:space:]]*/\*' "$1" | sed -e 's#/\*.*\*/##'; }

for f in "$policy_css" "$paper_css" "$head_css" "$toc_css"; do
	name="$(basename "$f")"
	# (P2) 暗い地の前提が 0
	if body "$f" | grep -nE 'var\(--(ground-deep|glow|glow-hot|glow-cold)\)' >/dev/null; then t_fail "P2 $name: 暗い地の変数が 0"; else t_pass "P2 $name: 暗い地の変数が 0"; fi
	if body "$f" | grep -nE 'background(-color)?:[[:space:]]*var\(--color-text-primary\)' >/dev/null; then t_fail "P2 $name: 黒を地に使わない"; else t_pass "P2 $name: 黒を地に使わない"; fi
	if body "$f" | grep -nE '#[0-9a-fA-F]{3,8}\b|rgba?\(' >/dev/null; then t_fail "P2 $name: 色の値が 0"; else t_pass "P2 $name: 色の値が 0"; fi
	if body "$f" | grep -nE 'backdrop-filter:[[:space:]]*blur' >/dev/null; then t_fail "P2 $name: ガラスの頭書きが 0"; else t_pass "P2 $name: ガラスの頭書きが 0"; fi
done

# 明るい頭の決まり（要件 1・3・4）
head_rule="$(awk '/^\.paper-head[[:space:]]*\{/,/^\}/' "$paper_css")"
case "$head_rule" in *"background: var(--color-bg-quiet)"*) t_pass "頭の地は薄い灰（--color-bg-quiet）";; *) t_fail "頭の地は薄い灰（--color-bg-quiet）";; esac
case "$head_rule" in *"color: var(--color-text-primary)"*) t_pass "頭の字は黒（--color-text-primary）";; *) t_fail "頭の字は黒（--color-text-primary）";; esac
meta_rule="$(awk '/^\.page-head__meta[[:space:]]*\{/,/^\}/' "$head_css")"
case "$meta_rule" in *"border-block-start: 1px solid var(--color-line)"*) t_pass "頭書きの上に罫（--color-line）";; *) t_fail "頭書きの上に罫（--color-line）";; esac
dt_rule="$(awk '/^\.page-head__meta dt[[:space:]]*\{/,/^\}/' "$head_css")"
case "$dt_rule" in *"var(--text-label)"*"var(--color-text-secondary)"*|*"var(--color-text-secondary)"*"var(--text-label)"*) t_pass "名は小さく（--text-label）薄く（--color-text-secondary）";; *) t_fail "名は小さく薄く";; esac
dd_rule="$(awk '/^\.page-head__meta dd[[:space:]]*\{/,/^\}/' "$head_css")"
case "$dd_rule" in *"font-weight: var(--weight-figure)"*) t_pass "値は太字（--weight-figure）";; *) t_fail "値は太字（--weight-figure）";; esac
if grep -qE 'min-block-size:[[:space:]]*2\.75rem' "$toc_css"; then t_pass "目次のリンクは 44px 以上"; else t_fail "目次のリンクは 44px 以上"; fi
if grep -qE 'outline:[[:space:]]*var\(--focus-ring-width\)' "$toc_css" && grep -qE 'outline-offset:[[:space:]]*var\(--focus-ring-offset\)' "$toc_css"; then t_pass "焦点の枠は --focus-ring-width・--focus-ring-offset"; else t_fail "焦点の枠は --focus-ring-width・--focus-ring-offset"; fi
print_head="$(awk '/@media print/,0' "$head_css" | awk '/\.page-head\.paper-head[[:space:]]*\{/,/\}/')"
case "$print_head" in *"background: none"*"border-block-end: 1px solid var(--color-line)"*|*"border-block-end: 1px solid var(--color-line)"*"background: none"*) t_pass "印刷: 頭は地の色なしで罫だけ";; *) t_fail "印刷: 頭は地の色なしで罫だけ";; esac

t_summary policy-head
