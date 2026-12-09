// hero-slot.js の試験。数字を 1 文字ずつの帯にし、止まる行が元の文字になる。止まったら元の文字に戻す。
// 動きを減らす設定・数字の無い値（「—」）では組まない。
import { test } from "node:test";
import assert from "node:assert/strict";
import { SLOT_TARGET_SELECTOR, slotRows, startSlot } from "../../site/assets/js/hero-slot.js";
import { SLOT_SPIN_ROUNDS } from "../../site/assets/js/constants.js";

class FakeNode {
  constructor(doc) { this.ownerDocument = doc; this.parent = null; }
  remove() { this.parent?.removeChild(this); }
  after(node) { const kids = this.parent.children; this.parent.insertAt(node, kids.indexOf(this) + 1); }
}
class FakeText extends FakeNode {
  constructor(doc, data) { super(doc); this.nodeType = 3; this.data = data; }
  get textContent() { return this.data; }
}
class FakeElement extends FakeNode {
  constructor(doc, tag) {
    super(doc); this.nodeType = 1; this.tag = tag; this.children = []; this.className = ""; this.attrs = {}; this.props = {}; this.listeners = {};
    const names = new Set();
    this.classList = { add: (n) => names.add(n), remove: (n) => names.delete(n), contains: (n) => names.has(n) };
    this.style = { setProperty: (name, value) => { this.props[name] = value; } };
  }
  get firstChild() { return this.children[0] ?? null; }
  get textContent() { return this.children.map((child) => child.textContent).join(""); }
  set textContent(value) { this.children = []; this.append(new FakeText(this.ownerDocument, value)); }
  setAttribute(name, value) { this.attrs[name] = value; }
  insertAt(node, index) { node.parent?.removeChild(node); node.parent = this; this.children.splice(index, 0, node); }
  append(...nodes) { for (const node of nodes) this.insertAt(node, this.children.length); }
  removeChild(node) { this.children.splice(this.children.indexOf(node), 1); node.parent = null; }
  replaceChild(next, old) { const index = this.children.indexOf(old); this.removeChild(old); this.insertAt(next, index); }
  addEventListener(name, listener) { (this.listeners[name] ??= []).push(listener); }
  fire(name) { (this.listeners[name] ?? []).forEach((listener) => listener({})); }
  findAll(className) { return [this, ...this.children.flatMap((child) => (child.findAll ? child.findAll(className) : []))].filter((node) => node.className === className); }
}

function setUp(text, { reduced = false } = {}) {
  const doc = { createElement: (tag) => new FakeElement(doc, tag), createTextNode: (data) => new FakeText(doc, data) };
  const button = new FakeElement(doc, "button");
  button.append(new FakeText(doc, text));
  const unit = new FakeElement(doc, "span"); unit.className = "source-value__unit"; unit.textContent = "%";
  button.append(unit);
  const root = { querySelector: (selector) => (selector === SLOT_TARGET_SELECTOR ? button : null) };
  const win = { matchMedia: () => ({ matches: reduced }) };
  startSlot(root, { win });
  return { button };
}

test("slotRows: 0〜9 を回る回数ぶん並べ、最後の行がその数字", () => {
  const { rows, stopIndex } = slotRows(7);
  assert.equal(rows.length, SLOT_SPIN_ROUNDS * 10 + 8);
  assert.equal(rows[stopIndex], "7");
  assert.equal(stopIndex, rows.length - 1);
  assert.equal(slotRows(0).rows.at(-1), "0");
});

test("数字 1 文字ごとに帯を作り、止まる行が元の文字。読み上げ用の元の文字を残す", () => {
  const { button } = setUp("100.00");
  const strips = button.findAll("slot__strip");
  assert.equal(strips.length, 5);
  const stops = strips.map((strip) => strip.textContent.split("\n")[Number(strip.props["--slot-stop"])]);
  assert.deepEqual(stops, ["1", "0", "0", "0", "0"]);
  assert.deepEqual(strips.map((strip) => strip.props["--slot-order"]), ["0", "1", "2", "3", "4"]);
  assert.equal(button.findAll("slot__mark")[0].textContent, ".");
  assert.equal(button.findAll("slot__label")[0].textContent, "100.00");
  assert.equal(button.findAll("slot")[0].attrs["aria-hidden"], "true");
  assert.ok(button.classList.contains("is-rolling"));
  assert.equal(button.children.at(-1).className, "source-value__unit");
});

test("全ての帯が止まったら、元の文字に戻す（途中では戻さない）", () => {
  const { button } = setUp("100.00");
  const reel = button.findAll("slot")[0];
  for (let i = 0; i < 4; i += 1) reel.fire("animationend");
  assert.equal(button.findAll("slot").length, 1);
  reel.fire("animationend");
  assert.equal(button.findAll("slot").length, 0);
  assert.equal(button.textContent, "100.00%");
  assert.equal(button.firstChild.nodeType, 3);
  assert.ok(button.classList.contains("is-settled") && !button.classList.contains("is-rolling"));
});

test("数字の無い値（—）・動きを減らす設定では組まない", () => {
  assert.equal(setUp("—").button.findAll("slot").length, 0);
  const reduced = setUp("100.00", { reduced: true }).button;
  assert.equal(reduced.findAll("slot").length, 0);
  assert.equal(reduced.textContent, "100.00%");
});
