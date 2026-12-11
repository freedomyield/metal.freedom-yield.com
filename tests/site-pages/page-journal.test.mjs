// 運用の記録のページの入口（page-journal.js）の試験。偽の DOM と偽の feed で、
// 「どの部品が正しい要素と JSON で呼ばれるか」「feed が取れない時に取れないの表示へ倒れるか」だけを見る。
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import { t } from "../../site/assets/js/i18n.js";
import { REWARD_UPTIME_PCT, MOBILE_STRIP_DAYS } from "../../site/assets/js/constants.js";

// 壊しの試し用: 環境変数で別の写しを読む。ふだんは本物。
const ENTRY_PATH = process.env.PAGE_JOURNAL_PATH ?? "../../site/assets/js/page-journal.js";
const { mountJournalPage, JOURNAL_SELECTORS } = await import(ENTRY_PATH);

const HERE = dirname(fileURLToPath(import.meta.url));
const FIXTURE_DIR = join(HERE, "..", "site-js", "fixtures", "record-strip");
const readJson = (name) => JSON.parse(readFileSync(join(FIXTURE_DIR, name), "utf8"));
const FEEDS = {
  validator: readJson("validator.json"),
  uptimeRecent: readJson("uptime-recent.json"),
  uptimeCycles: readJson("uptime-cycles.json"),
  nodeHealthRecent: readJson("node-health-recent.json"),
  anchorHistory: readFileSync(join(FIXTURE_DIR, "anchor-history.jsonl"), "utf8").split("\n").filter(Boolean).map((line) => JSON.parse(line)),
};
const NOW_UNIX = Date.UTC(2026, 9, 10, 12, 0, 0) / 1000;
const INCIDENTS_URL = "/incidents/";

// textContent を書いた回数を数える偽の要素（読み出しが 1 か所だけ書き換わることを見る）。
function makeElement(name) {
  const element = {
    name, attrs: {}, listeners: {}, writes: 0, text: "",
    setAttribute(k, v) { this.attrs[k] = String(v); },
    getAttribute(k) { return Object.hasOwn(this.attrs, k) ? this.attrs[k] : null; },
    addEventListener(type, handler) { this.listeners[type] = handler; },
    querySelectorAll() { return this.bars ?? []; },
  };
  Object.defineProperty(element, "textContent", {
    get() { return this.text; },
    set(value) { this.text = String(value); this.writes += 1; },
  });
  return element;
}

function makeDoc({ lang = "en", missing = [] } = {}) {
  const elements = new Map(Object.entries(JOURNAL_SELECTORS).map(([key, selector]) => [selector, makeElement(key)]));
  for (const key of missing) elements.delete(JOURNAL_SELECTORS[key]);
  const detail = elements.get(JOURNAL_SELECTORS.cycleDetail);
  if (detail) detail.setAttribute("data-incidents-url", INCIDENTS_URL);
  return { documentElement: { lang }, querySelector: (selector) => elements.get(selector) ?? null, el: (key) => elements.get(JOURNAL_SELECTORS[key]), all: () => [...elements.values()] };
}

// 呼ばれた記録を残す偽の部品の束。feeds の値が Error なら、その feed は取れない。
function makeDeps(overrides = {}) {
  const calls = { chain: [], notes: [], sources: [], strip: [], band: [], live: [], resize: [], destroyed: 0, bars: [], table: [], detail: [] };
  let isNarrow = overrides.isNarrow ?? false;
  const deps = {
    fetchFeedImpl: async (name) => { const v = (overrides.feeds ?? FEEDS)[name]; if (v instanceof Error) throw v; return v; },
    renderCycleChainImpl: (...args) => calls.chain.push(args),
    renderJournalNotesImpl: (...args) => calls.notes.push(args),
    renderSourceValuesImpl: async (...args) => calls.sources.push(args),
    mountLiveStatusImpl: (...args) => calls.live.push(args),
    createDayStripImpl: (svg, options) => {
      calls.strip.push({ svg, options });
      return { selectDay() {}, destroy() { calls.destroyed += 1; } };
    },
    renderUptimeBandImpl: (svg, band) => calls.band.push({ svg, band }),
    renderCycleBarsImpl: (svg, model) => calls.bars.push({ svg, model }),
    renderCycleTableImpl: (tbody, cycles) => calls.table.push({ tbody, cycles }),
    renderCycleDetailImpl: (root, detail, ctx) => calls.detail.push({ root, detail, ctx }),
    readViewportImpl: () => ({ isNarrow }),
    nowUnixImpl: () => NOW_UNIX,
    windowImpl: { addEventListener: (type, handler) => calls.resize.push({ type, handler }) },
  };
  return { deps, calls, setNarrow: (value) => { isNarrow = value; } };
}

test("cycles が取れる: 鎖と日誌が正しい要素と JSON で呼ばれ、数字の出所が結ばれる", async () => {
  const doc = makeDoc();
  const { deps, calls } = makeDeps();
  await mountJournalPage(doc, deps);
  assert.equal(calls.chain.length, 1);
  assert.equal(calls.chain[0][0], doc.el("cycleChain"));
  assert.equal(calls.chain[0][1], FEEDS.uptimeCycles);
  assert.equal(calls.chain[0][2].lang, "en");
  assert.equal(calls.notes[0][0], doc.el("journalNotes"));
  assert.equal(calls.notes[0][1], FEEDS.uptimeCycles);
  assert.equal(calls.sources.length, 1);
  assert.equal(calls.sources[0][1], "en");
});

test("まとめの 2 項目は model の値で埋まる（HTML には数字を書かない）", async () => {
  const doc = makeDoc();
  const { deps } = makeDeps();
  await mountJournalPage(doc, deps);
  assert.equal(doc.el("cycleCount").textContent, String(FEEDS.uptimeCycles.cycles.length));
  assert.match(doc.el("medianUptime").textContent, /^\d+\.\d{2}%$/);
});

test("今の状態の帯: 要素があれば lang を添えて付ける", async () => {
  const doc = makeDoc({ lang: "ja" });
  const { deps, calls } = makeDeps();
  await mountJournalPage(doc, deps);
  assert.equal(calls.live[0][0], doc.el("liveStatus"));
  assert.equal(calls.live[0][1], "ja");
});

test("uptimeCycles が取れない: 鎖・日誌・棒は取れないの表示へ倒れ、描く部品は呼ばれない", async () => {
  const doc = makeDoc();
  const { deps, calls } = makeDeps({ feeds: { ...FEEDS, uptimeCycles: new Error("down") } });
  await mountJournalPage(doc, deps);
  assert.equal(calls.chain.length, 0);
  assert.equal(calls.notes.length, 0);
  assert.equal(calls.bars.length, 0);
  assert.equal(calls.table.length, 0);
  assert.equal(doc.el("cycleChain").textContent, t("journal.page.feedFailed", "en"));
  assert.equal(doc.el("journalNotes").textContent, t("journal.page.feedFailed", "en"));
  assert.equal(doc.el("cycleDetail").textContent, t("journal.page.feedFailed", "en"));
  assert.equal(doc.el("cycleCount").textContent, "—");
  assert.equal(calls.strip.length, 0);
  assert.equal(doc.el("stripMessage").textContent, t("journal.page.feedFailed", "en"));
});

test("(帯) 取れる: 日の帯に直近 90 日・残りの日・cycle の始まりを渡し、累積の線を同じ幅で描く", async () => {
  const doc = makeDoc();
  const { deps, calls } = makeDeps();
  await mountJournalPage(doc, deps);
  assert.equal(calls.strip.length, 1);
  const { svg, options } = calls.strip[0];
  assert.equal(svg, doc.el("strip"));
  assert.equal(options.days.length, 90);
  assert.ok(Number.isInteger(options.futureDayCount));
  assert.ok(Array.isArray(options.cycleStarts) && options.cycleStarts.length > 0);
  assert.equal(typeof options.onSelect, "function");
  assert.equal(calls.band[0].svg, doc.el("uptimeBand"));
  assert.ok(calls.band[0].band.widthPx > 0);
  assert.ok(calls.band[0].band.segments.length > 0);
  assert.equal(doc.el("stripMessage").textContent, "");
  assert.match(doc.el("seriousDays").textContent, /\d/);
});

test("(帯) 狭い画面は直近 30 日。重い日の 1 行は 90 日の数のまま", async () => {
  const wide = makeDeps();
  const wideDoc = makeDoc();
  await mountJournalPage(wideDoc, wide.deps);
  const narrow = makeDeps({ isNarrow: true });
  const narrowDoc = makeDoc();
  await mountJournalPage(narrowDoc, narrow.deps);
  assert.equal(narrow.calls.strip[0].options.days.length, MOBILE_STRIP_DAYS);
  assert.equal(narrowDoc.el("seriousDays").textContent, wideDoc.el("seriousDays").textContent);
});

test("(帯) feed が 1 本でも取れない: 帯は描かず取れないの表示。鎖と日誌は描く（互いに倒れない）", async () => {
  for (const name of ["validator", "uptimeRecent", "nodeHealthRecent", "anchorHistory"]) {
    const doc = makeDoc();
    const { deps, calls } = makeDeps({ feeds: { ...FEEDS, [name]: new Error("down") } });
    await mountJournalPage(doc, deps);
    assert.equal(calls.strip.length, 0, name);
    assert.equal(doc.el("stripMessage").textContent, t("journal.page.feedFailed", "en"), name);
    assert.equal(calls.chain.length, 1, name);
    assert.equal(calls.bars.length, 1, name);
  }
});

test("(P3) 日を選ぶと、日付・状態・peer 数・累積の稼働が読み出しの 1 か所にだけ出る（日本語も）", async () => {
  for (const lang of ["en", "ja"]) {
    const doc = makeDoc({ lang });
    const { deps, calls } = makeDeps();
    await mountJournalPage(doc, deps);
    const { options } = calls.strip[0];
    const index = options.days.findIndex((day) => day.dateUtc === "2026-10-09");
    const before = new Map(doc.all().map((element) => [element, element.writes]));
    options.onSelect(options.days[index], index);
    const changed = doc.all().filter((element) => element.writes !== before.get(element));
    assert.deepEqual(changed, [doc.el("readout")], lang);
    const text = doc.el("readout").textContent;
    const day = options.days[index];
    assert.ok(text.includes(day.dateUtc), lang);
    assert.ok(text.includes(String(day.peerCount)), lang);
    assert.ok(text.includes(t(`strip.day.${day.state}`, lang)), lang);
    assert.match(text, /\d+\.\d+%/, lang);
  }
});

test("(帯) 窓の幅が狭い・広いを跨いだ時だけ、前の帯を外して作り直す", async () => {
  const doc = makeDoc();
  const { deps, calls, setNarrow } = makeDeps();
  await mountJournalPage(doc, deps);
  const resize = calls.resize.find((r) => r.type === "resize").handler;
  resize();
  assert.equal(calls.strip.length, 1);
  setNarrow(true);
  resize();
  assert.equal(calls.destroyed, 1);
  assert.equal(calls.strip.length, 2);
  assert.equal(calls.strip[1].options.days.length, MOBILE_STRIP_DAYS);
  assert.equal(calls.band.length, 2);
});

test("(棒) 閉じた cycle の棒と表: 同じ cycles・軸の下は報酬の基準・字の値を添える", async () => {
  const doc = makeDoc();
  const { deps, calls } = makeDeps();
  await mountJournalPage(doc, deps);
  const { svg, model } = calls.bars[0];
  assert.equal(svg, doc.el("cycleBars"));
  assert.equal(model.floorPct, REWARD_UPTIME_PCT);
  assert.deepEqual(model.cycles.map((c) => c.cycleNumber), FEEDS.uptimeCycles.cycles.map((c) => c.cycle_n));
  assert.ok(model.cycles.every((c) => c.isCurrent === false && /%$/.test(c.valueText)));
  assert.ok(model.label.length > 0 && model.description.includes(String(model.cycles.length)));
  assert.equal(calls.table[0].tbody, doc.el("cycleTable"));
  assert.equal(calls.table[0].cycles, model.cycles);
});

test("(棒) 矢印・Home・End で cycle を選ぶと、その中身を開く（刻印の tx・障害の有無・障害の記録の道）", async () => {
  const doc = makeDoc();
  const { deps, calls } = makeDeps();
  await mountJournalPage(doc, deps);
  const press = (key) => { let prevented = false; doc.el("cycleBars").listeners.keydown({ key, preventDefault() { prevented = true; } }); return prevented; };
  assert.equal(press("End"), true);
  assert.equal(press("ArrowLeft"), true);
  assert.equal(press("Home"), true);
  assert.equal(press("a"), false);
  const numbers = calls.detail.map((c) => c.detail.cycle.cycle_n);
  assert.deepEqual(numbers, [6, 5, 1]);
  const [six, five, one] = calls.detail.map((c) => c.detail);
  assert.equal(calls.detail[0].root, doc.el("cycleDetail"));
  assert.equal(five.hasIncident, true);
  assert.equal(six.hasIncident, false);
  assert.equal(five.incidentsUrl, INCIDENTS_URL);
  assert.equal(one.anchorTxId, null);
  assert.equal(typeof six.anchorTxId === "string" || six.anchorTxId === null, true);
});

test("(棒) 棒を押すと、押した棒の cycle の中身を開く・棒の外を押しても何もしない", async () => {
  const doc = makeDoc();
  const bars = FEEDS.uptimeCycles.cycles.map((cycle) => ({ cycle_n: cycle.cycle_n }));
  doc.el("cycleBars").bars = bars;
  const { deps, calls } = makeDeps();
  await mountJournalPage(doc, deps);
  doc.el("cycleBars").listeners.click({ target: bars[2] });
  doc.el("cycleBars").listeners.click({ target: { other: true } });
  assert.deepEqual(calls.detail.map((c) => c.detail.cycle.cycle_n), [3]);
});

test("部品を付ける要素が無いページ: 例外を投げず、取れる所だけ付ける", async () => {
  const doc = makeDoc({ missing: ["liveStatus", "strip", "uptimeBand", "readout", "seriousDays", "stripMessage", "cycleCount", "medianUptime", "cycleBars", "cycleTable", "cycleDetail"] });
  const { deps, calls } = makeDeps();
  await mountJournalPage(doc, deps);
  assert.equal(calls.live.length, 0);
  assert.equal(calls.strip.length, 0);
  assert.equal(calls.bars.length, 0);
  assert.equal(calls.chain.length, 1);
});

test("入口は canvas を使わない（日の帯は SVG の createDayStrip）", () => {
  const source = readFileSync(join(HERE, "..", "..", "site", "assets", "js", "page-journal.js"), "utf8");
  assert.doesNotMatch(source, /canvas|css-palette/);
  assert.match(source, /createDayStrip/);
});

// ---------- 型（journal.njk の en・ja）を Nunjucks だけで描いて照らす（Eleventy の build は走らせない）----------
test("型: 入口が付ける要素が全て在り、障害の記録の道は言語ごと・凡例は帯の下・インラインの style が 0", async () => {
  const { default: nunjucks } = await import("nunjucks");
  const { translateKey, pageUrlFor } = await import("../../eleventy.config.mjs");
  const { default: pages } = await import("../../site/_data/pages.js");
  const { default: i18n } = await import("../../site/_data/i18n.js");
  const env = new nunjucks.Environment(new nunjucks.FileSystemLoader(join(HERE, "..", "..", "site", "_includes")), { autoescape: true });
  env.addFilter("t", function (key) { return translateKey(i18n, this.ctx.lang, key); });
  env.addFilter("pageUrl", function (slug, lang) { return pageUrlFor(pages, slug, lang ?? this.ctx.lang); });
  for (const lang of ["en", "ja"]) {
    const source = readFileSync(join(HERE, "..", "..", "site", "content", lang, "journal.njk"), "utf8")
      .replace(/^---[\s\S]*?---\n/, "").replace(/{%\s*include[^%]*%}/g, "");
    const html = env.renderString(source, { lang });
    for (const selector of Object.values(JOURNAL_SELECTORS)) {
      if (selector === JOURNAL_SELECTORS.liveStatus) continue; // live-status.njk の中（include）
      const needle = selector.slice(1, -1).replace(/='([^']*)'/, '="$1"');
      assert.ok(html.includes(needle), `${lang}: ${selector}`);
    }
    assert.ok(html.includes(`data-incidents-url="${pageUrlFor(pages, "incidents", lang)}"`), lang);
    assert.ok(html.indexOf("data-day-strip") < html.indexOf("day-strip-legend"), lang);
    assert.ok(html.indexOf("data-strip-readout") < html.indexOf("data-day-strip"), `${lang}: 読み出しは帯の上`);
    assert.equal((html.match(/class="day-strip-legend__item"/g) ?? []).length, 6, lang);
    assert.doesNotMatch(html, /style=|<style|glyph|<canvas/, lang);
    assert.ok(html.includes("data-draw"), lang);
  }
});
