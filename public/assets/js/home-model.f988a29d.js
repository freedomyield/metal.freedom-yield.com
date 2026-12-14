// ホームの数と絵の model（Model。純関数。DOM に触らない。設計書 6.4・6.4a）。
// 公開の JSON から、見出しの数と、絵の部品（day-strip.js ほか。設計書の 2 の表）が受ける形を作る。
// 欠け・null・想定外は数を作らず null、その絵の model も null（描かない＝安全な側）。0 で埋めない。

import {
  HASH_HEAD_CHARS, MAX_STAKE_TO_SELF_RATIO, OUTAGE_WEEK_DAYS, REWARD_UPTIME_PCT, SECONDS_PER_DAY,
} from "./constants.b5581259.js";
import { deriveCycleNumber, deriveOperatingDays } from "./derived-values.b9a20f54.js";
import { formatDate, formatMetal, formatPercent } from "./format.4485b4bb.js";
import { t } from "./i18n.9bc4740b.js";
import { countAnchors, firstAnchoredCycle, isAnchorRow } from "./prism-model.d2366494.js";

const UPTIME_SOURCE_EXTERNAL = "external-median";
const HEX_64_PATTERN = /^[0-9a-f]{64}$/;
const UNIX_SECONDS_STRING_PATTERN = /^\d+$/;
const ISO_DATE_HEAD_CHARS = 10;
const SECONDS_PER_HOUR = 3600;
const MILLISECONDS_PER_SECOND = 1000;

function isObject(value) {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function isFiniteNumber(value) {
  return typeof value === "number" && Number.isFinite(value);
}

function finiteOrNull(value) {
  return isFiniteNumber(value) ? value : null;
}

function readCycles(uptimeCycles) {
  return isObject(uptimeCycles) && Array.isArray(uptimeCycles.cycles) ? uptimeCycles.cycles.filter(isObject) : [];
}

function unixToDateText(unixSeconds, lang) {
  return formatDate(new Date(unixSeconds * MILLISECONDS_PER_SECOND).toISOString(), lang);
}

function dayIndexOf(unixSeconds, firstStartUnix) {
  return Math.floor((unixSeconds - firstStartUnix) / SECONDS_PER_DAY);
}

// metalgo は startTime を数字だけの文字列で返す。それ以外は null。
function readStartUnix(validator) {
  return readUnixField(validator, "startTime");
}

function readUnixField(validator, fieldName) {
  const value = isObject(validator) ? validator[fieldName] : undefined;
  if (isFiniteNumber(value)) return value;
  return typeof value === "string" && UNIX_SECONDS_STRING_PATTERN.test(value) ? Number(value) : null;
}

// 外から届かなかった区間。start と end が読め、end が後の物だけ。一番新しい（end が遅い）1 つ。
function pickLatestOutage(knownOutages) {
  if (!Array.isArray(knownOutages)) return null;
  const spans = knownOutages.filter(isObject).map((row) => ({
    startUnix: Date.parse(row.start) / MILLISECONDS_PER_SECOND,
    endUnix: Date.parse(row.end) / MILLISECONDS_PER_SECOND,
  })).filter((span) => isFiniteNumber(span.startUnix) && isFiniteNumber(span.endUnix) && span.endUnix > span.startUnix);
  return spans.length === 0 ? null : spans.reduce((latest, span) => (span.endUnix > latest.endUnix ? span : latest));
}

// cycle の期間の字（始まりの日〜終わりの日）。どちらかが読めなければ「—」
function cycleDateText(startUnix, endUnix, lang) {
  const start = isFiniteNumber(startUnix) ? unixToDateText(startUnix, lang) : formatDate(undefined, lang);
  const end = isFiniteNumber(endUnix) ? unixToDateText(endUnix, lang) : formatDate(undefined, lang);
  return t("home.cycles.dates", lang, { start, end });
}

function buildCycleStarts(cycles, validator, firstStartUnix, dayCount, lang) {
  const starts = cycles
    .filter((cycle) => Number.isInteger(cycle.cycle_n) && isFiniteNumber(cycle.start_unix))
    .map((cycle) => ({ dayIndex: dayIndexOf(cycle.start_unix, firstStartUnix), cycleNumber: cycle.cycle_n, dateText: cycleDateText(cycle.start_unix, cycle.end_unix, lang) }));
  const currentNumber = deriveCycleNumber(cycles, validator);
  const currentStartUnix = readStartUnix(validator);
  if (currentNumber !== null && currentStartUnix !== null) {
    const dateText = cycleDateText(currentStartUnix, readUnixField(validator, "endTime"), lang);
    starts.push({ dayIndex: dayIndexOf(currentStartUnix, firstStartUnix), cycleNumber: currentNumber, dateText });
  }
  return starts.filter((start) => start.dayIndex >= 0 && start.dayIndex < dayCount);
}

function buildOutageDayIndexes(outage, firstStartUnix, dayCount) {
  if (outage === null) return [];
  const indexes = [];
  for (let day = dayIndexOf(outage.startUnix, firstStartUnix); day <= dayIndexOf(outage.endUnix, firstStartUnix); day += 1) {
    if (day >= 0 && day < dayCount) indexes.push(day);
  }
  return indexes;
}

function buildDays(cycles, feeds, outage, { nowUnix, lang }) {
  const firstStartUnix = cycles.length > 0 ? cycles[0].start_unix : undefined;
  const count = isFiniteNumber(firstStartUnix) ? deriveOperatingDays(cycles, nowUnix) : null;
  if (count === null || count <= 0) return { days: null, dayTicks: null };
  const days = { count, startDate: unixToDateText(firstStartUnix, lang), endDate: unixToDateText(nowUnix, lang) };
  const dayTicks = {
    dayCount: count,
    cycleStarts: buildCycleStarts(cycles, feeds.validator, firstStartUnix, count, lang),
    outageDayIndexes: buildOutageDayIndexes(outage, firstStartUnix, count),
    label: t("home.days.label", lang),
    description: t("home.days.description", lang, { start: days.startDate, end: days.endDate, n: count }),
  };
  return { days, dayTicks };
}

// 外から届かなかった区間が始まった cycle の番号（終わった cycle の中だけ）。無ければ null
function outageCycleNumber(cycles, outage) {
  if (outage === null) return null;
  const hit = cycles.find((cycle) => Number.isInteger(cycle.cycle_n) && isFiniteNumber(cycle.start_unix) && isFiniteNumber(cycle.end_unix)
    && cycle.start_unix <= outage.startUnix && outage.startUnix < cycle.end_unix);
  return hit ? hit.cycle_n : null;
}

const outageHours = (outage) => Math.round((outage.endUnix - outage.startUnix) / SECONDS_PER_HOUR);

function buildCycleBars(cycles, validator, lang, outage = null) {
  const lowCycleNumber = outageCycleNumber(cycles, outage);
  const finished = cycles.filter((cycle) => Number.isInteger(cycle.cycle_n)).map((cycle) => {
    const uptimePct = finiteOrNull(cycle.final_uptime_pct);
    const dateText = cycleDateText(cycle.start_unix, cycle.end_unix, lang);
    const noteText = cycle.cycle_n === lowCycleNumber ? t("home.cycles.outageNote", lang, { hours: outageHours(outage) }) : "";
    return { cycleNumber: cycle.cycle_n, uptimePct, isCurrent: false, valueText: formatPercent(uptimePct, lang), dateText, noteText };
  });
  if (finished.length === 0) return null;
  const currentNumber = deriveCycleNumber(cycles, validator);
  if (currentNumber !== null) {
    const uptimePct = finiteOrNull(validator.uptime?.network);
    const valueText = t("home.cycles.inProgress", lang, { value: formatPercent(uptimePct, lang) });
    const dateText = cycleDateText(readStartUnix(validator), readUnixField(validator, "endTime"), lang);
    finished.push({ cycleNumber: currentNumber, uptimePct, isCurrent: true, valueText, dateText });
  }
  const values = finished.map((cycle) => t("home.cycles.item", lang, { n: cycle.cycleNumber, value: cycle.valueText })).join(" ");
  return {
    cycles: finished,
    floorPct: REWARD_UPTIME_PCT,
    label: t("home.cycles.label", lang),
    description: t("home.cycles.description", lang, { floor: formatPercent(REWARD_UPTIME_PCT, lang), values }),
  };
}

// 7 日の帯: 区間の始まりの日の前の日（UTC の 0 時）から 7 日。割合は 0〜1 に収める。
function buildOutageWeek(outage) {
  const windowStartUnix = (Math.floor(outage.startUnix / SECONDS_PER_DAY) - 1) * SECONDS_PER_DAY;
  const windowSeconds = OUTAGE_WEEK_DAYS * SECONDS_PER_DAY;
  const fraction = (unix) => Math.min(1, Math.max(0, (unix - windowStartUnix) / windowSeconds));
  return { dayCount: OUTAGE_WEEK_DAYS, outageStartFraction: fraction(outage.startUnix), outageEndFraction: fraction(outage.endUnix) };
}

function buildOutage(outage, cycles, lang) {
  if (outage === null) return { outage: null, outageWeek: null };
  return {
    outage: {
      hours: outageHours(outage),
      cycleNumber: outageCycleNumber(cycles, outage),
      startDate: unixToDateText(outage.startUnix, lang),
      endDate: unixToDateText(outage.endUnix, lang),
    },
    outageWeek: buildOutageWeek(outage),
  };
}

function buildValidatorField(validator, lang) {
  const count = isObject(validator) && isObject(validator.networkSize) ? validator.networkSize.totalValidators : undefined;
  if (!Number.isInteger(count) || count <= 0) return { validatorCount: null, validatorField: null };
  return {
    validatorCount: count,
    validatorField: {
      validatorCount: count,
      label: t("home.network.label", lang, { n: count }),
      description: t("home.network.description", lang, { n: count }),
    },
  };
}

function headOf(hash) {
  return typeof hash === "string" && HEX_64_PATTERN.test(hash) ? hash.slice(0, HASH_HEAD_CHARS) : null;
}

function toChainLink(row, lang) {
  const blockTime = typeof row.block_time === "string" ? row.block_time.slice(0, ISO_DATE_HEAD_CHARS) : "";
  const dateText = formatDate(blockTime, lang);
  return { cycleNumber: row.cycle_number, txHead: headOf(row.tx_id), prevTxHead: headOf(row.prev_anchor_tx_id), dateText };
}

function buildAnchors(anchorHistory, lang) {
  const rows = (Array.isArray(anchorHistory) ? anchorHistory : []).filter(isAnchorRow)
    .sort((a, b) => a.cycle_number - b.cycle_number);
  if (rows.length === 0) return { anchors: null, anchorTree: null, anchorChain: null };
  const count = countAnchors(rows);
  const rootHashHead = headOf(rows.at(-1).dag_root_hash);
  return {
    anchors: { count, firstCycle: firstAnchoredCycle(rows) },
    anchorTree: rootHashHead === null ? null : {
      rootHashHead,
      label: t("home.anchor.label", lang),
      description: t("home.anchor.description", lang, { hash: rootHashHead }),
    },
    anchorChain: {
      anchors: rows.map((row) => toChainLink(row, lang)),
      label: t("home.chain.label", lang),
      description: t("home.chain.description", lang, { n: count }),
    },
  };
}

function readStake(validator) {
  const stake = isObject(validator) && isObject(validator.stake) ? validator.stake : null;
  if (stake === null) return null;
  const { self, totalReceived, delegatorCount } = stake;
  if (!isFiniteNumber(self) || self <= 0 || !isFiniteNumber(totalReceived) || totalReceived < 0) return null;
  if (!Number.isInteger(delegatorCount) || delegatorCount < 0) return null;
  return { self, received: totalReceived, delegatorCount, max: self * MAX_STAKE_TO_SELF_RATIO };
}

function buildStake(validator, lang) {
  const stake = readStake(validator);
  if (stake === null) return { stake: null, stakeLayers: null };
  const description = t("home.stake.description", lang, {
    self: formatMetal(stake.self, lang),
    received: formatMetal(stake.received, lang),
    ratio: MAX_STAKE_TO_SELF_RATIO,
    max: formatMetal(stake.max, lang),
  });
  return {
    stake,
    stakeLayers: {
      selfStake: stake.self, delegatedStake: stake.received, maxStake: stake.max,
      label: t("home.stake.label", lang), description,
    },
  };
}

function readUptimePct(validator) {
  return isObject(validator) && isObject(validator.uptime) ? finiteOrNull(validator.uptime.network) : null;
}

// 稼働率の出所が外の観測か。外の観測（source が external-median で標本が 1 以上）と確かめられた時だけ false。
// 値が無ければ null（説明の文は型のまま）。それ以外は全て true（自分の申告の側に倒す）。
function readUptimeSelfReported(validator, uptimePct) {
  if (uptimePct === null) return null;
  const { source, sampleSize } = validator.uptime;
  return !(source === UPTIME_SOURCE_EXTERNAL && Number.isInteger(sampleSize) && sampleSize >= 1);
}

function readFeePct(validator) {
  return isObject(validator) && isObject(validator.delegationFee) ? finiteOrNull(validator.delegationFee.percent) : null;
}

export function buildHomeModel(feeds, { nowUnix, lang }) {
  const source = isObject(feeds) ? feeds : {};
  const validator = isObject(source.validator) ? source.validator : {};
  const cycles = readCycles(source.uptimeCycles);
  const latestOutage = pickLatestOutage(source.knownOutages);
  const cycleBars = buildCycleBars(cycles, validator, lang, latestOutage);
  const uptimePct = readUptimePct(validator);
  return {
    uptimePct,
    uptimeSelfReported: readUptimeSelfReported(validator, uptimePct),
    ...buildDays(cycles, { validator }, latestOutage, { nowUnix, lang }),
    cycleBars,
    cycleCount: cycleBars === null ? null : cycleBars.cycles.length,
    ...buildOutage(latestOutage, cycles, lang),
    outageNet: { label: t("home.outage.netLabel", lang), description: t("home.outage.netDescription", lang) },
    ...buildValidatorField(validator, lang),
    ...buildAnchors(source.anchorHistory, lang),
    ...buildStake(validator, lang),
    feePct: readFeePct(validator),
  };
}
