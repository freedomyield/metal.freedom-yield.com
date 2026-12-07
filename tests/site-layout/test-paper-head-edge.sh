#!/usr/bin/env bash
# tests/site-layout/test-paper-head-edge.sh — 暗い板の飾りの残りが無いこと（設計書 6.8・lane W15D）。
# (P1) site/ の中に paper-head__edge が 0 件（型・CSS の全て）
# (P1b) site/ の中に document__meta-item（CSS の無い class）が 0 件
# (P2) doc-document.css に backdrop-filter・color-mix( が 0 件（頭書きは policy__meta と同じ素直な作り）
# (P3) doc-document.css に 16 進の色・rgb(・記録の光の変数・古い名が 0 件
# 壊しの試しは SITE_DIR（site/ の写し）・DOC_CSS（doc-document.css の写し）に壊した写しの道を渡す（本物は変えない）。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../.." && pwd)"
. "$root/tests/lib/assert.sh"
site_dir="${SITE_DIR:-$root/site}"
doc_css="${DOC_CSS:-$site_dir/assets/css/doc-document.css}"

# コメントの行を除いた css の本文
body() { grep -v '^[[:space:]]*/\*' "$1" | sed -e 's#/\*.*\*/##'; }

# (P1)
if grep -rn "paper-head__edge" "$site_dir" >/dev/null; then t_fail "P1 site/ に paper-head__edge が 0 件"; else t_pass "P1 site/ に paper-head__edge が 0 件"; fi

# (P1b)
if grep -rn "document__meta-item" "$site_dir" >/dev/null; then t_fail "P1b site/ に document__meta-item が 0 件"; else t_pass "P1b site/ に document__meta-item が 0 件"; fi

# (P2)
if body "$doc_css" | grep -nE 'backdrop-filter|color-mix\(' >/dev/null; then t_fail "P2 doc-document.css に backdrop-filter・color-mix( が 0 件"; else t_pass "P2 doc-document.css に backdrop-filter・color-mix( が 0 件"; fi

# (P3)
if body "$doc_css" | grep -nE '#[0-9a-fA-F]{3,8}\b|rgba?\(' >/dev/null; then t_fail "P3 色の値が 0 件"; else t_pass "P3 色の値が 0 件"; fi
if body "$doc_css" | grep -nE 'var\(--(glow|glow-hot|glow-cold|ember|nodata|unconfirmed|ground-deep)\)' >/dev/null; then t_fail "P3 記録の光の変数が 0 件"; else t_pass "P3 記録の光の変数が 0 件"; fi
if body "$doc_css" | grep -nE 'var\(--(ink|ink-soft|ink-faint|paper|paper-ink|paper-ink-2|paper-rule|paper-accent|paper-raised|hairline|glass|ground-lift|focus|live|live-dot|step-[0-9])\)' >/dev/null; then t_fail "P3 古い名が 0 件"; else t_pass "P3 古い名が 0 件"; fi

t_summary paper-head-edge
