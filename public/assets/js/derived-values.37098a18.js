// 公開 JSON から計算で出す値（稼働の状態・cycle の番号・残りの日）。DOM に触らない純関数。
// 欠け・型違い・想定外は、全て安全な側（unconfirmed / null）に倒す。既定値で欠けを埋めない。

import { OBSERVATION_STALE_SECONDS, SECONDS_PER_DAY } from "./constants.eedc066d.js";

const ISO_DATE_TIME_PATTERN = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:\d{2})$/;
const UNIX_SECONDS_STRING_PATTERN = /^\d+$/;
const BOOTSTRAP_CHAIN_NAMES = Object.freeze(["pChain", "xChain", "cChain"]);

// 引き出しが見せる式。inputs は JSON Pointer（RFC 6901）。ASCII だけ。
export const DERIVED_FORMULAS = Object.freeze({
  anchorCount: Object.freeze({
    inputs: Object.freeze(["/event_type", "/cycle_number", "/tx_id"]),
    formula: "count of anchor-history rows with event_type cyclestart, an integer cycle_number and a 64-char lowercase hex tx_id",
  }),
  daysLeft: Object.freeze({
    inputs: Object.freeze(["/endTime"]),
    formula: "floor((endTime - now) / 86400)",
  }),
  cycleNumber: Object.freeze({
    inputs: Object.freeze(["/startTime"]),
    formula: "last cycle_n + 1, only when last end_unix < startTime (uptime-cycles.json)",
  }),
  operatingDays: Object.freeze({
    inputs: Object.freeze(["/cycles/0/start_unix"]),
    formula: "floor((now - cycles[0].start_unix) / 86400)",
  }),
  liveState: Object.freeze({
    inputs: Object.freeze([
      "/bootstrap/pChain",
      "/bootstrap/xChain",
      "/bootstrap/cChain",
      "/startTime",
      "/endTime",
      "/observedAt",
    ]),
    formula: "active only if all bootstrap chains are true, now - observedAt <= 1200, and startTime <= now < endTime",
  }),
});

function isObject(value) {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function isFiniteNumber(value) {
  return typeof value === "number" && Number.isFinite(value);
}

// unix 秒の数、または数字だけの文字列（metalgo は文字列で返す）。それ以外は null。
function readUnixSeconds(value) {
  if (isFiniteNumber(value)) return value;
  if (typeof value === "string" && UNIX_SECONDS_STRING_PATTERN.test(value)) return Number(value);
  return null;
}

// ISO 8601（タイムゾーン付き）の文字列だけを unix 秒にする。それ以外は null。
function readObservedAtUnix(value) {
  if (typeof value !== "string" || !ISO_DATE_TIME_PATTERN.test(value)) return null;
  const epochMs = Date.parse(value);
  return Number.isNaN(epochMs) ? null : Math.floor(epochMs / 1000);
}

function listUnmetBootstrapChains(validator) {
  const bootstrap = isObject(validator.bootstrap) ? validator.bootstrap : {};
  return BOOTSTRAP_CHAIN_NAMES.filter((name) => bootstrap[name] !== true);
}

function isInsideWindow(validator, nowUnix) {
  const startUnix = readUnixSeconds(validator.startTime);
  const endUnix = readUnixSeconds(validator.endTime);
  return startUnix !== null && endUnix !== null && startUnix <= nowUnix && nowUnix < endUnix;
}

export function deriveLiveState(validator, nowUnix) {
  if (!isObject(validator) || !isFiniteNumber(nowUnix)) {
    return { state: "unconfirmed", reasons: ["validator"] };
  }
  const observedAtUnix = readObservedAtUnix(validator.observedAt);
  if (observedAtUnix === null || observedAtUnix > nowUnix) {
    return { state: "unconfirmed", reasons: ["observedAt"] };
  }
  if (nowUnix - observedAtUnix > OBSERVATION_STALE_SECONDS) {
    return { state: "stale", reasons: ["observedAt"] };
  }
  const reasons = listUnmetBootstrapChains(validator);
  if (!isInsideWindow(validator, nowUnix)) reasons.push("window");
  return reasons.length === 0 ? { state: "active", reasons } : { state: "unconfirmed", reasons };
}

export function deriveCycleNumber(cycles, validator) {
  if (!Array.isArray(cycles) || cycles.length === 0 || !isObject(validator)) return null;
  const last = cycles[cycles.length - 1];
  if (!isObject(last) || !Number.isInteger(last.cycle_n) || !isFiniteNumber(last.end_unix)) return null;
  const startUnix = readUnixSeconds(validator.startTime);
  if (startUnix === null || !(last.end_unix < startUnix)) return null;
  return last.cycle_n + 1;
}

export function deriveDaysLeft(validator, nowUnix) {
  if (!isObject(validator) || !isFiniteNumber(nowUnix)) return null;
  const endUnix = readUnixSeconds(validator.endTime);
  if (endUnix === null) return null;
  return Math.max(0, Math.floor((endUnix - nowUnix) / SECONDS_PER_DAY));
}

// 最初の cycle の開始から今までの日数（切り捨て）。欠け・型違い・未来は null。
export function deriveOperatingDays(cycles, nowUnix) {
  if (!Array.isArray(cycles) || cycles.length === 0 || !isFiniteNumber(nowUnix)) return null;
  const first = cycles[0];
  if (!isObject(first) || !isFiniteNumber(first.start_unix) || nowUnix < first.start_unix) return null;
  return Math.floor((nowUnix - first.start_unix) / SECONDS_PER_DAY);
}
