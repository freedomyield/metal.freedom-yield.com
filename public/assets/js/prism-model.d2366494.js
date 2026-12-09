// 水晶の面の形と、ホームの数字の計算（設計書 6.4・6.5）。DOM に触らない純関数。
// 欠け・型違い・想定外は、全て安全な側（刻印なし・暗い・弱い光・今の面を出さない）に倒す。

import { deriveCycleNumber } from "./derived-values.b9a20f54.js";
import { FACE_LIGHT_FLOOR_PCT, FACE_LIGHT_MIN, TX_HEAD_CHARS, UNCONFIRMED_LIGHT_SCALE } from "./constants.b5581259.js";

const ANCHOR_EVENT_TYPE = "cyclestart";
const TX_ID_PATTERN = /^[0-9a-f]{64}$/;
const UNIX_SECONDS_STRING_PATTERN = /^\d+$/;
const FULL_LIGHT_PCT = 100;
const ACTIVE_LIVE_STATE = "active";

function isFiniteNumber(value) {
  return typeof value === "number" && Number.isFinite(value);
}

// unix 秒の数、または数字だけの文字列（metalgo は文字列で返す）。それ以外は null。
function readUnixSecondsOrNull(value) {
  if (isFiniteNumber(value)) return value;
  return typeof value === "string" && UNIX_SECONDS_STRING_PATTERN.test(value) ? Number(value) : null;
}

function listRows(rows) {
  return Array.isArray(rows) ? rows : [];
}

// 稼働の率から面の明るさ。床以下は最小、100 は 1.0。数でなければ最小。
export function faceLight(uptimePct) {
  if (!isFiniteNumber(uptimePct)) return FACE_LIGHT_MIN;
  const share = (uptimePct - FACE_LIGHT_FLOOR_PCT) / (FULL_LIGHT_PCT - FACE_LIGHT_FLOOR_PCT);
  return FACE_LIGHT_MIN + (1 - FACE_LIGHT_MIN) * Math.min(1, Math.max(0, share));
}

// 刻印の行と認めるのは、種類・cycle の番号（整数）・64 字の小文字 16 進の tx_id が全て揃った時だけ。
export function isAnchorRow(row) {
  return (
    typeof row === "object" &&
    row !== null &&
    row.event_type === ANCHOR_EVENT_TYPE &&
    Number.isInteger(row.cycle_number) &&
    typeof row.tx_id === "string" &&
    TX_ID_PATTERN.test(row.tx_id)
  );
}

function indexAnchorsByCycle(anchorRows) {
  const byCycle = new Map();
  for (const row of listRows(anchorRows)) {
    if (isAnchorRow(row)) byCycle.set(row.cycle_number, row);
  }
  return byCycle;
}

function readAnchorFields(anchorByCycle, cycleNumber) {
  const anchor = anchorByCycle.get(cycleNumber);
  return { isAnchored: anchor !== undefined, txHead: anchor ? anchor.tx_id.slice(0, TX_HEAD_CHARS) : null };
}

function readNumberOrNull(value) {
  return isFiniteNumber(value) ? value : null;
}

function buildFinishedFacet(cycle, anchorByCycle) {
  const uptimePct = readNumberOrNull(cycle.final_uptime_pct);
  return {
    cycleNumber: cycle.cycle_n,
    isCurrent: false,
    uptimePct,
    light: faceLight(uptimePct),
    startUnix: readNumberOrNull(cycle.start_unix),
    endUnix: readNumberOrNull(cycle.end_unix),
    ...readAnchorFields(anchorByCycle, cycle.cycle_n),
  };
}

function buildCurrentFacet(cycleNumber, validator, anchorByCycle) {
  const uptime = typeof validator.uptime === "object" && validator.uptime !== null ? validator.uptime : {};
  const uptimePct = readNumberOrNull(uptime.network);
  return {
    cycleNumber,
    isCurrent: true,
    uptimePct,
    light: faceLight(uptimePct),
    startUnix: readUnixSecondsOrNull(validator.startTime),
    endUnix: readUnixSecondsOrNull(validator.endTime),
    ...readAnchorFields(anchorByCycle, cycleNumber),
  };
}

// 終わった cycle ごとに 1 面、番号が決まれば今の cycle の面を最後に足す（古い順）。
export function buildFacets(cycles, anchorRows, validator) {
  const anchorByCycle = indexAnchorsByCycle(anchorRows);
  const facets = listRows(cycles)
    .filter((cycle) => typeof cycle === "object" && cycle !== null && Number.isInteger(cycle.cycle_n))
    .map((cycle) => buildFinishedFacet(cycle, anchorByCycle));
  const currentNumber = deriveCycleNumber(cycles, validator);
  if (currentNumber !== null) facets.push(buildCurrentFacet(currentNumber, validator, anchorByCycle));
  return facets;
}

// 光の強さの倍率。確かな稼働（"active"）だけ 1、他は全て弱い光。
export function lightScaleFor(liveState) {
  return liveState === ACTIVE_LIVE_STATE ? 1 : UNCONFIRMED_LIGHT_SCALE;
}

export function countAnchors(anchorRows) {
  return listRows(anchorRows).filter(isAnchorRow).length;
}

export function firstAnchoredCycle(anchorRows) {
  const numbers = listRows(anchorRows).filter(isAnchorRow).map((row) => row.cycle_number);
  return numbers.length === 0 ? null : Math.min(...numbers);
}
