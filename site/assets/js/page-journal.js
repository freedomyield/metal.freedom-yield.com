// 運用の記録のページの入口（設計書 5.2・6.5・7.3）。「どの部品をどの要素に付けるか」だけを決める。
// 取得は feed-client.js の fetchFeed だけ・計算は model の部品だけ。feed が取れない時は取れないの表示へ倒れる。
import { buildFieldLayout } from "./glyph-field-layout.js";
import { createGlyphField } from "./glyph-field.js";
import { readPalette } from "./css-palette.js";
import { detectLang, t } from "./i18n.js";
import { fetchFeed } from "./feed-client.js";
import { formatPercent } from "./format.js";
import { renderCycleChain, renderJournalNotes } from "./journal-view.js";
import { summarizeCycles } from "./journal-model.js";
import { mountLiveStatus } from "./live-status.js";
import { NARROW_VIEWPORT_MAX_PX } from "./constants.js";
import { buildStripModel } from "./record-strip-model.js";
import { renderSourceValues } from "./source-drawer.js";
import { buildUptimeBandPath, renderUptimeBand } from "./uptime-band.js";

// 部品を付ける要素の場所（journal.njk の data- 属性。ここが正本）。
export const JOURNAL_SELECTORS = Object.freeze({
  liveStatus: "[data-live-status]",
  canvas: "[data-glyph-canvas]",
  uptimeBand: "[data-uptime-band]",
  readout: "[data-strip-readout]",
  seriousDays: "[data-serious-days]",
  stripMessage: "[data-strip-message]",
  cycleChain: "[data-cycle-chain]",
  journalNotes: "[data-journal-notes]",
  cycleCount: "[data-journal-field='cycleCount']",
  medianUptime: "[data-journal-field='medianUptime']",
});

const DASH = "—";
const FEED_FAILED_KEY = "journal.page.feedFailed";
const STRIP_FEED_NAMES = Object.freeze(["validator", "uptimeRecent", "uptimeCycles", "nodeHealthRecent", "anchorHistory"]);

function readViewport(windowImpl) {
  const query = (text) => Boolean(windowImpl.matchMedia?.(text).matches);
  return {
    isNarrow: query(`(max-width: ${NARROW_VIEWPORT_MAX_PX}px)`),
    isReducedMotion: query("(prefers-reduced-motion: reduce)"),
  };
}

function defaultDeps() {
  const windowImpl = globalThis.window;
  return {
    fetchFeedImpl: fetchFeed,
    renderCycleChainImpl: renderCycleChain,
    renderJournalNotesImpl: renderJournalNotes,
    renderSourceValuesImpl: renderSourceValues,
    mountLiveStatusImpl: mountLiveStatus,
    readPaletteImpl: () => readPalette(),
    createGlyphFieldImpl: createGlyphField,
    renderUptimeBandImpl: renderUptimeBand,
    readViewportImpl: () => readViewport(windowImpl),
    nowUnixImpl: () => Math.floor(Date.now() / 1000),
    windowImpl,
  };
}

// 全ての feed を別々に取り、取れなかった物は Error のまま返す（1 本の失敗が他を止めない）。
async function loadFeeds(fetchFeedImpl) {
  const settled = await Promise.allSettled(STRIP_FEED_NAMES.map((name) => fetchFeedImpl(name)));
  return Object.fromEntries(settled.map((result, index) => [
    STRIP_FEED_NAMES[index],
    result.status === "fulfilled" ? result.value : new Error(`feed ${STRIP_FEED_NAMES[index]} unavailable`),
  ]));
}

const isFailed = (feed) => feed instanceof Error;

function writeText(element, text) {
  if (element) element.textContent = text;
}

function fillSummary(doc, cyclesDoc) {
  const { count, medianUptimeText } = summarizeCycles(cyclesDoc.cycles);
  writeText(doc.querySelector(JOURNAL_SELECTORS.cycleCount), String(count));
  writeText(doc.querySelector(JOURNAL_SELECTORS.medianUptime), medianUptimeText);
}

async function mountCycles(doc, feeds, deps, lang) {
  const chainRoot = doc.querySelector(JOURNAL_SELECTORS.cycleChain);
  const notesRoot = doc.querySelector(JOURNAL_SELECTORS.journalNotes);
  if (isFailed(feeds.uptimeCycles)) {
    writeText(chainRoot, t(FEED_FAILED_KEY, lang));
    writeText(notesRoot, t(FEED_FAILED_KEY, lang));
    writeText(doc.querySelector(JOURNAL_SELECTORS.cycleCount), DASH);
    writeText(doc.querySelector(JOURNAL_SELECTORS.medianUptime), DASH);
    return;
  }
  const context = { lang, t };
  if (chainRoot) deps.renderCycleChainImpl(chainRoot, feeds.uptimeCycles, context);
  if (notesRoot) deps.renderJournalNotesImpl(notesRoot, feeds.uptimeCycles, context);
  fillSummary(doc, feeds.uptimeCycles);
  await deps.renderSourceValuesImpl(doc, lang);
}

// 選んだ日を 1 行で読み上げる。日の状態の言葉を添える（色だけで伝えない）。
function describeDay(column, stripModel, lang) {
  const cumulativeRow = stripModel.cumulative.find((row) => row.dateUtc === column.dateUtc);
  const detail = t("strip.dayDetail", lang, {
    date: column.dateUtc,
    uptime: cumulativeRow ? formatPercent(cumulativeRow.uptimePct, lang) : DASH,
    peers: column.peerCount === null ? DASH : String(column.peerCount),
  });
  return `${detail} (${t(`strip.day.${column.state}`, lang)})`;
}

function measureLayout(canvas, stripModel, viewport) {
  return buildFieldLayout(stripModel, { widthPx: canvas.clientWidth, heightPx: canvas.clientHeight, isNarrow: viewport.isNarrow });
}

function drawBand(doc, stripModel, layout, viewport, deps) {
  const svg = doc.querySelector(JOURNAL_SELECTORS.uptimeBand);
  if (!svg) return;
  deps.renderUptimeBandImpl(svg, buildUptimeBandPath(stripModel, {
    widthPx: layout.widthPx, heightPx: svg.clientHeight, isNarrow: viewport.isNarrow,
  }));
}

// 矢印・Home・End で日を選ぶ（設計書 6.9）。選ぶのは glyph-field の selectDay で、読み上げは onSelect が出す。
function bindDayKeys(canvas, field, readLastIndex, readSelectedIndex) {
  canvas.addEventListener("keydown", (event) => {
    const targets = { ArrowLeft: readSelectedIndex() - 1, ArrowRight: readSelectedIndex() + 1, Home: 0, End: readLastIndex() };
    if (!Object.hasOwn(targets, event.key)) return;
    event.preventDefault();
    field.selectDay(Math.min(readLastIndex(), Math.max(0, targets[event.key])));
  });
}

function mountStripParts(doc, canvas, stripModel, deps, lang) {
  const viewport = deps.readViewportImpl();
  let layout = measureLayout(canvas, stripModel, viewport);
  let selectedIndex = -1;
  const readout = doc.querySelector(JOURNAL_SELECTORS.readout);
  const field = deps.createGlyphFieldImpl(canvas, {
    layout,
    palette: deps.readPaletteImpl(),
    lang,
    isReducedMotion: viewport.isReducedMotion,
    onSelect: (column) => {
      selectedIndex = column.index;
      writeText(readout, describeDay(column, stripModel, lang));
    },
  });
  bindDayKeys(canvas, field, () => layout.columns.length - 1, () => selectedIndex);
  drawBand(doc, stripModel, layout, viewport, deps);
  writeText(doc.querySelector(JOURNAL_SELECTORS.seriousDays), t("strip.seriousDays90", lang, { n: layout.seriousDayCount90 }));
  deps.windowImpl?.addEventListener("resize", () => {
    const nextViewport = deps.readViewportImpl();
    layout = measureLayout(canvas, stripModel, nextViewport);
    field.setLayout(layout);
    drawBand(doc, stripModel, layout, nextViewport, deps);
  });
}

function mountStrip(doc, feeds, deps, lang) {
  const canvas = doc.querySelector(JOURNAL_SELECTORS.canvas);
  if (!canvas) return;
  const message = doc.querySelector(JOURNAL_SELECTORS.stripMessage);
  try {
    if (STRIP_FEED_NAMES.some((name) => isFailed(feeds[name]))) throw new Error("strip feed unavailable");
    const stripModel = buildStripModel(feeds, deps.nowUnixImpl());
    mountStripParts(doc, canvas, stripModel, deps, lang);
    writeText(message, "");
  } catch {
    writeText(message, t(FEED_FAILED_KEY, lang));
  }
}

export async function mountJournalPage(doc, overrides = {}) {
  const deps = { ...defaultDeps(), ...overrides };
  const lang = detectLang(doc);
  const liveStatus = doc.querySelector(JOURNAL_SELECTORS.liveStatus);
  if (liveStatus) deps.mountLiveStatusImpl(liveStatus, lang);
  const feeds = await loadFeeds(deps.fetchFeedImpl);
  mountStrip(doc, feeds, deps, lang);
  await mountCycles(doc, feeds, deps, lang);
}

if (globalThis.document?.documentElement) mountJournalPage(globalThis.document);
