// svg-element.js（ホームの絵の共通の SVG の道具）の単体の試験。偽の svg だけで動く（ブラウザ・ネットワークなし）。
// P1: createSvgElement・clearSvg・labelSvgImage・isCountInRange と、定数 SVG_NS・MISSING_TEXT の形を守る。
import { test } from "node:test";
import assert from "node:assert/strict";
import {
  SVG_NS, MISSING_TEXT, createSvgElement, clearSvg, labelSvgImage, isCountInRange,
} from "../../site/assets/js/svg-element.js";

function makeElement(tagName, namespace) {
  return {
    tagName, namespace, attrs: {}, children: [], textContent: "",
    setAttribute(name, value) { this.attrs[name] = String(value); },
    getAttribute(name) { return name in this.attrs ? this.attrs[name] : null; },
    removeAttribute(name) { delete this.attrs[name]; },
    replaceChildren(...nodes) { this.children = nodes; },
  };
}
function fakeSvg(attrs = {}) {
  const svg = makeElement("svg", SVG_NS);
  svg.ownerDocument = { createElementNS: (namespace, tag) => makeElement(tag, namespace) };
  for (const [name, value] of Object.entries(attrs)) svg.setAttribute(name, value);
  return svg;
}
const IMAGE = { viewBox: "0 0 10 20", label: "題の文", description: "説明の文 12" };

test("(P1) 定数: SVG_NS は SVG の名前空間・MISSING_TEXT は「—」", () => {
  assert.equal(SVG_NS, "http://www.w3.org/2000/svg");
  assert.equal(MISSING_TEXT, "—");
});

test("(P1) createSvgElement: SVG の名前空間で作り、属性を文字にして付け、text が無ければ textContent を触らない", () => {
  const svg = fakeSvg();
  const line = createSvgElement(svg, "line", { class: "a", x1: 3, pathLength: 1 });
  assert.equal(line.tagName, "line");
  assert.equal(line.namespace, SVG_NS);
  assert.deepEqual(line.attrs, { class: "a", x1: "3", pathLength: "1" });
  assert.equal(line.textContent, "");
  assert.equal(createSvgElement(svg, "g").tagName, "g");
});

test("(P1) createSvgElement: text は空の文字・0 でも入る。undefined と null は入れない", () => {
  const svg = fakeSvg();
  assert.equal(createSvgElement(svg, "text", {}, "c1").textContent, "c1");
  assert.equal(createSvgElement(svg, "text", {}, "").textContent, "");
  assert.equal(createSvgElement(svg, "text", {}, undefined).textContent, "");
  assert.equal(createSvgElement(svg, "text", {}, null).textContent, "");
});

test("(P1) clearSvg: 子と図の属性を全て消し、読み上げから外す", () => {
  const svg = fakeSvg({ viewBox: "0 0 1 1", role: "img", "aria-labelledby": "x", "aria-describedby": "y", id: "keep" });
  svg.replaceChildren({}, {});
  clearSvg(svg);
  assert.equal(svg.children.length, 0);
  assert.deepEqual(svg.attrs, { id: "keep", "aria-hidden": "true" });
});

test("(P1) labelSvgImage: title と desc を返し、role・viewBox・aria-labelledby を付け、aria-hidden を外す", () => {
  const svg = fakeSvg({ "aria-hidden": "true" });
  const [title, desc] = labelSvgImage(svg, { idBase: "part-x", ...IMAGE });
  assert.equal(title.tagName, "title");
  assert.equal(desc.tagName, "desc");
  assert.equal(title.textContent, IMAGE.label);
  assert.equal(desc.textContent, IMAGE.description);
  assert.deepEqual([title.attrs.id, desc.attrs.id], ["part-x-title", "part-x-desc"]);
  assert.equal(svg.attrs.role, "img");
  assert.equal(svg.attrs.viewBox, IMAGE.viewBox);
  assert.equal(svg.attrs["aria-labelledby"], "part-x-title part-x-desc");
  assert.equal(svg.attrs["aria-describedby"], undefined);
  assert.equal(svg.attrs["aria-hidden"], undefined);
});

test("(P1) labelSvgImage: describeSeparately なら題は labelledby・説明は describedby", () => {
  const svg = fakeSvg();
  const [title, desc] = labelSvgImage(svg, { idBase: "p", describeSeparately: true, ...IMAGE });
  assert.equal(svg.attrs["aria-labelledby"], title.attrs.id);
  assert.equal(svg.attrs["aria-describedby"], desc.attrs.id);
});

test("(P1) labelSvgImage: label・description が無い・数でも文字にして入れる", () => {
  const [title, desc] = labelSvgImage(fakeSvg(), { idBase: "p", viewBox: "0 0 1 1", label: undefined, description: 5 });
  assert.equal(title.textContent, "");
  assert.equal(desc.textContent, "5");
});

test("(P1) isCountInRange: 1 以上・上限以下の整数だけ true", () => {
  for (const ok of [1, 2, 10]) assert.equal(isCountInRange(ok, 10), true, String(ok));
  for (const bad of [0, -1, 11, 1.5, NaN, Infinity, "3", null, undefined, {}]) assert.equal(isCountInRange(bad, 10), false, String(bad));
});
