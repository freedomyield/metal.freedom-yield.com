// 記録の帯の描く部品の試験。配置（glyph-field-layout.js）・累積の線（uptime-band.js）は純関数、
// 描く部品（glyph-field.js）は偽の canvas で最後まで動くことだけを見る。実データの写しは fixtures/record-strip/。
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import { buildStripModel, countSeriousDays, FIRST_ANCHORED_CYCLE } from "../../site/assets/js/record-strip-model.js";
import { PEER_SCALE_MAX, MOBILE_STRIP_DAYS, PIXEL_RATIO_MAX_NARROW, CUMULATIVE_BAND_MIN_PCT, CUMULATIVE_BAND_MAX_PCT, REWARD_UPTIME_PCT }
  from "../../site/assets/js/constants.js";
import { buildFieldLayout } from "../../site/assets/js/glyph-field-layout.js";
import { buildUptimeBandPath, renderUptimeBand } from "../../site/assets/js/uptime-band.js";
import { createGlyphField } from "../../site/assets/js/glyph-field.js";

const HERE = dirname(fileURLToPath(import.meta.url));
const FIXTURE_DIR = join(HERE, "fixtures", "record-strip");
const JS_DIR = join(HERE, "..", "..", "site", "assets", "js");
const readJson = (name) => JSON.parse(readFileSync(join(FIXTURE_DIR, name), "utf8"));
const readJsonLines = (name) =>
  readFileSync(join(FIXTURE_DIR, name), "utf8").split("\n").filter(Boolean).map((l) => JSON.parse(l));

const utcUnix = (y, m, d, h = 12) => Date.UTC(y, m - 1, d, h, 0, 0) / 1000;
const NOW_FIXTURE_END = utcUnix(2026, 10, 10); // fixture の最後の日（10-10）が窓の最後の日
const NOW_CYCLE7 = utcUnix(2026, 11, 20); // cycle 7 が始まっている（窓に 5・6・7 の始まりが入る）
const NOW_CYCLE2 = utcUnix(2026, 6, 20); // cycle 1・2 の始まりが窓に入る

const loadInputs = () => ({
  uptimeCycles: readJson("uptime-cycles.json"),
  uptimeRecent: readJson("uptime-recent.json"),
  nodeHealthRecent: readJson("node-health-recent.json"),
  anchorHistory: readJsonLines("anchor-history.jsonl"),
  validator: readJson("validator.json"),
});
const modelAt = (nowUnix, overrides = {}) => buildStripModel({ ...loadInputs(), ...overrides }, nowUnix);
const SIZE_WIDE = { widthPx: 1200, heightPx: 320, isNarrow: false };
const SIZE_NARROW = { widthPx: 360, heightPx: 220, isNarrow: true };
const dayRow = (date, peerCount, extra = {}) => ({ date, peer_count: peerCount, container_status: "running", ...extra });
const nodeHealthOf = (rows) => ({ entries: rows });

// (A) 実データの写し
test("(A) full は 90 列・narrow は MOBILE_STRIP_DAYS 列", () => {
  const model = modelAt(NOW_FIXTURE_END);
  assert.equal(buildFieldLayout(model, SIZE_WIDE).columns.length, 90);
  assert.equal(MOBILE_STRIP_DAYS, 30);
  assert.equal(buildFieldLayout(model, SIZE_NARROW).columns.length, MOBILE_STRIP_DAYS);
});

test("(A) 09-25〜09-28 の列は serious・直前直後は good", () => {
  const layout = buildFieldLayout(modelAt(NOW_FIXTURE_END), SIZE_WIDE);
  const stateOf = (date) => layout.columns.find((c) => c.dateUtc === date).state;
  for (const date of ["2026-09-25", "2026-09-26", "2026-09-27", "2026-09-28"]) assert.equal(stateOf(date), "serious", date);
  assert.equal(stateOf("2026-09-24"), "good");
  assert.equal(stateOf("2026-09-29"), "good");
});

test("(A) seriousDayCount90 は narrow でも 90 日の数（4）", () => {
  const model = modelAt(NOW_FIXTURE_END);
  assert.equal(countSeriousDays(model.days), 4);
  assert.equal(buildFieldLayout(model, SIZE_WIDE).seriousDayCount90, 4);
  const narrow = buildFieldLayout(model, SIZE_NARROW);
  // narrow の 30 日の窓（09-11〜10-10）には 4 日とも入るので、窓の外の重い日を足して「30 日の数」と区別する
  assert.equal(narrow.seriousDayCount90, 4);
  const withOldSerious = modelAt(NOW_FIXTURE_END, {
    nodeHealthRecent: nodeHealthOf([...readJson("node-health-recent.json").entries, dayRow("2026-08-01", 0)]),
  });
  assert.equal(countSeriousDays(withOldSerious.days), 5);
  assert.equal(buildFieldLayout(withOldSerious, SIZE_NARROW).seriousDayCount90, 5);
  assert.equal(buildFieldLayout(withOldSerious, SIZE_NARROW).columns.every((c) => c.dateUtc >= "2026-09-11"), true);
});

test("(A) 列の x は左から右へ増え、帯の内に収まる。未来の列は続きに並ぶ", () => {
  const layout = buildFieldLayout(modelAt(NOW_CYCLE7), SIZE_WIDE);
  const xs = layout.columns.map((c) => c.x);
  assert.deepEqual(xs, [...xs].sort((a, b) => a - b));
  assert.equal(layout.futureColumns.length, 17); // 11-21〜12-07
  const lastX = xs[xs.length - 1];
  assert.ok(layout.futureColumns[0].x > lastX);
  const allX = [...xs, ...layout.futureColumns.map((c) => c.x)];
  assert.ok(allX.every((x) => x >= 0 && x <= SIZE_WIDE.widthPx));
});

test("(A) 今の cycle がまだ始まっていない・終わりが無い時は未来の列が 0", () => {
  assert.equal(buildFieldLayout(modelAt(NOW_FIXTURE_END), SIZE_WIDE).futureColumns.length, 0);
  const noEnd = modelAt(NOW_CYCLE7, { validator: { startTime: 1793938080 } });
  assert.equal(buildFieldLayout(noEnd, SIZE_WIDE).futureColumns.length, 0);
});

// (B) ◆ の印
test("(B) 印の cycleNumber の順・hasAnchor は FIRST_ANCHORED_CYCLE 以上だけ・x は帯の内", () => {
  const layout = buildFieldLayout(modelAt(NOW_CYCLE7), SIZE_WIDE);
  assert.deepEqual(layout.cycleMarks.map((m) => m.cycleNumber), [5, 6, 7]);
  for (const mark of layout.cycleMarks) {
    assert.ok(mark.x >= 0 && mark.x <= SIZE_WIDE.widthPx, `x ${mark.x}`);
    if (mark.hasAnchor) assert.ok(mark.cycleNumber >= FIRST_ANCHORED_CYCLE);
  }
  // 期待は写しの anchor-history の行から決める（cycle 5・6・7 の行がそれぞれ tx_id を持つ）
  const anchoredCycles = new Set(readJsonLines("anchor-history.jsonl")
    .filter((row) => typeof row.tx_id === "string" && row.tx_id.length > 0).map((row) => row.cycle_number));
  assert.deepEqual(layout.cycleMarks.map((m) => m.hasAnchor),
    layout.cycleMarks.map((m) => m.cycleNumber >= FIRST_ANCHORED_CYCLE && anchoredCycles.has(m.cycleNumber)));
  assert.deepEqual(layout.cycleMarks.map((m) => m.hasAnchor), [true, true, true]); // 今の cycle（7）も刻印あり
});

test("(B) 印の x は、その cycle の始まりの日の列の左の縁（別の配列の添字ではない）", () => {
  const model = modelAt(NOW_CYCLE7);
  const layout = buildFieldLayout(model, SIZE_WIDE);
  const startDateOf = { 5: "2026-09-04", 6: "2026-10-07", 7: "2026-11-06" };
  for (const mark of layout.cycleMarks) {
    const column = layout.columns.find((c) => c.dateUtc === startDateOf[mark.cycleNumber]);
    assert.ok(column, `列 ${mark.cycleNumber}`);
    assert.equal(mark.x, column.x - layout.columnPx / 2, `cycle ${mark.cycleNumber}`);
  }
});

test("(B) cycle 1・2 の印は hasAnchor false", () => {
  const layout = buildFieldLayout(modelAt(NOW_CYCLE2), SIZE_WIDE);
  const early = layout.cycleMarks.filter((m) => m.cycleNumber < FIRST_ANCHORED_CYCLE);
  assert.deepEqual(early.map((m) => m.cycleNumber), [1, 2]);
  assert.ok(early.every((m) => m.hasAnchor === false));
});

test("(B) 刻印の tx が model に在る cycle だけが hasAnchor true・無ければ false", () => {
  const model = modelAt(NOW_CYCLE7);
  const without = { ...model, cycles: model.cycles.map((c) => (c.cycleN === 6 ? { ...c, anchor: null } : c)) };
  assert.equal(buildFieldLayout(without, SIZE_WIDE).cycleMarks.find((m) => m.cycleNumber === 6).hasAnchor, false);
  const withCurrent = { ...model, current: { ...model.current, anchor: "a".repeat(64) } };
  assert.equal(buildFieldLayout(withCurrent, SIZE_WIDE).cycleMarks.find((m) => m.cycleNumber === 7).hasAnchor, true);
});

test("(B) narrow では窓の外の cycle の印を出さない", () => {
  const layout = buildFieldLayout(modelAt(NOW_CYCLE7), SIZE_NARROW);
  assert.deepEqual(layout.cycleMarks.map((m) => m.cycleNumber), [7]);
  assert.ok(layout.cycleMarks.every((m) => m.x >= 0 && m.x <= SIZE_NARROW.widthPx));
});

// (C) 累積の線
test("(C) cycle の変わる所（10-06 と 10-07 の間）で segment を分ける", () => {
  const model = modelAt(NOW_FIXTURE_END);
  const band = buildUptimeBandPath(model, { widthPx: 1200, heightPx: 60 });
  assert.equal(band.segments.length, 2);
  const total = band.segments.reduce((sum, s) => sum + s.length, 0);
  assert.equal(total, model.cumulative.length);
  const [first, second] = band.segments;
  assert.ok(first[first.length - 1].x <= second[0].x); // 10-07 は両方の cycle の行が在り、同じ x で切れ目になる
});

test("(C) 80% の線の y は 75〜100 の目盛りの内で、式どおり", () => {
  const heightPx = 60;
  const band = buildUptimeBandPath(modelAt(NOW_FIXTURE_END), { widthPx: 1200, heightPx });
  assert.ok(band.rewardLineY > 0 && band.rewardLineY < heightPx);
  const span = CUMULATIVE_BAND_MAX_PCT - CUMULATIVE_BAND_MIN_PCT;
  const expected = heightPx * (1 - (REWARD_UPTIME_PCT - CUMULATIVE_BAND_MIN_PCT) / span);
  assert.ok(Math.abs(band.rewardLineY - expected) < 1e-9);
  for (const point of band.segments.flat()) assert.ok(point.y >= 0 && point.y <= heightPx);
});

test("(C) 目盛りの外の値（50%・120%）は端に留める", () => {
  const model = modelAt(NOW_FIXTURE_END);
  const odd = { ...model, cumulative: [
    { dateUtc: "2026-10-09", uptimePct: 50, periodStartUnix: 1, segment: 0 },
    { dateUtc: "2026-10-10", uptimePct: 120, periodStartUnix: 1, segment: 0 },
  ] };
  const [segment] = buildUptimeBandPath(odd, { widthPx: 900, heightPx: 40 }).segments;
  assert.equal(segment[0].y, 40);
  assert.equal(segment[1].y, 0);
});

test("(C) 帯の列と同じ x の割り付け（layout の列の x と一致）・narrow は窓の外の点を落とす", () => {
  const model = modelAt(NOW_FIXTURE_END);
  const layout = buildFieldLayout(model, SIZE_WIDE);
  const band = buildUptimeBandPath(model, { widthPx: SIZE_WIDE.widthPx, heightPx: 60 });
  const lastColumn = layout.columns[layout.columns.length - 1];
  const lastPoint = band.segments[band.segments.length - 1].at(-1);
  assert.equal(lastPoint.x, lastColumn.x);
  const narrow = buildUptimeBandPath(model, { widthPx: 360, heightPx: 60, isNarrow: true });
  assert.ok(narrow.segments.flat().length <= MOBILE_STRIP_DAYS);
  assert.ok(narrow.segments.flat().length > 0);
});

test("(C) 累積が空なら segments は空（落ちない）", () => {
  const empty = buildUptimeBandPath({ days: [], cumulative: [], cycles: [], current: {} }, { widthPx: 100, heightPx: 20 });
  assert.deepEqual(empty.segments, []);
});

// (D) 列の高さ・nodata
test("(D) peer 500 の日の高さは上限で切れる・半分の peer は半分", () => {
  const model = modelAt(NOW_FIXTURE_END, { nodeHealthRecent: nodeHealthOf([
    dayRow("2026-10-08", 500), dayRow("2026-10-09", PEER_SCALE_MAX), dayRow("2026-10-10", PEER_SCALE_MAX / 2),
  ]) });
  const layout = buildFieldLayout(model, SIZE_WIDE);
  const heightOf = (date) => layout.columns.find((c) => c.dateUtc === date).peerHeightPx;
  assert.equal(heightOf("2026-10-08"), layout.plotHeightPx);
  assert.equal(heightOf("2026-10-09"), layout.plotHeightPx);
  assert.equal(heightOf("2026-10-10"), layout.plotHeightPx / 2);
  assert.ok(layout.baseY <= SIZE_WIDE.heightPx);
});

test("(D) peer null・行なしの日は nodata で高さ 0。peer 0 の日は serious", () => {
  const model = modelAt(NOW_FIXTURE_END, { nodeHealthRecent: nodeHealthOf([
    dayRow("2026-10-09", null), dayRow("2026-10-10", 0),
  ]) });
  const layout = buildFieldLayout(model, SIZE_WIDE);
  const column = (date) => layout.columns.find((c) => c.dateUtc === date);
  assert.equal(column("2026-10-09").state, "nodata");
  assert.equal(column("2026-10-09").peerHeightPx, 0);
  assert.equal(column("2026-10-08").state, "nodata"); // 行なし
  assert.equal(column("2026-10-10").state, "serious");
  assert.equal(column("2026-10-10").peerCount, 0);
});

test("(D) 明るい粒の字は p_chain_height の下 4 桁・無ければ空（暗い粒だけ）", () => {
  const model = modelAt(NOW_FIXTURE_END);
  const realLayout = buildFieldLayout(model, SIZE_WIDE);
  const realColumn = (date) => realLayout.columns.find((c) => c.dateUtc === date);
  // 実データの写し: model の pChainHeight（140130・140238）から下 4 桁が決まる
  assert.deepEqual(realColumn("2026-10-09").glyphs, ["0", "1", "3", "0"]);
  assert.deepEqual(realColumn("2026-10-10").glyphs, ["0", "2", "3", "8"]);
  // 同じ日の pChainHeight だけを null にすると、その日の字だけが空になる
  const nulled = model.days.map((d) => (d.dateUtc === "2026-10-09" ? { ...d, pChainHeight: null } : d));
  const nulledLayout = buildFieldLayout({ ...model, days: nulled }, SIZE_WIDE);
  assert.deepEqual(nulledLayout.columns.find((c) => c.dateUtc === "2026-10-09").glyphs, []);
  assert.deepEqual(nulledLayout.columns.find((c) => c.dateUtc === "2026-10-10").glyphs, ["0", "2", "3", "8"]);
  const days = model.days.map((d) => (d.dateUtc === "2026-10-10" ? { ...d, pChainHeight: 140238 } : d));
  const layout = buildFieldLayout({ ...model, days }, SIZE_WIDE);
  const column = (date) => layout.columns.find((c) => c.dateUtc === date);
  assert.deepEqual(column("2026-10-10").glyphs, ["0", "2", "3", "8"]);
  assert.deepEqual(column("2026-09-25").glyphs, []); // serious は字を持たない
  const odd = days.map((d) => (d.dateUtc === "2026-10-10" ? { ...d, pChainHeight: "x" } : d));
  assert.deepEqual(buildFieldLayout({ ...model, days: odd }, SIZE_WIDE).columns.at(-1).glyphs, []);
});

test("入力が壊れていたら安全な側に倒す（大きさが不正なら TypeError・days が無ければ空）", () => {
  const model = modelAt(NOW_FIXTURE_END);
  assert.throws(() => buildFieldLayout(model, { widthPx: 0, heightPx: 100, isNarrow: false }), TypeError);
  assert.throws(() => buildFieldLayout(model, { widthPx: 100, heightPx: Number.NaN, isNarrow: false }), TypeError);
  const empty = buildFieldLayout({}, SIZE_WIDE);
  assert.deepEqual([empty.columns, empty.futureColumns, empty.cycleMarks], [[], [], []]);
  assert.equal(empty.seriousDayCount90, 0);
});

// (E) 色の文字が無い
test("(E) 3 つの JS に色の 16 進・rgb(・rgba( が無い", () => {
  const colorPattern = /#[0-9a-fA-F]{3,8}\b|rgba?\(|hsla?\(/;
  for (const name of ["glyph-field.js", "glyph-field-layout.js", "uptime-band.js"]) {
    const source = readFileSync(join(JS_DIR, name), "utf8");
    assert.equal(colorPattern.test(source), false, name);
  }
});

// SVG の描き（偽の svg）
function fakeSvg() {
  const makeElement = (tag) => ({ tag, attrs: {}, children: [],
    setAttribute(name, value) { this.attrs[name] = String(value); },
    replaceChildren(...nodes) { this.children = nodes; } });
  const svg = makeElement("svg");
  svg.ownerDocument = { createElementNS: (_ns, tag) => makeElement(tag) };
  return svg;
}
test("renderUptimeBand は 目安の線 1 本と segment ごとの path を作り、1 点の segment も点になる", () => {
  const svg = fakeSvg();
  renderUptimeBand(svg, { segments: [[{ x: 1, y: 2 }, { x: 3, y: 4 }], [{ x: 5, y: 6 }]], rewardLineY: 7, widthPx: 100, heightPx: 20 });
  assert.equal(svg.attrs.viewBox, "0 0 100 20");
  assert.equal(svg.children.filter((n) => n.tag === "line").length, 1);
  const paths = svg.children.filter((n) => n.tag === "path");
  assert.equal(paths.length, 2);
  assert.equal(paths[0].attrs.d, "M1 2 L3 4");
  assert.equal(paths[1].attrs.d, "M5 6 L5 6");
  assert.ok(svg.children.every((n) => !("style" in n.attrs)));
});

// 描く部品の煙の試験（偽の canvas。見た目でなく最後まで動いて後始末できることを見る）
function installFakeBrowser() {
  const calls = { fillText: 0, rafPending: 0, listeners: 0 };
  const fakeContext = new Proxy({}, {
    get(target, prop) {
      if (prop in target) return target[prop];
      if (prop === "createRadialGradient") return () => ({ addColorStop() {} });
      if (prop === "fillText") return () => { calls.fillText += 1; };
      return () => {};
    },
    set(target, prop, value) { target[prop] = value; return true; },
  });
  const fakeDocument = {
    hidden: false,
    createElement: () => makeCanvas(),
    addEventListener() { calls.listeners += 1; },
    removeEventListener() { calls.listeners -= 1; },
  };
  const makeCanvas = () => {
    const listeners = new Map();
    return { width: 0, height: 0, listeners, ownerDocument: fakeDocument,
      getContext: () => fakeContext,
      addEventListener(type, fn) { listeners.set(type, fn); },
      removeEventListener(type) { listeners.delete(type); },
      getBoundingClientRect: () => ({ left: 0, top: 0, width: 600, height: 200 }) };
  };
  const frames = new Map();
  let nextFrameId = 1;
  const observers = [];
  globalThis.requestAnimationFrame = (fn) => { calls.rafPending += 1; frames.set(nextFrameId, fn); return nextFrameId++; };
  globalThis.cancelAnimationFrame = (id) => { if (frames.delete(id)) calls.rafPending -= 1; };
  globalThis.IntersectionObserver = class {
    constructor(fn) { this.fn = fn; this.live = true; observers.push(this); }
    observe() {}
    disconnect() { this.live = false; }
  };
  globalThis.devicePixelRatio = 2;
  const runFrame = (timeMs) => {
    const first = [...frames][0];
    if (!first) return false;
    frames.delete(first[0]);
    calls.rafPending -= 1;
    first[1](timeMs);
    return true;
  };
  return { canvas: makeCanvas(), calls, runFrame, observers };
}
const FAKE_PALETTE = Object.fromEntries(["ink", "inkSoft", "inkFaint", "hairline", "glass", "groundDeep", "groundLift",
  "focus", "glow", "glowHot", "glowCold", "ember", "nodata", "unconfirmed"].map((k) => [k, "#000000"]));

test("createGlyphField: 描いて・日を選んで・止めて、destroy で listener と rAF が全て消える", () => {
  const { canvas, calls, runFrame, observers } = installFakeBrowser();
  const layout = buildFieldLayout(modelAt(NOW_CYCLE7), { widthPx: 600, heightPx: 200, isNarrow: false });
  const selected = [];
  const field = createGlyphField(canvas, { layout, palette: FAKE_PALETTE, lang: "ja", isReducedMotion: false, onSelect: (d) => selected.push(d.dateUtc) });
  assert.equal(canvas.width, 600 * PIXEL_RATIO_MAX_NARROW); // 幅 600 は狭い側（上限 1.5）
  runFrame(2000);
  assert.ok(calls.fillText > 0);
  assert.equal(selected.at(-1), layout.columns.at(-1).dateUtc); // 最初は今日
  field.selectDay(3);
  assert.equal(selected.at(-1), layout.columns[3].dateUtc);
  field.selectDay(9999); // 範囲外は端に留める
  assert.equal(selected.at(-1), layout.columns.at(-1).dateUtc);
  field.setLayout(buildFieldLayout(modelAt(NOW_CYCLE7), { widthPx: 300, heightPx: 160, isNarrow: true }));
  canvas.listeners.get("pointermove")({ clientX: 10, clientY: 10 });
  field.destroy();
  assert.equal(calls.rafPending, 0);
  assert.equal(calls.listeners, 0);
  assert.equal(canvas.listeners.size, 0);
  assert.ok(observers.every((o) => o.live === false));
});

test("createGlyphField: 画面の外では描かず、isReducedMotion は rAF を回し続けない", () => {
  const { canvas, calls } = installFakeBrowser();
  const layout = buildFieldLayout(modelAt(NOW_CYCLE7), { widthPx: 600, heightPx: 200, isNarrow: false });
  const still = createGlyphField(canvas, { layout, palette: FAKE_PALETTE, lang: "en", isReducedMotion: true, onSelect() {} });
  assert.ok(calls.fillText > 0); // 止まった 1 枚はその場で描く
  assert.equal(calls.rafPending, 0);
  still.destroy();

  const second = installFakeBrowser();
  const field = createGlyphField(second.canvas, { layout, palette: FAKE_PALETTE, lang: "en", isReducedMotion: false, onSelect() {} });
  second.observers[0].fn([{ isIntersecting: false }]);
  const before = second.calls.fillText;
  second.runFrame(5000);
  assert.equal(second.calls.fillText, before);
  assert.equal(second.calls.rafPending, 0);
  field.destroy();
});

test("createGlyphField: 描き直しは 1 秒に GLYPH_REDRAW_MAX_PER_SECOND 回まで", () => {
  const { canvas, calls, runFrame } = installFakeBrowser();
  const layout = buildFieldLayout(modelAt(NOW_CYCLE7), { widthPx: 600, heightPx: 200, isNarrow: false });
  const field = createGlyphField(canvas, { layout, palette: FAKE_PALETTE, lang: "en", isReducedMotion: false, onSelect() {} });
  let drawn = 0;
  let lastCount = calls.fillText;
  for (let timeMs = 10000; timeMs < 11000; timeMs += 4) { // 250 fps で 1 秒
    runFrame(timeMs);
    if (calls.fillText > lastCount) { drawn += 1; lastCount = calls.fillText; }
  }
  assert.ok(drawn <= 30, `drawn ${drawn}`);
  assert.ok(drawn >= 25, `drawn ${drawn}`);
  field.destroy();
});
