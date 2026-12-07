// check-layout-output.mjs <dir> — 試しのページ（__layout-test）の生成物を検査する（lane W03T）。
// 失敗は ファイル:理由 だけを出す。1 つでも落ちたら exit 1。
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import pages from '../../site/_data/pages.js';
import nav from '../../site/_data/nav.js';
import site from '../../site/_data/site.js';

const CASES = [
  { slug: 'verify', lang: 'en' }, { slug: 'verify', lang: 'ja' },
  { slug: 'sitemap', lang: 'en' }, { slug: 'sitemap', lang: 'ja' },
];
const URL_FIELD = { en: 'urlEn', ja: 'urlJa' };
const problems = [];
const fail = (where, why) => problems.push(`${where}: ${why}`);

function outputPath(root, page, lang) {
  const url = page[URL_FIELD[lang]];
  return join(root, url.endsWith('/') ? `${url}index.html` : url);
}

function hasLink(html, href) {
  return html.includes(`href="${href}"`);
}

function checkOne(root, { slug, lang }) {
  const page = pages.find((p) => p.slug === slug);
  const file = outputPath(root, page, lang);
  let html;
  try { html = readFileSync(file, 'utf8'); } catch { return fail(file, '読めない'); }
  const where = `${lang}/${slug}`;
  if (!html.includes(`<html lang="${lang}">`)) fail(where, 'html lang が合わない');
  if (!html.includes(`<body data-theme="${page.theme}" data-page="${slug}">`)) fail(where, 'body の data-theme / data-page が pages.js と違う');
  for (const navSlug of nav.global) {
    const target = pages.find((p) => p.slug === navSlug);
    if (!hasLink(html, target[URL_FIELD[lang]])) fail(where, `nav のリンクが無い: ${navSlug}`);
  }
  for (const block of nav.footer) for (const footSlug of block.slugs) {
    const target = pages.find((p) => p.slug === footSlug);
    if (!hasLink(html, target[URL_FIELD[lang]])) fail(where, `footer のリンクが無い: ${footSlug}`);
  }
  const other = lang === 'en' ? 'ja' : 'en';
  if (!html.includes(`hreflang="${other}" lang="${other}"`)) fail(where, '言語の切り替えのリンクが無い');
  if (!hasLink(html, `${site.origin}${page[URL_FIELD[other]]}`)) fail(where, '他の言語の hreflang が無い');
  if (/<[^>]*\sstyle=/i.test(html)) fail(where, 'インラインの style= がある');
  if (/<style\b/i.test(html)) fail(where, '<style> がある');
  if (/<script(?![^>]*\bsrc=)[^>]*>/i.test(html)) fail(where, '属性の無い（src の無い）<script> がある');
  if (!/<button class="site-nav__toggle" type="button" aria-expanded="false" aria-controls="site-nav-menu">/.test(html)) fail(where, '「メニュー」のボタンが無い');
  if (!/<nav class="site-nav__menu" id="site-nav-menu"/.test(html)) fail(where, 'ナビの一覧（#site-nav-menu）が無い');
  if (!html.includes('<script src="/assets/js/site-nav.js"></script>')) fail(where, 'site-nav.js の読み込みが無い');
  if (!/<link rel="stylesheet" href="\/assets\/css\/theme-/.test(html)) fail(where, 'theme の CSS が無い');
  if ((html.match(/aria-current="page"/g) ?? []).length === 0 && nav.global.includes(slug)) fail(where, 'aria-current が無い');
}

CASES.forEach((c) => checkOne(process.argv[2], c));
problems.forEach((p) => console.error(p));
console.log(`site-layout: ${CASES.length} pages, ${problems.length} problems`);
process.exit(problems.length === 0 ? 0 : 1);
