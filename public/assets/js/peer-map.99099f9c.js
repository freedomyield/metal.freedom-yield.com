// peer-map.js — draws the peer set on a Leaflet map. The Leaflet namespace `L`,
// the geo document, the dictionary function `t` and the marker colours are
// handed in by the page entrance; this part does not fetch or load anything.

import { TILE_URL_TEMPLATE, TILE_ATTRIBUTION, TILE_REFERRER_POLICY } from "./constants.eedc066d.js";

const MAP_OPTIONS = Object.freeze({
  center: [22, 12], zoom: 2, minZoom: 2, maxZoom: 6, worldCopyJump: true,
  zoomControl: true, scrollWheelZoom: false, dragging: true, attributionControl: true,
});
const TILE_OPTIONS = Object.freeze({ maxZoom: 8, className: "peer-map-tile", attribution: TILE_ATTRIBUTION, referrerPolicy: TILE_REFERRER_POLICY });
const SELF_MARKER = Object.freeze({ radius: 9, weight: 2, fillOpacity: 0.95, interactive: true });
const PEER_MARKER = Object.freeze({ radius: 3, weight: 1, fillOpacity: 0.55, interactive: false });
const SELF_FOCUS_ZOOM = 3;
const TOOLTIP_OPTIONS = Object.freeze({ direction: "top", offset: [0, -8], opacity: 0.95 });

function hasPosition(peer) {
  return typeof peer.lat === "number" && typeof peer.lng === "number";
}

function buildSelfTooltip(doc, name, place) {
  const box = doc.createElement("span");
  const strong = doc.createElement("strong");
  strong.textContent = name;
  box.appendChild(strong);
  box.appendChild(doc.createElement("br"));
  box.appendChild(doc.createTextNode(place));
  return box;
}

function placeText(peer) {
  return (peer.city || "") + (peer.city && peer.country ? ", " : "") + (peer.country || "");
}

function addPeerMarker(L, map, peer, styles) {
  const isSelf = !!peer.self;
  const style = isSelf ? styles.self : styles.peer;
  return L.circleMarker([peer.lat, peer.lng], { ...(isSelf ? SELF_MARKER : PEER_MARKER), ...style }).addTo(map);
}

function statusText(geoDoc, lang, t) {
  const resolved = geoDoc.resolved || 0;
  const updated = geoDoc.generatedAt ? new Date(geoDoc.generatedAt).toLocaleString() : "—";
  const key = resolved === 1 ? "network.map.statusOne" : "network.map.statusMany";
  return t(key, lang, { n: resolved, updated });
}

// Returns the number of markers drawn. Status text goes to statusElement when given.
export function mountPeerMap(container, geoDoc, { L, lang, statusElement, t, styles }) {
  const map = L.map(container, MAP_OPTIONS);
  L.tileLayer(TILE_URL_TEMPLATE, TILE_OPTIONS).addTo(map);
  const setStatus = (text) => { if (statusElement) statusElement.textContent = text; };
  if (geoDoc === null || typeof geoDoc !== "object") {
    setStatus(t("network.map.unavailable", lang));
    return 0;
  }
  const peers = Array.isArray(geoDoc.peers) ? geoDoc.peers.filter(hasPosition) : [];
  let ownMarker = null;
  for (const peer of peers) {
    const marker = addPeerMarker(L, map, peer, styles);
    if (!peer.self) continue;
    ownMarker = marker;
    marker.bindTooltip(
      buildSelfTooltip(container.ownerDocument, t("network.map.selfName", lang), placeText(peer)),
      TOOLTIP_OPTIONS,
    );
  }
  setStatus(peers.length === 0 ? t("network.map.empty", lang) : statusText(geoDoc, lang, t));
  if (ownMarker) map.setView(ownMarker.getLatLng(), SELF_FOCUS_ZOOM, { animate: true });
  return peers.length;
}
