#!/usr/bin/env bash
# tests/site-layout/test-scorecard-layout.sh — 点数表の型（site/_layouts/scorecard.njk・doc-scorecard.css。lane W14K）。
# (P1) 型の形: 要約の棒の区画の数 = 項目（rows）の数。満たした区画の数 = state が met の項目の数。数は型が rows から数える。
#      想定外の state・空の rows は「満たした」に数えない（安全な側）。
# (P2) doc-scorecard.css に色の値・古い名・記録の光の変数が 0。
# Nunjucks だけで描く（Eleventy の build は走らせない）。
# 差し替え（壊しの試し用）: W14K_LAYOUT_FILE（scorecard.njk の代わり）・W14K_CSS_FILE（doc-scorecard.css の代わり）。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
. "$REPO/tests/lib/assert.sh"
LAYOUT_FILE="${W14K_LAYOUT_FILE:-$REPO/site/_layouts/scorecard.njk}"
CSS_FILE="${W14K_CSS_FILE:-$REPO/site/assets/css/doc-scorecard.css}"

# ---- (P1) 型の形（node で描いて数える。1 行 1 結果: "PASS 名" か "FAIL 名 (理由)"）----
p1_out="$(cd "$REPO" && W14K_REPO="$REPO" W14K_LAYOUT_FILE="$LAYOUT_FILE" node --input-type=module - <<'NODE'
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
const repo = process.env.W14K_REPO;
const load = (rel) => import(pathToFileURL(`${repo}/${rel}`).href);
const nunjucks = (await import('nunjucks')).default;
const yaml = (await import('js-yaml')).default;
const { translateKey, findPageBySlug } = await load('eleventy.config.mjs');
const pages = (await load('site/_data/pages.js')).default;
const i18n = (await load('site/_data/i18n.js')).default;

const env = new nunjucks.Environment(new nunjucks.FileSystemLoader(['/', `${repo}/site/_includes`]), { autoescape: true });
env.addFilter('t', function (key) { return translateKey(i18n, this.ctx.lang, key); });
env.addFilter('pageBySlug', (slug) => findPageBySlug(pages, slug));
const source = readFileSync(process.env.W14K_LAYOUT_FILE, 'utf8');
const results = [];
const renderWith = (variables) => {
  try { return env.renderString(source, { slug: 'subnet-readiness', title: 'T', updated: '2026-01-01', summary: 'S', content: '', ...variables }); }
  catch (error) { results.push(`FAIL 描画が止まった (${String(error.message).split('\n').pop().trim()})`); return ''; }
};
const render = (lang, rows) => renderWith({ lang, rows });
const countOf = (html, re) => (html.match(re) ?? []).length;
const segments = (html) => countOf(html, /class="scorecard__bar-segment scorecard__bar-segment--[a-z]+"/g);
const segmentsOf = (html, state) => countOf(html, new RegExp(`class="scorecard__bar-segment scorecard__bar-segment--${state}"`, 'g'));
const frontRows = (lang) => {
  const text = readFileSync(`${repo}/site/content/${lang}/subnet-readiness.njk`, 'utf8');
  return yaml.load(text.split(/^---$/m)[1]).rows;
};
const check = (name, want, got) => results.push(want === got ? `PASS ${name}` : `FAIL ${name} (want=${want} got=${got})`);

for (const lang of ['en', 'ja']) {
  const rows = frontRows(lang);
  const html = render(lang, rows);
  check(`P1 ${lang}: 区画の数 = 項目の数`, rows.length, segments(html));
  check(`P1 ${lang}: 満たした区画の数 = met の項目の数`, rows.filter((r) => r.state === 'met').length, segmentsOf(html, 'met'));
  for (const state of ['disclosed', 'bilateral', 'open']) {
    check(`P1 ${lang}: ${state} の区画の数`, rows.filter((r) => r.state === state).length, segmentsOf(html, state));
  }
  check(`P1 ${lang}: 要約の「満たした / 全体」の数が項目から数えた値`, 1, countOf(html, new RegExp(`<strong class="scorecard__tally-met">${rows.filter((r) => r.state === 'met').length}</strong> / ${rows.length}\\b`, 'g')));
}
const mixed = [{ id: 'a', state: 'met' }, { id: 'b', state: 'met' }, { id: 'c', state: 'open' }, { id: 'd', state: 'bilateral' }, { id: 'e', state: 'disclosed' }];
const mixedHtml = render('en', mixed);
check('P1 手で作った 5 項目: 区画 5・満たした 2', '5/2', `${segments(mixedHtml)}/${segmentsOf(mixedHtml, 'met')}`);
const weird = [{ id: 'a', state: 'met' }, { id: 'b', state: 'MET' }, { id: 'c', state: '' }, { id: 'd' }, { id: 'e', state: 'done' }];
const weirdHtml = render('en', weird);
check('P1 想定外の state・欠けは満たしに数えない（満たした 1・区画 5・未事前構築 4）', '5/1/4', `${segments(weirdHtml)}/${segmentsOf(weirdHtml, 'met')}/${segmentsOf(weirdHtml, 'open')}`);
const emptyHtml = render('en', []);
check('P1 rows が空: 区画 0・満たした 0・0 / 0', '0/0/1', `${segments(emptyHtml)}/${segmentsOf(emptyHtml, 'met')}/${countOf(emptyHtml, /<strong class="scorecard__tally-met">0<\/strong> \/ 0\b/g)}`);
const noRowsHtml = renderWith({ lang: 'en' });
check('P1 rows が無い（undefined）: 区画 0・満たした 0', '0/0', `${segments(noRowsHtml)}/${segmentsOf(noRowsHtml, 'met')}`);
console.log(results.join('\n'));
NODE
)"
p1_rc=$?
if [ "$p1_rc" -ne 0 ] || [ -z "$p1_out" ]; then
	t_fail "P1 node が走った" "rc=$p1_rc"
else
	while IFS= read -r line; do
		case "$line" in
			PASS\ *) t_pass "${line#PASS }" ;;
			FAIL\ *) t_fail "${line#FAIL }" ;;
		esac
	done <<<"$p1_out"
fi

# ---- (P2) 自分の CSS: 色の値・古い名・記録の光の変数が 0 ----
OLD_NAMES="ground-lift glass paper-raised paper ink paper-ink live live-dot ink-soft ink-faint paper-ink-2 hairline paper-rule focus paper-accent step-0 step-1 step-2 step-3 step-4 step-5 step-6 step-7 step-8"
LIGHT_NAMES="ground-deep glow glow-hot glow-cold ember nodata unconfirmed"
if [ ! -r "$CSS_FILE" ]; then
	t_fail "P2 css readable"
else
	if grep -nE '#[0-9a-fA-F]{3,8}\b|rgba?\(|hsla?\(|oklch\(' "$CSS_FILE" | grep -v '^[0-9]*:/\*' >/dev/null; then
		t_fail "P2 色の値が 0"
	else t_pass "P2 色の値が 0"; fi
	old=""
	for n in $OLD_NAMES; do grep -qE "var\(--$n[,)[:space:]]" "$CSS_FILE" && old="$old $n"; done
	[ -z "$old" ] && t_pass "P2 古い名が 0" || t_fail "P2 古い名が 0" "$old"
	light=""
	for n in $LIGHT_NAMES; do grep -qE "var\(--$n[,)[:space:]]" "$CSS_FILE" && light="$light $n"; done
	[ -z "$light" ] && t_pass "P2 記録の光の変数が 0" || t_fail "P2 記録の光の変数が 0" "$light"
fi

t_summary scorecard-layout
