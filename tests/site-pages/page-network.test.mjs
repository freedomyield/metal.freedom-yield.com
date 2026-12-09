import test from "node:test";
import assert from "node:assert/strict";
import { loadMapLibraries, mountNetworkPage } from "../../site/assets/js/page-network.js";

const fakeT = (key, lang) => `${key}|${lang}`;
const PALETTE = { glowHot: "HOT", glow: "GLOW", nodata: "NODATA" };
const PEERS = { validators: [] };
const GEO = { peers: [] };
const LIBS = { maplibregl: { name: "maplibre" }, layers: () => [], namedFlavor: () => ({}) };

function fakeDoc({ withMap = true } = {}) {
  const main = { name: "main" };
  const mapBox = { name: "map" };
  const mapStatus = { name: "map-status", textContent: "" };
  const chartStatus = { name: "chart-status", textContent: "", hidden: true };
  const feedFields = {
    '[data-field="feed_gini"]': { textContent: "" },
    '[data-field="feed_fee_market"]': { textContent: "" },
    '[data-field="feed_changes"]': { textContent: "" },
  };
  const bySelector = { main, "[data-peer-map-status]": mapStatus, "[data-network-status]": chartStatus };
  return {
    main, mapBox, mapStatus, chartStatus,
    getElementById: (id) => (id === "peer-map" && withMap ? mapBox : null),
    querySelector: (selector) => bySelector[selector] ?? feedFields[selector] ?? null,
    feedFields,
  };
}

function setup({ feeds = { peers: PEERS, peerGeo: GEO }, loadMapLibrariesImpl = async () => LIBS, palette = PALETTE, charts, map, withMap } = {}) {
  const doc = fakeDoc({ withMap });
  const calls = { charts: [], map: [] };
  const deps = {
    fetchFeedImpl: async (name) => {
      if (feeds[name] instanceof Error) throw feeds[name];
      if (!(name in feeds)) throw new Error(`HTTP 404 ${name}`);
      return feeds[name];
    },
    renderCharts: charts ?? ((root, peersDoc, options) => { calls.charts.push([root, peersDoc, options]); }),
    mountMap: map ?? ((container, geoDoc, options) => { calls.map.push([container, geoDoc, options]); return 0; }),
    readPaletteImpl: () => {
      if (palette instanceof Error) throw palette;
      return palette;
    },
    loadMapLibrariesImpl,
    t: fakeT,
  };
  return { doc, calls, deps };
}

test("(A) charts get main and the peers feed; the map gets its element, the geo feed and a status element", async () => {
  const { doc, calls, deps } = setup();
  await mountNetworkPage(doc, "en", deps);
  assert.equal(calls.charts.length, 1);
  assert.equal(calls.charts[0][0], doc.main);
  assert.equal(calls.charts[0][1], PEERS);
  assert.equal(calls.charts[0][2].lang, "en");
  assert.equal(calls.map.length, 1);
  assert.equal(calls.map[0][0], doc.mapBox);
  assert.equal(calls.map[0][1], GEO);
  assert.equal(calls.map[0][2].statusElement, doc.mapStatus);
  assert.equal(calls.map[0][2].maplibregl, LIBS.maplibregl);
  assert.equal(calls.map[0][2].layers, LIBS.layers);
  assert.equal(calls.map[0][2].namedFlavor, LIBS.namedFlavor);
  assert.equal(calls.map[0][2].lang, "en");
});

test("(B) marker styles come from the palette: own node bright, others quiet", async () => {
  const { doc, calls, deps } = setup();
  await mountNetworkPage(doc, "ja", deps);
  const { styles } = calls.map[0][2];
  assert.deepEqual(styles.self, { color: "HOT", fillColor: "GLOW" });
  assert.deepEqual(styles.peer, { color: "NODATA", fillColor: "NODATA" });
  assert.equal(calls.map[0][2].lang, "ja");
});

test("(C) peers feed fails: the unavailable text is shown, charts are not drawn, the map still draws", async () => {
  const { doc, calls, deps } = setup({ feeds: { peers: new Error("down"), peerGeo: GEO } });
  await mountNetworkPage(doc, "en", deps);
  assert.equal(calls.charts.length, 0);
  assert.equal(doc.chartStatus.textContent, "network.feed.unavailable|en");
  assert.equal(doc.chartStatus.hidden, false);
  assert.equal(calls.map.length, 1);
});

test("(D) a peers document that is not an object falls to the unavailable text", async () => {
  const { doc, calls, deps } = setup({ feeds: { peers: "oops", peerGeo: GEO } });
  await mountNetworkPage(doc, "en", deps);
  assert.equal(calls.charts.length, 0);
  assert.equal(doc.chartStatus.hidden, false);
});

test("(E) charts throw: the unavailable text is shown", async () => {
  const { doc, deps } = setup({ charts: () => { throw new Error("bad shape"); } });
  await mountNetworkPage(doc, "en", deps);
  assert.equal(doc.chartStatus.textContent, "network.feed.unavailable|en");
  assert.equal(doc.chartStatus.hidden, false);
});

test("(F) geo feed fails: the map is still mounted with null so it shows its own unavailable text", async () => {
  const { doc, calls, deps } = setup({ feeds: { peers: PEERS, peerGeo: new Error("down") } });
  await mountNetworkPage(doc, "en", deps);
  assert.equal(calls.map.length, 1);
  assert.equal(calls.map[0][1], null);
});

test("(P5) the map libraries cannot be loaded: no map is mounted and the map status says unavailable", async () => {
  const { doc, calls, deps } = setup({ loadMapLibrariesImpl: async () => { throw new Error("import failed"); } });
  await mountNetworkPage(doc, "en", deps);
  assert.equal(calls.map.length, 0);
  assert.equal(doc.mapStatus.textContent, "network.map.unavailable|en");
});

test("(H) palette unreadable: no map is mounted and the map status says unavailable", async () => {
  const { doc, calls, deps } = setup({ palette: new Error("empty") });
  await mountNetworkPage(doc, "en", deps);
  assert.equal(calls.map.length, 0);
  assert.equal(doc.mapStatus.textContent, "network.map.unavailable|en");
});

test("(I) mounting the map throws: the map status says unavailable", async () => {
  const { doc, deps } = setup({ map: () => { throw new Error("maplibre"); } });
  await mountNetworkPage(doc, "en", deps);
  assert.equal(doc.mapStatus.textContent, "network.map.unavailable|en");
});

test("(J) no map element on the page: nothing is mounted and nothing throws", async () => {
  const { doc, calls, deps } = setup({ withMap: false });
  await mountNetworkPage(doc, "en", deps);
  assert.equal(calls.map.length, 0);
  assert.equal(calls.charts.length, 1);
});

const GINI = '[data-field="feed_gini"]';
const FEE_MARKET = '[data-field="feed_fee_market"]';
const CHANGES = '[data-field="feed_changes"]';
const ONLINE = "page.network.feedOnline|en";
const PENDING = "page.network.feedPending|en";

test("(K) only the optional feed that can be fetched says online; the others say not yet available", async () => {
  const { doc, deps } = setup({ feeds: { peers: PEERS, peerGeo: GEO, feeMarket: { ok: true } } });
  await mountNetworkPage(doc, "en", deps);
  assert.equal(doc.feedFields[FEE_MARKET].textContent, ONLINE);
  assert.equal(doc.feedFields[GINI].textContent, PENDING);
  assert.equal(doc.feedFields[CHANGES].textContent, PENDING);
});

test("(L) optional feeds that throw all say not yet available", async () => {
  const { doc, deps } = setup({ feeds: { peers: PEERS, peerGeo: GEO, peersGini: new Error("x"), feeMarket: new Error("x"), peersChanges: new Error("x") } });
  await mountNetworkPage(doc, "en", deps);
  for (const selector of [GINI, FEE_MARKET, CHANGES]) assert.equal(doc.feedFields[selector].textContent, PENDING);
});

test("(M) all three optional feeds fetched: all say online, in ja too", async () => {
  const { doc, deps } = setup({ feeds: { peers: PEERS, peerGeo: GEO, peersGini: {}, feeMarket: {}, peersChanges: {} } });
  await mountNetworkPage(doc, "ja", deps);
  for (const selector of [GINI, FEE_MARKET, CHANGES]) assert.equal(doc.feedFields[selector].textContent, "page.network.feedOnline|ja");
});

// --- loadMapLibraries (P5) ---

function fakeLibraryParts({ importFails = false, globals } = {}) {
  const log = { imported: [], workerUrls: [], protocols: [] };
  const maplibregl = {
    setWorkerUrl: (url) => log.workerUrls.push(url),
    addProtocol: (name, handler) => log.protocols.push([name, handler]),
  };
  class Protocol { constructor() { this.tile = () => "tile-handler"; } }
  const layers = () => [];
  const namedFlavor = () => ({});
  return {
    log, maplibregl, layers, namedFlavor, Protocol,
    importModule: async (url) => { log.imported.push(url); if (importFails) throw new Error("404"); return maplibregl; },
    globals: globals ?? { pmtiles: { Protocol }, basemaps: { layers, namedFlavor } },
  };
}

test("(P5) loadMapLibraries imports MapLibre from the site, sets the worker address and registers the pmtiles reader", async () => {
  const parts = fakeLibraryParts();
  const libs = await loadMapLibraries({ importModule: parts.importModule, globals: parts.globals });
  assert.deepEqual(parts.log.imported, ["/assets/vendor/maplibre/maplibre-gl.mjs"]);
  assert.deepEqual(parts.log.workerUrls, ["/assets/vendor/maplibre/maplibre-gl-worker.mjs"]);
  assert.equal(parts.log.protocols.length, 1);
  assert.equal(parts.log.protocols[0][0], "pmtiles");
  assert.equal(parts.log.protocols[0][1](), "tile-handler");
  assert.equal(libs.maplibregl, parts.maplibregl);
  assert.equal(libs.layers, parts.layers);
  assert.equal(libs.namedFlavor, parts.namedFlavor);
});

test("(P5) loadMapLibraries throws when pmtiles is missing, when basemaps is missing, or when the import fails", async () => {
  const base = fakeLibraryParts();
  const cases = [
    ["no pmtiles", { importModule: base.importModule, globals: { basemaps: base.globals.basemaps } }],
    ["no basemaps", { importModule: base.importModule, globals: { pmtiles: base.globals.pmtiles } }],
    ["no globals", { importModule: base.importModule, globals: {} }],
    ["import fails", { importModule: fakeLibraryParts({ importFails: true }).importModule, globals: base.globals }],
  ];
  for (const [name, args] of cases) await assert.rejects(() => loadMapLibraries(args), name);
});

test("(P5) loadMapLibraries stops before importing anything when pmtiles or basemaps is missing", async () => {
  const parts = fakeLibraryParts();
  await assert.rejects(() => loadMapLibraries({ importModule: parts.importModule, globals: { basemaps: parts.globals.basemaps } }));
  await assert.rejects(() => loadMapLibraries({ importModule: parts.importModule, globals: { pmtiles: parts.globals.pmtiles } }));
  assert.deepEqual(parts.log.imported, []);
  assert.deepEqual(parts.log.workerUrls, []);
  assert.deepEqual(parts.log.protocols, []);
});
