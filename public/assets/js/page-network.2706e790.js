// ネットワークのページの入口。どの部品をどの要素に付けるかだけを決める（設計書 7.3）。
// 取得は feed-client.js、計算は network-stats.js、描画は network-charts.js と peer-map.js の側。
// pmtiles と basemaps（global）はページの HTML が自分の vendor の写しから読み、MapLibre はここで読む。
// どれかが読めなければ地図は「取れない」の表示へ倒れる。
import { MAPLIBRE_MODULE_URL, MAPLIBRE_WORKER_URL } from "./constants.b5581259.js";
import { readPalette } from "./css-palette.7131300f.js";
import { fetchFeed } from "./feed-client.1c8d719e.js";
import { detectLang, t } from "./i18n.4119de15.js";
import { renderNetworkCharts } from "./network-charts.a6e030dd.js";
import { mountPeerMap } from "./peer-map.d50a46de.js";

const MAP_ELEMENT_ID = "peer-map";
const DATA_PROTOCOL_NAME = "pmtiles";
const MAP_STATUS_SELECTOR = "[data-peer-map-status]";
const CHARTS_STATUS_SELECTOR = "[data-network-status]";
const CHARTS_ROOT_SELECTOR = "main";
// 任意の feed（feed-urls.js の名 → 欄の data-field）。取れた時だけ「online」、既定は「まだ無い」
const OPTIONAL_FEED_FIELDS = Object.freeze([
  ["peersGini", "feed_gini"],
  ["feeMarket", "feed_fee_market"],
  ["peersChanges", "feed_changes"],
]);

// MapLibre を読み、作業の線（worker）の住所を決め、pmtiles の読み方を登録して、地図の部品に渡す物を返す。欠けは例外。
export async function loadMapLibraries({ importModule = (url) => import(url), globals = globalThis } = {}) {
  if (!globals.pmtiles || !globals.basemaps) throw new Error("pmtiles or basemaps is not loaded");
  const maplibregl = await importModule(MAPLIBRE_MODULE_URL);
  maplibregl.setWorkerUrl(MAPLIBRE_WORKER_URL);
  maplibregl.addProtocol(DATA_PROTOCOL_NAME, new globals.pmtiles.Protocol().tile);
  return { maplibregl, layers: globals.basemaps.layers, namedFlavor: globals.basemaps.namedFlavor };
}

const defaultDeps = {
  fetchFeedImpl: fetchFeed,
  renderCharts: renderNetworkCharts,
  mountMap: mountPeerMap,
  readPaletteImpl: readPalette,
  loadMapLibrariesImpl: loadMapLibraries,
  t,
};

function showUnavailable(element, text) {
  if (!element) return;
  element.textContent = text;
  element.hidden = false;
}

async function loadFeedOrNull(name, fetchFeedImpl) {
  try {
    return await fetchFeedImpl(name);
  } catch {
    return null;
  }
}

function buildMarkerStyles(palette) {
  return {
    self: { color: palette.glowHot, fillColor: palette.glow },
    peer: { color: palette.nodata, fillColor: palette.nodata },
  };
}

async function showCharts(doc, lang, deps) {
  const root = doc.querySelector(CHARTS_ROOT_SELECTOR);
  const statusElement = doc.querySelector(CHARTS_STATUS_SELECTOR);
  const peersDoc = await loadFeedOrNull("peers", deps.fetchFeedImpl);
  const unavailableText = deps.t("network.feed.unavailable", lang);
  if (peersDoc === null || typeof peersDoc !== "object" || !root) {
    showUnavailable(statusElement, unavailableText);
    return;
  }
  try {
    deps.renderCharts(root, peersDoc, { lang, t: deps.t });
  } catch {
    showUnavailable(statusElement, unavailableText);
  }
}

async function showMap(doc, lang, deps) {
  const container = doc.getElementById(MAP_ELEMENT_ID);
  if (!container) return;
  const statusElement = doc.querySelector(MAP_STATUS_SELECTOR);
  const geoDoc = await loadFeedOrNull("peerGeo", deps.fetchFeedImpl);
  try {
    const libs = await deps.loadMapLibrariesImpl();
    const styles = buildMarkerStyles(deps.readPaletteImpl());
    deps.mountMap(container, geoDoc, { ...libs, lang, statusElement, t: deps.t, styles });
  } catch {
    showUnavailable(statusElement, deps.t("network.map.unavailable", lang));
  }
}

async function showOptionalFeed([feedName, field], doc, lang, deps) {
  const element = doc.querySelector(`[data-field="${field}"]`);
  if (!element) return;
  const feedDoc = await loadFeedOrNull(feedName, deps.fetchFeedImpl);
  const key = feedDoc === null ? "page.network.feedPending" : "page.network.feedOnline";
  element.textContent = deps.t(key, lang);
}

export async function mountNetworkPage(doc, lang, deps = defaultDeps) {
  await Promise.all([
    showCharts(doc, lang, deps),
    showMap(doc, lang, deps),
    ...OPTIONAL_FEED_FIELDS.map((entry) => showOptionalFeed(entry, doc, lang, deps)),
  ]);
}

if (globalThis.document) {
  mountNetworkPage(globalThis.document, detectLang(globalThis.document));
}
