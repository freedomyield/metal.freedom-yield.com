// ホームの絵（記録の根の木・刻印の鎖・預けられた量の層）の試験。偽の svg だけで動く（ブラウザ・取得なし）。
// 守る性質: P1 描いた数が model どおり／P2 欠けの扱い（安全な側）／P3 2 回呼んで子が残らない／P4 図の役と文／
//          P6 描く動きの印は動きを減らさない時だけ（CSS）。P5（色・innerHTML・64 字の 16 進が 0）は test-site-js-art-anchor.sh の grep。
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import { renderAnchorTree } from "../../site/assets/js/art-anchor-tree.js";
import { renderAnchorChain } from "../../site/assets/js/art-anchor-chain.js";
import { renderStakeLayers } from "../../site/assets/js/art-stake-layers.js";

const HERE = dirname(fileURLToPath(import.meta.url));
const CSS_PATH = join(HERE, "..", "..", "site", "assets", "css", "home-art-anchor.css");

function makeElement(tagName) {
  return {
    tagName, attrs: {}, children: [], textContent: "",
    setAttribute(name, value) { this.attrs[name] = String(value); },
    getAttribute(name) { return name in this.attrs ? this.attrs[name] : null; },
    removeAttribute(name) { delete this.attrs[name]; },
    append(...nodes) { this.children.push(...nodes); },
    replaceChildren(...nodes) { this.children = nodes; },
  };
}
function fakeSvg(attrs = {}) {
  const svg = makeElement("svg");
  svg.ownerDocument = { createElementNS: (_ns, tag) => makeElement(tag) };
  for (const [name, value] of Object.entries(attrs)) svg.setAttribute(name, value);
  return svg;
}
function descendants(node) {
  return node.children.flatMap((child) => [child, ...descendants(child)]);
}
const hasClass = (node, className) => (node.attrs.class ?? "").split(/\s+/).includes(className);
const withClass = (svg, className) => descendants(svg).filter((node) => hasClass(node, className));
const textsOf = (svg, className) => withClass(svg, className).map((node) => node.textContent);

const IMAGE = { label: "図の名前", description: "図の説明。数 5 を含む。" };
const treeModel = (overrides = {}) => ({ rootHashHead: "a1b2c3d4", ...IMAGE, ...overrides });
const anchor = (cycleNumber, prevTxHead) => ({ cycleNumber, txHead: `tx00000${cycleNumber}`, prevTxHead, dateText: `12/0${cycleNumber}` });
const FIVE = [anchor(3, null), anchor(4, "tx000003"), anchor(5, "tx000004"), anchor(6, "tx000005"), anchor(7, "tx000006")];
const chainModel = (anchors = FIVE) => ({ anchors, ...IMAGE });
const stakeModel = (overrides = {}) => ({ selfStake: 100, delegatedStake: 300, maxStake: 500, ...IMAGE, ...overrides });
const rectWidths = (svg, className) => withClass(svg, className).map((node) => Number(node.attrs.width));

// ---- P1 描いた数が model どおり ----
test("(P1) 木: 線は 14 本（8→4→2→1）・葉 8・節 6・根の箱 1・根の線 1・箱の字は先頭 8 字", () => {
  const svg = fakeSvg();
  renderAnchorTree(svg, treeModel());
  assert.equal(withClass(svg, "art-anchor-tree__edge").length, 14);
  assert.equal(withClass(svg, "art-anchor-tree__leaf").length, 8);
  assert.equal(withClass(svg, "art-anchor-tree__node").length, 6);
  assert.equal(withClass(svg, "art-anchor-tree__block").length, 1);
  assert.equal(withClass(svg, "art-anchor-tree__stem").length, 1);
  assert.deepEqual(textsOf(svg, "art-anchor-tree__hash"), ["a1b2c3d4…"]);
  for (const edge of withClass(svg, "art-line")) assert.equal(edge.attrs.pathLength, "1");
});

test("(P1) 鎖: 箱の数 = anchors の数・前への線の数 = prevTxHead が null でない数・箱の字は model どおり", () => {
  const svg = fakeSvg();
  renderAnchorChain(svg, chainModel());
  assert.equal(withClass(svg, "art-anchor-chain__box").length, 5);
  assert.equal(withClass(svg, "art-anchor-chain__link").length, 4);
  assert.deepEqual(textsOf(svg, "art-anchor-chain__tx"), FIVE.map((a) => a.txHead));
  assert.deepEqual(textsOf(svg, "art-anchor-chain__cycle"), ["cycle 3", "cycle 4", "cycle 5", "cycle 6", "cycle 7"]);
  assert.deepEqual(textsOf(svg, "art-anchor-chain__date"), FIVE.map((a) => a.dateText));
  for (const link of withClass(svg, "art-anchor-chain__link")) assert.ok(hasClass(link, "art-line") && link.attrs.pathLength === "1");
});

test("(P1) 鎖: 窓の先頭の箱に前の刻印があれば、その箱の前にも線が出る（線の数 = 5）", () => {
  const svg = fakeSvg();
  renderAnchorChain(svg, chainModel([anchor(3, "tx000002"), ...FIVE.slice(1)]));
  assert.equal(withClass(svg, "art-anchor-chain__box").length, 5);
  assert.equal(withClass(svg, "art-anchor-chain__link").length, 5);
});

test("(P1) 鎖: data-layout=column は縦の viewBox（幅 < 高さ）・row（と既定）は横（幅 > 高さ）", () => {
  const dims = (svg) => svg.attrs.viewBox.split(" ").slice(2).map(Number);
  const column = fakeSvg({ "data-layout": "column" });
  renderAnchorChain(column, chainModel());
  const row = fakeSvg({ "data-layout": "row" });
  renderAnchorChain(row, chainModel());
  const unset = fakeSvg();
  renderAnchorChain(unset, chainModel());
  const [columnW, columnH] = dims(column);
  const [rowW, rowH] = dims(row);
  assert.ok(columnH > columnW, `column ${columnW}x${columnH}`);
  assert.ok(rowW > rowH, `row ${rowW}x${rowH}`);
  assert.equal(unset.attrs.viewBox, row.attrs.viewBox);
  const boxes = withClass(column, "art-anchor-chain__box");
  assert.equal(new Set(boxes.map((b) => b.attrs.x)).size, 1, "縦は x が同じ");
  assert.equal(new Set(boxes.map((b) => b.attrs.y)).size, 5, "縦は y が全て違う");
});

test("(P1) 層: 幅は上限に対する割合（自分 100・預けられた 300・上限 500 → 全体 720 の 20%・60%）・枠 1・art-grow 1", () => {
  const svg = fakeSvg();
  renderStakeLayers(svg, stakeModel());
  assert.equal(withClass(svg, "art-stake-layers__cap").length, 1);
  assert.equal(withClass(svg, "art-grow").length, 1);
  assert.deepEqual(rectWidths(svg, "art-stake-layers__self"), [144]);
  // 預けられた層は自分の層とのすき間 2 を引く
  assert.deepEqual(rectWidths(svg, "art-stake-layers__delegated"), [432 - 2]);
  const [cap] = withClass(svg, "art-stake-layers__cap");
  assert.equal(cap.attrs.width, "720");
});

// ---- P2 欠けの扱い（全行） ----
test("(P2) 木: rootHashHead が 8 字の 16 進でない → 線は 14 本描き、箱の字は「—」", () => {
  for (const bad of [undefined, null, "", "abc", "a1b2c3d", "a1b2c3d45", "zzzzzzzz", "a1b2c3d4 ", 12345678, {}]) {
    const svg = fakeSvg();
    renderAnchorTree(svg, treeModel({ rootHashHead: bad }));
    assert.equal(withClass(svg, "art-anchor-tree__edge").length, 14, String(bad));
    assert.deepEqual(textsOf(svg, "art-anchor-tree__hash"), ["—"], String(bad));
  }
  const svg = fakeSvg();
  renderAnchorTree(svg, undefined);
  assert.equal(withClass(svg, "art-anchor-tree__edge").length, 14);
});

test("(P2) 鎖: anchors が空・配列でない → 何も描かない（子 0・読み上げから外れる）", () => {
  for (const bad of [[], undefined, null, "x", {}, 5]) {
    const svg = fakeSvg();
    renderAnchorChain(svg, { anchors: bad, ...IMAGE });
    assert.equal(svg.children.length, 0, String(bad));
    assert.equal(svg.attrs["aria-hidden"], "true");
    assert.equal(svg.attrs.role, undefined);
  }
  const svg = fakeSvg();
  renderAnchorChain(svg, undefined);
  assert.equal(svg.children.length, 0);
});

test("(P2) 鎖: prevTxHead が null の箱（最初の刻印）には線を描かない・欠けた項目は「—」", () => {
  const svg = fakeSvg();
  renderAnchorChain(svg, chainModel([anchor(3, null), anchor(4, null), { cycleNumber: "x", txHead: 5, prevTxHead: 7, dateText: "" }, null]));
  assert.equal(withClass(svg, "art-anchor-chain__box").length, 4);
  assert.equal(withClass(svg, "art-anchor-chain__link").length, 0);
  assert.deepEqual(textsOf(svg, "art-anchor-chain__tx"), ["tx000003", "tx000004", "—", "—"]);
  assert.deepEqual(textsOf(svg, "art-anchor-chain__date"), ["12/03", "12/04", "—", "—"]);
  assert.deepEqual(textsOf(svg, "art-anchor-chain__cycle").slice(2), ["cycle —", "cycle —"]);
});

test("(P2) 層: どれかが数でない・maxStake が 0 以下（と負の量）→ 何も描かない", () => {
  const bads = [
    { selfStake: "100" }, { selfStake: NaN }, { selfStake: undefined }, { selfStake: null }, { selfStake: Infinity },
    { delegatedStake: "300" }, { delegatedStake: NaN }, { delegatedStake: undefined },
    { maxStake: "500" }, { maxStake: NaN }, { maxStake: undefined }, { maxStake: 0 }, { maxStake: -500 },
    { selfStake: -1 }, { delegatedStake: -1 },
  ];
  for (const bad of bads) {
    const svg = fakeSvg();
    renderStakeLayers(svg, stakeModel(bad));
    assert.equal(svg.children.length, 0, JSON.stringify(bad));
    assert.equal(svg.attrs["aria-hidden"], "true");
  }
  const svg = fakeSvg();
  renderStakeLayers(svg, undefined);
  assert.equal(svg.children.length, 0);
});

test("(P2) 層: 合計が上限を超えても枠の外にはみ出さない（自分だけで超える時も）", () => {
  for (const model of [stakeModel({ delegatedStake: 900 }), stakeModel({ selfStake: 700, delegatedStake: 100 })]) {
    const svg = fakeSvg();
    renderStakeLayers(svg, model);
    const [cap] = withClass(svg, "art-stake-layers__cap");
    const capEnd = Number(cap.attrs.x) + Number(cap.attrs.width);
    const layers = [...withClass(svg, "art-stake-layers__self"), ...withClass(svg, "art-stake-layers__delegated")];
    assert.ok(layers.length >= 1);
    for (const layer of layers) assert.ok(Number(layer.attrs.x) + Number(layer.attrs.width) <= capEnd + 1e-9, JSON.stringify(model));
  }
  // 自分だけで上限を超える時、預けられた層は描かない
  const svg = fakeSvg();
  renderStakeLayers(svg, stakeModel({ selfStake: 700, delegatedStake: 100 }));
  assert.equal(withClass(svg, "art-stake-layers__delegated").length, 0);
});

test("(P2) 層: 量が 0 の層は描かない（0 幅の矩形を作らない）", () => {
  const svg = fakeSvg();
  renderStakeLayers(svg, stakeModel({ delegatedStake: 0 }));
  assert.equal(withClass(svg, "art-stake-layers__delegated").length, 0);
  assert.equal(withClass(svg, "art-stake-layers__self").length, 1);
});

// ---- P3 2 回呼ぶと前の子が残らない ----
const PARTS = [
  ["木", renderAnchorTree, treeModel(), {}],
  ["鎖（横）", renderAnchorChain, chainModel(), { "data-layout": "row" }],
  ["鎖（縦）", renderAnchorChain, chainModel(), { "data-layout": "column" }],
  ["層", renderStakeLayers, stakeModel(), {}],
];
test("(P3) 2 回呼んでも子の数も全子孫の数も同じ・前の子が残らない", () => {
  for (const [name, render, model, attrs] of PARTS) {
    const svg = fakeSvg(attrs);
    render(svg, model);
    const firstChildren = [...svg.children];
    const firstCount = descendants(svg).length;
    render(svg, model);
    assert.equal(svg.children.length, firstChildren.length, name);
    assert.equal(descendants(svg).length, firstCount, name);
    assert.ok(svg.children.every((child) => !firstChildren.includes(child)), `${name}: 前の子が残っている`);
  }
});

test("(P3) 描いたあとに空の model で呼ぶと全部消え、また描くと role が戻る", () => {
  const svg = fakeSvg();
  renderStakeLayers(svg, stakeModel());
  renderStakeLayers(svg, stakeModel({ maxStake: 0 }));
  assert.equal(svg.children.length, 0);
  assert.equal(svg.attrs.role, undefined);
  renderStakeLayers(svg, stakeModel());
  assert.equal(svg.attrs.role, "img");
  assert.equal(svg.attrs["aria-hidden"], undefined);
});

// ---- P4 図の役と文 ----
test("(P4) role=img・title・desc は model の文のまま・aria-labelledby/describedby が指す", () => {
  for (const [name, render, model, attrs] of PARTS) {
    const svg = fakeSvg(attrs);
    render(svg, model);
    assert.equal(svg.attrs.role, "img", name);
    const [title, desc] = svg.children;
    assert.equal(title.tagName, "title", name);
    assert.equal(desc.tagName, "desc", name);
    assert.equal(title.textContent, IMAGE.label, name);
    assert.equal(desc.textContent, IMAGE.description, name);
    assert.equal(svg.attrs["aria-labelledby"], title.attrs.id, name);
    assert.equal(svg.attrs["aria-describedby"], desc.attrs.id, name);
    assert.ok(svg.attrs.viewBox, name);
  }
});

// ---- 部品が守るその他 ----
test("部品は style 属性・is-waiting・is-drawn を付けない（印は外側の入口が付ける）", () => {
  for (const [name, render, model, attrs] of PARTS) {
    const svg = fakeSvg(attrs);
    render(svg, model);
    for (const node of [svg, ...descendants(svg)]) {
      assert.equal("style" in node.attrs, false, name);
      assert.doesNotMatch(node.attrs.class ?? "", /is-waiting|is-drawn/, name);
    }
  }
});

// ---- P6 CSS: 待ちの規則は「動きを減らさない」時の中だけ ----
// 規則（セレクタ + 本体）のうち、@media (prefers-reduced-motion: no-preference) の外にあるものを返す。
function rulesOutsideNoPreference(css) {
  const outside = [];
  const stack = [];
  let ruleStart = 0;
  for (let i = 0; i < css.length; i += 1) {
    if (css[i] === "{") {
      stack.push({ prelude: css.slice(ruleStart, i).trim(), bodyStart: i + 1 });
      ruleStart = i + 1;
    } else if (css[i] === "}") {
      const rule = stack.pop();
      const insideNoPreference = stack.some((open) => /^@media[^{]*prefers-reduced-motion:\s*no-preference/.test(open.prelude));
      if (!rule.prelude.startsWith("@") && !insideNoPreference) outside.push({ selector: rule.prelude, body: css.slice(rule.bodyStart, i) });
      ruleStart = i + 1;
    }
  }
  return outside;
}
test("(P6) CSS: is-waiting・transition・--art-delay の規則は全て prefers-reduced-motion: no-preference の中", () => {
  const css = readFileSync(CSS_PATH, "utf8").replace(/\/\*[\s\S]*?\*\//g, "");
  const outside = rulesOutsideNoPreference(css);
  assert.ok(outside.length > 5, "外の規則を読めている");
  assert.ok(css.includes("is-waiting"));
  for (const rule of outside) {
    assert.doesNotMatch(rule.selector, /is-waiting/, "待ちの規則が外にある");
    assert.doesNotMatch(rule.body, /transition|animation|--art-delay/, `${rule.selector} が外で動く`);
  }
});

test("(P6) CSS: 鎖の線の待ちは nth-child の --art-delay で順番に・インラインの style を書かない", () => {
  const css = readFileSync(CSS_PATH, "utf8");
  const delays = [...css.matchAll(/art-anchor-chain__link:nth-child\(([^)]+)\)\s*\{\s*--art-delay:\s*([^;]+);/g)];
  assert.ok(delays.length >= 7);
  assert.match(css, /transition-delay|var\(--art-delay/);
  assert.doesNotMatch(css, /style\s*=/);
});
