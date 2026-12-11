// ホームの入口（Controller。設計書 6.4・6.4a・6.9・7.3）。どの部品をどの要素に付けるかだけ。
// 取得は fetchFeed、形は home-model.js、描くのは絵の部品（day-strip.js ほか）。取れない・形が合わない節は描かず「取れない」を出す。
// 数は全てここで入れる（型には「—」だけを書く。JS が無い時は「—」のまま）。

import { NARROW_VIEWPORT_MAX_PX } from "./constants.b5581259.js";
import { startDrawOnView } from "./draw-on-view.564bd175.js";
import { fetchFeed, readPointer } from "./feed-client.1c8d719e.js";
import { buildHomeModel } from "./home-model.b433f90b.js";
import { detectLang, t } from "./i18n.b46bb33f.js";
import { mountLiveStatus } from "./live-status.6c4280c1.js";
import { startHeroGlow } from "./hero-glow.c3665266.js";
import { startSlot } from "./hero-slot.1c0b1e6e.js";
import * as anchorChainPart from "./art-anchor-chain.5369e436.js";
import * as anchorTreePart from "./art-anchor-tree.e0bd6392.js";
import * as outageNetPart from "./art-outage-net.345f40bc.js";
import * as stakeLayersPart from "./art-stake-layers.bd35dabd.js";
import * as validatorFieldPart from "./art-validator-field.64ca8828.js";
import * as cycleBarsPart from "./cycle-bars.666337b4.js";
import * as dayStripPart from "./day-strip.7bd7c380.js";
import * as chartTipPart from "./chart-tip.0cb14533.js";
import { openSourceDrawer, renderSourceValues } from "./source-drawer.6f80938d.js";

// 型（site/content/{en,ja}/index.njk と site/_includes/home・figures）と組の印。型の試験もこの表を読む。
export const HOME_SELECTORS = Object.freeze({
  liveStatus: "[data-live-status]",
  cycleTable: "[data-home-cycle-table]",
  art: "[data-home-art]",
  status: "[data-home-status]",
  text: "[data-home-text]",
  values: "[data-home-values]",
  source: "[data-home-source]",
  json: "[data-home-json]",
  uptimeCaption: "[data-home-uptime-caption]",
});

// 絵の model の名（home-model.js の項目）→ 描く関数の名（設計書の 2 の表）
export const ART_BINDINGS = Object.freeze({
  dayTicks: Object.freeze({ render: "renderDayTicks" }),
  cycleBars: Object.freeze({ render: "renderCycleBars", table: "renderCycleTable" }),
  outageNet: Object.freeze({ render: "renderOutageNet" }),
  outageWeek: Object.freeze({ render: "renderOutageWeek" }),
  validatorField: Object.freeze({ render: "renderValidatorField" }),
  anchorTree: Object.freeze({ render: "renderAnchorTree" }),
  anchorChain: Object.freeze({ render: "renderAnchorChain" }),
  stakeLayers: Object.freeze({ render: "renderStakeLayers" }),
});

// 絵の部品（名 → 関数）。静的 import なので hash-assets.mjs が名を書き換える。
const ART_PARTS = Object.freeze(Object.assign({}, chartTipPart, dayStripPart, cycleBarsPart, outageNetPart, validatorFieldPart, anchorTreePart, anchorChainPart, stakeLayersPart));

const HOME_FEEDS = Object.freeze(["validator", "uptimeCycles", "anchorHistory", "knownOutages"]);
const NARROW_QUERY = `(max-width: ${NARROW_VIEWPORT_MAX_PX}px)`;
const CHAIN_LAYOUT = Object.freeze({ narrow: "column", wide: "row" });
const MILLISECONDS_PER_SECOND = 1000;

const DEFAULT_PARTS = Object.freeze({
  mountLiveStatus, renderSourceValues, openSourceDrawer, startDrawOnView, startHeroGlow, startSlot,
});

function readNowUnix() {
  return Math.floor(Date.now() / MILLISECONDS_PER_SECOND);
}

function matchesMedia(query) {
  return typeof globalThis.matchMedia === "function" && globalThis.matchMedia(query).matches;
}

// 名 → 値。取れなかった feed は値を持たない。
async function loadFeeds(fetchFeedImpl) {
  const settled = await Promise.allSettled(HOME_FEEDS.map((name) => fetchFeedImpl(name)));
  return Object.fromEntries(HOME_FEEDS.flatMap((name, i) => (settled[i].status === "fulfilled" ? [[name, settled[i].value]] : [])));
}

// 見出しと文の差し込みの値（鍵 → 値）。数が無い鍵は null（型の「—」のまま残す）。
function textValuesOf(model) {
  const { days, cycleCount, outage, validatorCount, anchors, stake } = model;
  return {
    "home.days.title": days && { n: days.count, date: days.startDate },
    "home.cycles.title": cycleCount === null ? null : { n: cycleCount },
    "home.outage.title": outage && { n: outage.hours },
    "home.cycles.note": outage && outage.cycleNumber !== null ? { n: outage.cycleNumber, hours: outage.hours } : null,
    "home.outage.lede": outage && { start: outage.startDate, end: outage.endDate },
    "home.network.title": validatorCount === null ? null : { n: validatorCount },
    "home.network.lede": validatorCount === null ? null : { n: validatorCount },
    "home.anchor.lede": anchors && { n: anchors.count, first: anchors.firstCycle },
    "home.chain.lede": anchors && { n: anchors.count },
    "home.stake.received": stake && { n: stake.delegatorCount },
  };
}

function fillTexts(doc, model, lang) {
  const values = textValuesOf(model);
  for (const element of doc.querySelectorAll(HOME_SELECTORS.text)) {
    const key = element.dataset.homeText;
    if (!values[key]) continue;
    element.textContent = t(key, lang, values[key]);
    element.closest?.("[data-home-reveal]")?.removeAttribute("hidden"); // 値が入った時だけ出す行
  }
}

// 稼働率が外の観測でなく自分の申告の時だけ、説明の文を差し替える（false・null は型の文のまま）
function fillUptimeCaption(doc, model, lang) {
  if (model.uptimeSelfReported !== true) return;
  for (const element of doc.querySelectorAll(HOME_SELECTORS.uptimeCaption)) {
    element.textContent = t("home.hero.captionSelfReported", lang);
  }
}

function markUnavailable(doc, artName, lang) {
  for (const status of doc.querySelectorAll(HOME_SELECTORS.status)) {
    if (status.dataset.homeStatus === artName) status.textContent = t("home.unavailable", lang);
  }
}

function drawArts(doc, model, { lang, artParts, isNarrow }) {
  for (const svg of doc.querySelectorAll(HOME_SELECTORS.art)) {
    const artName = svg.dataset.homeArt;
    const binding = ART_BINDINGS[artName];
    const render = binding ? artParts[binding.render] : undefined;
    if (!model[artName] || typeof render !== "function") {
      markUnavailable(doc, artName, lang);
      continue;
    }
    if (artName === "anchorChain") svg.dataset.layout = isNarrow ? CHAIN_LAYOUT.narrow : CHAIN_LAYOUT.wide;
    render(svg, model[artName]);
    if (typeof artParts.bindChartTip === "function") artParts.bindChartTip(svg);
  }
  const tbody = doc.querySelector(HOME_SELECTORS.cycleTable);
  if (tbody && model.cycleBars && typeof artParts.renderCycleTable === "function") {
    artParts.renderCycleTable(tbody, model.cycleBars.cycles);
  }
}

// 8 の節の JSON の抜き出し: validator.json の値を JSON の字のまま入れる。無い値は「—」のまま。
function fillJsonExcerpt(doc, validator) {
  for (const element of doc.querySelectorAll(HOME_SELECTORS.json)) {
    const value = readPointer(validator, element.dataset.homeJson);
    if (value !== undefined) element.textContent = JSON.stringify(value);
  }
}

function bindSources(doc, { lang, parts }) {
  for (const container of doc.querySelectorAll(HOME_SELECTORS.values)) {
    Promise.resolve(parts.renderSourceValues(container, lang)).then(() => parts.startSlot(container));
  }
  for (const button of doc.querySelectorAll(HOME_SELECTORS.source)) {
    button.addEventListener("click", () => parts.openSourceDrawer(button));
  }
}

export async function mountHomePage(doc, {
  lang = detectLang(doc),
  parts = DEFAULT_PARTS,
  artParts = ART_PARTS,
  fetchFeedImpl = fetchFeed,
  nowUnixImpl = readNowUnix,
  isNarrow = matchesMedia(NARROW_QUERY),
} = {}) {
  parts.startDrawOnView(doc);
  parts.startHeroGlow(doc);
  parts.mountLiveStatus(doc.querySelector(HOME_SELECTORS.liveStatus), lang);
  bindSources(doc, { lang, parts });
  const feeds = await loadFeeds(fetchFeedImpl);
  const model = buildHomeModel(feeds, { nowUnix: nowUnixImpl(), lang });
  fillTexts(doc, model, lang);
  fillUptimeCaption(doc, model, lang);
  fillJsonExcerpt(doc, feeds.validator);
  drawArts(doc, model, { lang, artParts, isNarrow });
}

if (typeof globalThis.document !== "undefined" && globalThis.document.body?.dataset.page === "home") {
  mountHomePage(globalThis.document);
}
