// 「この cycle の累積の稼働」の細い線（設計書 6.5）。buildUptimeBandPath は純関数、renderUptimeBand は SVG に描く。
// 線の色・太さは CSS（クラス名だけを付ける。ホームは glyph-field.css・運用の記録は day-strip.css）。目盛りは 75〜100%、80% の目安の線を 1 本。
import { CUMULATIVE_BAND_MAX_PCT, CUMULATIVE_BAND_MIN_PCT, REWARD_UPTIME_PCT } from "./constants.js";
import { planColumns } from "./glyph-field-layout.js";
import { dayStripTickX, dayStripViewWidth } from "./day-strip.js";

const SVG_NAMESPACE = "http://www.w3.org/2000/svg";
const BAND_SPAN_PCT = CUMULATIVE_BAND_MAX_PCT - CUMULATIVE_BAND_MIN_PCT;

// 目盛りの外は端に留める。
function pctToY(pct, heightPx) {
  const clamped = Math.min(CUMULATIVE_BAND_MAX_PCT, Math.max(CUMULATIVE_BAND_MIN_PCT, pct));
  return heightPx * (1 - (clamped - CUMULATIVE_BAND_MIN_PCT) / BAND_SPAN_PCT);
}

function groupBySegment(points) {
  const groups = new Map();
  for (const point of points) {
    if (!groups.has(point.segment)) groups.set(point.segment, []);
    groups.get(point.segment).push(point.xy);
  }
  return [...groups.entries()].sort((a, b) => a[0] - b[0]).map(([, xy]) => xy);
}

// x は glyph-field-layout.js の列と同じ割り付け（列の中心）。窓の外の日は落とす。
export function buildUptimeBandPath(stripModel, { widthPx, heightPx, isNarrow = false } = {}) {
  const plan = planColumns(stripModel, isNarrow);
  const columnPx = plan.totalCount > 0 ? widthPx / plan.totalCount : widthPx;
  const indexByDate = new Map(plan.days.map((day, index) => [day.dateUtc, index]));
  const cumulative = Array.isArray(stripModel?.cumulative) ? stripModel.cumulative : [];
  const points = cumulative
    .filter((row) => row && indexByDate.has(row.dateUtc) && Number.isFinite(row.uptimePct) && Number.isInteger(row.segment))
    .map((row) => ({
      segment: row.segment,
      xy: { x: (indexByDate.get(row.dateUtc) + 0.5) * columnPx, y: pctToY(row.uptimePct, heightPx) },
    }));
  return {
    segments: groupBySegment(points),
    rewardLineY: pctToY(REWARD_UPTIME_PCT, heightPx),
    widthPx,
    heightPx,
  };
}

// 運用の記録のページの帯（day-strip.js）に合わせた線。x は帯の目盛りと同じ割り付け、幅は帯の viewBox の幅。
// 高さは帯の幅に対する固定の値で、帯と同じく幅 100% に縮む（縦横の比を保つので x が揃う）。帯に無い日の点は落とす。
const DAY_STRIP_BAND_HEIGHT = 48;

export function buildDayStripUptimeBand(plan, cumulative) {
  const days = Array.isArray(plan?.days) ? plan.days : [];
  const futureDayCount = Number.isInteger(plan?.futureDayCount) && plan.futureDayCount > 0 ? plan.futureDayCount : 0;
  const indexByDate = new Map(days.map((day, index) => [day?.dateUtc, index]));
  const points = (Array.isArray(cumulative) ? cumulative : [])
    .filter((row) => row && indexByDate.has(row.dateUtc) && Number.isFinite(row.uptimePct) && Number.isInteger(row.segment))
    .map((row) => ({
      segment: row.segment,
      xy: { x: dayStripTickX(indexByDate.get(row.dateUtc)), y: pctToY(row.uptimePct, DAY_STRIP_BAND_HEIGHT) },
    }));
  return {
    segments: groupBySegment(points),
    rewardLineY: pctToY(REWARD_UPTIME_PCT, DAY_STRIP_BAND_HEIGHT),
    widthPx: dayStripViewWidth(days.length + futureDayCount),
    heightPx: DAY_STRIP_BAND_HEIGHT,
  };
}

function makeSvgElement(svg, tagName, attributes) {
  const element = svg.ownerDocument.createElementNS(SVG_NAMESPACE, tagName);
  for (const [name, value] of Object.entries(attributes)) element.setAttribute(name, value);
  return element;
}

// 1 点だけの segment は同じ点への線にして、丸い端で点として見える形にする。
function toPathData(segment) {
  const [first, ...rest] = segment;
  const lines = (rest.length > 0 ? rest : [first]).map((point) => `L${point.x} ${point.y}`);
  return [`M${first.x} ${first.y}`, ...lines].join(" ");
}

export function renderUptimeBand(svg, band) {
  svg.setAttribute("viewBox", `0 0 ${band.widthPx} ${band.heightPx}`);
  const rewardLine = makeSvgElement(svg, "line", {
    class: "uptime-band__reward",
    x1: 0,
    x2: band.widthPx,
    y1: band.rewardLineY,
    y2: band.rewardLineY,
  });
  const paths = band.segments
    .filter((segment) => segment.length > 0)
    .map((segment) => makeSvgElement(svg, "path", { class: "uptime-band__line", d: toPathData(segment) }));
  svg.replaceChildren(rewardLine, ...paths);
}
