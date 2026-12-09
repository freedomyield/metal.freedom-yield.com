import test from "node:test";
import assert from "node:assert/strict";
import { mountPeerMap } from "../../site/assets/js/peer-map.js";

const fakeT = (key, lang, values = {}) => `${key}|${lang}|${JSON.stringify(values)}`;
const STYLES = { self: { color: "c1", fillColor: "c2" }, peer: { color: "c3", fillColor: "c4" } };

function fakeDoc() {
	const make = (tag) => ({ tag, children: [], textContent: "", appendChild(c) { this.children.push(c); return c; } });
	return { createElement: make, createTextNode: (text) => ({ tag: "#text", textContent: text }) };
}

function fakeL() {
	const log = { markers: [], views: [], tooltips: [], tiles: [], maps: 0 };
	const L = {
		map() { log.maps++; return { setView(...a) { log.views.push(a); } }; },
		tileLayer(url, opts) { log.tiles.push({ url, opts }); return { addTo() {} }; },
		circleMarker(latlng, opts) {
			const m = { latlng, opts, addTo() { return m; }, bindTooltip(c) { log.tooltips.push(c); }, getLatLng() { return latlng; } };
			log.markers.push(m);
			return m;
		},
	};
	return { L, log };
}

function setup(geoDoc) {
	const { L, log } = fakeL();
	const statusElement = { textContent: "" };
	const container = { ownerDocument: fakeDoc() };
	mountPeerMap(container, geoDoc, { L, lang: "en", statusElement, t: fakeT, styles: STYLES });
	return { log, statusElement };
}

test("(B) tiles send the origin as Referer and show the OSM credit (OSM tile usage policy; the site itself is no-referrer)", () => {
	const { log } = setup({ resolved: 0, generatedAt: "2026-12-01T00:00:00Z", peers: [] });
	assert.equal(log.tiles.length, 1);
	assert.equal(log.tiles[0].opts.referrerPolicy, "strict-origin-when-cross-origin");
	assert.match(log.tiles[0].opts.attribution, /OpenStreetMap/);
	assert.match(log.tiles[0].opts.attribution, /https:\/\/www\.openstreetmap\.org\/copyright/);
});

test("(A) one marker per point; points without numeric lat/lng are skipped", () => {
	const { log } = setup({ resolved: 3, generatedAt: "2026-12-01T00:00:00Z", peers: [
		{ lat: 1, lng: 2 }, { lat: 3, lng: 4, self: true, city: "X", country: "Y" }, { lat: "5", lng: 6 }, { lat: 7 },
	] });
	assert.equal(log.markers.length, 2);
});

test("(A) own marker is larger, uses own style, gets a tooltip and the view focuses on it", () => {
	const { log } = setup({ resolved: 2, peers: [{ lat: 1, lng: 2 }, { lat: 3, lng: 4, self: true, city: "C", country: "K" }] });
	const [other, own] = log.markers;
	assert.ok(own.opts.radius > other.opts.radius);
	assert.equal(own.opts.color, "c1");
	assert.equal(other.opts.color, "c3");
	assert.equal(log.tooltips.length, 1);
	assert.deepEqual(log.views[0].slice(0, 2), [[3, 4], 3]);
});

test("(A) zero points shows the empty-text key in the status element", () => {
	const { log, statusElement } = setup({ resolved: 0, peers: [] });
	assert.equal(log.markers.length, 0);
	assert.ok(statusElement.textContent.startsWith("network.map.empty|en"), statusElement.textContent);
});

test("(A) null geo doc shows the unavailable key", () => {
	const { statusElement } = setup(null);
	assert.ok(statusElement.textContent.startsWith("network.map.unavailable|en"), statusElement.textContent);
});

test("(A) status uses the resolved count, singular key for 1 and plural for others", () => {
	const one = setup({ resolved: 1, generatedAt: "2026-12-01T00:00:00Z", peers: [{ lat: 1, lng: 2 }] });
	assert.ok(one.statusElement.textContent.startsWith("network.map.statusOne|en|"), one.statusElement.textContent);
	assert.ok(one.statusElement.textContent.includes('"n":1'));
	const many = setup({ resolved: 5, peers: [{ lat: 1, lng: 2 }] });
	assert.ok(many.statusElement.textContent.startsWith("network.map.statusMany|en|"));
	assert.ok(many.statusElement.textContent.includes('"n":5'));
});
