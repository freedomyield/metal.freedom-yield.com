// 組み上がった全ページ（public/ の index.html・404.html など。public/status/ と __layout-test を除く）のヘッダーに、
// ロゴのマークが中身ごと入っているかを見る（lane S7-W1）。マークの形の正本は site/_data/brandMark.js で、数や文字列をここに書かない。
// 壊しの試し用: NAV_MARK_PUBLIC_DIR（public の写し）と BRAND_MARK_FILE（brandMark.js の写し。絶対パス）で差し替えられる。
import test from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join, relative } from 'node:path';
import { pathToFileURL } from 'node:url';

const PUBLIC_DIR = process.env.NAV_MARK_PUBLIC_DIR ?? new URL('../../public/', import.meta.url).pathname;
const EXCLUDED_DIR_NAMES = new Set(['status']);
const EXCLUDED_PATH_PART = '__layout-test';
const BRAND_ANCHOR = /<a class="site-nav__brand"[^>]*>([\s\S]*?)<\/a>/g;
const MARK_SVG = /^<svg class="site-nav__mark" viewBox="([^"]*)"[^>]*>([\s\S]*?)<\/svg><span>([^<]+)<\/span>$/;
const PATH_D = /<path d="([^"]*)"\/>/g;

const brandMark = (await import(process.env.BRAND_MARK_FILE ? pathToFileURL(process.env.BRAND_MARK_FILE).href : '../../site/_data/brandMark.js')).default;

function listHtmlFiles(dir) {
  return readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
    const full = join(dir, entry.name);
    if (entry.isDirectory()) return EXCLUDED_DIR_NAMES.has(entry.name) && dir === PUBLIC_DIR ? [] : listHtmlFiles(full);
    return entry.name.endsWith('.html') && !full.includes(EXCLUDED_PATH_PART) ? [full] : [];
  });
}

// ヘッダーのブランドの a を持つページだけを返す（読めなければ throw して落ちる）。
function collectNavPages() {
  return listHtmlFiles(PUBLIC_DIR)
    .map((file) => ({ file: relative(PUBLIC_DIR, file), html: readFileSync(file, 'utf8') }))
    .filter(({ html }) => html.includes('site-nav__brand'));
}

// 1 ページのブランドの a を全て照らし、問題を文で返す（空なら通る）。想定外の形は全て問題にする。
function checkBrandMark(html, expected) {
  const anchors = [...html.matchAll(BRAND_ANCHOR)].map((m) => m[1]);
  if (anchors.length === 0) return ['site-nav__brand の a を読めない'];
  return anchors.flatMap((inner) => {
    const m = MARK_SVG.exec(inner);
    if (!m) return ['svg.site-nav__mark の後に字の span が続く形でない'];
    const problems = [];
    if (m[1] !== expected.viewBox) problems.push(`viewBox が正本と違う: ${m[1]}`);
    const paths = [...m[2].matchAll(PATH_D)].map((p) => p[1]);
    const stripped = m[2].replace(PATH_D, '');
    if (stripped !== '') problems.push('svg の中に path 以外の物がある');
    if (JSON.stringify(paths) !== JSON.stringify(expected.pathData)) problems.push(`path の d が正本と違う（${paths.length} 本・正本は ${expected.pathData.length} 本）`);
    return problems;
  });
}

test('正本の brandMark は viewBox と 1 本以上の path を持つ', () => {
  assert.equal(typeof brandMark.viewBox, 'string');
  assert.ok(brandMark.viewBox.length > 0);
  assert.ok(Array.isArray(brandMark.pathData) && brandMark.pathData.length > 0);
});

test('site-nav__brand のあるページが 1 つ以上ある（空の public で緑にしない）', () => {
  assert.ok(collectNavPages().length > 0, `${PUBLIC_DIR} に site-nav__brand のあるページが無い`);
});

test('全ての site-nav__brand のページで、マークが正本の viewBox・path・字の span を持つ', () => {
  const failures = collectNavPages().flatMap(({ file, html }) => checkBrandMark(html, brandMark).map((why) => `${file}: ${why}`));
  assert.deepEqual(failures, []);
});
