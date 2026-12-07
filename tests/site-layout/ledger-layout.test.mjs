// 証拠の台帳の型（lane W14E。設計書 6.8「証拠の台帳」）の試験。Nunjucks だけで流す（Eleventy の build は走らせない）。
// P1 型の形: 行の数＝証拠の数（頭の数の札と同じ）・各行に元のファイルへのリンクがあり行き先が在る・英語と日本語で同じ形
// P2 自分の CSS: 色の値・古い名・記録の光の変数が 0・細い字（400 未満）が 0・見出しと数字は新しい名の太さ
// P3 型の見た目の決まり: 証拠のファイルの欄の幅が行をまたいで揃う・リンクは下線で文字と見分ける・狭い幅は札の縦並び
// 壊した写しを試すために、読む先を環境変数で差し替えられる: W14E_CSS・W14E_LAYOUT・W14E_CONTENT_EN・W14E_CONTENT_JA
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import nunjucks from 'nunjucks';
import { translateKey, pageUrlFor, findPageBySlug } from '../../eleventy.config.mjs';
import pages from '../../site/_data/pages.js';
import site from '../../site/_data/site.js';
import i18n from '../../site/_data/i18n.js';

const ROOT = new URL('../../', import.meta.url).pathname;
const pathOf = (envName, relative) => process.env[envName] ?? `${ROOT}${relative}`;
const LAYOUT_FILE = pathOf('W14E_LAYOUT', 'site/_layouts/ledger.njk');
const CSS_FILE = pathOf('W14E_CSS', 'site/assets/css/doc-ledger.css');
const CONTENT_FILES = { en: pathOf('W14E_CONTENT_EN', 'site/content/en/selection-evidence.njk'), ja: pathOf('W14E_CONTENT_JA', 'site/content/ja/selection-evidence.njk') };
const SLUG = 'selection-evidence';

const env = new nunjucks.Environment(new nunjucks.FileSystemLoader(`${ROOT}site/_includes/`), { autoescape: true });
env.addFilter('t', function (key) { return translateKey(i18n, this.ctx.lang, key); });
env.addFilter('pageBySlug', (slug) => findPageBySlug(pages, slug));
env.addFilter('pageUrl', function (slug, lang) { return pageUrlFor(pages, slug, lang ?? this.ctx.lang); });

// 先頭の front matter（--- と --- の間）を YAML として最小に読む: スカラー・{ id, heading } の並びだけ
function splitFrontMatter(source) {
  const match = /^---\n([\s\S]*?)\n---\n([\s\S]*)$/.exec(source);
  assert.ok(match, 'front matter が無い');
  return { head: match[1], body: match[2] };
}
function readScalar(head, key) {
  const m = new RegExp(`^${key}:\\s*"?(.*?)"?\\s*$`, 'm').exec(head);
  return m ? m[1] : undefined;
}
function readSections(head) {
  return [...head.matchAll(/^\s+-\s*\{\s*id:\s*([\w-]+),\s*heading:\s*"([^"]*)"\s*\}/gm)].map((m) => ({ id: m[1], heading: m[2] }));
}

function renderLedgerPage(lang) {
  const { head, body } = splitFrontMatter(readFileSync(CONTENT_FILES[lang], 'utf8'));
  const sections = readSections(head);
  const ctx = { lang, slug: SLUG, site, sections, title: readScalar(head, 'title'), updated: readScalar(head, 'updated'), summary: readScalar(head, 'summary'), eyebrow: readScalar(head, 'eyebrow') };
  const content = env.renderString(body, ctx);
  const layout = splitFrontMatter(readFileSync(LAYOUT_FILE, 'utf8')).body;
  return env.renderString(layout, { ...ctx, content });
}

const entriesOf = (html) => [...html.matchAll(/<article class="ledger__entry">([\s\S]*?)<\/article>/g)].map((m) => m[1]);
const totalStat = (html) => Number(/ledger__stat--total">\s*<span class="ledger__stat-num">(\d+)</.exec(html)?.[1]);
const hrefsOf = (html) => [...html.matchAll(/<a [^>]*href="([^"]*)"/g)].map((m) => m[1]);
const LANGS = site.langs.map((l) => (typeof l === 'string' ? l : l.code));

function ruleBody(css, selector) {
  const escaped = selector.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const m = new RegExp(`(?:^|\\n)${escaped}\\s*\\{([^}]*)\\}`).exec(css);
  assert.ok(m, `CSS に ${selector} の規則が無い`);
  return m[1];
}

test('前提: site.langs は en と ja', () => { assert.deepEqual(LANGS.sort(), ['en', 'ja']); });

test('P1: 行（.ledger__entry）の数は、頭の「証拠の数」の札の数と同じ（en・ja）', () => {
  for (const lang of LANGS) {
    const html = renderLedgerPage(lang);
    const rows = entriesOf(html).length;
    assert.ok(rows > 0, `${lang}: 行が 0`);
    assert.equal(rows, totalStat(html), `${lang}: 行 ${rows} と札 ${totalStat(html)}`);
  }
});

test('P1: 英語と日本語の行の数が同じ', () => {
  const counts = LANGS.map((lang) => entriesOf(renderLedgerPage(lang)).length);
  assert.equal(new Set(counts).size, 1, `行の数: ${counts}`);
});

test('P1: 各行に、題（h3）・札・元のファイルへのリンクが 1 つ以上ある', () => {
  for (const lang of LANGS) {
    const rows = entriesOf(renderLedgerPage(lang));
    rows.forEach((row, i) => {
      assert.match(row, /<h3>[^<]+<\/h3>/, `${lang} 行 ${i + 1}: 題が無い`);
      assert.match(row, /class="ledger__tag"/, `${lang} 行 ${i + 1}: 札が無い`);
      assert.ok(hrefsOf(row).length >= 1, `${lang} 行 ${i + 1}: 元のファイルへのリンクが無い`);
    });
  }
});

test('P1: 行の中の、サイトの中のリンクは、ページか公開データの置き場（/api/・/.well-known/）を指す', () => {
  const pageUrls = new Set(pages.flatMap((p) => [p.urlEn, p.urlJa]));
  const DATA_PREFIXES = ['/api/', '/.well-known/']; // 公開データは実行時に作られる物が多く、手元の public/ に無い
  for (const lang of LANGS) {
    for (const [i, row] of entriesOf(renderLedgerPage(lang)).entries()) {
      for (const href of hrefsOf(row).filter((h) => h.startsWith('/') && !h.startsWith('//'))) {
        const path = href.split('#')[0];
        const found = pageUrls.has(path) || DATA_PREFIXES.some((prefix) => path.startsWith(prefix));
        assert.ok(found, `${lang} 行 ${i + 1}: 行き先が無い ${path}`);
      }
    }
  }
});

test('P1: 型の外側（頭の題・目次）が出ていて、本文が .ledger__body に入る', () => {
  for (const lang of LANGS) {
    const html = renderLedgerPage(lang);
    assert.match(html, /<h1 class="policy__title">[^<]+<\/h1>/, `${lang}: 題`);
    assert.match(html, /<nav class="policy__toc"/, `${lang}: 目次`);
    const bodyAt = html.indexOf('class="ledger__body"');
    assert.ok(bodyAt >= 0 && bodyAt < html.indexOf('class="ledger__entry"'), `${lang}: 行が本文の外`);
  }
});

const css = readFileSync(CSS_FILE, 'utf8');
const cssNoComments = css.replace(/\/\*[\s\S]*?\*\//g, '');

test('P2: 色の値（16 進・rgb）が 0', () => {
  assert.doesNotMatch(cssNoComments, /#[0-9a-fA-F]{3,8}\b|rgba?\(/);
});

test('P2: 古い名と記録の光の変数が 0', () => {
  const OLD = 'ground-lift glass paper-raised paper ink paper-ink live live-dot ink-soft ink-faint paper-ink-2 hairline paper-rule focus paper-accent step-0 step-1 step-2 step-3 step-4 step-5 step-6 step-7 step-8 ground-deep glow glow-hot glow-cold ember nodata unconfirmed'.split(' ');
  const used = [...cssNoComments.matchAll(/var\(--([a-z0-9-]+)/g)].map((m) => m[1]);
  assert.deepEqual(used.filter((n) => OLD.includes(n)), []);
});

test('P2: 細い字（font-weight 400 未満）が 0', () => {
  const weights = [...cssNoComments.matchAll(/font-weight:\s*([^;}]+)/g)].map((m) => m[1].trim());
  const thin = weights.filter((w) => /^\d+$/.test(w) && Number(w) < 400);
  assert.deepEqual(thin, []);
});

test('P2: 見出しの太さは --weight-heading、頭の数の札の数字は --figure-side・--weight-figure・--tracking-figure', () => {
  for (const selector of ['.ledger__section-title', '.ledger__entry h3']) {
    assert.match(ruleBody(css, selector), /font-weight:\s*var\(--weight-heading\)/, selector);
  }
  const num = ruleBody(css, '.ledger__stat-num');
  assert.match(num, /font-size:\s*var\(--figure-side\)/);
  assert.match(num, /font-weight:\s*var\(--weight-figure\)/);
  assert.match(num, /letter-spacing:\s*var\(--tracking-figure\)/);
});

test('P3: 証拠のファイルの欄（dt の列）は max-content でなく固定の幅（行をまたいで欄の縁が揃う）', () => {
  const meta = ruleBody(css, '.ledger__meta');
  const columns = /grid-template-columns:\s*([^;]+)/.exec(meta)?.[1] ?? '';
  assert.doesNotMatch(columns, /max-content/, columns);
  assert.match(columns, /minmax\(0,\s*[\d.]+rem\)\s+minmax\(0,\s*1fr\)/, columns);
});

test('P3: 証拠のファイルへのリンクは下線で文字と見分ける（色だけにしない）', () => {
  const link = ruleBody(css, '.ledger__meta a');
  assert.match(link, /text-decoration-line:\s*underline|text-decoration:\s*underline/);
  assert.match(link, /text-underline-offset:/);
});

test('P3: 狭い幅は表を札の縦並びにする（data-label を見出しに）。印刷は行を割らない', () => {
  assert.match(css, /@media \(max-width: 760px\)[\s\S]*attr\(data-label\)/);
  assert.match(css, /@media print[\s\S]*\.ledger__entry[\s\S]*break-inside:\s*avoid/);
});
