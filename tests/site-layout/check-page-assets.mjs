// check-page-assets.mjs <dir> — 試しのページ sitemap（pageScript・pageStyles 2 つ）の生成物と assets の写しを検査する（lane W03P）。
// 失敗は 場所:理由 だけを出す。1 つでも落ちたら exit 1。
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import pages from '../../site/_data/pages.js';

const SLUG = 'sitemap';
const STYLE_NAMES = ['page-home.css', 'glyph-field.css'];
const COPIED_FILES = ['assets/js/constants.js', 'assets/css/tokens.css'];
const URL_FIELD_BY_LANG = { en: 'urlEn', ja: 'urlJa' };
const problems = [];
const fail = (where, why) => problems.push(`${where}: ${why}`);

function readPage(root, prefix, lang) {
  const url = pages.find((page) => page.slug === SLUG)[URL_FIELD_BY_LANG[lang]];
  return readFileSync(join(root, prefix, url.endsWith('/') ? `${url}index.html` : url), 'utf8');
}

function checkOrder(where, html) {
  const marks = [
    '<link rel="stylesheet" href="/assets/css/site-nav.css">',
    ...STYLE_NAMES.map((name) => `<link rel="stylesheet" href="/assets/css/${name}">`),
    `<script type="module" src="/assets/js/page-${SLUG}.js"></script>`,
  ];
  const positions = marks.map((mark) => html.indexOf(mark));
  positions.forEach((position, index) => { if (position < 0) fail(where, `無い: ${marks[index]}`); });
  if (positions.some((p) => p < 0)) return;
  if (positions.some((p, i) => i > 0 && p <= positions[i - 1])) fail(where, 'site-nav → pageStyles → script の順でない');
}

const root = process.argv[2];
const prefix = process.argv[3];
for (const lang of Object.keys(URL_FIELD_BY_LANG)) checkOrder(`${lang}/${SLUG}`, readPage(root, prefix, lang));
for (const file of COPIED_FILES) if (!existsSync(join(root, file))) fail(file, '写されていない');
problems.forEach((p) => console.error(p));
console.log(`site-layout assets: ${problems.length} problems`);
process.exit(problems.length === 0 ? 0 : 1);
