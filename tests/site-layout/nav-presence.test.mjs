// 組み上がった全ての HTML が、ナビ（nav 要素と brand の a）を 1 つずつ持つかを数で照らす試験（lane E3）。
// ナビのマークの試験は brand のあるページだけを見るので、ナビごと抜けたページは数に入らず黙って飛ばされる。
// 「HTML の数 − 除く物の数 = ナビを持つページの数」を照らし、合わなければ欠けたページの道を全て出して落ちる。
// 壊しの試し用: NAV_PRESENCE_PUBLIC_DIR（絶対パス）で public の写しに向けられる。
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync, statSync, existsSync } from 'node:fs';
import { join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';

const PUBLIC_DIR = process.env.NAV_PRESENCE_PUBLIC_DIR ?? fileURLToPath(new URL('../../public/', import.meta.url));
// 除く物の表（public からの道 → 理由）。ここだけが正本
const EXCLUDED_PAGES = {
  'status/index.html': '運用者だけの状態のページ。ナビを持たない',
};
const NAV_ELEMENT = /<nav\b[^>]*class="site-nav__menu"[^>]*>/g;
const NAV_BRAND = /<a\b[^>]*class="site-nav__brand"[^>]*>/g;

const listHtmlFiles = (dir) => readdirSync(dir).flatMap((name) => {
  const path = join(dir, name);
  if (statSync(path).isDirectory()) return listHtmlFiles(path);
  return name.endsWith('.html') ? [relative(PUBLIC_DIR, path)] : [];
});
const countOf = (html, pattern) => (html.match(pattern) ?? []).length;
const hasOneNav = (html) => countOf(html, NAV_ELEMENT) === 1 && countOf(html, NAV_BRAND) === 1;

const findPagesWithoutNav = (pages) => pages.filter((page) => !hasOneNav(readFileSync(join(PUBLIC_DIR, page), 'utf8')));

test('E3: 読む dir に HTML が 1 本以上ある', () => {
  assert.ok(existsSync(PUBLIC_DIR), `${PUBLIC_DIR} が無い`);
  assert.ok(listHtmlFiles(PUBLIC_DIR).length > 0, 'HTML が 0 本');
});

test('E3: 除く物の表の道は全て実在する（古い行を残さない）', () => {
  const missing = Object.keys(EXCLUDED_PAGES).filter((page) => !existsSync(join(PUBLIC_DIR, page)));
  assert.deepEqual(missing, [], `表にあるが無いページ: ${missing.join(', ')}`);
});

test('E3: 除く物の他の全ての HTML がナビを 1 つずつ持つ（数と道）', () => {
  const all = listHtmlFiles(PUBLIC_DIR);
  const targets = all.filter((page) => !(page in EXCLUDED_PAGES));
  const withoutNav = findPagesWithoutNav(targets);
  const withNavCount = targets.length - withoutNav.length;
  assert.deepEqual(withoutNav, [], `ナビが無い・数が 1 でないページ: ${withoutNav.join(', ')}`);
  assert.equal(withNavCount, all.length - Object.keys(EXCLUDED_PAGES).length, 'HTML の数 − 除く物の数 ≠ ナビを持つページの数');
});
