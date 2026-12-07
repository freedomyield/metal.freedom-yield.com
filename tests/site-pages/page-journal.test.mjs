// 運用の記録のページの入口（page-journal.js）の試験。偽の DOM と偽の feed で、
// 「どの部品が正しい要素と JSON で呼ばれるか」「feed が取れない時に取れないの表示へ倒れるか」だけを見る。
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import { t } from "../../site/assets/js/i18n.js";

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
const PALETTE = { ink: "#000000" };

function makeElement(name) {
  return {
    name, textContent: "", attrs: {}, listeners: {}, clientWidth: 900, clientHeight: 320,
    setAttribute(k, v) { this.attrs[k] = String(v); },
    addEventListener(type, handler) { this.listeners[type] = handler; },
  };
}

function makeDoc({ lang = "en", missing = [] } = {}) {
  const elements = new Map(Object.entries(JOURNAL_SELECTORS).map(([key, selector]) => [selector, makeElement(key)]));
  for (const key of missing) elements.delete(JOURNAL_SELECTORS[key]);
  return { documentElement: { lang }, querySelector: (selector) => elements.get(selector) ?? null, el: (key) => elements.get(JOURNAL_SELECTORS[key]) };
}

// 呼ばれた記録を残す偽の部品の束。feeds の値が Error なら、その feed は取れない。
function makeDeps(overrides = {}) {
  const calls = { chain: [], notes: [], sources: [], field: [], band: [], live: [], layouts: [], resize: [], selected: [] };
  const fields = [];
  const deps = {
    fetchFeedImpl: async (name) => { const v = (overrides.feeds ?? FEEDS)[name]; if (v instanceof Error) throw v; return v; },
    renderCycleChainImpl: (...args) => calls.chain.push(args),
    renderJournalNotesImpl: (...args) => calls.notes.push(args),
    renderSourceValuesImpl: async (...args) => calls.sources.push(args),
    mountLiveStatusImpl: (...args) => calls.live.push(args),
    readPaletteImpl: () => { if (overrides.paletteError) throw new Error("palette"); return PALETTE; },
    createGlyphFieldImpl: (canvas, options) => {
      calls.field.push({ canvas, options });
      const field = { setLayout: (layout) => calls.layouts.push(layout), selectDay: (index) => calls.selected.push(index), destroy() {} };
      fields.push(field);
      return field;
    },
    renderUptimeBandImpl: (svg, band) => calls.band.push({ svg, band }),
    readViewportImpl: () => ({ isNarrow: overrides.isNarrow ?? false, isReducedMotion: overrides.isReducedMotion ?? false }),
    nowUnixImpl: () => NOW_UNIX,
    windowImpl: { addEventListener: (type, handler) => calls.resize.push({ type, handler }) },
  };
  return { deps, calls };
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

test("uptimeCycles が取れない: 鎖と日誌は取れないの表示へ倒れ、描く部品は呼ばれない", async () => {
  const doc = makeDoc();
  const { deps, calls } = makeDeps({ feeds: { ...FEEDS, uptimeCycles: new Error("down") } });
  await mountJournalPage(doc, deps);
  assert.equal(calls.chain.length, 0);
  assert.equal(calls.notes.length, 0);
  assert.equal(doc.el("cycleChain").textContent, t("journal.page.feedFailed", "en"));
  assert.equal(doc.el("journalNotes").textContent, t("journal.page.feedFailed", "en"));
  assert.equal(doc.el("cycleCount").textContent, "—");
  assert.equal(calls.field.length, 0);
  assert.equal(doc.el("stripMessage").textContent, t("journal.page.feedFailed", "en"));
});

test("記録の帯が取れる: canvas に layout と palette と lang を渡して付け、累積の線も描く", async () => {
  const doc = makeDoc();
  const { deps, calls } = makeDeps();
  await mountJournalPage(doc, deps);
  assert.equal(calls.field.length, 1);
  const { canvas, options } = calls.field[0];
  assert.equal(canvas, doc.el("canvas"));
  assert.equal(options.palette, PALETTE);
  assert.equal(options.lang, "en");
  assert.equal(options.isReducedMotion, false);
  assert.equal(options.layout.widthPx, 900);
  assert.equal(options.layout.heightPx, 320);
  assert.ok(options.layout.columns.length > 0);
  assert.equal(calls.band[0].svg, doc.el("uptimeBand"));
  assert.equal(doc.el("stripMessage").textContent, "");
  assert.match(doc.el("seriousDays").textContent, /\d/);
});

test("狭い画面は直近 30 日の layout・動きを止める設定は options に伝わる", async () => {
  const wide = makeDeps();
  await mountJournalPage(makeDoc(), wide.deps);
  const narrow = makeDeps({ isNarrow: true, isReducedMotion: true });
  await mountJournalPage(makeDoc(), narrow.deps);
  assert.ok(narrow.calls.field[0].options.layout.columns.length < wide.calls.field[0].options.layout.columns.length);
  assert.equal(narrow.calls.field[0].options.isReducedMotion, true);
});

test("帯の feed が 1 本でも取れない: 帯は描かず取れないの表示。鎖と日誌は描く（互いに倒れない）", async () => {
  for (const name of ["validator", "uptimeRecent", "nodeHealthRecent", "anchorHistory"]) {
    const doc = makeDoc();
    const { deps, calls } = makeDeps({ feeds: { ...FEEDS, [name]: new Error("down") } });
    await mountJournalPage(doc, deps);
    assert.equal(calls.field.length, 0, name);
    assert.equal(doc.el("stripMessage").textContent, t("journal.page.feedFailed", "en"), name);
    assert.equal(calls.chain.length, 1, name);
  }
});

test("palette が読めない: 色の無い絵を描かず、取れないの表示へ倒れる", async () => {
  const doc = makeDoc();
  const { deps, calls } = makeDeps({ paletteError: true });
  await mountJournalPage(doc, deps);
  assert.equal(calls.field.length, 0);
  assert.equal(doc.el("stripMessage").textContent, t("journal.page.feedFailed", "en"));
  assert.equal(calls.chain.length, 1);
});

test("日を選ぶと、日付・稼働・peer 数と日の状態が読み上げの 1 か所に出る（日本語も）", async () => {
  for (const lang of ["en", "ja"]) {
    const doc = makeDoc({ lang });
    const { deps, calls } = makeDeps();
    await mountJournalPage(doc, deps);
    const column = calls.field[0].options.layout.columns.at(-1);
    calls.field[0].options.onSelect(column);
    const text = doc.el("readout").textContent;
    assert.ok(text.includes(column.dateUtc), lang);
    assert.ok(text.includes(String(column.peerCount)), lang);
    assert.ok(text.includes(t(`strip.day.${column.state}`, lang)), lang);
  }
});

test("窓の大きさが変わる: 同じ canvas の大きさで layout を作り直して setLayout する", async () => {
  const doc = makeDoc();
  const { deps, calls } = makeDeps();
  await mountJournalPage(doc, deps);
  assert.equal(calls.resize[0].type, "resize");
  doc.el("canvas").clientWidth = 500;
  calls.resize[0].handler();
  assert.equal(calls.layouts.length, 1);
  assert.equal(calls.layouts[0].widthPx, 500);
});

test("部品を付ける要素が無いページ: 例外を投げず、取れる所だけ付ける", async () => {
  const doc = makeDoc({ missing: ["liveStatus", "canvas", "uptimeBand", "readout", "seriousDays", "stripMessage", "cycleCount", "medianUptime"] });
  const { deps, calls } = makeDeps();
  await mountJournalPage(doc, deps);
  assert.equal(calls.live.length, 0);
  assert.equal(calls.field.length, 0);
  assert.equal(calls.chain.length, 1);
});

test("キーボード: 左右の矢印・Home・End で日を選ぶ。端で止まり、他のキーは奪わない", async () => {
  const doc = makeDoc();
  const { deps, calls } = makeDeps();
  await mountJournalPage(doc, deps);
  const { options } = calls.field[0];
  const lastIndex = options.layout.columns.length - 1;
  options.onSelect(options.layout.columns[lastIndex]);
  const press = (key) => { let prevented = false; doc.el("canvas").listeners.keydown({ key, preventDefault() { prevented = true; } }); return prevented; };
  assert.equal(press("ArrowLeft"), true);
  assert.equal(press("Home"), true);
  assert.equal(press("End"), true);
  assert.deepEqual(calls.selected, [lastIndex - 1, 0, lastIndex]);
  options.onSelect(options.layout.columns[lastIndex]);
  press("ArrowRight");
  assert.equal(calls.selected.at(-1), lastIndex);
  assert.equal(press("a"), false);
  assert.equal(calls.selected.length, 4);
});
