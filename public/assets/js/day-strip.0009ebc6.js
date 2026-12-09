// ホームの絵 2「日の目盛り」（設計書 6.4 の 2）。運用した日を 1 日 1 本の線で並べ、cycle の始まりは長い線と「cN」、
// 外から届かなかった日は短い線にする。model だけを読んで描く（取得しない・色の値を持たない。色は home-art-record.css）。

import { createSvgElement, clearSvg, labelSvgImage, isCountInRange } from "./svg-element.afcbb9b8.js";
import { DAY_STATES, FIRST_ANCHORED_CYCLE } from "./record-strip-model.18a2b9b4.js";

const TICK_PITCH = 5;
const SIDE_MARGIN = 10;
const VIEW_HEIGHT = 230;
const BASE_Y = 150;
const TICK_TOP_Y = 70;
const TICK_CYCLE_TOP_Y = 30;
const TICK_GAP_TOP_Y = 118;
const CYCLE_LABEL_Y = 176;
const BAND_TOP_Y = 20; // cycle の帯（吹き出しの当たり）の上下。長い線の上から「cN」の字の下まで
const BAND_BOTTOM_Y = 186;
const DAY_COUNT_MAX = 3660; // 10 年分。外から来た数が桁違いに大きい時に描き続けない上限
const ID_PREFIX = "art-day-ticks";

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

// cycle ごとの帯（始まりの日から次の始まりの前の日まで）。吹き出しの字は chart-tip.js が読む
function buildCycleBands(svg, model, width) {
  if (!Array.isArray(model.cycleStarts)) return [];
  const starts = model.cycleStarts
    .filter((start) => start && Number.isInteger(start.cycleNumber) && Number.isInteger(start.dayIndex) && start.dayIndex >= 0 && start.dayIndex < model.dayCount)
    .sort((a, b) => a.dayIndex - b.dayIndex);
  return starts.map((start, index) => {
    const x = SIDE_MARGIN + start.dayIndex * TICK_PITCH;
    const nextX = index + 1 < starts.length ? SIDE_MARGIN + starts[index + 1].dayIndex * TICK_PITCH : width - SIDE_MARGIN;
    const cycleText = `cycle ${start.cycleNumber}`;
    const dateText = typeof start.dateText === "string" ? start.dateText : "";
    const band = createSvgElement(svg, "g", {
      class: "art-day-ticks__band", tabindex: 0, "data-tip-value": dateText, "data-tip-label": cycleText,
      "aria-label": [cycleText, dateText].filter(Boolean).join(", "),
    });
    band.append(createSvgElement(svg, "rect", { class: "chart-hit", x, y: BAND_TOP_Y, width: nextX - x, height: BAND_BOTTOM_Y - BAND_TOP_Y }));
    return band;
  });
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
  if (!model || !isCountInRange(model.dayCount, DAY_COUNT_MAX)) return clearSvg(svg);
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
  const bands = buildCycleBands(svg, model, width);
  svg.replaceChildren(...labelSvgImage(svg, { idBase: ID_PREFIX, viewBox: `0 0 ${width} ${VIEW_HEIGHT}`, label: model.label, description: model.description }), ...bands, clip, ticksGroup, ...labels, base);
}

// ---------- 運用の記録のページの日ごとの帯（設計書 6.5・7.7）----------
// createDayStrip は描くだけ。日の分け方は classifyDay の結果（days[i].state）を受け取り、ここで判定し直さない。
// 状態は印の形（class）で分け、色は day-strip.css だけが持つ。札（cN・peer 0）は基線より下に置く。
const STRIP_PITCH = 8;
const STRIP_SIDE_MARGIN = 12;
const STRIP_VIEW_HEIGHT = 190;
const STRIP_ANCHOR_Y = 14;
const STRIP_ANCHOR_HALF = 5;
const STRIP_CYCLE_TOP_Y = 26;
const STRIP_TICK_TOP_Y = 56;
const STRIP_SERIOUS_TOP_Y = 104;
const STRIP_BASE_Y = 130;
const STRIP_CURSOR_TOP_Y = 44;
const STRIP_UNKNOWN_HALF_WIDTH = 2;
const STRIP_CYCLE_LABEL_Y = 154;
const STRIP_NOTE_Y = 176;
const STRIP_ID_PREFIX = "day-strip";
const KNOWN_DAY_STATES = new Set(Object.values(DAY_STATES));

// 帯の x の割り付け（累積の線 uptime-band.js も同じ割り付けを使い、目盛りと線の x を揃える）。
export const dayStripTickX = (index) => STRIP_SIDE_MARGIN + index * STRIP_PITCH + STRIP_PITCH / 2;
export const dayStripViewWidth = (columnCount) => STRIP_SIDE_MARGIN * 2 + columnCount * STRIP_PITCH;
const dayStateOf = (day) => (day && KNOWN_DAY_STATES.has(day.state) ? day.state : DAY_STATES.UNKNOWN);

// 0 未満・数でない・有限でない → 0。小数は切り捨て。桁違いに大きい数は上限で止める。
function normalizeFutureDayCount(value) {
  if (typeof value !== "number" || !Number.isFinite(value) || value < 0) return 0;
  return Math.min(Math.floor(value), DAY_COUNT_MAX);
}

// 範囲（0 から日の数未満の整数）の外・cycle の番号が数でない行は落とす。
function pickCycleStarts(cycleStarts, dayCount) {
  if (!Array.isArray(cycleStarts)) return [];
  return cycleStarts.filter((start) => start && Number.isInteger(start.dayIndex)
    && start.dayIndex >= 0 && start.dayIndex < dayCount && Number.isFinite(start.cycleNumber));
}

function createStateTick(svg, x, state) {
  const className = `day-strip__tick day-strip__tick--${state}`;
  if (state === DAY_STATES.UNKNOWN) {
    const height = STRIP_BASE_Y - STRIP_TICK_TOP_Y;
    return createSvgElement(svg, "rect", { class: className, x: x - STRIP_UNKNOWN_HALF_WIDTH, y: STRIP_TICK_TOP_Y, width: STRIP_UNKNOWN_HALF_WIDTH * 2, height });
  }
  const topY = state === DAY_STATES.SERIOUS ? STRIP_SERIOUS_TOP_Y : STRIP_TICK_TOP_Y;
  return createSvgElement(svg, "line", { class: className, x1: x, y1: topY, x2: x, y2: STRIP_BASE_Y });
}

// 重い日の言葉: peer が 0 なら「peer 0」、それ以外は記録された container の状態。続きの最初の日にだけ添える。
function seriousNoteText(day) {
  if (day.peerCount === 0) return "peer 0";
  return typeof day.containerStatus === "string" ? day.containerStatus : "";
}

function buildSeriousNotes(svg, days) {
  return days.flatMap((day, index) => {
    const isRunStart = dayStateOf(day) === DAY_STATES.SERIOUS && dayStateOf(days[index - 1]) !== DAY_STATES.SERIOUS;
    if (!isRunStart) return [];
    return [createSvgElement(svg, "text", { class: "day-strip__note", x: dayStripTickX(index), y: STRIP_NOTE_Y, "text-anchor": "start" }, seriousNoteText(day))];
  });
}

function buildCycleMarks(svg, starts) {
  return starts.flatMap((start) => {
    const x = dayStripTickX(start.dayIndex) - STRIP_PITCH / 2;
    const nodes = [
      createSvgElement(svg, "line", { class: "day-strip__cycle-line", x1: x, y1: STRIP_CYCLE_TOP_Y, x2: x, y2: STRIP_BASE_Y }),
      createSvgElement(svg, "text", { class: "day-strip__cycle", x, y: STRIP_CYCLE_LABEL_Y, "text-anchor": "start" }, `c${start.cycleNumber}`),
    ];
    if (start.hasAnchor === true && start.cycleNumber >= FIRST_ANCHORED_CYCLE) {
      const d = `M${x} ${STRIP_ANCHOR_Y - STRIP_ANCHOR_HALF} L${x + STRIP_ANCHOR_HALF} ${STRIP_ANCHOR_Y} L${x} ${STRIP_ANCHOR_Y + STRIP_ANCHOR_HALF} L${x - STRIP_ANCHOR_HALF} ${STRIP_ANCHOR_Y} Z`;
      nodes.push(createSvgElement(svg, "path", { class: "day-strip__anchor", d }));
    }
    return nodes;
  });
}

function buildFutureFrame(svg, dayCount, futureDayCount) {
  if (futureDayCount === 0) return [];
  const x = STRIP_SIDE_MARGIN + dayCount * STRIP_PITCH + 1;
  const width = futureDayCount * STRIP_PITCH - 2;
  return [createSvgElement(svg, "rect", { class: "day-strip__future", x, y: STRIP_TICK_TOP_Y, width, height: STRIP_BASE_Y - STRIP_TICK_TOP_Y })];
}

// 目盛りは左から描く覆い（art-grow）の中に置く。動かすかどうかは CSS と外側の [data-draw] が決める。
function drawStrip(svg, days, futureDayCount, cycleStarts) {
  const width = dayStripViewWidth(days.length + futureDayCount);
  const reveal = createSvgElement(svg, "rect", { class: "art-grow day-strip__reveal", x: 0, y: 0, width, height: STRIP_VIEW_HEIGHT });
  const clip = createSvgElement(svg, "clipPath", { id: `${STRIP_ID_PREFIX}-reveal` });
  clip.append(reveal);
  const ticks = createSvgElement(svg, "g", { "clip-path": `url(#${STRIP_ID_PREFIX}-reveal)` });
  ticks.append(...days.map((day, index) => createStateTick(svg, dayStripTickX(index), dayStateOf(day))));
  const base = createSvgElement(svg, "line", { class: "day-strip__base", x1: STRIP_SIDE_MARGIN, y1: STRIP_BASE_Y + 0.5, x2: width - STRIP_SIDE_MARGIN, y2: STRIP_BASE_Y + 0.5 });
  const cursor = createSvgElement(svg, "line", { class: "day-strip__cursor", x1: 0, y1: STRIP_CURSOR_TOP_Y, x2: 0, y2: STRIP_BASE_Y, visibility: "hidden" });
  svg.setAttribute("viewBox", `0 0 ${width} ${STRIP_VIEW_HEIGHT}`);
  svg.replaceChildren(clip, ticks, ...buildFutureFrame(svg, days.length, futureDayCount), base,
    ...buildCycleMarks(svg, cycleStarts), ...buildSeriousNotes(svg, days), cursor);
  return { cursor, width };
}

const NO_STRIP = Object.freeze({ selectDay() {}, destroy() {} });

// なぞった点の x（画面の px）を、日の番号へ。残りの日・余白の上は端の日に留める。
function dayIndexAtClientX(svg, clientX, viewWidth, dayCount) {
  const rect = svg.getBoundingClientRect();
  if (!rect || !(rect.width > 0) || !Number.isFinite(clientX)) return -1;
  const viewX = ((clientX - rect.left) / rect.width) * viewWidth;
  return Math.min(dayCount - 1, Math.max(0, Math.floor((viewX - STRIP_SIDE_MARGIN) / STRIP_PITCH)));
}

function bindStripInput(svg, { readSelected, select, lastIndex, viewWidth }) {
  const onKeyDown = (event) => {
    // 何も選んでいない時の最初の矢印は、最新の日（右の端）を選ぶ。
    const hasSelection = readSelected() >= 0;
    const step = hasSelection ? 1 : 0;
    const from = hasSelection ? readSelected() : lastIndex;
    const targets = { ArrowLeft: from - step, ArrowRight: from + step, Home: 0, End: lastIndex };
    if (!Object.hasOwn(targets, event.key)) return;
    event.preventDefault();
    select(Math.min(lastIndex, Math.max(0, targets[event.key])));
  };
  const onPointer = (event) => {
    const index = dayIndexAtClientX(svg, event.clientX, viewWidth, lastIndex + 1);
    if (index >= 0) select(index);
  };
  const bindings = [["keydown", onKeyDown], ["pointermove", onPointer], ["pointerdown", onPointer]];
  for (const [type, handler] of bindings) svg.addEventListener(type, handler);
  return () => { for (const [type, handler] of bindings) svg.removeEventListener(type, handler); };
}

export function createDayStrip(svg, { days, futureDayCount, cycleStarts, onSelect } = {}) {
  if (!Array.isArray(days) || days.length === 0 || days.length > DAY_COUNT_MAX) {
    svg.replaceChildren();
    svg.removeAttribute("tabindex");
    svg.setAttribute("aria-hidden", "true");
    return NO_STRIP;
  }
  const future = normalizeFutureDayCount(futureDayCount);
  const { cursor, width } = drawStrip(svg, days, future, pickCycleStarts(cycleStarts, days.length));
  svg.removeAttribute("aria-hidden");
  svg.setAttribute("tabindex", "0");
  let selectedIndex = -1;
  const lastIndex = days.length - 1;
  const select = (index) => {
    selectedIndex = index;
    const x = dayStripTickX(index);
    cursor.setAttribute("x1", x);
    cursor.setAttribute("x2", x);
    cursor.removeAttribute("visibility");
    if (typeof onSelect === "function") onSelect(days[index], index);
  };
  const unbind = bindStripInput(svg, { readSelected: () => selectedIndex, select, lastIndex, viewWidth: width });
  return {
    selectDay(index) {
      if (Number.isInteger(index)) select(Math.min(lastIndex, Math.max(0, index)));
    },
    destroy() {
      unbind();
      svg.removeAttribute("tabindex");
    },
  };
}
