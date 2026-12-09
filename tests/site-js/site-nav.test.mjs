// site-nav.js の試験（lane W13N）。head で同期に読む普通の script なので、vm に偽の document・window を渡して流す。
// P1: 開く → aria-expanded="true"／Esc → 閉じて焦点が「メニュー」へ戻る／JS が付く前は全項目が見える形。
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";

const CSS_PATH = new URL("../../site/assets/css/site-nav.css", import.meta.url);
const JS_PATH = new URL("../../site/assets/js/site-nav.js", import.meta.url);
const NAV_SELECTOR = "[data-site-nav]";
const NAV_JS_ATTRIBUTE = "data-nav-js";
const NAV_OPEN_ATTRIBUTE = "data-open";

class FakeElement extends EventTarget {
  constructor(name) {
    super();
    this.name = name;
    this.attributes = new Map();
    this.children = [];
    this.focusCount = 0;
  }
  setAttribute(key, value) { this.attributes.set(key, String(value)); }
  getAttribute(key) { return this.attributes.has(key) ? this.attributes.get(key) : null; }
  hasAttribute(key) { return this.attributes.has(key); }
  toggleAttribute(key, force) {
    if (force) this.attributes.set(key, ""); else this.attributes.delete(key);
    return Boolean(force);
  }
  contains(other) { return other === this || this.children.some((child) => child.contains(other)); }
  querySelector(selector) { return selector === ".site-nav__toggle" ? this.toggle ?? null : null; }
  focus() { this.focusCount += 1; }
  press(key) { const event = new Event("keydown"); event.key = key; this.dispatchEvent(event); }
  click(target = this) { const event = new Event("click"); Object.defineProperty(event, "target", { value: target }); this.dispatchEvent(event); }
}

function makeFixture() {
  const nav = new FakeElement("nav");
  const toggle = new FakeElement("toggle");
  const link = new FakeElement("link");
  toggle.setAttribute("aria-expanded", "false");
  nav.toggle = toggle;
  nav.children = [toggle, link];
  const outside = new FakeElement("outside");
  const documentElement = new FakeElement("html");
  const doc = new FakeElement("document");
  doc.documentElement = documentElement;
  doc.readyState = "complete";
  doc.querySelectorAll = (selector) => (selector === NAV_SELECTOR ? [nav] : []);
  const wideQuery = new FakeElement("mediaQuery");
  wideQuery.matches = false;
  const asked = [];
  const win = { matchMedia: (query) => { asked.push(query); return wideQuery; } };
  const run = () => runInNewContext(readFileSync(JS_PATH, "utf8"), { document: doc, window: win });
  return { nav, toggle, link, outside, doc, documentElement, wideQuery, win, asked, run };
}

const WIDE_QUERY = "(width >= 64rem)";
const isOpen = ({ nav, toggle }) => toggle.getAttribute("aria-expanded") === "true" && nav.hasAttribute(NAV_OPEN_ATTRIBUTE);
const isClosed = ({ nav, toggle }) => toggle.getAttribute("aria-expanded") === "false" && !nav.hasAttribute(NAV_OPEN_ATTRIBUTE);

test("P1: 「メニュー」を押すと aria-expanded が true になり、もう一度で false に戻る", () => {
  const f = makeFixture();
  f.run();
  assert.ok(isClosed(f));
  f.toggle.click();
  assert.ok(isOpen(f));
  f.toggle.click();
  assert.ok(isClosed(f));
});

test("P1: 開いている時の Esc は閉じ、焦点を「メニュー」へ戻す", () => {
  const f = makeFixture();
  f.run();
  f.toggle.click();
  f.doc.press("Escape");
  assert.ok(isClosed(f));
  assert.equal(f.toggle.focusCount, 1);
});

test("P1: 閉じている時の Esc と Esc 以外のキーは何もしない", () => {
  const f = makeFixture();
  f.run();
  f.doc.press("Escape");
  assert.equal(f.toggle.focusCount, 0);
  f.toggle.click();
  f.doc.press("Enter");
  assert.ok(isOpen(f));
  assert.equal(f.toggle.focusCount, 0);
});

test("外を押すと閉じ、中（項目）を押しても閉じない", () => {
  const f = makeFixture();
  f.run();
  f.toggle.click();
  f.doc.click(f.link);
  assert.ok(isOpen(f));
  f.doc.click(f.outside);
  assert.ok(isClosed(f));
});

test("焦点が帯の外へ出ると閉じ、帯の中の移動では閉じない", () => {
  const f = makeFixture();
  f.run();
  f.toggle.click();
  const inside = new Event("focusout"); inside.relatedTarget = f.link;
  f.nav.dispatchEvent(inside);
  assert.ok(isOpen(f));
  const outsideEvent = new Event("focusout"); outsideEvent.relatedTarget = f.outside;
  f.nav.dispatchEvent(outsideEvent);
  assert.ok(isClosed(f));
});

test("広い画面（64rem 以上）に戻ると閉じる。狭いままの変化では閉じない", () => {
  const f = makeFixture();
  f.run();
  assert.deepEqual(f.asked, [WIDE_QUERY]);
  f.toggle.click();
  f.wideQuery.matches = false;
  f.wideQuery.dispatchEvent(Object.assign(new Event("change"), { matches: false }));
  assert.ok(isOpen(f));
  f.wideQuery.dispatchEvent(Object.assign(new Event("change"), { matches: true }));
  assert.ok(isClosed(f));
});

test("P1: JS が付く前は印（data-nav-js）が無く、script が動くと同期に付く（本文を読む前でも）。「メニュー」の無い帯でも例外にならない", () => {
  const f = makeFixture();
  f.doc.readyState = "loading";
  assert.equal(f.documentElement.hasAttribute(NAV_JS_ATTRIBUTE), false);
  f.run();
  assert.equal(f.documentElement.hasAttribute(NAV_JS_ATTRIBUTE), true);
  const bare = new FakeElement("nav");
  const g = makeFixture();
  g.doc.querySelectorAll = () => [bare];
  assert.doesNotThrow(() => g.run());
});

test("P1: 本文が読み終わる前（head で動く時）は DOMContentLoaded を待って束ねる", () => {
  const f = makeFixture();
  f.doc.readyState = "loading";
  f.run();
  f.toggle.click();
  assert.ok(isClosed(f));
  f.doc.dispatchEvent(new Event("DOMContentLoaded"));
  f.toggle.click();
  assert.ok(isOpen(f));
});

test("site-nav.js は普通の script（import・export が無い。module にしない）", () => {
  const source = readFileSync(JS_PATH, "utf8");
  assert.doesNotMatch(source, /^\s*(import|export)\b/m);
});

test("CSS の @media の幅は、JS が問い合わせる幅と同じ値の 1 つだけ", () => {
  const f = makeFixture();
  f.run();
  const css = readFileSync(CSS_PATH, "utf8").replace(/\/\*[\s\S]*?\*\//g, "");
  const widthQueries = [...css.matchAll(/@media([^{]*\bwidth[^{]*)\{/g)].map((m) => m[1].trim());
  assert.ok(widthQueries.length > 0);
  // JS は広い側（width >= X）、CSS は狭い側（width < X）。同じ X の補集合であること
  assert.match(f.asked[0], /^\(width >= [0-9.]+rem\)$/);
  for (const query of widthQueries) assert.equal(query, f.asked[0].replace(">=", "<"), query);
});

test("5.1a: 印刷では帯を出さず、動きを減らす設定では透明度だけの動き", () => {
  const css = readFileSync(CSS_PATH, "utf8").replace(/\/\*[\s\S]*?\*\//g, "");
  assert.match(css, /@media print\s*\{[^@]*\.site-head\s*\{\s*display:\s*none/);
  // 既定は透明度だけ（site-nav-fade）。動いてよい時にだけ 8px の落ちる動き（site-nav-drop）
  assert.match(css, /animation:\s*site-nav-fade/);
  const dropUse = [...css.matchAll(/([^{}]*)\{[^{}]*animation(?:-name)?:\s*site-nav-drop/g)];
  assert.equal(dropUse.length, 1);
  assert.match(css, /@media \(prefers-reduced-motion: no-preference\)[^{]*\{[\s\S]*site-nav-drop/);
  assert.match(css, /translateY\(-8px\)/);
});

// JS が無い時に全項目が見える形: 項目の一覧（.site-nav__menu・.site-nav__links・.site-nav__link）を隠す宣言は、
// 必ず [data-nav-js] の下にだけ在る（JS が印を付けない限り、どの幅でも隠れない）。
test("P1: 項目を隠す CSS の宣言は全て [data-nav-js] の下だけにある", () => {
  // 印刷（@media print）は画面の話ではないので除く
  const css = readFileSync(CSS_PATH, "utf8").replace(/\/\*[\s\S]*?\*\//g, "").replace(/@media print\s*\{(?:[^{}]*\{[^{}]*\})*[^{}]*\}/g, "");
  const rules = [...css.matchAll(/([^{}]+)\{([^{}]*)\}/g)];
  const hiding = rules.filter(([, , body]) => /(display\s*:\s*none|visibility\s*:\s*hidden|content-visibility\s*:\s*hidden)/.test(body));
  const hidesItems = hiding.filter(([, selector]) => /site-nav__(menu|links|link)\b/.test(selector));
  assert.ok(hidesItems.length > 0, "畳む規則が 1 つも無い");
  for (const [, selector] of hidesItems) {
    for (const part of selector.split(",")) {
      if (/site-nav__(menu|links|link)\b/.test(part)) assert.match(part, /\[data-nav-js\]/, `JS 無しで隠れる: ${part.trim()}`);
    }
  }
});
