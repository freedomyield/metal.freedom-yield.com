// ホームの絵（日の目盛り・cycle の棒・届かなかった網・validator の点）の描く部品の試験。
// 偽の SVG（子の木だけを持つ）で、描いた要素の数・欠けの扱い・作り直し・図の役の文を見る。末尾に CSS の動きの決まり（(P6)）の試験。
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { renderDayTicks } from "../../site/assets/js/day-strip.js";
import { renderCycleBars, renderCycleTable } from "../../site/assets/js/cycle-bars.js";
import { renderOutageNet, renderOutageWeek } from "../../site/assets/js/art-outage-net.js";
import { renderValidatorField } from "../../site/assets/js/art-validator-field.js";

function makeElement(tag, ownerDocument) {
  return {
    tag, ownerDocument, attrs: {}, children: [], textContent: "",
    setAttribute(name, value) { this.attrs[name] = String(value); },
    getAttribute(name) { return this.attrs[name] ?? null; },
    removeAttribute(name) { delete this.attrs[name]; },
    append(...nodes) { this.children.push(...nodes); },
    replaceChildren(...nodes) { this.children = nodes; },
  };
}
function makeDocument() {
  const doc = {};
  doc.createElementNS = (_ns, tag) => makeElement(tag, doc);
  doc.createElement = (tag) => makeElement(tag, doc);
  return doc;
}
const fakeSvg = () => makeElement("svg", makeDocument());
const fakeTbody = () => makeElement("tbody", makeDocument());

function walk(node, visit) {
  for (const child of node.children) { visit(child); walk(child, visit); }
}
function byClass(root, className) {
  const found = [];
  walk(root, (n) => { if ((n.attrs.class ?? "").split(/\s+/).includes(className)) found.push(n); });
  return found;
}
function byTag(root, tag) {
  const found = [];
  walk(root, (n) => { if (n.tag === tag) found.push(n); });
  return found;
}
function allNodes(root) {
  const found = [];
  walk(root, (n) => found.push(n));
  return found;
}

const LABEL = "図の題";
const DESCRIPTION = "図の説明。数は 7 と 87.31。";
const withText = (model) => ({ ...model, label: LABEL, description: DESCRIPTION });

// ---------- 日の目盛り ----------
const dayModel = (over = {}) => withText({
  dayCount: 30,
  cycleStarts: [{ dayIndex: 0, cycleNumber: 1 }, { dayIndex: 12, cycleNumber: 2 }],
  outageDayIndexes: [20, 21, 22],
  ...over,
});
const dayTicksOf = (svg) => byClass(svg, "art-day-ticks__tick");

test("(P1) 日の目盛り: 目盛りは dayCount 本・cycle の始まりと届かなかった日の数が model どおり", () => {
  const svg = fakeSvg();
  renderDayTicks(svg, dayModel());
  const ticks = dayTicksOf(svg);
  assert.equal(ticks.length, 30);
  assert.equal(byClass(svg, "art-day-ticks__tick--cycle").length, 2);
  assert.equal(byClass(svg, "art-day-ticks__tick--gap").length, 3);
  assert.deepEqual(byClass(svg, "art-day-ticks__cycle").map((n) => n.textContent), ["c1", "c2"]);
});

test("(P1) 日の目盛り: 目盛りは 1 日ごとに右へ進み、同じ日の cycle の始まりと届かなかった日は cycle の始まりが勝つ", () => {
  const svg = fakeSvg();
  renderDayTicks(svg, dayModel({ outageDayIndexes: [12, 13] }));
  const ticks = dayTicksOf(svg);
  const xs = ticks.map((n) => Number(n.attrs.x1));
  assert.deepEqual(xs, [...xs].sort((a, b) => a - b));
  assert.equal(new Set(xs).size, 30);
  assert.equal(byClass(svg, "art-day-ticks__tick--cycle").length, 2);
  assert.equal(byClass(svg, "art-day-ticks__tick--gap").length, 1);
  assert.ok(ticks[12].attrs.class.includes("art-day-ticks__tick--cycle"));
  assert.ok(!ticks[12].attrs.class.includes("art-day-ticks__tick--gap"));
});

test("(P1) 日の目盛り: 立ち上がる帯（art-grow）が 1 つあり、目盛りは clipPath の中に入る", () => {
  const svg = fakeSvg();
  renderDayTicks(svg, dayModel());
  assert.equal(byClass(svg, "art-grow").length, 1);
  assert.equal(byTag(svg, "clipPath").length, 1);
});

// ---------- cycle の棒 ----------
const CYCLES = [
  { cycleNumber: 1, uptimePct: 100, isCurrent: false, valueText: "100%", dateText: "2026-05-19 to 2026-06-04" },
  { cycleNumber: 2, uptimePct: 99.92, isCurrent: false, valueText: "99.92%" },
  { cycleNumber: 5, uptimePct: 87.31, isCurrent: false, valueText: "87.31%", noteText: "About 100 hours unreachable from outside" },
  { cycleNumber: 7, uptimePct: 95, isCurrent: true, valueText: "95%（途中）" },
];
const barModel = (over = {}) => withText({ cycles: CYCLES, floorPct: 80, ...over });

test("(P1) cycle の棒: 棒は null でない cycle の数・値の字は全ての cycle に 1 つずつ", () => {
  const svg = fakeSvg();
  renderCycleBars(svg, barModel({ cycles: [...CYCLES, { cycleNumber: 8, uptimePct: null, isCurrent: false, valueText: "—" }] }));
  assert.equal(byClass(svg, "art-cycle-bars__bar").length, 4);
  assert.deepEqual(byClass(svg, "art-cycle-bars__value").map((n) => n.textContent), ["100%", "99.92%", "87.31%", "95%（途中）", "—"]);
});

test("(P1) cycle の棒: 縦の軸は floorPct から 100・低い値は黒い棒・今の cycle は点線の枠", () => {
  const svg = fakeSvg();
  renderCycleBars(svg, barModel());
  const [full, near, low, current] = byClass(svg, "art-cycle-bars__bar");
  assert.equal(Number(full.attrs.height), 260); // 100% = 軸の上まで
  assert.ok(Math.abs(Number(low.attrs.height) - (87.31 - 80) / 20 * 260) < 0.01);
  assert.ok(Number(near.attrs.height) > Number(low.attrs.height));
  assert.ok(low.attrs.class.includes("art-cycle-bars__bar--low"));
  assert.ok(!full.attrs.class.includes("art-cycle-bars__bar--low"));
  assert.ok(current.attrs.class.includes("art-cycle-bars__bar--open"));
  assert.ok(!full.attrs.class.includes("art-cycle-bars__bar--open"));
  const floor = byClass(svg, "art-cycle-bars__axis").map((n) => n.textContent);
  assert.deepEqual(floor, ["100%", "80%"]);
  assert.ok(byClass(svg, "art-cycle-bars__bar").every((n) => n.attrs.class.includes("art-grow")));
});

test("(P1) cycle の表: 行は cycle ごとに 1 つ・番号と valueText のまま", () => {
  const tbody = fakeTbody();
  renderCycleTable(tbody, CYCLES);
  assert.equal(tbody.children.length, 4);
  assert.deepEqual(tbody.children.map((tr) => tr.children.map((c) => c.textContent)),
    [["1", "100%"], ["2", "99.92%"], ["5", "87.31%"], ["7", "95%（途中）"]]);
});

// ---------- 届かなかった網 ----------
const netModel = () => withText({});

test("(P1) 網: 点の数は決まった種で毎回同じ・真ん中の黒い点は 1 つ・黒い点の線は 6 本", () => {
  const first = fakeSvg();
  const second = fakeSvg();
  renderOutageNet(first, netModel());
  renderOutageNet(second, netModel());
  const dots = byClass(first, "art-outage-net__dot");
  assert.ok(dots.length >= 30, `dots ${dots.length}`);
  assert.deepEqual(dots.map((n) => [n.attrs.cx, n.attrs.cy]), byClass(second, "art-outage-net__dot").map((n) => [n.attrs.cx, n.attrs.cy]));
  assert.equal(byClass(first, "art-outage-net__ours").length, 1);
  assert.equal(byClass(first, "art-outage-net__link").length, 6);
  assert.ok(byClass(first, "art-outage-net__edge").length > dots.length);
});

test("(P1) 網: 線の端は全て点に当たる・同じ線を 2 度描かない", () => {
  const svg = fakeSvg();
  renderOutageNet(svg, netModel());
  const ends = new Set(byClass(svg, "art-outage-net__dot").map((n) => `${n.attrs.cx},${n.attrs.cy}`));
  const edges = byClass(svg, "art-outage-net__edge");
  const keys = new Set();
  for (const e of edges) {
    const a = `${e.attrs.x1},${e.attrs.y1}`;
    const b = `${e.attrs.x2},${e.attrs.y2}`;
    assert.ok(ends.has(a) && ends.has(b));
    keys.add([a, b].sort().join("|"));
  }
  assert.equal(keys.size, edges.length);
});

test("(P1) 網の 7 日の帯: 目盛りは dayCount + 1 本・黒い区間は割合の位置と幅", () => {
  const svg = fakeSvg();
  renderOutageWeek(svg, { dayCount: 7, outageStartFraction: 0.25, outageEndFraction: 0.75 });
  assert.equal(byClass(svg, "art-outage-week__day").length, 8);
  const [gap] = byClass(svg, "art-outage-week__gap");
  assert.equal(byClass(svg, "art-outage-week__gap").length, 1);
  assert.equal(Number(gap.attrs.x), 20 + 0.25 * 760);
  assert.equal(Number(gap.attrs.width), 0.5 * 760);
});

// ---------- validator の点 ----------
const fieldModel = (validatorCount) => withText({ validatorCount });

test("(P1) validator の点: 点は validatorCount 個・黒は 1 つ・輪は 1 つ（art-pop）", () => {
  const svg = fakeSvg();
  renderValidatorField(svg, fieldModel(185));
  assert.equal(byClass(svg, "art-validator-field__dot").length, 185);
  const ours = byClass(svg, "art-validator-field__dot--ours");
  assert.equal(ours.length, 1);
  const halos = byClass(svg, "art-pop");
  assert.equal(halos.length, 1);
  assert.equal(halos[0].attrs.cx, ours[0].attrs.cx);
  assert.equal(halos[0].attrs.cy, ours[0].attrs.cy);
});

test("(P1) validator の点: 1 個だけでも描ける・点は viewBox の中に収まる", () => {
  const one = fakeSvg();
  renderValidatorField(one, fieldModel(1));
  assert.equal(byClass(one, "art-validator-field__dot").length, 1);
  const svg = fakeSvg();
  renderValidatorField(svg, fieldModel(185));
  for (const d of byClass(svg, "art-validator-field__dot")) {
    assert.ok(Number(d.attrs.cx) >= 0 && Number(d.attrs.cx) <= 520 && Number(d.attrs.cy) >= 0 && Number(d.attrs.cy) <= 520);
  }
});

// ---------- (P2) 欠けの扱い ----------
test("(P2) cycle の棒: uptimePct が null・数でない cycle は棒を描かず valueText だけ", () => {
  for (const bad of [null, undefined, NaN, "99", Infinity]) {
    const svg = fakeSvg();
    renderCycleBars(svg, barModel({ cycles: [{ cycleNumber: 1, uptimePct: bad, isCurrent: false, valueText: "—" }, CYCLES[0]] }));
    assert.equal(byClass(svg, "art-cycle-bars__bar").length, 1, String(bad));
    assert.deepEqual(byClass(svg, "art-cycle-bars__value").map((n) => n.textContent), ["—", "100%"], String(bad));
  }
});

test("(P2) cycle の棒: cycles が配列でない・空・floorPct が使えない → 何も描かない（svg を空に）", () => {
  const empty = [[], null, undefined, "x", {}];
  for (const cycles of empty) {
    const svg = fakeSvg();
    svg.append(makeElement("g", svg.ownerDocument));
    renderCycleBars(svg, barModel({ cycles }));
    assert.equal(svg.children.length, 0, JSON.stringify(cycles));
  }
  for (const floorPct of [NaN, "80", null, 100, 120]) {
    const svg = fakeSvg();
    svg.append(makeElement("g", svg.ownerDocument));
    renderCycleBars(svg, barModel({ floorPct }));
    assert.equal(svg.children.length, 0, String(floorPct));
  }
});

test("(P2) cycle の棒: 軸の外の値は軸の端に留める（棒が枠の外へ出ない）", () => {
  const svg = fakeSvg();
  renderCycleBars(svg, barModel({ cycles: [
    { cycleNumber: 1, uptimePct: 130, isCurrent: false, valueText: "130%" },
    { cycleNumber: 2, uptimePct: 10, isCurrent: false, valueText: "10%" },
  ] }));
  const [over, under] = byClass(svg, "art-cycle-bars__bar");
  assert.equal(Number(over.attrs.height), 260);
  assert.equal(Number(under.attrs.height), 0);
});

test("(P2) cycle の表: 配列でない → 空・番号が数でない行は飛ばす", () => {
  for (const cycles of [null, undefined, "x", {}]) {
    const tbody = fakeTbody();
    tbody.append(makeElement("tr", tbody.ownerDocument));
    renderCycleTable(tbody, cycles);
    assert.equal(tbody.children.length, 0, String(cycles));
  }
  const tbody = fakeTbody();
  renderCycleTable(tbody, [null, { cycleNumber: "x", valueText: "a" }, { cycleNumber: 3, valueText: "—" }]);
  assert.equal(tbody.children.length, 1);
  assert.equal(tbody.children[0].children[1].textContent, "—");
});

test("(P2) 日の目盛り: dayCount が 0 以下・数でない・整数でない・大きすぎる → 何も描かない", () => {
  for (const dayCount of [0, -3, NaN, "30", null, undefined, 2.5, Infinity, 1e9]) {
    const svg = fakeSvg();
    svg.append(makeElement("g", svg.ownerDocument));
    renderDayTicks(svg, dayModel({ dayCount }));
    assert.equal(svg.children.length, 0, String(dayCount));
  }
});

test("(P2) 日の目盛り: 範囲の外・整数でない番号は、その印だけ描かない（他の目盛りは残る）", () => {
  const svg = fakeSvg();
  renderDayTicks(svg, dayModel({
    cycleStarts: [{ dayIndex: -1, cycleNumber: 1 }, { dayIndex: 30, cycleNumber: 2 }, { dayIndex: 1.5, cycleNumber: 3 },
      { dayIndex: 5, cycleNumber: "x" }, null, { dayIndex: 7, cycleNumber: 4 }],
    outageDayIndexes: [-1, 30, 2.5, "3", 9],
  }));
  assert.equal(dayTicksOf(svg).length, 30);
  assert.deepEqual(byClass(svg, "art-day-ticks__cycle").map((n) => n.textContent), ["c4"]);
  assert.equal(byClass(svg, "art-day-ticks__tick--cycle").length, 1);
  assert.equal(byClass(svg, "art-day-ticks__tick--gap").length, 1);
});

test("(P2) 日の目盛り: cycleStarts・outageDayIndexes が配列でない → 印なしで目盛りだけ", () => {
  const svg = fakeSvg();
  renderDayTicks(svg, dayModel({ cycleStarts: null, outageDayIndexes: "x" }));
  assert.equal(dayTicksOf(svg).length, 30);
  assert.equal(byClass(svg, "art-day-ticks__tick--cycle").length, 0);
  assert.equal(byClass(svg, "art-day-ticks__tick--gap").length, 0);
});

test("(P2) validator の点: 1 未満・整数でない・数でない・大きすぎる → 何も描かない", () => {
  for (const validatorCount of [0, -1, 0.5, 2.5, NaN, "185", null, undefined, Infinity, 1e9]) {
    const svg = fakeSvg();
    svg.append(makeElement("g", svg.ownerDocument));
    renderValidatorField(svg, fieldModel(validatorCount));
    assert.equal(svg.children.length, 0, String(validatorCount));
  }
});

test("(P2) 網の 7 日の帯: 日数・割合が使えない → 何も描かない", () => {
  const bad = [
    { dayCount: 0, outageStartFraction: 0.2, outageEndFraction: 0.6 },
    { dayCount: 7.5, outageStartFraction: 0.2, outageEndFraction: 0.6 },
    { dayCount: 7, outageStartFraction: NaN, outageEndFraction: 0.6 },
    { dayCount: 7, outageStartFraction: 0.2, outageEndFraction: "0.6" },
    { dayCount: 7, outageStartFraction: -0.1, outageEndFraction: 0.6 },
    { dayCount: 7, outageStartFraction: 0.2, outageEndFraction: 1.1 },
    { dayCount: 7, outageStartFraction: 0.6, outageEndFraction: 0.6 },
    { dayCount: 7, outageStartFraction: 0.7, outageEndFraction: 0.6 },
    null,
    undefined,
  ];
  for (const model of bad) {
    const svg = fakeSvg();
    svg.append(makeElement("g", svg.ownerDocument));
    renderOutageWeek(svg, model);
    assert.equal(svg.children.length, 0, JSON.stringify(model));
  }
});

test("(P2) 4 つの部品: model が null・undefined でも落ちず、何も描かない", () => {
  for (const model of [null, undefined]) {
    for (const render of [renderDayTicks, renderCycleBars, renderValidatorField]) {
      const svg = fakeSvg();
      svg.append(makeElement("g", svg.ownerDocument));
      render(svg, model);
      assert.equal(svg.children.length, 0, render.name);
    }
  }
});

// ---------- (P3) 2 回呼ぶと前の子が残らない ----------
const REDRAW_CASES = [
  ["日の目盛り", renderDayTicks, () => dayModel(), () => dayModel({ dayCount: 12 })],
  ["cycle の棒", renderCycleBars, () => barModel(), () => barModel({ cycles: CYCLES.slice(0, 2) })],
  ["網", renderOutageNet, () => netModel(), () => netModel()],
  ["7 日の帯", renderOutageWeek, () => ({ dayCount: 7, outageStartFraction: 0.2, outageEndFraction: 0.6 }), () => ({ dayCount: 7, outageStartFraction: 0.1, outageEndFraction: 0.3 })],
  ["validator の点", renderValidatorField, () => fieldModel(185), () => fieldModel(185)],
];
for (const [name, render, modelA, modelB] of REDRAW_CASES) {
  test(`(P3) ${name}: 2 回呼んでも子が増えない・別の model で呼ぶと前の絵は残らない`, () => {
    const svg = fakeSvg();
    render(svg, modelA());
    const firstCount = allNodes(svg).length;
    render(svg, modelA());
    assert.equal(allNodes(svg).length, firstCount);
    render(svg, modelB());
    const fresh = fakeSvg();
    render(fresh, modelB());
    assert.equal(allNodes(svg).length, allNodes(fresh).length);
  });
}

test("(P3) cycle の表: 2 回呼んでも行が増えない", () => {
  const tbody = fakeTbody();
  renderCycleTable(tbody, CYCLES);
  renderCycleTable(tbody, CYCLES);
  assert.equal(tbody.children.length, 4);
  renderCycleTable(tbody, CYCLES.slice(0, 1));
  assert.equal(tbody.children.length, 1);
});

// ---------- (P4) 図の役 ----------
const ROLE_CASES = [
  ["日の目盛り", renderDayTicks, dayModel()],
  ["cycle の棒", renderCycleBars, barModel()],
  ["網", renderOutageNet, netModel()],
  ["validator の点", renderValidatorField, fieldModel(185)],
];
for (const [name, render, model] of ROLE_CASES) {
  test(`(P4) ${name}: role="img"・viewBox・title・desc が model の文のまま・aria-labelledby が両方を指す`, () => {
    const svg = fakeSvg();
    render(svg, model);
    assert.equal(svg.attrs.role, "img");
    assert.ok(/^0 0 \d+(\.\d+)? \d+(\.\d+)?$/.test(svg.attrs.viewBox), svg.attrs.viewBox);
    const [title, desc] = [svg.children[0], svg.children[1]];
    assert.equal(title.tag, "title");
    assert.equal(title.textContent, LABEL);
    assert.equal(desc.tag, "desc");
    assert.equal(desc.textContent, DESCRIPTION);
    assert.equal(svg.attrs["aria-labelledby"], `${title.attrs.id} ${desc.attrs.id}`);
    assert.notEqual(title.attrs.id, desc.attrs.id);
  });
}

test("(P4) 網の 7 日の帯: 飾り（aria-hidden=true・role なし・title なし）", () => {
  const svg = fakeSvg();
  renderOutageWeek(svg, { dayCount: 7, outageStartFraction: 0.2, outageEndFraction: 0.6 });
  assert.equal(svg.attrs["aria-hidden"], "true");
  assert.equal(svg.attrs.role, undefined);
  assert.equal(byTag(svg, "title").length, 0);
  assert.ok(/^0 0 \d+ \d+$/.test(svg.attrs.viewBox));
});

test("(P4) 作った要素に style 属性が無い・innerHTML を使わない（偽の要素は innerHTML を持たない）", () => {
  const svgs = [];
  for (const [render, model] of [[renderDayTicks, dayModel()], [renderCycleBars, barModel()], [renderOutageNet, netModel()], [renderValidatorField, fieldModel(185)]]) {
    const svg = fakeSvg();
    render(svg, model);
    svgs.push(svg);
  }
  const week = fakeSvg();
  renderOutageWeek(week, { dayCount: 7, outageStartFraction: 0.2, outageEndFraction: 0.6 });
  svgs.push(week);
  for (const svg of svgs) {
    assert.ok(allNodes(svg).every((n) => !("style" in n.attrs) && !("innerHTML" in n)));
    assert.ok(!("style" in svg.attrs));
  }
});

// ---------- (P6) CSS: 待ちの印・描き終えの印の規則は「動きを減らさない設定」の中だけ ----------
const CSS_PATH = join(dirname(fileURLToPath(import.meta.url)), "..", "..", "site", "assets", "css", "home-art-record.css");
const MOTION_MEDIA = "@media (prefers-reduced-motion: no-preference)";

// 各位置が MOTION_MEDIA の { } の中か外かを数える（入れ子の { } を深さで数える）
function insideMotionMedia(css, position) {
  let from = 0;
  while (true) {
    const start = css.indexOf(MOTION_MEDIA, from);
    if (start < 0 || start > position) return false;
    const open = css.indexOf("{", start);
    let depth = 0;
    for (let i = open; i < css.length; i += 1) {
      if (css[i] === "{") depth += 1;
      if (css[i] === "}") depth -= 1;
      if (depth === 0) {
        if (position > open && position < i) return true;
        from = i;
        break;
      }
    }
    if (depth !== 0) return false;
  }
}
function positionsOf(css, needle) {
  const found = [];
  for (let i = css.indexOf(needle); i >= 0; i = css.indexOf(needle, i + 1)) found.push(i);
  return found;
}

test("(P6) CSS: .is-waiting と .is-drawn の規則・@keyframes・animation・transition は全て MOTION_MEDIA の中", () => {
  const css = readFileSync(CSS_PATH, "utf8").replace(/\/\*[\s\S]*?\*\//g, "");
  assert.ok(css.includes(MOTION_MEDIA));
  for (const needle of [".is-waiting", ".is-drawn", "animation:", "transition:"]) {
    const positions = positionsOf(css, needle);
    assert.ok(positions.length > 0, needle);
    for (const position of positions) assert.ok(insideMotionMedia(css, position), `${needle} @${position} は動きの設定の外`);
  }
});

test("(P6) CSS: 描き終えの印が付いた時だけ動く部品は、印の無い形（JS が無い時）で静止している", () => {
  const css = readFileSync(CSS_PATH, "utf8").replace(/\/\*[\s\S]*?\*\//g, "");
  // .is-waiting が付かない限り、帯・棒・線を隠す規則は効かない（隠す規則は全て .is-waiting 始まり）
  const hiding = css.match(/[^{}]*\{[^{}]*(scale: 0 1|scale: 1 0|stroke-dashoffset: 1|opacity: 0;)[^{}]*\}/g) ?? [];
  assert.ok(hiding.length >= 3, `hiding ${hiding.length}`);
  for (const rule of hiding) assert.ok(rule.includes(".is-waiting"), rule.trim());
});

test("(P1) 吹き出し: cycle の棒は 1 本ずつ、選べる組に値・cycle・期間の字を持つ（期間が無ければ空）", () => {
  const svg = fakeSvg();
  renderCycleBars(svg, barModel());
  const cols = byClass(svg, "art-cycle-bars__col");
  assert.equal(cols.length, CYCLES.length);
  assert.deepEqual([cols[0].attrs["data-tip-value"], cols[0].attrs["data-tip-label"], cols[0].attrs["data-tip-detail"]], ["100%", "cycle 1", "2026-05-19 to 2026-06-04"]);
  assert.equal(cols[0].attrs.tabindex, "0");
  assert.equal(cols[0].attrs["aria-label"], "cycle 1, 100%, 2026-05-19 to 2026-06-04");
  assert.equal(cols[1].attrs["data-tip-detail"], "");
  assert.ok(cols.every((col) => byClass(col, "chart-hit").length === 1));
});

test("(P1) 吹き出し: 日の目盛りは cycle ごとに帯を 1 つ、始まりから次の始まりまで（最後は右の端まで）", () => {
  const svg = fakeSvg();
  renderDayTicks(svg, dayModel({ cycleStarts: [{ dayIndex: 12, cycleNumber: 2, dateText: "B" }, { dayIndex: 0, cycleNumber: 1, dateText: "A" }, { dayIndex: 99, cycleNumber: 3, dateText: "X" }] }));
  const bands = byClass(svg, "art-day-ticks__band");
  assert.deepEqual(bands.map((band) => [band.attrs["data-tip-label"], band.attrs["data-tip-value"]]), [["cycle 1", "A"], ["cycle 2", "B"]]);
  const hits = bands.map((band) => byClass(band, "chart-hit")[0].attrs);
  assert.equal(Number(hits[0].x) + Number(hits[0].width), Number(hits[1].x));
  const width = Number(svg.attrs.viewBox.split(" ")[2]);
  assert.equal(Number(hits[1].x) + Number(hits[1].width), width - 10);
});

test("(P1) 吹き出し: 低い cycle の一言は data-tip-note と aria-label に入る。一言の無い cycle は空", () => {
  const svg = fakeSvg();
  renderCycleBars(svg, barModel());
  const cols = byClass(svg, "art-cycle-bars__col");
  assert.equal(cols[2].attrs["data-tip-note"], "About 100 hours unreachable from outside");
  assert.match(cols[2].attrs["aria-label"], /About 100 hours unreachable from outside$/);
  assert.equal(cols[0].attrs["data-tip-note"], "");
});
