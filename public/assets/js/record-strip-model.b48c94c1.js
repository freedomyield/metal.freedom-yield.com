// 記録の帯のデータの形（純関数。DOM に触らない。刻印の行の判定だけ prism-model.js の isAnchorRow を使う）。
// 描く部品は別のファイル。ここは JSON から「帯が描く値」を作るところまで。
// 設計書 6.5（日の色は観測で決める）・7.2（日の状態の決め方）。

import { isAnchorRow } from "./prism-model.e0f41e13.js";
import { deriveCycleNumber } from "./derived-values.37098a18.js";
import { MOBILE_STRIP_DAYS } from "./constants.eedc066d.js";

export const DAY_STATES = Object.freeze({
  GOOD: "good",
  SERIOUS: "serious",
  NODATA: "nodata",
  UNKNOWN: "unknown",
});

export const STRIP_WINDOW_DAYS = 90;
export const FIRST_ANCHORED_CYCLE = 3;

const SECONDS_PER_DAY = 86400;
const RUNNING_STATUS = "running";
const DATE_PATTERN = /^\d{4}-\d{2}-\d{2}$/;

const isPlainObject = (value) => typeof value === "object" && value !== null && !Array.isArray(value);
const isNonNegativeInteger = (value) => Number.isInteger(value) && value >= 0;
const isFiniteNumber = (value) => typeof value === "number" && Number.isFinite(value);
const listOf = (value) => (Array.isArray(value) ? value : []);

// 欠けの表の順に判定する。欠け・null は nodata、型の想定外は unknown、
// 良い日は「running かつ peer > 0」が明示的に揃った時だけ。
export function classifyDay(entry) {
  if (entry === undefined || entry === null) return DAY_STATES.NODATA;
  if (!isPlainObject(entry)) return DAY_STATES.UNKNOWN;
  const status = entry.container_status;
  const peers = entry.peer_count;
  if (status === undefined || status === null || peers === undefined || peers === null) {
    return DAY_STATES.NODATA;
  }
  if (typeof status !== "string" || !isNonNegativeInteger(peers)) return DAY_STATES.UNKNOWN;
  if (peers === 0) return DAY_STATES.SERIOUS;
  if (status !== RUNNING_STATUS) return DAY_STATES.SERIOUS;
  return DAY_STATES.GOOD;
}

// buildStripModel の days の中で、state が serious の日の数。それ以外（nodata・unknown を含む）は数えない。
export function countSeriousDays(days) {
  if (!Array.isArray(days)) throw new TypeError("days must be an array");
  return days.filter((day) => isPlainObject(day) && day.state === DAY_STATES.SERIOUS).length;
}

// 今日（UTC）から遡る日付を、古い順に返す。
function listWindowDatesUtc(nowUnix) {
  const todayStartUnix = Math.floor(nowUnix / SECONDS_PER_DAY) * SECONDS_PER_DAY;
  const dates = [];
  for (let back = STRIP_WINDOW_DAYS - 1; back >= 0; back -= 1) {
    dates.push(new Date((todayStartUnix - back * SECONDS_PER_DAY) * 1000).toISOString().slice(0, 10));
  }
  return dates;
}

function indexRowsByDate(rows) {
  const byDate = new Map();
  for (const row of listOf(rows)) {
    if (isPlainObject(row) && typeof row.date === "string" && DATE_PATTERN.test(row.date)) {
      byDate.set(row.date, row);
    }
  }
  return byDate;
}

function buildDays(nodeHealthRecent, windowDatesUtc) {
  const rowByDate = indexRowsByDate(isPlainObject(nodeHealthRecent) ? nodeHealthRecent.entries : []);
  return windowDatesUtc.map((dateUtc) => {
    const row = rowByDate.get(dateUtc);
    const state = classifyDay(row);
    const hasRow = isPlainObject(row);
    return {
      dateUtc,
      state,
      peerCount: hasRow && isFiniteNumber(row.peer_count) ? row.peer_count : null,
      containerStatus: hasRow && typeof row.container_status === "string" ? row.container_status : null,
      pChainHeight: hasRow && isNonNegativeInteger(row.p_chain_height) ? row.p_chain_height : null,
    };
  });
}

// uptime_pct は cycle の始まりからの累積の値。period_start_unix が変わる所で segment を変えて線を切る。
function buildCumulative(uptimeRecent, windowDatesUtc) {
  const inWindow = new Set(windowDatesUtc);
  const rows = listOf(isPlainObject(uptimeRecent) ? uptimeRecent.entries : [])
    .filter((row) => isPlainObject(row) && inWindow.has(row.date)
      && isFiniteNumber(row.uptime_pct) && Number.isInteger(row.period_start_unix))
    .sort((a, b) => (a.date < b.date ? -1 : a.date > b.date ? 1 : 0));
  let segment = -1;
  let previousStartUnix = null;
  return rows.map((row) => {
    if (row.period_start_unix !== previousStartUnix) {
      segment += 1;
      previousStartUnix = row.period_start_unix;
    }
    return {
      dateUtc: row.date,
      uptimePct: row.uptime_pct,
      periodStartUnix: row.period_start_unix,
      segment,
    };
  });
}

// 刻印は cycle 3 から。アカウント名は持ち込まず、tx のハッシュだけを返す。
function findAnchorTxId(anchorHistory, cycleN) {
  if (cycleN < FIRST_ANCHORED_CYCLE) return null;
  const row = listOf(anchorHistory).find((item) => isAnchorRow(item) && item.cycle_number === cycleN);
  return row ? row.tx_id : null;
}

function buildCycles(uptimeCycles, anchorHistory) {
  return listOf(isPlainObject(uptimeCycles) ? uptimeCycles.cycles : [])
    .filter((cycle) => isPlainObject(cycle) && Number.isInteger(cycle.cycle_n))
    .map((cycle) => ({
      cycleN: cycle.cycle_n,
      startUnix: Number.isInteger(cycle.start_unix) ? cycle.start_unix : null,
      endUnix: Number.isInteger(cycle.end_unix) ? cycle.end_unix : null,
      finalUptimePct: isFiniteNumber(cycle.final_uptime_pct) ? cycle.final_uptime_pct : null,
      anchor: findAnchorTxId(anchorHistory, cycle.cycle_n),
    }));
}

// cycleNumber は derived-values.js の式をそのまま使う。出せなければ anchor も null。
function buildCurrent(validator, uptimeCycles, anchorHistory) {
  const source = isPlainObject(validator) ? validator : {};
  const cycleNumber = deriveCycleNumber(isPlainObject(uptimeCycles) ? uptimeCycles.cycles : null, validator);
  return {
    startUnix: Number.isInteger(source.startTime) ? source.startTime : null,
    endUnix: Number.isInteger(source.endTime) ? source.endTime : null,
    cycleNumber,
    anchor: cycleNumber === null ? null : findAnchorTxId(anchorHistory, cycleNumber),
  };
}

export function buildStripModel(
  { uptimeCycles, uptimeRecent, nodeHealthRecent, anchorHistory, validator } = {},
  nowUnix,
) {
  if (!isFiniteNumber(nowUnix)) throw new TypeError("nowUnix must be a finite number (unix seconds)");
  const windowDatesUtc = listWindowDatesUtc(nowUnix);
  const days = buildDays(nodeHealthRecent, windowDatesUtc);
  return {
    cycles: buildCycles(uptimeCycles, anchorHistory),
    days,
    seriousDayCount: countSeriousDays(days),
    cumulative: buildCumulative(uptimeRecent, windowDatesUtc),
    current: buildCurrent(validator, uptimeCycles, anchorHistory),
  };
}

// ---------- 日ごとの帯（day-strip.js の createDayStrip）に渡す形（設計書 6.5・7.7）----------
const dateUtcOfUnix = (unix) => new Date(unix * 1000).toISOString().slice(0, 10);

// 帯の最後の日の翌日の 0 時から、今の cycle の終わりまでの日数。欠け・まだ始まっていない cycle は 0。
export function countFutureDays(current, lastDateUtc) {
  const source = isPlainObject(current) ? current : {};
  if (typeof lastDateUtc !== "string" || !Number.isInteger(source.startUnix) || !Number.isInteger(source.endUnix)) return 0;
  const nextDayStartUnix = Date.parse(`${lastDateUtc}T00:00:00Z`) / 1000 + SECONDS_PER_DAY;
  if (!isFiniteNumber(nextDayStartUnix) || source.startUnix >= nextDayStartUnix) return 0;
  return Math.max(0, Math.ceil((source.endUnix - nextDayStartUnix) / SECONDS_PER_DAY));
}

// 閉じた cycle と今の cycle の始まりを、帯の日の番号へ。帯の日に無い始まりは出さない。刻印の印は cycle 3 から。
export function listCycleStarts(stripModel, days) {
  const source = isPlainObject(stripModel) ? stripModel : {};
  const cycles = listOf(source.cycles).filter((c) => isPlainObject(c) && Number.isInteger(c.cycleN))
    .sort((a, b) => a.cycleN - b.cycleN);
  const starts = cycles.map((c) => ({ cycleNumber: c.cycleN, startUnix: c.startUnix, anchor: c.anchor }));
  const current = isPlainObject(source.current) ? source.current : {};
  const currentNumber = deriveCycleNumber(cycles.map((c) => ({ cycle_n: c.cycleN, end_unix: c.endUnix })), { startTime: current.startUnix });
  if (currentNumber !== null) starts.push({ cycleNumber: currentNumber, startUnix: current.startUnix, anchor: current.anchor });
  const indexByDate = new Map(listOf(days).map((day, index) => [day.dateUtc, index]));
  return starts.flatMap((start) => {
    const dayIndex = Number.isInteger(start.startUnix) ? indexByDate.get(dateUtcOfUnix(start.startUnix)) : undefined;
    if (dayIndex === undefined) return [];
    const hasAnchor = start.cycleNumber >= FIRST_ANCHORED_CYCLE && typeof start.anchor === "string";
    return [{ dayIndex, cycleNumber: start.cycleNumber, hasAnchor }];
  });
}

// 帯に渡す 1 組。狭い幅は直近 MOBILE_STRIP_DAYS 日。重い日の数は狭い幅でも 90 日の全部で数える（「直近 90 日で重い日 N 日」）。
export function planDayStrip(stripModel, { isNarrow = false } = {}) {
  const source = isPlainObject(stripModel) ? stripModel : {};
  const allDays = listOf(source.days).filter(isPlainObject);
  const days = isNarrow ? allDays.slice(-MOBILE_STRIP_DAYS) : allDays;
  return {
    days,
    futureDayCount: countFutureDays(source.current, days.at(-1)?.dateUtc),
    cycleStarts: listCycleStarts(source, days),
    seriousDayCount90: countSeriousDays(allDays),
  };
}

// 帯の窓の中で、[startUnix, endUnix) に掛かる日に重い日が在るか。欠け・窓の外は偽（言い過ぎない側）。
export function hasSeriousDayInPeriod(stripModel, startUnix, endUnix) {
  if (!isPlainObject(stripModel) || !Number.isInteger(startUnix) || !Number.isInteger(endUnix)) return false;
  return listOf(stripModel.days).some((day) => {
    if (!isPlainObject(day) || day.state !== DAY_STATES.SERIOUS) return false;
    const dayStartUnix = Date.parse(`${day.dateUtc}T00:00:00Z`) / 1000;
    return dayStartUnix + SECONDS_PER_DAY > startUnix && dayStartUnix < endUnix;
  });
}
