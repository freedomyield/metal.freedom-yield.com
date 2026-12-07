// site-nav.njk・footer.njk の生成物の試験（lane W13N の P3）。Nunjucks だけで流す（Eleventy の build は走らせない）。
// ナビは nav.global の 5 項目と言語の切り替え（JA・EN）を全て出し、フッターは nav.footer の全項目と 3 つの外へのリンクを出す。
import test from 'node:test';
import assert from 'node:assert/strict';
import nunjucks from 'nunjucks';
import { translateKey, pageUrlFor, findPageBySlug } from '../../eleventy.config.mjs';
import pages from '../../site/_data/pages.js';
import { pathToFileURL } from 'node:url';
import site from '../../site/_data/site.js';
import i18n from '../../site/_data/i18n.js';

// 壊しの試し用: NAV_DATA_FILE（絶対パス）で nav の写しに差し替えられる。
const nav = (await import(process.env.NAV_DATA_FILE ? pathToFileURL(process.env.NAV_DATA_FILE).href : '../../site/_data/nav.js')).default;

const INCLUDES_DIR = new URL('../../site/_includes/', import.meta.url).pathname;
const GLOBAL_COUNT = 5;

const env = new nunjucks.Environment(new nunjucks.FileSystemLoader(INCLUDES_DIR), { autoescape: true });
env.addFilter('t', function (key) { return translateKey(i18n, this.ctx.lang, key); });
env.addFilter('pageBySlug', (slug) => findPageBySlug(pages, slug));
env.addFilter('pageUrl', function (slug, lang) { return pageUrlFor(pages, slug, lang ?? this.ctx.lang); });

const render = (file, lang, slug) => env.render(file, { lang, slug, nav, site });
const urlOf = (slug, lang) => pageUrlFor(pages, slug, lang);
const sectionOf = (html, openMark, closeMark) => {
  const start = html.indexOf(openMark);
  const end = html.indexOf(closeMark, start);
  assert.ok(start >= 0 && end > start, `${openMark} が無い`);
  return html.slice(start, end);
};
const linksIn = (html, className) => [...html.matchAll(new RegExp(`<a class="${className}"([^>]*)>`, 'g'))].map((m) => m[1]);
const hrefOf = (attrs) => /href="([^"]*)"/.exec(attrs)?.[1];

const CASES = [];
for (const lang of ['en', 'ja']) for (const { slug } of pages) CASES.push({ lang, slug });

test('P3 前提: nav.global は 5 項目', () => { assert.equal(nav.global.length, GLOBAL_COUNT); });

test('P3: ナビは nav.global の 5 項目を全て、今の言語の URL で出す', () => {
  for (const { lang, slug } of CASES) {
    const html = render('site-nav.njk', lang, slug);
    const hrefs = linksIn(html, 'site-nav__link').map(hrefOf);
    assert.deepEqual(hrefs, nav.global.map((s) => urlOf(s, lang)), `${lang}/${slug}`);
  }
});

test('P3: 今のページだけに aria-current="page"（ナビの 5 項目の中。ブランドはホームだけ）', () => {
  for (const { lang, slug } of CASES) {
    const html = render('site-nav.njk', lang, slug);
    const current = linksIn(html, 'site-nav__link').filter((a) => a.includes('aria-current="page"')).map(hrefOf);
    assert.deepEqual(current, nav.global.includes(slug) ? [urlOf(slug, lang)] : [], `${lang}/${slug}`);
    const brand = linksIn(html, 'site-nav__brand')[0];
    assert.equal(brand.includes('aria-current="page"'), slug === 'home', `brand ${lang}/${slug}`);
  }
});

test('P3: 言語の切り替えは JA と EN の両方。今の言語は aria-current="true"、もう一方は同じページの別言語の URL', () => {
  for (const { lang, slug } of CASES) {
    const html = render('site-nav.njk', lang, slug);
    const langList = sectionOf(html, '<ul class="site-nav__lang"', '</ul>');
    const links = linksIn(langList, 'site-nav__lang-link');
    assert.equal(links.length, site.langs.length, `${lang}/${slug}`);
    for (const attrs of links) {
      const code = /hreflang="(\w+)"/.exec(attrs)[1];
      assert.equal(hrefOf(attrs), urlOf(slug, code), `${lang}/${slug} → ${code}`);
      assert.equal(attrs.includes('aria-current="true"'), code === lang, `current ${lang}/${slug}/${code}`);
      assert.ok(attrs.includes(`lang="${code}"`));
    }
  }
});

test('P3: 「メニュー」のボタンは aria-expanded="false"・aria-controls が一覧の id と一致。一覧は nav に在る', () => {
  const html = render('site-nav.njk', 'en', 'home');
  const button = /<button class="site-nav__toggle"([^>]*)>/.exec(html)[1];
  assert.match(button, /type="button"/);
  assert.match(button, /aria-expanded="false"/);
  const controls = /aria-controls="([^"]+)"/.exec(button)[1];
  assert.match(html, new RegExp(`<nav class="site-nav__menu" id="${controls}"`));
  assert.ok(html.includes('data-site-nav'));
  assert.ok(html.includes(`>${i18n.en['nav.menu']}<`));
});

test('P3: 「Metal を預ける」の入口をナビに置かない（項目は 5 つだけ）', () => {
  const html = render('site-nav.njk', 'ja', 'home');
  assert.equal(linksIn(html, 'site-nav__link').length, GLOBAL_COUNT);
});

test('フッター: nav.footer と footerRow の全項目と、3 つの外へのリンクを出す', () => {
  for (const lang of ['en', 'ja']) {
    const html = render('footer.njk', lang, 'home');
    const hrefs = linksIn(html, 'site-footer__link').map(hrefOf);
    const internal = [...nav.footer.flatMap((block) => block.slugs), ...nav.footerRow].map((s) => urlOf(s, lang));
    assert.deepEqual([...hrefs.slice(0, internal.length - nav.footerRow.length), ...hrefs.slice(-nav.footerRow.length)], internal, lang);
    assert.deepEqual(hrefs.slice(internal.length - nav.footerRow.length, hrefs.length - nav.footerRow.length), Object.values(site.externalLinks), lang);
    assert.match(html, /rel="noopener noreferrer" target="_blank"/);
  }
});

const rowOf = (html) => sectionOf(html, '<ul class="site-footer__row"', '</ul>');

test('W18F P1: footer の h2 の数 = nav.footer の組の数 + 1（外のリンク）', () => {
  for (const lang of ['en', 'ja']) {
    const html = render('footer.njk', lang, 'home');
    assert.equal((html.match(/<h2 /g) ?? []).length, nav.footer.length + 1, lang);
  }
});

test('W18F P2: .site-footer__row のリンクは footerRow の順・数と同じで、href は pageUrl と同じ。外のリンクの組の後に在る', () => {
  assert.deepEqual(nav.footerRow, ['institutions', 'inquiry', 'sitemap']);
  for (const lang of ['en', 'ja']) {
    const html = render('footer.njk', lang, 'home');
    const row = rowOf(html);
    assert.deepEqual(linksIn(row, 'site-footer__link').map(hrefOf), nav.footerRow.map((s) => urlOf(s, lang)), lang);
    assert.ok(html.indexOf('<ul class="site-footer__row"') > html.lastIndexOf('</section>'), `${lang} 並びは組の下`);
  }
});

test('W18F P2b: 1 行の並びでも、今いるページに aria-current="page" が付く', () => {
  for (const lang of ['en', 'ja']) for (const slug of nav.footerRow) {
    const current = linksIn(rowOf(render('footer.njk', lang, slug)), 'site-footer__link').filter((a) => a.includes('aria-current="page"')).map(hrefOf);
    assert.deepEqual(current, [urlOf(slug, lang)], `${lang}/${slug}`);
  }
});

test('W18F P3: footer の中で同じ href のリンクが 2 回出ない', () => {
  for (const lang of ['en', 'ja']) {
    const hrefs = linksIn(render('footer.njk', lang, 'home'), 'site-footer__link').map(hrefOf);
    assert.equal(new Set(hrefs).size, hrefs.length, lang);
  }
});

test('W18F P4: 英語の footer に日本語の字が 0', () => {
  assert.doesNotMatch(render('footer.njk', 'en', 'home'), /[\u3040-\u30ff\u3400-\u9fff]/);
});

test('5.1a: 入口のページは aria-current="page"、その下のページ（pages.js の group）は data-current-section だけ。どちらも無いページには印が 0', () => {
  const sectionOwner = (slug) => Object.entries(nav.sections).find(([, groups]) => groups.includes(pages.find((p) => p.slug === slug).group))?.[0];
  for (const { lang, slug } of CASES) {
    const html = render('site-nav.njk', lang, slug);
    const marked = linksIn(html, 'site-nav__link').filter((a) => a.includes('data-current-section')).map(hrefOf);
    const owner = nav.global.includes(slug) ? undefined : sectionOwner(slug);
    assert.deepEqual(marked, owner ? [urlOf(owner, lang)] : [], `${lang}/${slug}`);
    for (const attrs of linksIn(html, 'site-nav__link')) assert.ok(!(attrs.includes('data-current-section') && attrs.includes('aria-current')), `${lang}/${slug} 二重の印`);
  }
});

test('5.1a: pledge（規程）の下では「機関の方へ」に印が付き、home には付かない', () => {
  const has = (slug) => render('site-nav.njk', 'en', slug).includes('data-current-section');
  assert.equal(has('pledge'), true);
  assert.equal(has('home'), false);
});

test('P1（W14G）: /verify/（en・ja）は「データと検証」だけに data-current-section。/data/ は aria-current="page" のまま印なし', () => {
  for (const lang of ['en', 'ja']) {
    const marked = (slug) => linksIn(render('site-nav.njk', lang, slug), 'site-nav__link').filter((a) => a.includes('data-current-section')).map(hrefOf);
    assert.deepEqual(marked('verify'), [urlOf('data', lang)], `${lang}/verify`);
    assert.deepEqual(marked('data'), [], `${lang}/data`);
    const dataLink = linksIn(render('site-nav.njk', lang, 'data'), 'site-nav__link').find((a) => hrefOf(a) === urlOf('data', lang));
    assert.ok(dataLink.includes('aria-current="page"'), `${lang}/data`);
  }
});
