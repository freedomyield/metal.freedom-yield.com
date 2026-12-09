import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { buildMapStyle, buildPeerFeatures, mountPeerMap } from "../../site/assets/js/peer-map.js";
import { MAP_ATTRIBUTION, MAP_DATA_URL, MAP_FLAVOR, MAP_GLYPHS_URL, MAP_LABEL_LANG, MAP_SPRITE_URL } from "../../site/assets/js/constants.js";

const ORIGIN = "https://site.test";
const fakeT = (key, lang, values = {}) => `${key}|${lang}|${JSON.stringify(values)}`;
const STYLES = { self: { color: "HOT", fillColor: "GLOW" }, peer: { color: "QUIET", fillColor: "QUIET" } };
const GEO = { resolved: 2, generatedAt: "2026-12-01T00:00:00Z", peers: [{ lat: 1, lng: 2, city: "A", country: "B" }, { lat: 3, lng: 4, self: true, city: "C", country: "K" }] };

const fakeLayers = (source, flavor, options) => [{ id: "base", source, flavor, options }];
const fakeNamedFlavor = (name) => ({ flavorName: name });

function fakeDoc() {
	const make = (tag) => ({ tag, children: [], textContent: "", appendChild(c) { this.children.push(c); return c; } });
	return { createElement: make, createTextNode: (text) => ({ tag: "#text", textContent: text }), location: { origin: ORIGIN } };
}

function fakeMaplibre() {
	const log = { maps: [], controls: [], popups: [], handlers: {}, hits: [], queries: [], canvasStyle: { cursor: "" } };
	class FakeMap {
		constructor(options) { this.options = options; log.maps.push(this); }
		addControl(control, position) { log.controls.push({ control, position }); }
		on(type, handler) { log.handlers[type] = handler; }
		queryRenderedFeatures(point, options) { log.queries.push({ point, options }); return log.hits; }
		getCanvas() { return { style: log.canvasStyle }; }
	}
	class FakeNavigationControl { constructor(options) { this.options = options; } }
	class FakePopup {
		constructor(options) { this.options = options; this.removed = 0; log.popups.push(this); }
		setLngLat(lngLat) { this.lngLat = lngLat; return this; }
		setDOMContent(node) { this.content = node; return this; }
		setHTML() { throw new Error("setHTML must not be used: city names come from data"); }
		addTo(map) { this.map = map; return this; }
		remove() { this.removed += 1; return this; }
	}
	return { maplibregl: { Map: FakeMap, NavigationControl: FakeNavigationControl, Popup: FakePopup }, log };
}

function setup(geoDoc) {
	const { maplibregl, log } = fakeMaplibre();
	const statusElement = { textContent: "" };
	const container = { ownerDocument: fakeDoc() };
	const drawn = mountPeerMap(container, geoDoc, { maplibregl, layers: fakeLayers, namedFlavor: fakeNamedFlavor, lang: "en", statusElement, t: fakeT, styles: STYLES });
	return { log, statusElement, container, drawn };
}

const selfFeature = (place) => ({ geometry: { coordinates: [4, 3] }, properties: { self: true, place } });
const peerFeature = (place) => ({ geometry: { coordinates: [2, 1] }, properties: { self: false, place } });

// --- buildPeerFeatures (the table of inputs in the brief) ---

test("(P3) only points with finite lat and lng become GeoJSON points, as [lng, lat]", () => {
	const doc = { peers: [
		{ lat: 1, lng: 2 }, { lat: 3, lng: 4, self: true, city: "X", country: "Y" },
		{ lat: "5", lng: 6 }, { lat: 7 }, { lat: NaN, lng: 1 }, { lat: 1, lng: Infinity }, { lng: 1 },
	] };
	const collection = buildPeerFeatures(doc);
	assert.equal(collection.type, "FeatureCollection");
	assert.equal(collection.features.length, 2);
	assert.deepEqual(collection.features[0].geometry, { type: "Point", coordinates: [2, 1] });
	assert.deepEqual(collection.features[1].geometry.coordinates, [4, 3]);
});

test("(P3) exactly the self point is marked self; a point without self is not self", () => {
	const collection = buildPeerFeatures({ peers: [{ lat: 1, lng: 2 }, { lat: 3, lng: 4, self: true, city: "X", country: "Y" }] });
	assert.deepEqual(collection.features.map((f) => f.properties.self), [false, true]);
	assert.equal(collection.features[1].properties.place, "X, Y");
	assert.equal(collection.features[0].properties.place, "");
});

test("(P3) more than one self: all are marked self", () => {
	const collection = buildPeerFeatures({ peers: [{ lat: 1, lng: 2, self: true }, { lat: 3, lng: 4, self: true }] });
	assert.deepEqual(collection.features.map((f) => f.properties.self), [true, true]);
});

test("(P3) place is the city and the country, or whichever exists", () => {
	const places = buildPeerFeatures({ peers: [{ lat: 1, lng: 2, city: "Oslo" }, { lat: 1, lng: 2, country: "NO" }] }).features.map((f) => f.properties.place);
	assert.deepEqual(places, ["Oslo", "NO"]);
});

for (const [name, doc] of [["null", null], ["a string", "oops"], ["no peers key", {}], ["peers is not an array", { peers: { a: 1 } }]]) {
	test(`(P3) geo doc ${name}: zero points`, () => {
		const collection = buildPeerFeatures(doc);
		assert.equal(collection.type, "FeatureCollection");
		assert.deepEqual(collection.features, []);
	});
}

// --- buildMapStyle ---

function styleOf(features = buildPeerFeatures(GEO)) {
	return buildMapStyle({ origin: ORIGIN, layers: fakeLayers, namedFlavor: fakeNamedFlavor, features, styles: STYLES });
}

test("the style takes its addresses from the page origin and the constants", () => {
	const style = styleOf();
	assert.equal(style.version, 8);
	assert.equal(style.glyphs, ORIGIN + MAP_GLYPHS_URL);
	assert.equal(style.sprite, ORIGIN + MAP_SPRITE_URL);
	assert.equal(style.sources.protomaps.type, "vector");
	assert.equal(style.sources.protomaps.url, "pmtiles://" + ORIGIN + MAP_DATA_URL);
	assert.equal(style.sources.protomaps.attribution, MAP_ATTRIBUTION);
	assert.equal(style.sources.peers.type, "geojson");
});

test("the base layers come first (named flavor and label language from the constants), then the three point layers", () => {
	const style = styleOf();
	assert.deepEqual(style.layers.map((layer) => layer.id), ["base", "peer", "self-ring", "self"]);
	assert.equal(style.layers[0].source, "protomaps");
	assert.deepEqual(style.layers[0].flavor, { flavorName: MAP_FLAVOR });
	assert.deepEqual(style.layers[0].options, { lang: MAP_LABEL_LANG });
});

test("point colours come from the styles that the page built from the palette", () => {
	const [, peer, ring, self] = styleOf().layers;
	assert.equal(peer.paint["circle-color"], "QUIET");
	assert.equal(peer.paint["circle-stroke-color"], "QUIET");
	assert.equal(self.paint["circle-color"], "GLOW");
	assert.equal(self.paint["circle-stroke-color"], "HOT");
	assert.equal(ring.paint["circle-stroke-color"], "HOT");
	assert.ok(self.paint["circle-radius"] > peer.paint["circle-radius"]);
	assert.ok(ring.paint["circle-radius"] > self.paint["circle-radius"]);
});

test("(P2) every address in the style is on the page origin and under /assets/vendor/ (attribution links are only text)", () => {
	const addresses = [];
	const walk = (value, key) => {
		if (key === "attribution") return;
		if (typeof value === "string") {
			if (/^([a-z][a-z0-9+.-]*:)?\/\//i.test(value) || value.startsWith("/")) addresses.push(value);
			return;
		}
		if (value && typeof value === "object") for (const [k, v] of Object.entries(value)) walk(v, k);
	};
	walk(styleOf());
	assert.ok(addresses.length >= 3, "glyphs, sprite and the map data are found");
	for (const address of addresses) {
		const rest = address.replace("pmtiles://" + ORIGIN, "").replace(ORIGIN, "");
		assert.ok(rest.startsWith("/assets/vendor/") && !rest.includes("://"), `address leaves the site: ${address}`);
	}
});

// --- mountPeerMap ---

test("(P1) the wheel zooms: scrollZoom and dragPan are on, and the zoom range is 1 to 7", () => {
	const { log, container } = setup(GEO);
	assert.equal(log.maps.length, 1);
	const options = log.maps[0].options;
	assert.equal(options.scrollZoom, true);
	assert.equal(options.dragPan, true);
	assert.equal(options.container, container);
	assert.equal(options.minZoom, 1);
	assert.equal(options.maxZoom, 7);
	assert.deepEqual(options.attributionControl, { compact: false });
	assert.equal(options.style.sources.protomaps.url, "pmtiles://" + ORIGIN + MAP_DATA_URL);
});

test("the map opens on this validator when it has a position, and on the world when it has none", () => {
	const withSelf = setup(GEO).log.maps[0].options;
	assert.deepEqual(withSelf.center, [4, 3]);
	assert.equal(withSelf.zoom, 3);
	const withoutSelf = setup({ resolved: 1, peers: [{ lat: 1, lng: 2 }] }).log.maps[0].options;
	assert.deepEqual(withoutSelf.center, [12, 22]);
	assert.equal(withoutSelf.zoom, 1.6);
});

test("the first self point is the centre when there are two", () => {
	const { log } = setup({ resolved: 2, peers: [{ lat: 1, lng: 2, self: true }, { lat: 5, lng: 6, self: true }] });
	assert.deepEqual(log.maps[0].options.center, [2, 1]);
});

test("plus and minus buttons without the compass, at the top left", () => {
	const { log } = setup(GEO);
	assert.equal(log.controls.length, 1);
	assert.equal(log.controls[0].position, "top-left");
	assert.equal(log.controls[0].control.options.showCompass, false);
});

test("(P3) the return value is the number of points drawn", () => {
	assert.equal(setup(GEO).drawn, 2);
	assert.equal(setup({ resolved: 0, peers: [] }).drawn, 0);
	assert.equal(setup(null).drawn, 0);
	assert.equal(setup({ resolved: 1, peers: [{ lat: 1, lng: 2 }, { lat: "x", lng: 2 }, { lat: NaN, lng: 2 }] }).drawn, 1);
});

const move = (log, ...hits) => { log.hits = hits; log.handlers.mousemove({ point: { x: 1, y: 2 } }); };

test("(P4) the self popup is built from DOM nodes: bold name, a line break, then the place", () => {
	const { log } = setup(GEO);
	move(log, selfFeature("C, K"));
	const popup = log.popups[0];
	assert.equal(popup.options.closeButton, false);
	assert.equal(popup.options.closeOnClick, false);
	assert.deepEqual(popup.lngLat, [4, 3]);
	const [strong, br, text] = popup.content.children;
	assert.equal(strong.tag, "strong");
	assert.equal(strong.textContent, "network.map.selfName|en|{}");
	assert.equal(br.tag, "br");
	assert.equal(text.textContent, "C, K");
	assert.ok(popup.map, "the popup is added to the map");
	assert.equal(log.canvasStyle.cursor, "pointer");
});

test("this validator wins when another point is drawn under the same spot (two validators in one city)", () => {
	const { log } = setup(GEO);
	move(log, selfFeature("C, K"), peerFeature("C, K"));
	assert.equal(log.popups[0].content.children[0].tag, "strong");
	assert.equal(log.queries[0].options.layers[0], "self");
	assert.deepEqual([...log.queries[0].options.layers].sort(), ["peer", "self"]);
});

test("(P4) another point's popup is its place only, as text", () => {
	const { log } = setup(GEO);
	move(log, peerFeature("A, B"));
	assert.deepEqual(log.popups[0].content.children.map((node) => [node.tag, node.textContent]), [["#text", "A, B"]]);
	assert.ok(log.popups[0].map);
});

test("a point with no place shows no popup", () => {
	const { log } = setup(GEO);
	move(log, peerFeature(""));
	assert.equal(log.popups[0].map, undefined);
});

test("the popup goes away when the pointer is over no point, and when it leaves the map", () => {
	const { log } = setup(GEO);
	move(log, selfFeature("C, K"));
	move(log);
	assert.equal(log.popups[0].removed, 1);
	assert.equal(log.canvasStyle.cursor, "");
	move(log, selfFeature("C, K"));
	log.handlers.mouseout();
	assert.equal(log.popups[0].removed, 2);
});

test("(P4) the source never builds markup from strings: no setHTML and no innerHTML", () => {
	const source = readFileSync(new URL("../../site/assets/js/peer-map.js", import.meta.url), "utf8");
	assert.doesNotMatch(source, /setHTML|innerHTML/);
});

// --- status text ---

test("zero points shows the empty-text key in the status element", () => {
	const { statusElement } = setup({ resolved: 0, peers: [] });
	assert.ok(statusElement.textContent.startsWith("network.map.empty|en"), statusElement.textContent);
});

test("a null geo doc still makes a map and shows the unavailable key", () => {
	const { statusElement, log } = setup(null);
	assert.equal(log.maps.length, 1);
	assert.ok(statusElement.textContent.startsWith("network.map.unavailable|en"), statusElement.textContent);
});

test("status uses the resolved count, singular key for 1 and plural for others", () => {
	const one = setup({ resolved: 1, generatedAt: "2026-12-01T00:00:00Z", peers: [{ lat: 1, lng: 2 }] });
	assert.ok(one.statusElement.textContent.startsWith("network.map.statusOne|en|"), one.statusElement.textContent);
	assert.ok(one.statusElement.textContent.includes('"n":1'));
	const many = setup({ resolved: 5, peers: [{ lat: 1, lng: 2 }] });
	assert.ok(many.statusElement.textContent.startsWith("network.map.statusMany|en|"));
	assert.ok(many.statusElement.textContent.includes('"n":5'));
});
