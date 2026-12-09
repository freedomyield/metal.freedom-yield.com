// chart-tip.js の試験。[data-tip-value] の要素に乗る・選ぶと、値と名前を textContent で出し、要素の上の真ん中に置く。外れたら隠す。
import { test } from "node:test";
import assert from "node:assert/strict";
import { bindChartTip, tipAnchor } from "../../site/assets/js/chart-tip.js";

function makeEl(tag, doc) {
  const listeners = {};
  const props = {};
  return {
    tag, ownerDocument: doc, children: [], dataset: {}, attrs: {}, hidden: false, className: "", textContent: "", parentElement: null,
    style: { setProperty: (name, value) => { props[name] = value; } }, props,
    setAttribute(name, value) { this.attrs[name] = value; },
    append(...nodes) { for (const node of nodes) { node.parentElement = this; this.children.push(node); } },
    replaceChildren(...nodes) { this.children = nodes; },
    addEventListener(name, listener) { (listeners[name] ??= []).push(listener); },
    fire(name, event) { (listeners[name] ?? []).forEach((listener) => listener(event)); },
    getBoundingClientRect: () => ({ left: 0, top: 0, width: 0, height: 0 }),
  };
}

function setUp() {
  const doc = { createElement: (tag) => makeEl(tag, doc) };
  const host = makeEl("div", doc);
  host.getBoundingClientRect = () => ({ left: 100, top: 50, width: 800, height: 400 });
  const svg = makeEl("svg", doc);
  host.append(svg);
  const target = makeEl("g", doc);
  target.dataset = { tipValue: "<b>99.92%</b>", tipLabel: "cycle 2", tipDetail: "2026-06-04 to 2026-07-04", tipNote: "About 100 hours unreachable from outside" };
  target.closest = (selector) => (selector === "[data-tip-value]" ? target : null);
  target.querySelector = () => ({ getBoundingClientRect: () => ({ left: 300, top: 70, width: 92, height: 340 }) });
  svg.contains = (node) => node === target;
  svg.querySelector = (selector) => (selector === "[data-tip-value]" ? target : null);
  const outside = { closest: () => null };
  bindChartTip(svg);
  return { host, svg, target, outside, tip: host.children[1] };
}

test("tipAnchor: 要素の上の真ん中を、親の左上からの px にする", () => {
  assert.deepEqual(tipAnchor({ left: 300, top: 70, width: 92 }, { left: 100, top: 50 }), { x: 246, y: 20 });
});

test("乗ると値・名前・期間を字のまま出し、上の真ん中に置く。外へ出ると隠す", () => {
  const { svg, target, outside, tip } = setUp();
  assert.equal(tip.hidden, true);
  assert.equal(tip.attrs["aria-hidden"], "true");
  svg.fire("pointerover", { target });
  assert.equal(tip.hidden, false);
  assert.deepEqual(tip.children.map((line) => [line.className, line.textContent]), [
    ["chart-tip__value", "<b>99.92%</b>"], ["chart-tip__label", "cycle 2"], ["chart-tip__label", "2026-06-04 to 2026-07-04"], ["chart-tip__label", "About 100 hours unreachable from outside"],
  ]);
  assert.deepEqual([tip.props["--tip-x"], tip.props["--tip-y"]], ["246.0px", "20.0px"]);
  svg.fire("pointerout", { target, relatedTarget: outside });
  assert.equal(tip.hidden, true);
});

test("キーボードで選んでも出る。同じ svg に 2 度つないでも吹き出しは 1 つ", () => {
  const { host, svg, target, tip } = setUp();
  svg.fire("focusin", { target });
  assert.equal(tip.hidden, false);
  svg.fire("focusout", { target, relatedTarget: null });
  assert.equal(tip.hidden, true);
  bindChartTip(svg);
  assert.equal(host.children.filter((child) => child.className === "chart-tip").length, 1);
});

test("吹き出しの要素が無い絵には、吹き出しを付けない", () => {
  const doc = { createElement: () => { throw new Error("must not create"); } };
  const host = { append: () => { throw new Error("must not append"); } };
  const svg = { parentElement: host, dataset: {}, ownerDocument: doc, querySelector: () => null, addEventListener: () => { throw new Error("must not listen"); } };
  bindChartTip(svg);
  assert.equal(svg.dataset.tipBound, undefined);
});
