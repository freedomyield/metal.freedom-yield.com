// ホームの絵 2「日の目盛り」（設計書 6.4 の 2）。運用した日を 1 日 1 本の線で並べ、cycle の始まりは長い線と「cN」、
// 外から届かなかった日は短い線にする。model だけを読んで描く（取得しない・色の値を持たない。色は home-art-record.css）。
// このファイルは、ホームの絵の 4 部品が共有する SVG の道具（createSvgElement・beginArt・clearArt）の置き場も兼ねる。

const SVG_NAMESPACE = "http://www.w3.org/2000/svg";

const TICK_PITCH = 5;
const SIDE_MARGIN = 10;
const VIEW_HEIGHT = 230;
const BASE_Y = 150;
const TICK_TOP_Y = 70;
const TICK_CYCLE_TOP_Y = 30;
const TICK_GAP_TOP_Y = 118;
const CYCLE_LABEL_Y = 176;
const DAY_COUNT_MAX = 3660; // 10 年分。外から来た数が桁違いに大きい時に描き続けない上限
const ID_PREFIX = "art-day-ticks";

// 外から来た数は、有限の整数で 1 以上・上限以下の時だけ使う（それ以外は描かない）。
export function isCountInRange(value, max) {
  return Number.isInteger(value) && value >= 1 && value <= max;
}

export function createSvgElement(svg, tagName, attributes = {}, text = null) {
  const element = svg.ownerDocument.createElementNS(SVG_NAMESPACE, tagName);
  for (const [name, value] of Object.entries(attributes)) element.setAttribute(name, value);
  if (text !== null) element.textContent = text;
  return element;
}

// 図の役（role="img"・題・説明）を svg に付け、題と説明の要素を返す（子の先頭に置く）。
export function beginArt(svg, idPrefix, viewBox, { label, description }) {
  const title = createSvgElement(svg, "title", { id: `${idPrefix}-title` }, String(label ?? ""));
  const desc = createSvgElement(svg, "desc", { id: `${idPrefix}-desc` }, String(description ?? ""));
  svg.setAttribute("viewBox", viewBox);
  svg.setAttribute("role", "img");
  svg.setAttribute("aria-labelledby", `${idPrefix}-title ${idPrefix}-desc`);
  return [title, desc];
}

export function clearArt(svg) {
  svg.replaceChildren();
}

// 範囲の外・整数でない番号は、下の目盛りの繰り返し（0 から dayCount 未満の整数）が一度も当たらないので、その印だけ自然に描かれない。
function collectCycleStarts(model) {
  const byDay = new Map();
  if (!Array.isArray(model.cycleStarts)) return byDay;
  for (const start of model.cycleStarts) {
    if (start && Number.isFinite(start.cycleNumber)) {
      byDay.set(start.dayIndex, start.cycleNumber);
    }
  }
  return byDay;
}

function collectOutageDays(model) {
  if (!Array.isArray(model.outageDayIndexes)) return new Set();
  return new Set(model.outageDayIndexes);
}

function tickAttributes(x, kind) {
  const topY = { cycle: TICK_CYCLE_TOP_Y, gap: TICK_GAP_TOP_Y, normal: TICK_TOP_Y }[kind];
  const modifier = kind === "normal" ? "" : ` art-day-ticks__tick--${kind}`;
  return { class: `art-day-ticks__tick${modifier}`, x1: x, y1: topY, x2: x, y2: BASE_Y };
}

export function renderDayTicks(svg, model) {
  if (!model || !isCountInRange(model.dayCount, DAY_COUNT_MAX)) return clearArt(svg);
  const width = SIDE_MARGIN * 2 + model.dayCount * TICK_PITCH;
  const cycleStarts = collectCycleStarts(model);
  const outageDays = collectOutageDays(model);
  const ticks = [];
  const labels = [];
  for (let day = 0; day < model.dayCount; day += 1) {
    const x = SIDE_MARGIN + day * TICK_PITCH + TICK_PITCH / 2;
    const kind = cycleStarts.has(day) ? "cycle" : outageDays.has(day) ? "gap" : "normal";
    ticks.push(createSvgElement(svg, "line", tickAttributes(x, kind)));
    if (kind === "cycle") {
      labels.push(createSvgElement(svg, "text", { class: "art-day-ticks__cycle", x, y: CYCLE_LABEL_Y, "text-anchor": "middle" }, `c${cycleStarts.get(day)}`));
    }
  }
  const reveal = createSvgElement(svg, "rect", { class: "art-grow art-day-ticks__reveal", x: 0, y: 0, width, height: VIEW_HEIGHT });
  const clip = createSvgElement(svg, "clipPath", { id: `${ID_PREFIX}-reveal` });
  clip.append(reveal);
  const ticksGroup = createSvgElement(svg, "g", { "clip-path": `url(#${ID_PREFIX}-reveal)` });
  ticksGroup.append(...ticks);
  const base = createSvgElement(svg, "line", { class: "art-day-ticks__base", x1: SIDE_MARGIN, y1: BASE_Y + 0.5, x2: width - SIDE_MARGIN, y2: BASE_Y + 0.5 });
  svg.replaceChildren(...beginArt(svg, ID_PREFIX, `0 0 ${width} ${VIEW_HEIGHT}`, model), clip, ticksGroup, ...labels, base);
}
