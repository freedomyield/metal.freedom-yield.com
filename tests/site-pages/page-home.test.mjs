// ホームの入口（site/assets/js/page-home.js）の試験。偽の DOM・偽の fetchFeed・偽の部品で、
// 「どの部品をどの要素に、どの JSON で付けるか」と「取れない時に取れないの表示へ倒れるか」を照らす。
import { test } from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import {
  HOME_SELECTORS, buildDayReadout, mountHomePage, nextDayIndex,
} from "../../site/assets/js/page-home.js";
import { buildFacets, countAnchors, firstAnchoredCycle } from "../../site/assets/js/prism-model.js";
import { buildStripModel } from "../../site/assets/js/record-strip-model.js";
import { buildFieldLayout } from "../../site/assets/js/glyph-field-layout.js";
import { DERIVED_FORMULAS, deriveLiveState, deriveOperatingDays } from "../../site/assets/js/derived-values.js";

const HERE = dirname(fileURLToPath(import.meta.url));
const FIXTURES = join(HERE, "../site-js/fixtures/record-strip");
const JA_CHARS = /[　-ヿ一-鿿＀-￯]/;

function readJson(name) { return JSON.parse(readFileSync(join(FIXTURES, name), "utf8")); }
function readJsonLines(name) {
  return readFileSync(join(FIXTURES, name), "utf8").split("\n").filter((l) => l.trim() !== "").map((l) => JSON.parse(l));
}
const FEEDS = Object.freeze({
  validator: readJson("validator.json"),
  uptimeCycles: readJson("uptime-cycles.json"),
  uptimeRecent: readJson("uptime-recent.json"),
  nodeHealthRecent: readJson("node-health-recent.json"),
  anchorHistory: readJsonLines("anchor-history.jsonl"),
});
const NOW_UNIX = Math.floor(Date.parse(FEEDS.validator.observedAt) / 1000) + 12;
const PALETTE = Object.freeze({ ink: "#000000", glow: "#000000" });

class FakeEl {
  constructor(tag, name) {
    this.tag = tag; this.name = name; this.attrs = {}; this.dataset = {}; this.listeners = {};
    this.textContent = ""; this.parent = null; this.replacedBy = null;
  }
  setAttribute(k, v) { this.attrs[k] = String(v); }
  getAttribute(k) { return Object.hasOwn(this.attrs, k) ? this.attrs[k] : null; }
  addEventListener(n, f) { (this.listeners[n] ??= []).push(f); }
  removeEventListener(n, f) { this.listeners[n] = (this.listeners[n] ?? []).filter((g) => g !== f); }
  fire(n, ev = {}) { (this.listeners[n] ?? []).forEach((f) => f({ preventDefault() { ev.prevented = true; }, ...ev })); }
  cloneNode() { const c = new FakeEl(this.tag, `${this.name}+clone`); c.attrs = { ...this.attrs }; return c; }
  replaceWith(other) { this.replacedBy = other; }
  open = false;
  closest(selector) { return selector === "button.source-value" && this.isSourceValue ? this : null; }
  getBoundingClientRect() { return { width: 900, height: 320 }; }
}

function makeDoc() {
  const elements = {};
  for (const [key, selector] of Object.entries(HOME_SELECTORS)) elements[selector] = new FakeEl("x", key);
  return {
    elements,
    documentElement: new FakeEl("html", "html"),
    querySelector: (selector) => elements[selector] ?? null,
    el: (key) => elements[HOME_SELECTORS[key]],
  };
}

// 部品の偽物。呼ばれた引数を記録し、返す物の動きも記録する。
function makeParts({ webglThrows = false } = {}) {
  const calls = [];
  const record = (name, value) => { calls.push({ name, ...value }); return value; };
  const prismHandle = (kind, canvas) => {
    const handle = { kind, canvas, selected: [], destroyed: 0 };
    handle.select = (n) => handle.selected.push(n);
    handle.liveStates = [];
    handle.setLiveState = (state) => handle.liveStates.push(state);
    handle.destroy = () => { handle.destroyed += 1; };
    return handle;
  };
  const parts = {
    // 本物は feed を読んだ後に知らせるので、水晶より前に最初の状態が届く（水晶が無い間も受ける）。
    mountLiveStatus: (root, lang, options) => {
      options?.onStateChange?.({ state: "active" });
      return record("liveStatus", { root, lang, options });
    },
    createStaticPrism: (canvas, options) => record("staticPrism", { canvas, options, handle: prismHandle("static", canvas) }).handle,
    loadPrismRenderer: async () => ({
      kind: "webgl",
      createPrism: (canvas, options) => {
        if (webglThrows) throw new Error("no renderer");
        return record("webglPrism", { canvas, options, handle: prismHandle("webgl", canvas) }).handle;
      },
    }),
    mountPrismCards: (root, facets, lang, { onPick }) => {
      const cards = { selected: [], select(n) { cards.selected.push(n); } };
      return record("cards", { root, facets, lang, onPick, cards }).cards;
    },
    readPalette: (element) => { record("palette", { element }); return PALETTE; },
    createGlyphField: (canvas, options) => {
      const field = { picked: [], selectDay(i) { field.picked.push(i); }, setLayout() {}, destroy() {} };
      return record("glyphField", { canvas, options, field }).field;
    },
    renderUptimeBand: (svg, band) => record("uptimeBand", { svg, band }),
    renderSourceValues: async (root, lang) => record("sourceValues", { root, lang }),
    openSourceDrawer: (trigger) => record("drawer", { trigger }),
    renderGlyphFieldTable: (root, model, options) => record("table", { root, model, options }),
  };
  return { parts, calls, find: (name) => calls.filter((c) => c.name === name) };
}

function fakeFetch(missing = []) {
  const asked = [];
  const fetchFeedImpl = (name) => {
    asked.push(name);
    if (missing.includes(name)) return Promise.reject(new Error(`feed ${name}: HTTP 503`));
    if (!Object.hasOwn(FEEDS, name)) return Promise.reject(new Error(`unexpected feed ${name}`));
    return Promise.resolve(FEEDS[name]);
  };
  return { fetchFeedImpl, asked };
}

async function mount({ missing = [], lang = "en", webglThrows = false, idle = [] } = {}) {
  const doc = makeDoc();
  const { parts, calls, find } = makeParts({ webglThrows });
  const { fetchFeedImpl, asked } = fakeFetch(missing);
  await mountHomePage(doc, {
    lang, parts, fetchFeedImpl, nowUnixImpl: () => NOW_UNIX,
    isReducedMotion: false, isNarrow: false, scheduleIdle: (fn) => idle.push(fn),
  });
  return { doc, calls, find, asked, idle };
}

test("live status: mountLiveStatus gets the badge element and the language", async () => {
  const { doc, find } = await mount();
  assert.equal(find("liveStatus").length, 1);
  assert.equal(find("liveStatus")[0].root, doc.el("liveStatus"));
  assert.equal(find("liveStatus")[0].lang, "en");
});

test("prism: 2D crystal on the prism canvas with facets, live state, palette and language", async () => {
  const { doc, find } = await mount();
  const [call] = find("staticPrism");
  assert.equal(call.canvas, doc.el("prismCanvas"));
  assert.deepEqual(call.options.facets, buildFacets(FEEDS.uptimeCycles.cycles, FEEDS.anchorHistory, FEEDS.validator));
  assert.equal(call.options.liveState, deriveLiveState(FEEDS.validator, NOW_UNIX).state);
  assert.equal(call.options.palette, PALETTE);
  assert.equal(call.options.lang, "en");
  assert.equal(call.options.isReducedMotion, false);
  assert.equal(find("palette")[0].element, doc.documentElement);
});

test("cards: tabs get the same facets; a tab turns the crystal and the crystal picks the tab", async () => {
  const { doc, find } = await mount();
  const [cardsCall] = find("cards");
  const prism = find("staticPrism")[0].handle;
  assert.equal(cardsCall.root, doc.el("prismCards"));
  assert.deepEqual(cardsCall.facets, find("staticPrism")[0].options.facets);
  cardsCall.onPick(5);
  assert.deepEqual(prism.selected, [5]);
  find("staticPrism")[0].options.onSelect(4);
  assert.deepEqual(cardsCall.cards.selected, [4]);
});

test("prism: WebGL replaces the 2D crystal on a fresh canvas after idle, keeping the picked cycle", async () => {
  const { doc, find, idle } = await mount();
  assert.equal(find("webglPrism").length, 0, "three is not loaded before idle");
  find("cards")[0].onPick(6);
  assert.equal(idle.length, 1);
  await idle[0]();
  const staticHandle = find("staticPrism")[0].handle;
  const [webgl] = find("webglPrism");
  assert.equal(staticHandle.destroyed, 1);
  assert.notEqual(webgl.canvas, doc.el("prismCanvas"));
  assert.equal(doc.el("prismCanvas").replacedBy, webgl.canvas);
  assert.deepEqual(webgl.handle.selected, [6]);
  find("cards")[0].onPick(3);
  assert.deepEqual(webgl.handle.selected, [6, 3]);
});

test("prism: a WebGL failure or a lost context falls back to the 2D crystal on a fresh canvas", async () => {
  const thrown = await mount({ webglThrows: true });
  await thrown.idle[0]();
  assert.equal(thrown.find("staticPrism").length, 2);
  assert.equal(thrown.find("staticPrism")[0].handle.destroyed, 1);

  const lost = await mount();
  await lost.idle[0]();
  const [webgl] = lost.find("webglPrism");
  webgl.options.onContextLost();
  assert.equal(webgl.handle.destroyed, 1);
  assert.equal(lost.find("staticPrism").length, 2);
  assert.equal(webgl.canvas.replacedBy, lost.find("staticPrism")[1].canvas);
});

test("strip: glyph field gets the layout from all five feeds; the uptime band is drawn", async () => {
  const { doc, find } = await mount();
  const stripModel = buildStripModel(FEEDS, NOW_UNIX);
  const [call] = find("glyphField");
  assert.equal(call.canvas, doc.el("glyphCanvas"));
  assert.deepEqual(call.options.layout, buildFieldLayout(stripModel, { widthPx: 900, heightPx: 320, isNarrow: false }));
  assert.equal(call.options.palette, PALETTE);
  assert.equal(find("uptimeBand")[0].svg, doc.el("uptimeBand"));
  assert.match(doc.el("seriousDays").textContent, /serious days in the last 90 days/);
});

test("strip: picking a day writes the readout; arrow keys move the pick", async () => {
  const { doc, find } = await mount();
  const [call] = find("glyphField");
  const column = call.options.layout.columns[3];
  call.options.onSelect(column);
  assert.equal(doc.el("stripReadout").textContent, buildDayReadout(column, buildStripModel(FEEDS, NOW_UNIX), "en"));
  doc.el("glyphCanvas").fire("keydown", { key: "ArrowRight" });
  assert.deepEqual(call.field.picked, [4]);
});

test("figures: the direct value goes through renderSourceValues; derived figures are written from the model", async () => {
  const { doc, find } = await mount();
  assert.equal(find("sourceValues")[0].root, doc.el("figureUptime"));
  assert.equal(doc.el("figureOperatingDays").textContent, String(deriveOperatingDays(FEEDS.uptimeCycles.cycles, NOW_UNIX)));
  assert.equal(doc.el("figureAnchorCount").textContent, String(countAnchors(FEEDS.anchorHistory)));
  assert.match(doc.el("figureAnchoredSince").textContent, new RegExp(`cycle ${firstAnchoredCycle(FEEDS.anchorHistory)}`));
  doc.el("figureOperatingDays").fire("click");
  assert.equal(find("drawer")[0].trigger, doc.el("figureOperatingDays"));
});

test("cards: a source value inside the card body opens the source drawer", async () => {
  const { doc, find } = await mount();
  const button = new FakeEl("button", "card-value");
  button.isSourceValue = true;
  doc.el("prismCards").fire("click", { target: button });
  assert.equal(find("drawer")[0].trigger, button);
});

for (const feed of ["uptimeCycles", "anchorHistory", "validator"]) {
  test(`unavailable: without ${feed} the crystal is not drawn and the area says so`, async () => {
    const { doc, find } = await mount({ missing: [feed] });
    assert.equal(find("staticPrism").length, 0);
    assert.equal(find("cards").length, 0);
    assert.equal(doc.el("prismArea").dataset.state, "unavailable");
    assert.match(doc.el("prismStatus").textContent, /could not be loaded/i);
  });
}

for (const feed of ["uptimeCycles", "uptimeRecent", "nodeHealthRecent", "anchorHistory", "validator"]) {
  test(`unavailable: without ${feed} the daily strip is not drawn and says so`, async () => {
    const { doc, find } = await mount({ missing: [feed] });
    assert.equal(find("glyphField").length, 0);
    assert.equal(doc.el("stripArea").dataset.state, "unavailable");
    assert.match(doc.el("stripStatus").textContent, /could not be loaded/i);
  });
}

test("unavailable: derived figures stay a dash when their feed is missing", async () => {
  const { doc } = await mount({ missing: ["uptimeCycles", "anchorHistory"] });
  assert.equal(doc.el("figureOperatingDays").textContent, "—");
  assert.equal(doc.el("figureAnchorCount").textContent, "—");
  assert.equal(doc.el("figureAnchoredSince").textContent, "");
});

test("unavailable: an empty palette leaves both canvases undrawn", async () => {
  const doc = makeDoc();
  const { parts, find } = makeParts();
  parts.readPalette = () => { throw new Error("css-palette: --ink is empty"); };
  await mountHomePage(doc, {
    lang: "en", parts, fetchFeedImpl: fakeFetch().fetchFeedImpl, nowUnixImpl: () => NOW_UNIX,
    isReducedMotion: false, isNarrow: false, scheduleIdle: () => {},
  });
  assert.equal(find("staticPrism").length, 0);
  assert.equal(find("glyphField").length, 0);
  assert.equal(doc.el("prismArea").dataset.state, "unavailable");
  assert.equal(doc.el("stripArea").dataset.state, "unavailable");
});

test("language: English text written by the page has no Japanese; Japanese is used for ja", async () => {
  const en = await mount({ missing: ["validator"] });
  for (const el of Object.values(en.doc.elements)) assert.ok(!JA_CHARS.test(el.textContent), `${el.name}: ${el.textContent}`);
  const ja = await mount({ missing: ["validator"], lang: "ja" });
  assert.match(ja.doc.el("prismStatus").textContent, JA_CHARS);
});

test("nextDayIndex: arrows clamp, Home and End jump, other keys do nothing", () => {
  assert.equal(nextDayIndex("ArrowRight", 3, 10), 4);
  assert.equal(nextDayIndex("ArrowLeft", 0, 10), 0);
  assert.equal(nextDayIndex("ArrowRight", 9, 10), 9);
  assert.equal(nextDayIndex("Home", 5, 10), 0);
  assert.equal(nextDayIndex("End", 5, 10), 9);
  assert.equal(nextDayIndex("Enter", 5, 10), null);
  assert.equal(nextDayIndex("ArrowRight", 0, 0), null);
});

test("buildDayReadout: date, cumulative uptime of that day, peers and the day state", () => {
  const model = { cumulative: [{ dateUtc: "2026-09-29", uptimePct: 85, segment: 0 }] };
  const text = buildDayReadout({ dateUtc: "2026-09-29", peerCount: 0, state: "serious" }, model, "en");
  assert.equal(text, "2026-09-29: uptime 85.00%, peers 0 (Serious)");
  const missing = buildDayReadout({ dateUtc: "2026-09-30", peerCount: null, state: "bogus" }, model, "en");
  assert.equal(missing, "2026-09-30: uptime —, peers — (Unconfirmed)");
});

// W10W: 状態の光・表で見る・刻んだ数の式・description

test("live state: the first state and a change both reach the crystal; a replaced crystal gets the last state", async () => {
  const { find, idle } = await mount();
  const { onStateChange } = find("liveStatus")[0].options;
  const [first] = find("staticPrism");
  assert.deepEqual(first.handle.liveStates, ["active"], "the state notified before the crystal existed reaches it once");
  onStateChange({ state: "stale" });
  assert.deepEqual(first.handle.liveStates, ["active", "stale"]);
  for (const fn of idle) await fn();
  const [web] = find("webglPrism");
  assert.equal(web.handle.liveStates.at(-1), "stale", "the crystal swapped in after the change gets the last state");
});

test("live state: a state before the crystal exists, and no crystal at all, do not throw", async () => {
  const doc = makeDoc();
  const { parts, find } = makeParts();
  const { fetchFeedImpl } = fakeFetch(["validator"]);
  await mountHomePage(doc, { lang: "en", parts, fetchFeedImpl, nowUnixImpl: () => NOW_UNIX, isReducedMotion: false, isNarrow: false, scheduleIdle: () => {} });
  assert.doesNotThrow(() => find("liveStatus")[0].options.onStateChange({ state: "stale" }));
});

test("table: nothing is drawn until the details opens; opening draws the 90 days once from the strip model", async () => {
  const { doc, find } = await mount();
  assert.equal(find("table").length, 0);
  const details = doc.el("stripTable");
  details.fire("toggle");
  assert.equal(find("table").length, 0, "a toggle while closed draws nothing");
  details.open = true;
  details.fire("toggle");
  details.fire("toggle");
  assert.equal(find("table").length, 1);
  const [call] = find("table");
  assert.equal(call.root, doc.el("stripTableBody"));
  assert.equal(call.model.days.length, 90);
  assert.deepEqual(call.model.days, buildStripModel(FEEDS, NOW_UNIX).days);
  assert.equal(call.options.lang, "en");
});

test("table: no strip feeds, no table", async () => {
  const { doc, find } = await mount({ missing: ["nodeHealthRecent"] });
  doc.el("stripTable").open = true;
  doc.el("stripTable").fire("toggle");
  assert.equal(find("table").length, 0);
});

test("anchor count: the figure button asks the drawer for the anchorCount formula, which exists", () => {
  for (const lang of ["en", "ja"]) {
    const njk = readFileSync(join(HERE, `../../site/content/${lang}/index.njk`), "utf8");
    const button = njk.match(/<button[^>]*data-home-figure-anchor-count[^>]*>/)[0];
    assert.match(button, /data-derived="anchorCount"/);
  }
  assert.ok(DERIVED_FORMULAS.anchorCount.formula.length > 0);
});

test("description: the home front matter keeps the old description in en and ja", () => {
  for (const [lang, oldFile] of [["en", "public/index.html"], ["ja", "public/ja/index.html"]]) {
    const old = execFileSync("git", ["show", `07f413e:${oldFile}`], { encoding: "utf8" })
      .match(/<meta name="description" content="([^"]*)"/)[1];
    const njk = readFileSync(join(HERE, `../../site/content/${lang}/index.njk`), "utf8");
    const front = njk.split("---")[1];
    assert.ok(front.split("\n").includes(`description: "${old}"`), `${lang}: description`);
  }
});
