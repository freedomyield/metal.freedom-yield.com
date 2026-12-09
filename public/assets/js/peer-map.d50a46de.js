// peer-map.js — draws the peer set on a MapLibre map that reads only this site's own map file.
// The MapLibre namespace, the basemap layer builders, the geo document, the dictionary function `t`
// and the marker colours are handed in by the page entrance; this part does not fetch or load anything.

import { MAP_ATTRIBUTION, MAP_DATA_URL, MAP_FLAVOR, MAP_GLYPHS_URL, MAP_LABEL_LANG, MAP_SPRITE_URL } from "./constants.b5581259.js";

const MAP_MAX_ZOOM = 7;
const MAP_MIN_ZOOM = 1;
const START_ZOOM = 1.6;
const SELF_FOCUS_ZOOM = 3;
const WORLD_CENTER = Object.freeze([12, 22]); // [lng, lat]
const SELF_RADIUS = 8;
const SELF_RING_RADIUS = 15;
const PEER_RADIUS = 4;
const BASE_SOURCE_ID = "protomaps";
const PEERS_SOURCE_ID = "peers";
const PEER_LAYER_ID = "peer";
const SELF_RING_LAYER_ID = "self-ring";
const SELF_LAYER_ID = "self";
const POPUP_LAYER_IDS = Object.freeze([SELF_LAYER_ID, PEER_LAYER_ID]);
const DATA_PROTOCOL = "pmtiles://";

function hasPosition(peer) {
  return peer !== null && typeof peer === "object" && Number.isFinite(peer.lat) && Number.isFinite(peer.lng);
}

function placeText(peer) {
  return (peer.city || "") + (peer.city && peer.country ? ", " : "") + (peer.country || "");
}

// A GeoJSON FeatureCollection of the points that have a position. Anything else gives zero points.
export function buildPeerFeatures(geoDoc) {
  const peers = geoDoc !== null && typeof geoDoc === "object" && Array.isArray(geoDoc.peers) ? geoDoc.peers : [];
  const features = peers.filter(hasPosition).map((peer) => ({
    type: "Feature",
    geometry: { type: "Point", coordinates: [peer.lng, peer.lat] },
    properties: { self: peer.self === true, place: placeText(peer) },
  }));
  return { type: "FeatureCollection", features };
}

function buildPointLayers(styles) {
  const isSelf = ["get", "self"];
  return [
    {
      id: PEER_LAYER_ID, type: "circle", source: PEERS_SOURCE_ID, filter: ["!", isSelf],
      paint: {
        "circle-radius": PEER_RADIUS, "circle-color": styles.peer.fillColor, "circle-opacity": 0.9,
        "circle-stroke-width": 1, "circle-stroke-color": styles.peer.color,
      },
    },
    {
      id: SELF_RING_LAYER_ID, type: "circle", source: PEERS_SOURCE_ID, filter: isSelf,
      paint: {
        "circle-radius": SELF_RING_RADIUS, "circle-opacity": 0,
        "circle-stroke-width": 1.5, "circle-stroke-color": styles.self.color, "circle-stroke-opacity": 0.6,
      },
    },
    {
      id: SELF_LAYER_ID, type: "circle", source: PEERS_SOURCE_ID, filter: isSelf,
      paint: {
        "circle-radius": SELF_RADIUS, "circle-color": styles.self.fillColor,
        "circle-stroke-width": 2, "circle-stroke-color": styles.self.color,
      },
    },
  ];
}

// The MapLibre style: every address is the page origin plus a constant (MapLibre wants absolute ones).
export function buildMapStyle({ origin, layers, namedFlavor, features, styles }) {
  return {
    version: 8,
    glyphs: origin + MAP_GLYPHS_URL,
    sprite: origin + MAP_SPRITE_URL,
    sources: {
      [BASE_SOURCE_ID]: { type: "vector", url: DATA_PROTOCOL + origin + MAP_DATA_URL, attribution: MAP_ATTRIBUTION },
      [PEERS_SOURCE_ID]: { type: "geojson", data: features },
    },
    layers: [...layers(BASE_SOURCE_ID, namedFlavor(MAP_FLAVOR), { lang: MAP_LABEL_LANG }), ...buildPointLayers(styles)],
  };
}

// The popup text is made of DOM nodes (the place names come from data, so never markup).
function buildPopupContent(doc, properties, selfName) {
  const box = doc.createElement("span");
  if (properties.self !== true) {
    box.appendChild(doc.createTextNode(properties.place));
    return box;
  }
  const strong = doc.createElement("strong");
  strong.textContent = selfName;
  box.appendChild(strong);
  box.appendChild(doc.createElement("br"));
  box.appendChild(doc.createTextNode(properties.place));
  return box;
}

// One popup for the point under the pointer. The layers are asked together (this validator's layer is
// first), so this validator's popup wins when another validator is drawn under the same spot.
function attachPopups(map, popup, doc, selfName) {
  const hide = () => {
    map.getCanvas().style.cursor = "";
    popup.remove();
  };
  map.on("mousemove", ({ point }) => {
    const feature = map.queryRenderedFeatures(point, { layers: POPUP_LAYER_IDS })[0];
    if (!feature) { hide(); return; }
    map.getCanvas().style.cursor = "pointer";
    if (feature.properties.self !== true && feature.properties.place === "") { popup.remove(); return; }
    popup.setLngLat(feature.geometry.coordinates).setDOMContent(buildPopupContent(doc, feature.properties, selfName)).addTo(map);
  });
  map.on("mouseout", hide);
}

function statusText(geoDoc, lang, t) {
  const resolved = geoDoc.resolved || 0;
  const updated = geoDoc.generatedAt ? new Date(geoDoc.generatedAt).toLocaleString() : "—";
  const key = resolved === 1 ? "network.map.statusOne" : "network.map.statusMany";
  return t(key, lang, { n: resolved, updated });
}

function describeStatus(geoDoc, count, lang, t) {
  if (geoDoc === null || typeof geoDoc !== "object") return t("network.map.unavailable", lang);
  return count === 0 ? t("network.map.empty", lang) : statusText(geoDoc, lang, t);
}

// Returns the number of points drawn. Status text goes to statusElement when given.
export function mountPeerMap(container, geoDoc, { maplibregl, layers, namedFlavor, lang, statusElement, t, styles }) {
  const doc = container.ownerDocument;
  const features = buildPeerFeatures(geoDoc);
  const self = features.features.find((feature) => feature.properties.self);
  const map = new maplibregl.Map({
    container,
    style: buildMapStyle({ origin: doc.location.origin, layers, namedFlavor, features, styles }),
    center: self ? self.geometry.coordinates : WORLD_CENTER,
    zoom: self ? SELF_FOCUS_ZOOM : START_ZOOM,
    minZoom: MAP_MIN_ZOOM,
    maxZoom: MAP_MAX_ZOOM,
    scrollZoom: true,
    dragPan: true,
    attributionControl: { compact: false },
  });
  map.addControl(new maplibregl.NavigationControl({ showCompass: false }), "top-left");
  const popup = new maplibregl.Popup({ closeButton: false, closeOnClick: false, offset: 10 });
  attachPopups(map, popup, doc, t("network.map.selfName", lang));
  const count = features.features.length;
  if (statusElement) statusElement.textContent = describeStatus(geoDoc, count, lang, t);
  return count;
}
