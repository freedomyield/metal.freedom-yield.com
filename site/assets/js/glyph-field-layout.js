// 記録の帯の配置（純関数。DOM に触らない）。record-strip-model.js の model から、
// 「どの列がどこにあり、どれだけ高いか」を決めるところまで。描くのは glyph-field.js。
// 設計書 6.5（日の列・高さ・刻印の印）・6.9（スマホは直近 30 日）。
import { DAY_STATES, FIRST_ANCHORED_CYCLE, countSeriousDays } from "./record-strip-model.js";
import { MOBILE_STRIP_DAYS, PEER_SCALE_MAX, SECONDS_PER_DAY } from "./constants.js";
import { deriveCycleNumber } from "./derived-values.js";

// 描く枠の寸法（色ではない）。列の下に目盛りの札を置く帯と、上の余白。
export const FIELD_FRAME = Object.freeze({ axisBandPx: 40, topPadPx: 8 });
const HEIGHT_DIGIT_COUNT = 4;

const isPlainObject = (value) => typeof value === "object" && value !== null && !Array.isArray(value);
const isFiniteNumber = (value) => typeof value === "number" && Number.isFinite(value);
const listOf = (value) => (Array.isArray(value) ? value : []);
const dateUtcOfUnix = (unix) => new Date(unix * 1000).toISOString().slice(0, 10);

function assertPositiveSize(widthPx, heightPx) {
  if (!isFiniteNumber(widthPx) || widthPx <= 0 || !isFiniteNumber(heightPx) || heightPx <= 0) {
    throw new TypeError("widthPx and heightPx must be positive finite numbers");
  }
}

// 最後の日の翌日の 0 時から今の cycle の終わりまでの日数（欠け・始まっていない cycle は 0）。
function countFutureDays(stripModel, lastDay) {
  const current = isPlainObject(stripModel.current) ? stripModel.current : {};
  if (!lastDay || !Number.isInteger(current.startUnix) || !Number.isInteger(current.endUnix)) return 0;
  const nextDayStartUnix = Date.parse(`${lastDay.dateUtc}T00:00:00Z`) / 1000 + SECONDS_PER_DAY;
  if (!isFiniteNumber(nextDayStartUnix) || current.startUnix >= nextDayStartUnix) return 0;
  return Math.max(0, Math.ceil((current.endUnix - nextDayStartUnix) / SECONDS_PER_DAY));
}

// 列の数の割り付け。帯の線（uptime-band.js）も同じ割り付けを使い、列と線の x を揃える。
export function planColumns(stripModel, isNarrow) {
  const source = isPlainObject(stripModel) ? stripModel : {};
  const allDays = listOf(source.days).filter(isPlainObject);
  const days = isNarrow ? allDays.slice(-MOBILE_STRIP_DAYS) : allDays;
  const futureCount = countFutureDays(source, days.at(-1));
  return { allDays, days, futureCount, totalCount: days.length + futureCount };
}

function pickHeightGlyphs(day) {
  if (day.state !== DAY_STATES.GOOD || !Number.isInteger(day.pChainHeight)) return [];
  return String(Math.abs(day.pChainHeight)).slice(-HEIGHT_DIGIT_COUNT).split("");
}

// 高さは良い日・重い日の peer 数だけ。欠け・未確認は 0（描く側が斜線や ? の柱にする）。
function pickPeerHeightPx(day, plotHeightPx) {
  const drawsHeight = day.state === DAY_STATES.GOOD || day.state === DAY_STATES.SERIOUS;
  if (!drawsHeight || !isFiniteNumber(day.peerCount) || day.peerCount < 0) return 0;
  return (Math.min(day.peerCount, PEER_SCALE_MAX) / PEER_SCALE_MAX) * plotHeightPx;
}

function buildColumns(days, columnPx, plotHeightPx) {
  return days.map((day, index) => ({
    index,
    dateUtc: day.dateUtc,
    state: day.state,
    x: (index + 0.5) * columnPx,
    peerCount: isFiniteNumber(day.peerCount) ? day.peerCount : null,
    peerHeightPx: pickPeerHeightPx(day, plotHeightPx),
    glyphs: pickHeightGlyphs(day),
  }));
}

function listCycleStarts(stripModel) {
  const cycles = listOf(stripModel.cycles).filter((c) => isPlainObject(c) && Number.isInteger(c.cycleN))
    .sort((a, b) => a.cycleN - b.cycleN);
  const starts = cycles.map((c) => ({
    cycleNumber: c.cycleN,
    startUnix: c.startUnix,
    hasAnchor: c.cycleN >= FIRST_ANCHORED_CYCLE && typeof c.anchor === "string",
  }));
  const current = isPlainObject(stripModel.current) ? stripModel.current : {};
  const currentNumber = deriveCycleNumber(
    cycles.map((c) => ({ cycle_n: c.cycleN, end_unix: c.endUnix })),
    { startTime: current.startUnix },
  );
  if (currentNumber !== null) {
    starts.push({
      cycleNumber: currentNumber,
      startUnix: current.startUnix,
      hasAnchor: currentNumber >= FIRST_ANCHORED_CYCLE && typeof current.anchor === "string",
    });
  }
  return starts;
}

// 印の x は、その cycle の始まりの日の列の左の縁。窓の外の cycle は出さない。
function buildCycleMarks(stripModel, columns, columnPx) {
  const columnByDate = new Map(columns.map((column) => [column.dateUtc, column]));
  return listCycleStarts(stripModel).flatMap((start) => {
    const column = Number.isInteger(start.startUnix) ? columnByDate.get(dateUtcOfUnix(start.startUnix)) : undefined;
    if (!column) return [];
    return [{ cycleNumber: start.cycleNumber, x: column.x - columnPx / 2, hasAnchor: start.hasAnchor }];
  });
}

export function buildFieldLayout(stripModel, { widthPx, heightPx, isNarrow = false } = {}) {
  assertPositiveSize(widthPx, heightPx);
  const plan = planColumns(stripModel, isNarrow);
  const source = isPlainObject(stripModel) ? stripModel : {};
  const columnPx = plan.totalCount > 0 ? widthPx / plan.totalCount : widthPx;
  const plotHeightPx = Math.max(1, heightPx - FIELD_FRAME.axisBandPx - FIELD_FRAME.topPadPx);
  const columns = buildColumns(plan.days, columnPx, plotHeightPx);
  return {
    widthPx,
    heightPx,
    columnPx,
    plotHeightPx,
    baseY: FIELD_FRAME.topPadPx + plotHeightPx,
    columns,
    futureColumns: Array.from({ length: plan.futureCount }, (_, offset) => ({
      x: (plan.days.length + offset + 0.5) * columnPx,
    })),
    cycleMarks: buildCycleMarks(source, columns, columnPx),
    seriousDayCount90: countSeriousDays(plan.allDays),
  };
}
