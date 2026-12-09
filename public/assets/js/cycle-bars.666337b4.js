// ホームの絵 3「cycle の棒」（設計書 6.4 の 3）と、同じ中身の表の行。縦の軸は floorPct（報酬の基準）から 100%。
// 低い値は黒い棒・今の cycle は点線の枠・全ての cycle に valueText を字で添える。model だけを読んで描く。色は home-art-record.css。
import { labelSvgImage, clearSvg, createSvgElement, isCountInRange } from "./svg-element.afcbb9b8.js";

const ID_PREFIX = "art-cycle-bars";
const AXIS_MAX_PCT = 100;
const LOW_UPTIME_PCT = 90; // これより低い cycle の棒は黒にする（cycle 5 の 87.31% を目立たせる）
const CYCLE_COUNT_MAX = 60;
const VIEW_HEIGHT = 340;
const BAR_TOP_Y = 40;
const BAR_BASE_Y = 300;
const BAR_LEFT_X = 100;
const BAR_PITCH = 92;
const BAR_WIDTH = 56;
const BAR_RADIUS = 6;
const RIGHT_MARGIN = 52;
const VALUE_GAP_Y = 12;
const AXIS_LABEL_X = 0;
const CYCLE_LABEL_Y = 328;
const FLOOR_RULE_X1 = 80;

const isUsableCycle = (cycle) => Boolean(cycle) && Number.isFinite(cycle.cycleNumber);
const textOf = (value) => (typeof value === "string" ? value : "");

function pctToY(pct, floorPct) {
  const clamped = Math.min(AXIS_MAX_PCT, Math.max(floorPct, pct));
  return BAR_BASE_Y - ((clamped - floorPct) / (AXIS_MAX_PCT - floorPct)) * (BAR_BASE_Y - BAR_TOP_Y);
}

function barClass(cycle) {
  const modifiers = [cycle.isCurrent ? " art-cycle-bars__bar--open" : "", cycle.uptimePct < LOW_UPTIME_PCT ? " art-cycle-bars__bar--low" : ""];
  return `art-grow art-cycle-bars__bar${modifiers.join("")}`;
}

// 1 本の cycle の当たりの面（棒の間まで含む縦の帯）と、吹き出しに出す字（chart-tip.js が読む）
function buildColumnGroup(svg, cycle, x, nodes) {
  const cycleText = `cycle ${cycle.cycleNumber}`;
  const valueText = textOf(cycle.valueText);
  const dateText = textOf(cycle.dateText);
  const noteText = textOf(cycle.noteText);
  const group = createSvgElement(svg, "g", {
    class: "art-cycle-bars__col", tabindex: 0, "data-tip-value": valueText, "data-tip-label": cycleText, "data-tip-detail": dateText, "data-tip-note": noteText,
    "aria-label": [cycleText, valueText, dateText, noteText].filter(Boolean).join(", "),
  });
  const hit = createSvgElement(svg, "rect", { class: "chart-hit", x: x - (BAR_PITCH - BAR_WIDTH) / 2, y: 0, width: BAR_PITCH, height: VIEW_HEIGHT });
  group.append(hit, ...nodes);
  return group;
}

function buildCycleColumn(svg, cycle, index, floorPct) {
  const x = BAR_LEFT_X + index * BAR_PITCH;
  const centerX = x + BAR_WIDTH / 2;
  const hasBar = Number.isFinite(cycle.uptimePct);
  const y = hasBar ? pctToY(cycle.uptimePct, floorPct) : BAR_BASE_Y;
  const valueClass = hasBar && cycle.uptimePct < LOW_UPTIME_PCT ? "art-cycle-bars__value art-cycle-bars__value--low" : "art-cycle-bars__value";
  const nodes = [];
  if (hasBar) {
    nodes.push(createSvgElement(svg, "rect", { class: barClass(cycle), x, y, width: BAR_WIDTH, height: BAR_BASE_Y - y, rx: BAR_RADIUS }));
  }
  nodes.push(createSvgElement(svg, "text", { class: valueClass, x: centerX, y: y - VALUE_GAP_Y, "text-anchor": "middle" }, textOf(cycle.valueText)));
  nodes.push(createSvgElement(svg, "text", { class: "art-cycle-bars__cycle", x: centerX, y: CYCLE_LABEL_Y, "text-anchor": "middle" }, `cycle ${cycle.cycleNumber}`));
  return [buildColumnGroup(svg, cycle, x, nodes)];
}

export function renderCycleBars(svg, model) {
  const cycles = Array.isArray(model?.cycles) ? model.cycles.filter(isUsableCycle) : [];
  const floorPct = model?.floorPct;
  const isFloorUsable = typeof floorPct === "number" && Number.isFinite(floorPct) && floorPct < AXIS_MAX_PCT;
  if (!isCountInRange(cycles.length, CYCLE_COUNT_MAX) || !isFloorUsable) return clearSvg(svg);
  const width = BAR_LEFT_X + (cycles.length - 1) * BAR_PITCH + BAR_WIDTH + RIGHT_MARGIN;
  const axis = [
    createSvgElement(svg, "text", { class: "art-cycle-bars__axis", x: AXIS_LABEL_X, y: BAR_TOP_Y + 4 }, `${AXIS_MAX_PCT}%`),
    createSvgElement(svg, "text", { class: "art-cycle-bars__axis", x: AXIS_LABEL_X, y: BAR_BASE_Y - 4 }, `${floorPct}%`),
    createSvgElement(svg, "line", { class: "art-cycle-bars__rule", x1: FLOOR_RULE_X1, y1: BAR_BASE_Y, x2: width - RIGHT_MARGIN / 2, y2: BAR_BASE_Y }),
  ];
  const columns = cycles.flatMap((cycle, index) => buildCycleColumn(svg, cycle, index, floorPct));
  svg.replaceChildren(...labelSvgImage(svg, { idBase: ID_PREFIX, viewBox: `0 0 ${width} ${VIEW_HEIGHT}`, label: model.label, description: model.description }), ...axis, ...columns);
}

// 同じ cycles から表の行を作る（行 = cycle 番号・valueText）。今の cycle の「途中」は呼ぶ側が valueText に入れて渡す。
export function renderCycleTable(tbodyElement, cycles) {
  const doc = tbodyElement.ownerDocument;
  const usable = Array.isArray(cycles) ? cycles.filter(isUsableCycle) : [];
  const rows = usable.map((cycle) => {
    const row = doc.createElement("tr");
    const head = doc.createElement("th");
    head.setAttribute("scope", "row");
    head.textContent = String(cycle.cycleNumber);
    const value = doc.createElement("td");
    value.textContent = textOf(cycle.valueText);
    row.append(head, value);
    return row;
  });
  tbodyElement.replaceChildren(...rows);
}
