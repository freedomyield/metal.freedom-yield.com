import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { buildCardText, mountPrismCards } from "../../site/assets/js/prism-cards.js";

const JA_CHARS = /[　-ヿ一-鿿＀-￯]/;
const SOURCE_PATH = process.env.PRISM_CARDS_PATH ?? "site/assets/js/prism-cards.js";

class FakeEl {
  constructor(tag) { this.tag = tag; this.attrs = {}; this.children = []; this.listeners = {}; this.textContent = ""; this.className = ""; }
  setAttribute(k, v) { this.attrs[k] = String(v); }
  getAttribute(k) { return Object.hasOwn(this.attrs, k) ? this.attrs[k] : null; }
  appendChild(c) { this.children.push(c); return c; }
  append(...cs) { cs.forEach((c) => this.children.push(c)); }
  replaceChildren(...cs) { this.children = [...cs]; }
  addEventListener(n, f) { (this.listeners[n] ??= []).push(f); }
  removeEventListener(n, f) { this.listeners[n] = (this.listeners[n] ?? []).filter((g) => g !== f); }
  focus() { this.focused = true; }
  fire(n, ev = {}) { (this.listeners[n] ?? []).forEach((f) => f({ preventDefault() {}, ...ev })); }
  walk() { return [this, ...this.children.flatMap((c) => (c.walk ? c.walk() : []))]; }
}
const fakeDoc = { createElement: (tag) => new FakeEl(tag) };
function makeRoot() { const r = new FakeEl("div"); r.ownerDocument = fakeDoc; return r; }
const buttons = (root) => root.walk().filter((e) => e.tag === "button" && !e.className.includes("source-value"));
const key = (el, k) => el.fire("keydown", { key: k });

const HEX = "a".repeat(64);
const facets = [
  { cycleNumber: 1, isCurrent: false, uptimePct: 99.5, light: 0.9, startUnix: 1780000000, endUnix: 1781400000, isAnchored: false, txHead: null },
  { cycleNumber: 2, isCurrent: false, uptimePct: 87.31, light: 0.3, startUnix: 1781400000, endUnix: 1784000000, isAnchored: true, txHead: HEX.slice(0, 12) },
  { cycleNumber: 3, isCurrent: false, uptimePct: null, light: 0.15, startUnix: 1784000000, endUnix: 1786000000, isAnchored: true, txHead: HEX.slice(0, 12) },
  { cycleNumber: 4, isCurrent: true, uptimePct: 99.99, light: 1, startUnix: 1786000000, endUnix: null, isAnchored: true, txHead: HEX.slice(0, 12) },
];

test("A: buildCardText ended and anchored", () => {
  const c = buildCardText(facets[1], "en");
  assert.equal(c.title, "Cycle 2");
  assert.equal(c.uptimeLabel, "Final uptime");
  assert.equal(c.uptimeText, "87.31%");
  assert.equal(c.anchorLabel, "Start anchor");
  assert.equal(c.anchorText, HEX.slice(0, 12));
  assert.match(c.periodText, /^\d{4}-\d{2}-\d{2} .+ \d{4}-\d{2}-\d{2}$/);
});
test("A: ended and not anchored", () => {
  assert.equal(buildCardText(facets[0], "en").anchorText, "Before anchoring began");
});
test("A: current cycle", () => {
  const c = buildCardText(facets[3], "en");
  assert.equal(c.uptimeLabel, "Uptime so far");
  assert.match(c.title, /In progress/);
  assert.match(c.periodText, /—$/);
});
test("A: null uptime is a dash", () => {
  assert.equal(buildCardText(facets[2], "en").uptimeText, "—");
});
test("A: English text has no Japanese characters; Japanese is used for ja", () => {
  for (const f of facets) for (const v of Object.values(buildCardText(f, "en"))) assert.ok(!JA_CHARS.test(v), v);
  assert.match(buildCardText(facets[0], "ja").anchorText, JA_CHARS);
});

test("B: roving tabindex, Home/End, arrows, aria-pressed", () => {
  const root = makeRoot();
  mountPrismCards(root, facets, "en", { onPick() {} });
  const bs = buttons(root);
  assert.equal(bs.length, 4);
  const zero = () => bs.filter((b) => b.getAttribute("tabindex") === "0");
  assert.deepEqual(zero(), [bs[3]]);
  key(bs[3], "ArrowLeft");
  assert.deepEqual(zero(), [bs[2]]);
  assert.ok(bs[2].focused);
  key(bs[2], "Home");
  assert.deepEqual(zero(), [bs[0]]);
  key(bs[0], "End");
  assert.deepEqual(zero(), [bs[3]]);
  key(bs[3], "ArrowRight");
  assert.deepEqual(zero(), [bs[0]]);
  assert.equal(bs.filter((b) => b.getAttribute("tabindex") === "-1").length, 3);
  assert.equal(bs.filter((b) => b.getAttribute("aria-pressed") === "true").length, 1);
});
test("B: click selects, calls onPick, only that button pressed; select(n) does not call onPick", () => {
  const picks = [];
  const root = makeRoot();
  const api = mountPrismCards(root, facets, "en", { onPick: (n) => picks.push(n) });
  const bs = buttons(root);
  bs[1].fire("click");
  assert.deepEqual(picks, [2]);
  assert.deepEqual(bs.filter((b) => b.getAttribute("aria-pressed") === "true"), [bs[1]]);
  api.select(1);
  assert.deepEqual(picks, [2]);
  assert.deepEqual(bs.filter((b) => b.getAttribute("aria-pressed") === "true"), [bs[0]]);
  api.select(999);
  assert.deepEqual(bs.filter((b) => b.getAttribute("aria-pressed") === "true"), [bs[0]]);
});
test("B: card body is aria-live polite", () => {
  const root = makeRoot();
  mountPrismCards(root, facets, "en", { onPick() {} });
  assert.equal(root.walk().filter((e) => e.getAttribute("aria-live") === "polite").length, 1);
});

test("C: pointer uses array position, not cycle_n", () => {
  const root = makeRoot();
  const api = mountPrismCards(root, facets, "en", { onPick() {} });
  const sv = () => root.walk().find((e) => e.className.includes("source-value"));
  api.select(2);
  assert.equal(sv().getAttribute("data-source-file"), "uptime-cycles.json");
  assert.equal(sv().getAttribute("data-source-pointer"), "/cycles/1/final_uptime_pct");
  assert.equal(sv().getAttribute("data-format"), "percent");
  api.select(1);
  assert.equal(sv().getAttribute("data-source-pointer"), "/cycles/0/final_uptime_pct");
  api.select(4);
  assert.equal(sv().getAttribute("data-source-file"), "validator.json");
  assert.equal(sv().getAttribute("data-source-pointer"), "/uptime/network");
});

test("D: no innerHTML in the component", () => {
  assert.ok(!readFileSync(SOURCE_PATH, "utf8").includes("innerHTML"));
});

test("destroy removes listeners and content", () => {
  const root = makeRoot();
  const api = mountPrismCards(root, facets, "en", { onPick() {} });
  const bs = buttons(root);
  api.destroy();
  assert.equal(root.children.length, 0);
  assert.equal(Object.values(bs[0].listeners).flat().length, 0);
});
