// translateKey・findPageBySlug・pageUrlFor の単体の試験（eleventy.config.mjs の純関数）。
import test from 'node:test';
import assert from 'node:assert/strict';
import { translateKey, findPageBySlug, pageUrlFor } from '../../eleventy.config.mjs';
import pages from '../../site/_data/pages.js';
import nav from '../../site/_data/nav.js';
import i18n from '../../site/_data/i18n.js';

const dicts = { en: { 'a.b': 'English' }, ja: { 'a.b': '日本語' } };

test('translateKey は言語の辞書の値を返す', () => {
  assert.equal(translateKey(dicts, 'en', 'a.b'), 'English');
  assert.equal(translateKey(dicts, 'ja', 'a.b'), '日本語');
});

test('translateKey は無い鍵・無い言語で例外を投げる（build を止める）', () => {
  assert.throws(() => translateKey(dicts, 'en', 'no.such'), /no\.such/);
  assert.throws(() => translateKey(dicts, 'fr', 'a.b'), /fr/);
  assert.throws(() => translateKey(dicts, undefined, 'a.b'));
});

test('translateKey は英語の時に日本語の辞書へ落ちない', () => {
  const onlyJa = { en: {}, ja: { 'x.y': '日本語' } };
  assert.throws(() => translateKey(onlyJa, 'en', 'x.y'));
});

test('findPageBySlug は pages.js の行を返し、無い slug は例外', () => {
  assert.equal(findPageBySlug(pages, 'pledge').theme, 'paper');
  assert.throws(() => findPageBySlug(pages, 'nope'), /nope/);
});

test('pageUrlFor は言語の URL を返す', () => {
  assert.equal(pageUrlFor(pages, 'delegate', 'en'), '/delegate/');
  assert.equal(pageUrlFor(pages, 'delegate', 'ja'), '/ja/delegate/');
  assert.equal(pageUrlFor(pages, '404', 'ja'), '/ja/404.html');
  assert.throws(() => pageUrlFor(pages, 'delegate', 'fr'));
});

test('辞書: 全ての slug の page.<slug>.title・nav.group.<group>・nav.menu が両言語にある', () => {
  for (const lang of ['en', 'ja']) {
    const d = i18n[lang];
    assert.ok(d['nav.menu'], `${lang} nav.menu`);
    for (const p of pages) assert.ok(d[`page.${p.slug}.title`], `${lang} page.${p.slug}.title`);
    for (const g of nav.footer) assert.ok(d[`nav.group.${g.group}`], `${lang} nav.group.${g.group}`);
    for (const slug of nav.global) assert.ok(d[`nav.${slug}`], `${lang} nav.${slug}`);
  }
});

test('辞書: en の値に日本語の字が無い', () => {
  const jp = /[぀-ヿ㐀-䶿一-鿿＀-￯]/u;
  for (const [k, v] of Object.entries(i18n.en)) assert.ok(!jp.test(v), `en ${k}`);
});
