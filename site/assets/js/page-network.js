// ネットワークのページの入口。どの部品をどの要素に付けるかだけを決める（設計書 7.3）。
// 取得は feed-client.js、計算は network-stats.js、描画は network-charts.js と peer-map.js の側。
// Leaflet（L）はページの HTML が自分の vendor の写しから読む。無ければ地図は「取れない」の表示へ倒れる。
import { readPalette } from "./css-palette.js";
import { fetchFeed } from "./feed-client.js";
import { detectLang, t } from "./i18n.js";
import { renderNetworkCharts } from "./network-charts.js";
import { mountPeerMap } from "./peer-map.js";

const MAP_ELEMENT_ID = "peer-map";
const MAP_STATUS_SELECTOR = "[data-peer-map-status]";
const CHARTS_STATUS_SELECTOR = "[data-network-status]";
const CHARTS_ROOT_SELECTOR = "main";

const defaultDeps = {
  fetchFeedImpl: fetchFeed,
  renderCharts: renderNetworkCharts,
  mountMap: mountPeerMap,
  readPaletteImpl: readPalette,
  leaflet: globalThis.L,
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
    if (!deps.leaflet) throw new Error("leaflet is not loaded");
    const styles = buildMarkerStyles(deps.readPaletteImpl());
    deps.mountMap(container, geoDoc, { L: deps.leaflet, lang, statusElement, t: deps.t, styles });
  } catch {
    showUnavailable(statusElement, deps.t("network.map.unavailable", lang));
  }
}

export async function mountNetworkPage(doc, lang, deps = defaultDeps) {
  await Promise.all([showCharts(doc, lang, deps), showMap(doc, lang, deps)]);
}

if (globalThis.document) {
  mountNetworkPage(globalThis.document, detectLang(globalThis.document));
}
