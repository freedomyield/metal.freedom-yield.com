// ホームの絵 4「外から届かなかった網」（設計書 6.4 の 4）。点と線の網（地図でない・データを持たない抽象の絵）と、7 日の帯。
// 点の配置は決まった種の疑似乱数で、毎回同じ。真ん中の黒い点（この validator）から周りへの線が 1 回だけ切れて戻る動きは CSS（home-art-record.css）。
import { labelSvgImage, clearSvg, createSvgElement, isCountInRange } from "./svg-element.afcbb9b8.js";

const ID_PREFIX = "art-outage-net";
const NET_SEED = 20261207;
const NET_POINT_COUNT = 40;
const NET_MAX_TRIES = 5000;
const NET_WIDTH = 800;
const NET_HEIGHT = 360;
const NET_MARGIN_X = 40;
const NET_MARGIN_Y = 30;
const POINT_MIN_DISTANCE = 62;
const CENTER = Object.freeze({ x: 400, y: 180 });
const CENTER_CLEARANCE = 70;
const NEIGHBOR_COUNT = 2;
const OWN_LINK_COUNT = 6;
const DOT_RADIUS = 4;
const OWN_RADIUS = 11;

const WEEK_WIDTH = 800;
const WEEK_HEIGHT = 70;
const WEEK_LEFT_X = 20;
const WEEK_RIGHT_X = 780;
const WEEK_BASE_Y = 30;
const WEEK_DAY_TOP_Y = 22;
const WEEK_DAY_BOTTOM_Y = 38;
const WEEK_GAP_Y = 24;
const WEEK_GAP_HEIGHT = 12;
const WEEK_GAP_RADIUS = 6;
const WEEK_DAY_COUNT_MAX = 31;

// mulberry32。同じ種なら同じ並びを返す小さな疑似乱数。
function createRandom(seed) {
  let state = seed | 0;
  return () => {
    state = (state + 0x6d2b79f5) | 0;
    let t = Math.imul(state ^ (state >>> 15), 1 | state);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

const squaredDistance = (a, b) => (a.x - b.x) ** 2 + (a.y - b.y) ** 2;
const isFarEnough = (candidate, points) =>
  squaredDistance(candidate, CENTER) > CENTER_CLEARANCE ** 2 && points.every((p) => squaredDistance(candidate, p) > POINT_MIN_DISTANCE ** 2);

function scatterPoints() {
  const random = createRandom(NET_SEED);
  const points = [];
  for (let tries = 0; points.length < NET_POINT_COUNT && tries < NET_MAX_TRIES; tries += 1) {
    const candidate = {
      x: NET_MARGIN_X + random() * (NET_WIDTH - 2 * NET_MARGIN_X),
      y: NET_MARGIN_Y + random() * (NET_HEIGHT - 2 * NET_MARGIN_Y),
    };
    if (isFarEnough(candidate, points)) points.push(candidate);
  }
  return points;
}

function nearestIndexes(from, points, count, skipIndex = -1) {
  return points
    .map((point, index) => ({ index, distance: squaredDistance(from, point) }))
    .filter((entry) => entry.index !== skipIndex)
    .sort((a, b) => a.distance - b.distance)
    .slice(0, count)
    .map((entry) => entry.index);
}

// 各点から近い 2 点への線。同じ組は 1 本だけ。
function buildEdgePairs(points) {
  const pairs = new Map();
  points.forEach((point, index) => {
    for (const other of nearestIndexes(point, points, NEIGHBOR_COUNT, index)) {
      pairs.set(`${Math.min(index, other)}-${Math.max(index, other)}`, [index, other]);
    }
  });
  return [...pairs.values()];
}

const fixed = (value) => value.toFixed(1);
const lineBetween = (svg, className, a, b) =>
  createSvgElement(svg, "line", { class: className, x1: fixed(a.x), y1: fixed(a.y), x2: fixed(b.x), y2: fixed(b.y) });

export function renderOutageNet(svg, model) {
  if (!model) return clearSvg(svg);
  const points = scatterPoints();
  const edges = buildEdgePairs(points).map(([a, b]) => lineBetween(svg, "art-outage-net__edge", points[a], points[b]));
  const links = nearestIndexes(CENTER, points, OWN_LINK_COUNT).map((index) => lineBetween(svg, "art-outage-net__link", CENTER, points[index]));
  const dots = points.map((p) => createSvgElement(svg, "circle", { class: "art-outage-net__dot", cx: fixed(p.x), cy: fixed(p.y), r: DOT_RADIUS }));
  const own = createSvgElement(svg, "circle", { class: "art-outage-net__ours", cx: CENTER.x, cy: CENTER.y, r: OWN_RADIUS });
  const edgeGroup = createSvgElement(svg, "g", { class: "art-outage-net__edges" });
  edgeGroup.append(...edges);
  const linkGroup = createSvgElement(svg, "g", { class: "art-outage-net__links" });
  linkGroup.append(...links);
  svg.replaceChildren(...labelSvgImage(svg, { idBase: ID_PREFIX, viewBox: `0 0 ${NET_WIDTH} ${NET_HEIGHT}`, label: model.label, description: model.description }), edgeGroup, linkGroup, ...dots, own);
}

const isFraction = (value) => typeof value === "number" && Number.isFinite(value) && value >= 0 && value <= 1;

// 7 日の帯の飾り。黒い区間 = 届かなかった時間。どちらかの割合が使えない・区間が空なら何も描かない。
export function renderOutageWeek(svg, model) {
  const isUsable = model && isCountInRange(model.dayCount, WEEK_DAY_COUNT_MAX)
    && isFraction(model.outageStartFraction) && isFraction(model.outageEndFraction) && model.outageStartFraction < model.outageEndFraction;
  if (!isUsable) return clearSvg(svg);
  const span = WEEK_RIGHT_X - WEEK_LEFT_X;
  const days = Array.from({ length: model.dayCount + 1 }, (_, k) => {
    const x = WEEK_LEFT_X + (k / model.dayCount) * span;
    return createSvgElement(svg, "line", { class: "art-outage-week__day", x1: x, y1: WEEK_DAY_TOP_Y, x2: x, y2: WEEK_DAY_BOTTOM_Y });
  });
  const base = createSvgElement(svg, "line", { class: "art-outage-week__base", x1: WEEK_LEFT_X, y1: WEEK_BASE_Y, x2: WEEK_RIGHT_X, y2: WEEK_BASE_Y });
  const gap = createSvgElement(svg, "rect", {
    class: "art-outage-week__gap",
    x: WEEK_LEFT_X + model.outageStartFraction * span,
    y: WEEK_GAP_Y,
    width: (model.outageEndFraction - model.outageStartFraction) * span,
    height: WEEK_GAP_HEIGHT,
    rx: WEEK_GAP_RADIUS,
  });
  svg.setAttribute("viewBox", `0 0 ${WEEK_WIDTH} ${WEEK_HEIGHT}`);
  svg.setAttribute("aria-hidden", "true");
  svg.setAttribute("focusable", "false");
  svg.replaceChildren(base, ...days, gap);
}
