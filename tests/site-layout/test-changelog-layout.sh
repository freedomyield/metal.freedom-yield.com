#!/usr/bin/env bash
# tests/site-layout/test-changelog-layout.sh — 変更の履歴の型（lane W14C。設計書 6.8 の「変更の履歴」の行）。
# P1 型の形: 状態の札の凡例は 3 つ（調査中・対応中・解決）／日付の見出しの数＝項目の日付の数／各項目に状態の札。
# P2 自分の CSS に色の値・古い名・記録の光の変数が 0。
# Nunjucks と偽の DOM だけで流す（Eleventy の build・ブラウザは走らせない）。
# 差し替え（壊しの試し用。既定は本物）: W14C_LAYOUT・W14C_CSS・W14C_VIEW・W14C_I18N_DIR
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
. "$REPO/tests/lib/assert.sh"
export W14C_LAYOUT="${W14C_LAYOUT:-$REPO/site/_layouts/changelog.njk}"
export W14C_CSS="${W14C_CSS:-$REPO/site/assets/css/doc-changelog.css}"
export W14C_VIEW="${W14C_VIEW:-$REPO/site/assets/js/incidents-view.js}"
export W14C_I18N_DIR="${W14C_I18N_DIR:-$REPO/site/assets/js/i18n}"
export W14C_REPO="$REPO"

# P1: node の側の検査（1 つ 1 行の "PASS name" か "FAIL name why" を返す）
cd "$REPO" || exit 1
node_out="$(node --input-type=module - <<'NODE'
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
import nunjucks from 'nunjucks';
import { translateKey, pageUrlFor, findPageBySlug } from './eleventy.config.mjs';
import pages from './site/_data/pages.js';
import { buildIncidentTimeline } from './site/assets/js/incidents-model.js';

const env_ = process.env;
const view = await import(pathToFileURL(env_.W14C_VIEW).href);
const en = (await import(pathToFileURL(`${env_.W14C_I18N_DIR}/en.js`).href)).default;
const ja = (await import(pathToFileURL(`${env_.W14C_I18N_DIR}/ja.js`).href)).default;
const dictionaries = { en, ja };

const results = [];
const check = (name, ok, why = '') => results.push(`${ok ? 'PASS' : 'FAIL'}  ${name}${ok ? '' : `  (${why})`}`);

// 状態の札は 3 つだけ（不明は凡例に出さない）。鍵は incidents.status.<状態>（辞書の正本）
const LEGEND_STATES = ['investigating', 'remediating', 'resolved'];

// --- 型（njk）を Nunjucks だけで描く ---
const layoutSource = readFileSync(env_.W14C_LAYOUT, 'utf8').replace(/^---[\s\S]*?---\n/, '');
const env = new nunjucks.Environment(new nunjucks.FileSystemLoader(`${env_.W14C_REPO}/site/_includes`), { autoescape: true });
env.addFilter('t', function (key) { return translateKey(dictionaries, this.ctx.lang, key); });
env.addFilter('pageBySlug', (slug) => findPageBySlug(pages, slug));
env.addFilter('pageUrl', function (slug, lang) { return pageUrlFor(pages, slug, lang ?? this.ctx.lang); });
const renderLayout = (lang) => env.renderString(layoutSource, {
  lang, slug: 'incidents', title: 'T', summary: 'S', updated: '2026-10-29',
  sections: [{ id: 'log', heading: 'Log' }], content: '<p data-marker="body">BODY</p>',
});

for (const lang of ['en', 'ja']) {
  let html = '';
  try { html = renderLayout(lang); } catch (error) { check(`${lang}: 型が描ける`, false, error.message); continue; }
  const badges = [...html.matchAll(/<span class="doc-changelog__status doc-changelog__status--([a-z]+)">([^<]*)<\/span>/g)];
  check(`${lang}: 凡例の札は ${LEGEND_STATES.length} つ（${LEGEND_STATES.join('・')}）`,
    JSON.stringify(badges.map((m) => m[1])) === JSON.stringify(LEGEND_STATES), badges.map((m) => m[1]).join(','));
  check(`${lang}: 凡例の札の字は辞書の incidents.status.* の字（言葉で分ける）`,
    badges.length === LEGEND_STATES.length && badges.every((m) => m[2] === dictionaries[lang][`incidents.status.${m[1]}`]), 'text');
  check(`${lang}: 本文（content）が在り、凡例は本文より前`,
    html.includes('data-marker="body"') && html.indexOf('doc-changelog__status') >= 0 && html.indexOf('doc-changelog__status') < html.indexOf('data-marker="body"'), 'order');
  check(`${lang}: 左の節の目次と本文の枠が残っている`,
    html.includes('page-toc') && html.includes('policy__body') && html.includes('href="#log"'), 'frame');
  check(`${lang}: インラインの style・script が無い`, !/\sstyle=|<style|<script/.test(html), 'inline');
}

// --- 描く側（incidents-view）: 日付の見出しの数＝項目の日付の数・各項目に状態の札 ---
const makeNode = (tag) => ({
  tag, className: '', textContent: '', children: [],
  setAttribute() {}, append(...nodes) { this.children.push(...nodes); }, replaceChildren(...nodes) { this.children = nodes; },
});
const fakeDocument = { createElement: makeNode };
const fakeT = (key, lang, values = {}) => `${lang}:${key}${values.date ? `:${values.date}` : ''}`;
const byClass = (node, cls, out = []) => {
  if (node.className.split(' ').includes(cls)) out.push(node);
  node.children.forEach((child) => byClass(child, cls, out));
  return out;
};
const renderDoc = (doc) => {
  const root = makeNode('div');
  view.renderIncidentTimeline(root, buildIncidentTimeline(doc), { lang: 'en', t: fakeT, document: fakeDocument });
  return root;
};
const liveDoc = JSON.parse(readFileSync('public/api/incidents.json', 'utf8'));
const distinctDates = new Set(liveDoc.incidents.map((i) => String(i.detectionDate).slice(0, 10)));
const live = renderDoc(liveDoc);
check('日付の見出しの数＝今の incidents.json の項目の日付の数',
  byClass(live, 'doc-changelog__date').length === distinctDates.size, `${byClass(live, 'doc-changelog__date').length} vs ${distinctDates.size}`);
check('項目の数＝今の incidents.json の件数・各項目に状態の札が 1 つ',
  byClass(live, 'doc-changelog__item').length === liveDoc.incidents.length
  && byClass(live, 'doc-changelog__status').length === liveDoc.incidents.length, 'items');
const multi = { incidents: [
  { id: 'a', detectionDate: '2026-01-02', status: 'open', severity: 'Minor', title: 'A' },
  { id: 'b', detectionDate: '2026-01-02', status: 'resolved', severity: 'Major', title: 'B' },
  { id: 'c', detectionDate: '2026-01-03', status: 'under_remediation', severity: 'Info', title: 'C' },
  { id: 'd', detectionDate: '2026-01-05', status: 'resolved', severity: 'Info', title: 'D' },
] };
const m = renderDoc(multi);
check('同じ日は 1 つの見出し: 4 件・3 つの日付 → 見出し 3', byClass(m, 'doc-changelog__date').length === 3
  && byClass(m, 'doc-changelog__item').length === 4, 'multi');
check('0 件は「記録無し」の 1 行（incidents.none）', (() => {
  const root = makeNode('div');
  view.renderIncidentTimeline(root, [], { lang: 'en', t: fakeT, document: fakeDocument });
  return root.children.length === 1 && root.children[0].textContent === 'en:incidents.none';
})(), 'none');

// --- 辞書: changelog. の鍵は en と ja で同じ・en に日本語の字が無い・ja は日本語 ---
const keysOf = (dictionary) => Object.keys(dictionary).filter((k) => k.startsWith('changelog.')).sort();
check('changelog. の鍵が en と ja で同じ（1 つ以上）',
  keysOf(en).length > 0 && JSON.stringify(keysOf(en)) === JSON.stringify(keysOf(ja)), `${keysOf(en)} / ${keysOf(ja)}`);
check('changelog. の en に日本語の字が無い・ja に日本語の字が在る',
  keysOf(en).length > 0 && keysOf(en).every((k) => !/[぀-ヿ一-鿿]/.test(en[k]) && en[k].length > 0)
  && keysOf(ja).every((k) => /[぀-ヿ一-鿿]/.test(ja[k])), 'lang');

console.log(results.join('\n'));
NODE
)"
node_rc=$?
if [ "$node_rc" -ne 0 ]; then t_fail "node の側の検査が走った" "rc=$node_rc"; fi
while IFS= read -r line; do
	[ -z "$line" ] && continue
	case "$line" in
		PASS*) t_pass "${line#PASS  }" ;;
		FAIL*) t_fail "${line#FAIL  }" ;;
	esac
done <<<"$node_out"

# P2: 自分の CSS（と型）に色の値・古い名・記録の光の変数が 0
OLD_NAMES="ground-lift glass paper-raised paper ink paper-ink live live-dot ink-soft ink-faint paper-ink-2 hairline paper-rule focus paper-accent step-0 step-1 step-2 step-3 step-4 step-5 step-6 step-7 step-8"
RECORD_LIGHT="ground-deep glow glow-hot glow-cold ember nodata unconfirmed"
if grep -nE '#[0-9a-fA-F]{3,8}\b|rgba?\(' "$W14C_CSS" "$W14C_LAYOUT" | grep -v ':/\*' >/dev/null; then t_fail "P2: 色の 16 進・rgb が 0"; else t_pass "P2: 色の 16 進・rgb が 0"; fi
old=""
for n in $OLD_NAMES $RECORD_LIGHT; do grep -qE "var\(--$n[,)[:space:]]" "$W14C_CSS" && old="$old $n"; done
[ -z "$old" ] && t_pass "P2: 古い名・記録の光の変数が 0" || t_fail "P2: 古い名・記録の光の変数が 0" "$old"
if grep -E 'font-family' "$W14C_CSS" | grep -vE 'font-family:[[:space:]]*var\(--font-(sans|mono)\)' >/dev/null; then t_fail "P2: font-family は変数だけ"; else t_pass "P2: font-family は変数だけ"; fi

t_summary changelog-layout
