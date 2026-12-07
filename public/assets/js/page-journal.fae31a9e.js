// 運用の記録のページの入口（設計書 5.2・6.5・7.3）。「どの部品をどの要素に付けるか」だけを決める。
// 取得は feed-client.js の fetchFeed だけ・計算は model の部品だけ。feed が取れない時は取れないの表示へ倒れる。
import { createDayStrip } from "./day-strip.642d9198.js";
import { renderCycleBars, renderCycleTable } from "./cycle-bars.571e0d4f.js";
import { detectLang, t } from "./i18n.4745edf4.js";
import { fetchFeed } from "./feed-client.1c8d719e.js";
import { formatPercent } from "./format.4485b4bb.js";
import { renderCycleChain, renderCycleDetail, renderJournalNotes } from "./journal-view.ec9fb069.js";
import { summarizeCycles } from "./journal-model.9664ea95.js";
import { mountLiveStatus } from "./live-status.5fb1145d.js";
import { NARROW_VIEWPORT_MAX_PX, REWARD_UPTIME_PCT } from "./constants.6d7ff6b4.js";
import { buildStripModel, hasSeriousDayInPeriod, planDayStrip } from "./record-strip-model.0aa87f54.js";
import { renderSourceValues } from "./source-drawer.135eeb75.js";
import { buildDayStripUptimeBand, renderUptimeBand } from "./uptime-band.24b08096.js";

// 部品を付ける要素の場所（journal.njk の data- 属性。ここが正本）。
export const JOURNAL_SELECTORS = Object.freeze({
  liveStatus: "[data-live-status]",
  strip: "[data-day-strip]",
  uptimeBand: "[data-uptime-band]",
  readout: "[data-strip-readout]",
  seriousDays: "[data-serious-days]",
  stripMessage: "[data-strip-message]",
  cycleBars: "[data-cycle-bars]",
  cycleTable: "[data-cycle-table]",
  cycleDetail: "[data-cycle-detail]",
  cycleChain: "[data-cycle-chain]",
  journalNotes: "[data-journal-notes]",
  cycleCount: "[data-journal-field='cycleCount']",
  medianUptime: "[data-journal-field='medianUptime']",
});

const DASH = "—";
const FEED_FAILED_KEY = "journal.page.feedFailed";
const STRIP_FEED_NAMES = Object.freeze(["validator", "uptimeRecent", "uptimeCycles", "nodeHealthRecent", "anchorHistory"]);
const CYCLE_BAR_SELECTOR = ".art-cycle-bars__bar"; // cycle-bars.js が棒の rect に付ける class
const INCIDENTS_URL_ATTRIBUTE = "data-incidents-url"; // journal.njk が言語ごとの道を書く

function readViewport(windowImpl) {
  return { isNarrow: Boolean(windowImpl?.matchMedia?.(`(max-width: ${NARROW_VIEWPORT_MAX_PX}px)`).matches) };
}

function defaultDeps() {
  const windowImpl = globalThis.window;
  return {
    fetchFeedImpl: fetchFeed,
    renderCycleChainImpl: renderCycleChain,
    renderJournalNotesImpl: renderJournalNotes,
    renderSourceValuesImpl: renderSourceValues,
    mountLiveStatusImpl: mountLiveStatus,
    createDayStripImpl: createDayStrip,
    renderUptimeBandImpl: renderUptimeBand,
    renderCycleBarsImpl: renderCycleBars,
    renderCycleTableImpl: renderCycleTable,
    renderCycleDetailImpl: renderCycleDetail,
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

// 帯の 5 本が全て取れた時だけ model を作る。1 本でも欠けたら null（帯・刻印・障害の印を出さない）。
function buildStripModelOrNull(feeds, nowUnix) {
  if (STRIP_FEED_NAMES.some((name) => isFailed(feeds[name]))) return null;
  try {
    return buildStripModel(feeds, nowUnix);
  } catch {
    return null;
  }
}

// ---------- 日ごとの帯（6.5）----------

// 選んだ日を 1 行で読み上げる。日の状態の言葉を添える（形と言葉で伝え、色だけで伝えない）。
function describeDay(day, stripModel, lang) {
  const cumulativeRow = stripModel.cumulative.find((row) => row.dateUtc === day.dateUtc);
  const detail = t("strip.dayDetail", lang, {
    date: day.dateUtc,
    uptime: cumulativeRow ? formatPercent(cumulativeRow.uptimePct, lang) : DASH,
    peers: day.peerCount === null ? DASH : String(day.peerCount),
  });
  return `${detail} (${t(`strip.day.${day.state}`, lang)})`;
}

function drawStrip(doc, stripModel, deps, lang) {
  const plan = planDayStrip(stripModel, deps.readViewportImpl());
  const readout = doc.querySelector(JOURNAL_SELECTORS.readout);
  const strip = deps.createDayStripImpl(doc.querySelector(JOURNAL_SELECTORS.strip), {
    days: plan.days,
    futureDayCount: plan.futureDayCount,
    cycleStarts: plan.cycleStarts,
    onSelect: (day) => writeText(readout, describeDay(day, stripModel, lang)),
  });
  const bandSvg = doc.querySelector(JOURNAL_SELECTORS.uptimeBand);
  if (bandSvg) deps.renderUptimeBandImpl(bandSvg, buildDayStripUptimeBand(plan, stripModel.cumulative));
  writeText(doc.querySelector(JOURNAL_SELECTORS.seriousDays), t("strip.seriousDays90", lang, { n: plan.seriousDayCount90 }));
  return strip;
}

// 狭い・広いを跨いだ時だけ、前の帯を外して作り直す（日数が 30 と 90 で替わる）。
function mountStrip(doc, stripModel, deps, lang) {
  if (!doc.querySelector(JOURNAL_SELECTORS.strip)) return;
  const message = doc.querySelector(JOURNAL_SELECTORS.stripMessage);
  if (!stripModel) return writeText(message, t(FEED_FAILED_KEY, lang));
  let isNarrow = deps.readViewportImpl().isNarrow;
  let strip = drawStrip(doc, stripModel, deps, lang);
  writeText(message, "");
  deps.windowImpl?.addEventListener("resize", () => {
    const nextIsNarrow = deps.readViewportImpl().isNarrow;
    if (nextIsNarrow === isNarrow) return;
    isNarrow = nextIsNarrow;
    strip.destroy();
    strip = drawStrip(doc, stripModel, deps, lang);
  });
}

// ---------- 閉じた cycle の棒と、選んだ cycle の中身（6.5・6.9）----------

function buildBarModel(closedCycles, lang) {
  const cycles = closedCycles.map((cycle) => ({
    cycleNumber: cycle.cycle_n,
    uptimePct: Number.isFinite(cycle.final_uptime_pct) ? cycle.final_uptime_pct : null,
    isCurrent: false,
    valueText: formatPercent(cycle.final_uptime_pct, lang),
  }));
  return {
    cycles,
    floorPct: REWARD_UPTIME_PCT,
    label: t("journal.page.barsLabel", lang),
    description: t("journal.page.barsDescription", lang, { n: cycles.length, floor: REWARD_UPTIME_PCT }),
  };
}

function buildCycleDetail(cycle, stripModel, incidentsUrl) {
  const stripCycle = stripModel?.cycles.find((row) => row.cycleN === cycle.cycle_n);
  return {
    cycle,
    anchorTxId: stripCycle?.anchor ?? null,
    hasIncident: hasSeriousDayInPeriod(stripModel, cycle.start_unix, cycle.end_unix),
    incidentsUrl,
  };
}

// 矢印・Home・End と、棒を押すことで cycle を選ぶ。押した棒は、描かれた棒の並び（値の在る cycle の順）で cycle に結ぶ。
function bindCycleBars(svg, barCycles, openCycle) {
  let selectedIndex = -1;
  const lastIndex = barCycles.length - 1;
  const select = (index) => { selectedIndex = index; openCycle(barCycles[index]); };
  svg.addEventListener("keydown", (event) => {
    const hasSelection = selectedIndex >= 0;
    const from = hasSelection ? selectedIndex : lastIndex;
    const step = hasSelection ? 1 : 0;
    const targets = { ArrowLeft: from - step, ArrowRight: from + step, Home: 0, End: lastIndex };
    if (!Object.hasOwn(targets, event.key)) return;
    event.preventDefault();
    select(Math.min(lastIndex, Math.max(0, targets[event.key])));
  });
  svg.addEventListener("click", (event) => {
    const index = Array.from(svg.querySelectorAll(CYCLE_BAR_SELECTOR)).indexOf(event.target);
    if (index >= 0 && index <= lastIndex) select(index);
  });
}

function mountCycleBars(doc, cyclesDoc, stripModel, deps, lang) {
  const closedCycles = (Array.isArray(cyclesDoc?.cycles) ? cyclesDoc.cycles : [])
    .filter((cycle) => cycle && Number.isInteger(cycle.cycle_n));
  const model = buildBarModel(closedCycles, lang);
  const svg = doc.querySelector(JOURNAL_SELECTORS.cycleBars);
  if (svg) deps.renderCycleBarsImpl(svg, model);
  const tbody = doc.querySelector(JOURNAL_SELECTORS.cycleTable);
  if (tbody) deps.renderCycleTableImpl(tbody, model.cycles);
  const detailRoot = doc.querySelector(JOURNAL_SELECTORS.cycleDetail);
  const barCycles = closedCycles.filter((cycle) => Number.isFinite(cycle.final_uptime_pct));
  if (!svg || !detailRoot || barCycles.length === 0) return;
  const incidentsUrl = detailRoot.getAttribute(INCIDENTS_URL_ATTRIBUTE);
  bindCycleBars(svg, barCycles, (cycle) => {
    deps.renderCycleDetailImpl(detailRoot, buildCycleDetail(cycle, stripModel, incidentsUrl), { lang, t });
  });
}

// ---------- cycle の鎖・日誌・まとめ ----------

function fillSummary(doc, cyclesDoc) {
  const { count, medianUptimeText } = summarizeCycles(cyclesDoc.cycles);
  writeText(doc.querySelector(JOURNAL_SELECTORS.cycleCount), String(count));
  writeText(doc.querySelector(JOURNAL_SELECTORS.medianUptime), medianUptimeText);
}

function showCyclesFailed(doc, lang) {
  for (const key of ["cycleChain", "journalNotes", "cycleDetail"]) writeText(doc.querySelector(JOURNAL_SELECTORS[key]), t(FEED_FAILED_KEY, lang));
  writeText(doc.querySelector(JOURNAL_SELECTORS.cycleCount), DASH);
  writeText(doc.querySelector(JOURNAL_SELECTORS.medianUptime), DASH);
}

async function mountCycles(doc, feeds, stripModel, deps, lang) {
  if (isFailed(feeds.uptimeCycles)) return showCyclesFailed(doc, lang);
  const chainRoot = doc.querySelector(JOURNAL_SELECTORS.cycleChain);
  const notesRoot = doc.querySelector(JOURNAL_SELECTORS.journalNotes);
  const context = { lang, t };
  if (chainRoot) deps.renderCycleChainImpl(chainRoot, feeds.uptimeCycles, context);
  if (notesRoot) deps.renderJournalNotesImpl(notesRoot, feeds.uptimeCycles, context);
  mountCycleBars(doc, feeds.uptimeCycles, stripModel, deps, lang);
  fillSummary(doc, feeds.uptimeCycles);
  await deps.renderSourceValuesImpl(doc, lang);
}

export async function mountJournalPage(doc, overrides = {}) {
  const deps = { ...defaultDeps(), ...overrides };
  const lang = detectLang(doc);
  const liveStatus = doc.querySelector(JOURNAL_SELECTORS.liveStatus);
  if (liveStatus) deps.mountLiveStatusImpl(liveStatus, lang);
  const feeds = await loadFeeds(deps.fetchFeedImpl);
  const stripModel = buildStripModelOrNull(feeds, deps.nowUnixImpl());
  mountStrip(doc, stripModel, deps, lang);
  await mountCycles(doc, feeds, stripModel, deps, lang);
}

if (globalThis.document?.documentElement) mountJournalPage(globalThis.document);
