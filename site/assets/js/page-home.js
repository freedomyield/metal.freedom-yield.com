// ホームの入口（Controller。設計書 6.4・6.5・6.7・7.3）。どの部品をどの要素に付けるかだけ。
// 取得は fetchFeed、計算は model の部品、描くのは表示の部品。取れない・色が読めない時は描かずに「取れない」を出す。

import { NARROW_VIEWPORT_MAX_PX } from "./constants.js";
import { deriveLiveState, deriveOperatingDays } from "./derived-values.js";
import { fetchFeed, readPointer } from "./feed-client.js";
import { formatPercent } from "./format.js";
import { detectLang, t } from "./i18n.js";
import { mountLiveStatus } from "./live-status.js";
import { buildFacets, countAnchors, firstAnchoredCycle } from "./prism-model.js";
import { createPrism as createStaticPrism } from "./prism-static.js";
import { loadPrismRenderer } from "./prism-loader.js";
import { mountPrismCards } from "./prism-cards.js";
import { readPalette } from "./css-palette.js";
import { buildStripModel, DAY_STATES } from "./record-strip-model.js";
import { buildFieldLayout } from "./glyph-field-layout.js";
import { createGlyphField } from "./glyph-field.js";
import { buildUptimeBandPath, renderUptimeBand } from "./uptime-band.js";
import { openSourceDrawer, renderSourceValues } from "./source-drawer.js";
import { renderGlyphFieldTable } from "./glyph-field-table.js";

// 型（site/content/{en,ja}/index.njk）と組の印。型の試験もこの表を読む。
export const HOME_SELECTORS = Object.freeze({
  liveStatus: "[data-live-status]",
  prismArea: "[data-home-prism-area]",
  prismCanvas: "[data-home-prism]",
  prismCards: "[data-home-prism-cards]",
  prismStatus: "[data-home-prism-status]",
  stripArea: "[data-home-strip-area]",
  glyphCanvas: "[data-home-glyph-field]",
  uptimeBand: "[data-home-uptime-band]",
  stripReadout: "[data-home-strip-readout]",
  stripStatus: "[data-home-strip-status]",
  stripTable: "[data-home-strip-table]",
  stripTableBody: "[data-home-strip-table-body]",
  seriousDays: "[data-home-serious-days]",
  figureUptime: "[data-home-figure-uptime]",
  figureOperatingDays: "[data-home-figure-operating-days]",
  figureAnchorCount: "[data-home-figure-anchor-count]",
  figureAnchoredSince: "[data-home-figure-anchored-since]",
});

const PRISM_FEEDS = Object.freeze(["uptimeCycles", "anchorHistory", "validator"]);
const STRIP_FEEDS = Object.freeze(["uptimeCycles", "uptimeRecent", "nodeHealthRecent", "anchorHistory", "validator"]);
const DASH = "—";
const UNAVAILABLE_STATE = "unavailable";
const SOURCE_VALUE_SELECTOR = "button.source-value";
const REDUCED_MOTION_QUERY = "(prefers-reduced-motion: reduce)";
const NARROW_QUERY = `(max-width: ${NARROW_VIEWPORT_MAX_PX}px)`;
const MILLISECONDS_PER_SECOND = 1000;
const CYCLES_POINTER = "/cycles";

const DEFAULT_PARTS = Object.freeze({
  mountLiveStatus, createStaticPrism, loadPrismRenderer, mountPrismCards, readPalette,
  createGlyphField, renderUptimeBand, renderSourceValues, openSourceDrawer, renderGlyphFieldTable,
});

// 状態の知らせ（live-status）は水晶より先に届くことも、水晶が入れ替わる最中に届くこともある。最後の状態を持ち、水晶が付いたら渡す。
function createLiveStateRelay() {
  let lastState = null;
  let sink = null;
  return {
    push(state) {
      lastState = state;
      sink?.(state);
    },
    attach(nextSink) {
      sink = nextSink;
      if (lastState !== null) sink(lastState);
    },
  };
}

function readNowUnix() {
  return Math.floor(Date.now() / MILLISECONDS_PER_SECOND);
}

function matchesMedia(query) {
  return typeof globalThis.matchMedia === "function" && globalThis.matchMedia(query).matches;
}

// three は最初の表示の後に読む（load の後、手の空いた時。設計書 6.9）。
function scheduleAfterLoadIdle(task) {
  const runIdle = () => (typeof globalThis.requestIdleCallback === "function"
    ? globalThis.requestIdleCallback(() => task())
    : globalThis.setTimeout(task, 0));
  if (globalThis.document?.readyState === "complete") runIdle();
  else globalThis.addEventListener("load", runIdle, { once: true });
}

// 名 → 値。取れなかった feed は値を持たない（Map に入れない）。
async function loadFeeds(names, fetchFeedImpl) {
  const settled = await Promise.allSettled(names.map((name) => fetchFeedImpl(name)));
  return new Map(names.flatMap((name, i) => (settled[i].status === "fulfilled" ? [[name, settled[i].value]] : [])));
}

function hasAll(feeds, names) {
  return names.every((name) => feeds.has(name));
}

function markUnavailable(area, statusEl, lang) {
  area.dataset.state = UNAVAILABLE_STATE;
  statusEl.textContent = t("home.unavailable", lang);
}

// 矢印は端で止まる。Home・End は端へ。それ以外のキー・列が無い時は null。
export function nextDayIndex(key, currentIndex, count) {
  if (count <= 0) return null;
  const last = count - 1;
  if (key === "Home") return 0;
  if (key === "End") return last;
  if (key === "ArrowLeft") return Math.max(0, currentIndex - 1);
  if (key === "ArrowRight") return Math.min(last, currentIndex + 1);
  return null;
}

// なぞった日の 1 行。稼働はその日の「この cycle の累積」の値（無ければ —）。
export function buildDayReadout(column, stripModel, lang) {
  const cumulative = Array.isArray(stripModel?.cumulative) ? stripModel.cumulative : [];
  const point = cumulative.find((entry) => entry.dateUtc === column.dateUtc);
  const stateKey = Object.values(DAY_STATES).includes(column.state) ? column.state : DAY_STATES.UNKNOWN;
  const detail = t("strip.dayDetail", lang, {
    date: column.dateUtc,
    uptime: formatPercent(point?.uptimePct, lang),
    peers: Number.isFinite(column.peerCount) ? column.peerCount : DASH,
  });
  return `${detail} (${t(`strip.day.${stateKey}`, lang)})`;
}

// 2D の絵で描き切り、WebGL に替える時・失う時は新しい canvas に描き直す（1 つの canvas に 2 つの context は持てない）。
function mountPrismSlot(firstCanvas, options, parts) {
  let canvas = firstCanvas;
  let current = null;
  let selected = null;
  let lastLiveState = null;
  function replaceWith(create) {
    current?.destroy();
    current = null;
    const fresh = canvas.cloneNode(false);
    canvas.replaceWith(fresh);
    canvas = fresh;
    current = create(fresh);
    if (selected !== null) current.select(selected);
    if (lastLiveState !== null) current.setLiveState(lastLiveState);
  }
  const createStatic = (target) => parts.createStaticPrism(target, options);
  current = createStatic(canvas);
  return {
    remember(cycleNumber) { selected = cycleNumber; },
    select(cycleNumber) { selected = cycleNumber; current?.select(cycleNumber); },
    setLiveState(state) { lastLiveState = state; current?.setLiveState(state); },
    async upgrade() {
      const renderer = await parts.loadPrismRenderer();
      if (renderer.kind !== "webgl") return;
      const onContextLost = () => replaceWith(createStatic);
      try {
        replaceWith((target) => renderer.createPrism(target, { ...options, onContextLost }));
      } catch {
        replaceWith(createStatic);
      }
    },
  };
}

function mountPrismArea(doc, context) {
  const { lang, feeds, palette, parts, env, liveStateRelay } = context;
  const el = (key) => doc.querySelector(HOME_SELECTORS[key]);
  if (palette === null || !hasAll(feeds, PRISM_FEEDS)) {
    markUnavailable(el("prismArea"), el("prismStatus"), lang);
    return;
  }
  const facets = buildFacets(readPointer(feeds.get("uptimeCycles"), CYCLES_POINTER), feeds.get("anchorHistory"), feeds.get("validator"));
  const liveState = deriveLiveState(feeds.get("validator"), env.nowUnix).state;
  let cards = null;
  const onSelect = (cycleNumber) => { slot.remember(cycleNumber); cards?.select(cycleNumber); };
  const options = { facets, liveState, palette, lang, isReducedMotion: env.isReducedMotion, onSelect };
  const slot = mountPrismSlot(el("prismCanvas"), options, parts);
  liveStateRelay.attach((state) => slot.setLiveState(state));
  const cardsRoot = el("prismCards");
  cards = parts.mountPrismCards(cardsRoot, facets, lang, { onPick: (cycleNumber) => slot.select(cycleNumber) });
  cardsRoot.addEventListener("click", (event) => {
    const button = event.target?.closest?.(SOURCE_VALUE_SELECTOR);
    if (button) parts.openSourceDrawer(button);
  });
  env.scheduleIdle(() => slot.upgrade());
}

function measureStrip(canvas, svg, isNarrow) {
  const canvasRect = canvas.getBoundingClientRect();
  const svgRect = svg.getBoundingClientRect();
  return {
    field: { widthPx: Math.max(1, canvasRect.width), heightPx: Math.max(1, canvasRect.height), isNarrow },
    band: { widthPx: Math.max(1, svgRect.width), heightPx: Math.max(1, svgRect.height), isNarrow },
  };
}

function mountStripArea(doc, context) {
  const { lang, feeds, palette, parts, env } = context;
  const el = (key) => doc.querySelector(HOME_SELECTORS[key]);
  if (palette === null || !hasAll(feeds, STRIP_FEEDS)) {
    markUnavailable(el("stripArea"), el("stripStatus"), lang);
    return;
  }
  const stripModel = buildStripModel(Object.fromEntries(STRIP_FEEDS.map((name) => [name, feeds.get(name)])), env.nowUnix);
  const canvas = el("glyphCanvas");
  const size = measureStrip(canvas, el("uptimeBand"), env.isNarrow);
  const layout = buildFieldLayout(stripModel, size.field);
  parts.renderUptimeBand(el("uptimeBand"), buildUptimeBandPath(stripModel, size.band));
  let pickedIndex = layout.columns.length - 1;
  const readout = el("stripReadout");
  const onSelect = (column) => { pickedIndex = column.index; readout.textContent = buildDayReadout(column, stripModel, lang); };
  const field = parts.createGlyphField(canvas, { layout, palette, lang, isReducedMotion: env.isReducedMotion, onSelect });
  canvas.addEventListener("keydown", (event) => {
    const next = nextDayIndex(event.key, pickedIndex, layout.columns.length);
    if (next === null) return;
    event.preventDefault();
    field.selectDay(next);
  });
  el("seriousDays").textContent = t("strip.seriousDays90", lang, { n: layout.seriousDayCount90 });
  mountStripTable(doc, stripModel, context);
}

// 「表で見る」: 開いた時に 1 度だけ、帯と同じ model から描く（取得を増やさない）。
function mountStripTable(doc, stripModel, { lang, parts }) {
  const details = doc.querySelector(HOME_SELECTORS.stripTable);
  let isDrawn = false;
  details.addEventListener("toggle", () => {
    if (!details.open || isDrawn) return;
    isDrawn = true;
    parts.renderGlyphFieldTable(doc.querySelector(HOME_SELECTORS.stripTableBody), stripModel, { lang, t, document: doc });
  });
}

function writeFigure(button, value) {
  button.textContent = Number.isFinite(value) ? String(value) : DASH;
}

function mountFigures(doc, context) {
  const { lang, feeds, parts, env } = context;
  const el = (key) => doc.querySelector(HOME_SELECTORS[key]);
  parts.renderSourceValues(el("figureUptime"), lang);
  const cycles = readPointer(feeds.get("uptimeCycles"), CYCLES_POINTER);
  const anchors = feeds.get("anchorHistory");
  writeFigure(el("figureOperatingDays"), deriveOperatingDays(cycles, env.nowUnix));
  writeFigure(el("figureAnchorCount"), anchors === undefined ? null : countAnchors(anchors));
  const firstCycle = anchors === undefined ? null : firstAnchoredCycle(anchors);
  el("figureAnchoredSince").textContent = firstCycle === null ? "" : t("home.figure.anchoredSince", lang, { n: firstCycle });
  for (const key of ["figureOperatingDays", "figureAnchorCount"]) {
    el(key).addEventListener("click", () => parts.openSourceDrawer(el(key)));
  }
}

function readPaletteOrNull(doc, parts) {
  try {
    return parts.readPalette(doc.documentElement);
  } catch {
    return null;
  }
}

export async function mountHomePage(doc, {
  lang = detectLang(doc),
  parts = DEFAULT_PARTS,
  fetchFeedImpl = fetchFeed,
  nowUnixImpl = readNowUnix,
  isReducedMotion = matchesMedia(REDUCED_MOTION_QUERY),
  isNarrow = matchesMedia(NARROW_QUERY),
  scheduleIdle = scheduleAfterLoadIdle,
} = {}) {
  const liveStateRelay = createLiveStateRelay();
  parts.mountLiveStatus(doc.querySelector(HOME_SELECTORS.liveStatus), lang, {
    onStateChange: (liveState) => liveStateRelay.push(liveState.state),
  });
  const feeds = await loadFeeds(STRIP_FEEDS, fetchFeedImpl);
  const env = { nowUnix: nowUnixImpl(), isReducedMotion, isNarrow, scheduleIdle };
  const context = { lang, feeds, palette: readPaletteOrNull(doc, parts), parts, env, liveStateRelay };
  mountFigures(doc, context);
  mountPrismArea(doc, context);
  mountStripArea(doc, context);
}

if (typeof globalThis.document !== "undefined" && globalThis.document.body?.dataset.page === "home") {
  mountHomePage(globalThis.document);
}
