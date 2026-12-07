// 運用の記録のページの日ごとの帯（day-strip.js の createDayStrip。設計書 6.5・7.7）の試験。
// 偽の SVG（子の木・属性・listener だけを持つ）で、描いた印の数と形・欠けの表・操作を見る。
import { test } from "node:test";
import assert from "node:assert/strict";
import { DAY_STATES } from "../../site/assets/js/record-strip-model.js";

const DAY_STRIP_PATH = process.env.DAY_STRIP_PATH ?? "../../site/assets/js/day-strip.js";
const { createDayStrip } = await import(DAY_STRIP_PATH);

function makeElement(tag, ownerDocument) {
  return {
    tag, ownerDocument, attrs: {}, children: [], textContent: "", listeners: {},
    setAttribute(name, value) { this.attrs[name] = String(value); },
    getAttribute(name) { return this.attrs[name] ?? null; },
    hasAttribute(name) { return Object.hasOwn(this.attrs, name); },
    removeAttribute(name) { delete this.attrs[name]; },
    append(...nodes) { this.children.push(...nodes); },
    replaceChildren(...nodes) { this.children = nodes; },
    addEventListener(type, handler) { (this.listeners[type] ??= []).push(handler); },
    removeEventListener(type, handler) {
      this.listeners[type] = (this.listeners[type] ?? []).filter((h) => h !== handler);
    },
    getBoundingClientRect() {
      const width = Number((this.attrs.viewBox ?? "0 0 0 0").split(" ")[2]);
      return { left: 0, top: 0, width, height: 100 };
    },
    fire(type, fields = {}) {
      const event = { type, defaultPrevented: false, preventDefault() { this.defaultPrevented = true; }, ...fields };
      for (const handler of this.listeners[type] ?? []) handler(event);
      return event;
    },
  };
}
function makeDocument() {
  const doc = {};
  doc.createElementNS = (_ns, tag) => makeElement(tag, doc);
  doc.createElement = (tag) => makeElement(tag, doc);
  return doc;
}
const fakeSvg = () => makeElement("svg", makeDocument());

function walk(node, visit) {
  for (const child of node.children) { visit(child); walk(child, visit); }
}
function byClass(root, className) {
  const found = [];
  walk(root, (n) => { if ((n.attrs.class ?? "").split(/\s+/).includes(className)) found.push(n); });
  return found;
}
function allNodes(root) {
  const found = [];
  walk(root, (n) => found.push(n));
  return found;
}

const day = (dateUtc, state, peerCount = 12, containerStatus = "running") => ({ dateUtc, state, peerCount, containerStatus });
const FOUR_STATES = [
  day("2026-09-24", DAY_STATES.GOOD),
  day("2026-09-25", DAY_STATES.SERIOUS, 0),
  day("2026-09-26", DAY_STATES.SERIOUS, 0),
  day("2026-09-27", DAY_STATES.NODATA, null, null),
  day("2026-09-28", DAY_STATES.UNKNOWN, null, null),
  day("2026-09-29", DAY_STATES.GOOD),
];
const draw = (over = {}) => {
  const svg = fakeSvg();
  const selected = [];
  const strip = createDayStrip(svg, {
    days: FOUR_STATES,
    futureDayCount: 3,
    cycleStarts: [{ dayIndex: 1, cycleNumber: 2, hasAnchor: false }, { dayIndex: 4, cycleNumber: 3, hasAnchor: true }],
    onSelect: (picked, index) => selected.push({ picked, index }),
    ...over,
  });
  return { svg, strip, selected };
};
const ticksOf = (svg) => byClass(svg, "day-strip__tick");
const modifierOf = (tick) => (tick.attrs.class.match(/day-strip__tick--(\w+)/) ?? [])[1];
const viewWidthOf = (svg) => Number(svg.attrs.viewBox.split(" ")[2]);
const tickX = (tick) => Number(tick.attrs.x1 ?? Number(tick.attrs.x) + Number(tick.attrs.width) / 2);

// ---------- (P1) 目盛りの数と印の形 ----------
test("(P1) 目盛りは日の数だけ・状態ごとの印の形（class）は 4 種", () => {
  const { svg } = draw();
  const ticks = ticksOf(svg);
  assert.equal(ticks.length, FOUR_STATES.length);
  assert.deepEqual(ticks.map(modifierOf), ["good", "serious", "serious", "nodata", "unknown", "good"]);
  assert.equal(new Set(ticks.map(modifierOf)).size, 4);
});

test("(P1) 未確認は白抜きの形（線でなく枠）・他の 3 つは線", () => {
  const { svg } = draw();
  const ticks = ticksOf(svg);
  assert.equal(ticks[4].tag, "rect");
  for (const index of [0, 1, 3]) assert.equal(ticks[index].tag, "line");
});

test("(P1) 描いた要素は色の値（fill・stroke・style の属性）を持たない", () => {
  const { svg } = draw();
  for (const node of allNodes(svg)) {
    for (const name of ["fill", "stroke", "style", "color"]) assert.equal(node.hasAttribute(name), false, `${node.tag} に ${name}`);
  }
});

test("(P1) 重い日の続きの最初の日だけに「peer 0」の言葉を目盛りの下に添える", () => {
  const { svg } = draw();
  assert.deepEqual(byClass(svg, "day-strip__note").map((n) => n.textContent), ["peer 0"]);
});

test("(P1) peer が在っても running でない重い日は、その状態の言葉を添える", () => {
  const { svg } = draw({ days: [day("2026-09-24", DAY_STATES.SERIOUS, 9, "exited")] });
  assert.deepEqual(byClass(svg, "day-strip__note").map((n) => n.textContent), ["exited"]);
});

test("(P1) cycle の始まりは長い線と「cN」・刻印の ◆ は cycle 3 から hasAnchor の時だけ", () => {
  const { svg } = draw({ cycleStarts: [
    { dayIndex: 0, cycleNumber: 2, hasAnchor: true },
    { dayIndex: 2, cycleNumber: 3, hasAnchor: true },
    { dayIndex: 4, cycleNumber: 4, hasAnchor: false },
  ] });
  assert.equal(byClass(svg, "day-strip__cycle-line").length, 3);
  assert.deepEqual(byClass(svg, "day-strip__cycle").map((n) => n.textContent), ["c2", "c3", "c4"]);
  assert.equal(byClass(svg, "day-strip__anchor").length, 1);
});

test("(P1) 札（cN・peer 0）は全て帯の基線より下に置く（目盛りの上に重ねない）", () => {
  const { svg } = draw();
  const baseY = Number(byClass(svg, "day-strip__base")[0].attrs.y1);
  for (const label of [...byClass(svg, "day-strip__cycle"), ...byClass(svg, "day-strip__note")]) {
    assert.ok(Number(label.attrs.y) > baseY, `${label.textContent} が基線の上`);
  }
});

test("(P1) 今の cycle の残りの日は点線の枠 1 つ・目盛りの右に続く", () => {
  const { svg } = draw();
  const frames = byClass(svg, "day-strip__future");
  assert.equal(frames.length, 1);
  const lastTickX = tickX(ticksOf(svg).at(-1));
  assert.ok(Number(frames[0].attrs.x) > lastTickX);
});

test("(P1) 見えた時に左から描く印: 目盛りは art-grow の覆いの中", () => {
  const { svg } = draw();
  assert.equal(byClass(svg, "day-strip__reveal").length, 1);
  assert.ok(byClass(svg, "day-strip__reveal")[0].attrs.class.includes("art-grow"));
});

// ---------- (P2) 欠けの表 ----------
test("(P2) days が空 → 何も描かず、焦点に入らず、読み上げに出ない", () => {
  for (const days of [[], null, undefined, "x"]) {
    const { svg, strip } = draw({ days });
    assert.equal(svg.children.length, 0);
    assert.equal(svg.hasAttribute("tabindex"), false);
    assert.equal(svg.getAttribute("aria-hidden"), "true");
    assert.equal(typeof strip.selectDay, "function");
    assert.equal(typeof strip.destroy, "function");
  }
});

test("(P2) 日の state が DAY_STATES に無い → 未確認として描く", () => {
  const odd = [day("2026-09-24", "great"), day("2026-09-25", undefined), day("2026-09-26", null), null, 7];
  const { svg } = draw({ days: odd, cycleStarts: [] });
  assert.deepEqual(ticksOf(svg).map(modifierOf), ["unknown", "unknown", "unknown", "unknown", "unknown"]);
});

test("(P2) cycleStarts の範囲の外・形の崩れ → その線だけ描かない", () => {
  const { svg } = draw({ cycleStarts: [
    { dayIndex: -1, cycleNumber: 1 },
    { dayIndex: FOUR_STATES.length, cycleNumber: 9 },
    { dayIndex: 2.5, cycleNumber: 8 },
    { dayIndex: "3", cycleNumber: 7 },
    { dayIndex: 3, cycleNumber: null },
    null,
    { dayIndex: 2, cycleNumber: 5, hasAnchor: true },
  ] });
  assert.deepEqual(byClass(svg, "day-strip__cycle").map((n) => n.textContent), ["c5"]);
  assert.equal(byClass(svg, "day-strip__cycle-line").length, 1);
  assert.equal(ticksOf(svg).length, FOUR_STATES.length);
});

test("(P2) cycleStarts が配列でない → 線を描かず目盛りは描く", () => {
  const { svg } = draw({ cycleStarts: "x" });
  assert.equal(byClass(svg, "day-strip__cycle-line").length, 0);
  assert.equal(ticksOf(svg).length, FOUR_STATES.length);
});

test("(P2) futureDayCount が 0 未満・数でない → 0 として扱う（残りの枠なし・幅は 0 の時と同じ）", () => {
  const widthAtZero = viewWidthOf(draw({ futureDayCount: 0 }).svg);
  for (const futureDayCount of [-3, "5", Number.NaN, undefined, null, Number.POSITIVE_INFINITY, {}]) {
    const { svg } = draw({ futureDayCount });
    assert.equal(byClass(svg, "day-strip__future").length, 0, String(futureDayCount));
    assert.equal(viewWidthOf(svg), widthAtZero, String(futureDayCount));
  }
  assert.ok(viewWidthOf(draw({ futureDayCount: 3 }).svg) > widthAtZero);
});

// ---------- (P3) 操作 ----------
test("(P3) 矢印・Home・End で onSelect が正しい日で呼ばれる（最初の矢印は最新の日から）", () => {
  const { svg, selected } = draw();
  const keys = ["ArrowLeft", "ArrowLeft", "Home", "ArrowLeft", "ArrowRight", "End", "ArrowRight"];
  for (const key of keys) assert.equal(svg.fire("keydown", { key }).defaultPrevented, true, key);
  assert.deepEqual(selected.map((s) => s.index), [5, 4, 0, 0, 1, 5, 5]);
  assert.deepEqual(selected.map((s) => s.picked.dateUtc), [5, 4, 0, 0, 1, 5, 5].map((i) => FOUR_STATES[i].dateUtc));
});

test("(P3) 扱わないキー（Tab など）は止めず onSelect も呼ばない", () => {
  const { svg, selected } = draw();
  assert.equal(svg.fire("keydown", { key: "Tab" }).defaultPrevented, false);
  assert.equal(selected.length, 0);
});

test("(P3) なぞると、その x の日で onSelect が呼ばれる・残りの日の上は最新の日に留める", () => {
  const { svg, selected } = draw();
  const ticks = ticksOf(svg);
  svg.fire("pointermove", { clientX: tickX(ticks[2]) });
  svg.fire("pointerdown", { clientX: tickX(ticks[4]) });
  svg.fire("pointermove", { clientX: viewWidthOf(svg) - 1 });
  svg.fire("pointermove", { clientX: 0 });
  assert.deepEqual(selected.map((s) => s.index), [2, 4, 5, 0]);
});

test("(P3) 選んだ印は 1 つだけ・選んだ日の x に動く", () => {
  const { svg, strip } = draw();
  strip.selectDay(1);
  strip.selectDay(3);
  const cursors = byClass(svg, "day-strip__cursor");
  assert.equal(cursors.length, 1);
  assert.equal(Number(cursors[0].attrs.x1), tickX(ticksOf(svg)[3]));
});

test("(P3) selectDay は範囲の外を端に留め、整数でない値は無視する", () => {
  const { strip, selected } = draw();
  strip.selectDay(99);
  strip.selectDay(-4);
  strip.selectDay(1.5);
  strip.selectDay("2");
  assert.deepEqual(selected.map((s) => s.index), [5, 0]);
});

test("(P3) 帯は焦点に入る・destroy で listener を全て外し焦点から外れる", () => {
  const { svg, strip, selected } = draw();
  assert.equal(svg.getAttribute("tabindex"), "0");
  strip.destroy();
  assert.equal(svg.hasAttribute("tabindex"), false);
  for (const type of Object.keys(svg.listeners)) assert.equal(svg.listeners[type].length, 0, type);
  svg.fire("keydown", { key: "Home" });
  assert.equal(selected.length, 0);
});

test("(P3) 描き直すと前の子を全て消す（同じ svg に 2 回）", () => {
  const svg = fakeSvg();
  const options = { days: FOUR_STATES, futureDayCount: 0, cycleStarts: [], onSelect() {} };
  createDayStrip(svg, options).destroy();
  createDayStrip(svg, options);
  assert.equal(ticksOf(svg).length, FOUR_STATES.length);
  assert.equal(svg.listeners.keydown.length, 1);
});

test("(P2) onSelect が関数でない → 選んでも投げない（印だけ動く）", () => {
  const { svg, strip } = draw({ onSelect: undefined });
  assert.doesNotThrow(() => { strip.selectDay(2); svg.fire("keydown", { key: "End" }); });
  assert.equal(byClass(svg, "day-strip__cursor").length, 1);
});

// ---------- 動き（要件 7）: 待ちの規則と動きは全て「動きを減らさない」の中。印が無い形は描き終えた形 ----------
test("(P1) CSS: .is-waiting・transition・animation は全て prefers-reduced-motion: no-preference の中", async () => {
  const { readFileSync } = await import("node:fs");
  const cssPath = process.env.DAY_STRIP_CSS_PATH ?? new URL("../../site/assets/css/day-strip.css", import.meta.url);
  const css = readFileSync(cssPath, "utf8").replace(/\/\*[\s\S]*?\*\//g, "");
  const marker = "@media (prefers-reduced-motion: no-preference)";
  const start = css.indexOf(marker);
  assert.ok(start >= 0, "no-preference の塊が無い");
  const outside = css.slice(0, start);
  for (const word of [".is-waiting", "transition", "animation", "@keyframes"]) {
    assert.equal(outside.includes(word), false, `${word} が塊の外`);
  }
  assert.ok(css.slice(start).includes(".is-waiting .day-strip__reveal"));
});

// ---------- 帯に渡す形（record-strip-model.js の planDayStrip）と累積の線の割り付け（uptime-band.js）----------
const { readFileSync: readFixture } = await import("node:fs");
const { buildStripModel, countSeriousDays, planDayStrip } = await import("../../site/assets/js/record-strip-model.js");
const { buildDayStripUptimeBand } = await import("../../site/assets/js/uptime-band.js");
const { MOBILE_STRIP_DAYS, REWARD_UPTIME_PCT, CUMULATIVE_BAND_MIN_PCT, CUMULATIVE_BAND_MAX_PCT } = await import("../../site/assets/js/constants.js");

const fixtureUrl = (name) => new URL(`./fixtures/record-strip/${name}`, import.meta.url);
const readJson = (name) => JSON.parse(readFixture(fixtureUrl(name), "utf8"));
const readJsonLines = (name) => readFixture(fixtureUrl(name), "utf8").split("\n").filter(Boolean).map((l) => JSON.parse(l));
const utcUnix = (y, m, d) => Date.UTC(y, m - 1, d) / 1000;
const NOW_FIXTURE_END = utcUnix(2026, 10, 10);
const NOW_CYCLE7 = utcUnix(2026, 11, 20);
const stripModelAt = (nowUnix) => buildStripModel({
  uptimeCycles: readJson("uptime-cycles.json"),
  uptimeRecent: readJson("uptime-recent.json"),
  nodeHealthRecent: readJson("node-health-recent.json"),
  anchorHistory: readJsonLines("anchor-history.jsonl"),
  validator: readJson("validator.json"),
}, nowUnix);

test("(帯の形) planDayStrip: 広い幅は 90 日・cycle 7 の残り 17 日・窓の中の cycle の始まりの日の番号", () => {
  const model = stripModelAt(NOW_CYCLE7);
  const plan = planDayStrip(model, { isNarrow: false });
  assert.equal(plan.days.length, 90);
  assert.equal(plan.futureDayCount, 17);
  assert.deepEqual(plan.cycleStarts.map((s) => s.cycleNumber), [5, 6, 7]);
  for (const start of plan.cycleStarts) {
    const startDate = plan.days[start.dayIndex].dateUtc;
    assert.ok(["2026-09-04", "2026-10-07", "2026-11-06"].includes(startDate), startDate);
  }
  assert.equal(plan.seriousDayCount90, countSeriousDays(model.days));
});

test("(帯の形) planDayStrip: 刻印の印は model の anchor が在る cycle だけ", () => {
  const model = stripModelAt(NOW_CYCLE7);
  const without = { ...model, cycles: model.cycles.map((c) => (c.cycleN === 6 ? { ...c, anchor: null } : c)) };
  const byNumber = (plan) => Object.fromEntries(plan.cycleStarts.map((s) => [s.cycleNumber, s.hasAnchor]));
  assert.equal(byNumber(planDayStrip(without, { isNarrow: false }))[6], false);
  const withCurrent = { ...model, current: { ...model.current, anchor: "a".repeat(64) } };
  assert.equal(byNumber(planDayStrip(withCurrent, { isNarrow: false }))[7], true);
});

test("(帯の形) planDayStrip: 狭い幅は直近 30 日・窓の外の cycle は出さない・重い日の数は 90 日のまま", () => {
  const model = stripModelAt(NOW_CYCLE7);
  const plan = planDayStrip(model, { isNarrow: true });
  assert.equal(plan.days.length, MOBILE_STRIP_DAYS);
  assert.deepEqual(plan.days, model.days.slice(-MOBILE_STRIP_DAYS));
  assert.deepEqual(plan.cycleStarts.map((s) => s.cycleNumber), [7]);
  assert.equal(plan.seriousDayCount90, countSeriousDays(model.days));
});

test("(帯の形) planDayStrip: 今の cycle が欠け・始まっていない時は残りの日 0・壊れた model でも落ちない", () => {
  const model = stripModelAt(NOW_FIXTURE_END);
  assert.equal(planDayStrip({ ...model, current: {} }, { isNarrow: false }).futureDayCount, 0);
  const notStarted = { ...model, current: { ...model.current, startUnix: utcUnix(2026, 12, 1), endUnix: utcUnix(2026, 12, 31) } };
  assert.equal(planDayStrip(notStarted, { isNarrow: false }).futureDayCount, 0);
  const empty = planDayStrip(null, { isNarrow: false });
  assert.deepEqual(empty, { days: [], futureDayCount: 0, cycleStarts: [], seriousDayCount90: 0 });
});

test("(線の割り付け) buildDayStripUptimeBand: 幅と x は帯の目盛りと同じ・cycle の境で切る・80% の線は式どおり", () => {
  const model = stripModelAt(NOW_FIXTURE_END);
  const plan = planDayStrip(model, { isNarrow: false });
  const band = buildDayStripUptimeBand(plan, model.cumulative);
  const svg = fakeSvg();
  createDayStrip(svg, { ...plan, onSelect() {} });
  assert.equal(band.widthPx, viewWidthOf(svg));
  const ticks = ticksOf(svg);
  const lastPoint = band.segments.at(-1).at(-1);
  assert.equal(lastPoint.x, tickX(ticks.at(-1)));
  assert.equal(band.segments.length, 2);
  const span = CUMULATIVE_BAND_MAX_PCT - CUMULATIVE_BAND_MIN_PCT;
  assert.ok(Math.abs(band.rewardLineY - band.heightPx * (1 - (REWARD_UPTIME_PCT - CUMULATIVE_BAND_MIN_PCT) / span)) < 1e-9);
});

test("(線の割り付け) buildDayStripUptimeBand: 帯に無い日の点は落とす・欠けた入力は空の線", () => {
  const model = stripModelAt(NOW_FIXTURE_END);
  const narrow = { ...planDayStrip(model, { isNarrow: false }), days: model.days.slice(-5) };
  const band = buildDayStripUptimeBand(narrow, model.cumulative);
  const dates = new Set(narrow.days.map((d) => d.dateUtc));
  const inWindow = model.cumulative.filter((row) => dates.has(row.dateUtc)).length;
  assert.equal(band.segments.flat().length, inWindow);
  assert.ok(inWindow > 0 && inWindow < model.cumulative.length);
  assert.deepEqual(buildDayStripUptimeBand(null, null).segments, []);
});

test("(障害の印) hasSeriousDayInPeriod: 帯の窓の中で、その期間に重い日が在る時だけ真・欠けは偽", async () => {
  const { hasSeriousDayInPeriod } = await import("../../site/assets/js/record-strip-model.js");
  const model = stripModelAt(NOW_FIXTURE_END);
  const cycle5 = model.cycles.find((c) => c.cycleN === 5);
  const cycle6 = model.cycles.find((c) => c.cycleN === 6);
  assert.equal(hasSeriousDayInPeriod(model, cycle5.startUnix, cycle5.endUnix), true);
  assert.equal(hasSeriousDayInPeriod(model, cycle6.startUnix, cycle6.endUnix), false);
  for (const [start, end] of [[null, cycle5.endUnix], [cycle5.startUnix, "x"], [Number.NaN, 1]]) {
    assert.equal(hasSeriousDayInPeriod(model, start, end), false);
  }
  assert.equal(hasSeriousDayInPeriod(null, cycle5.startUnix, cycle5.endUnix), false);
});
