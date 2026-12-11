// home-model.js の試験（設計書 6.4 の欠けの表。全行）。欠け・null・想定外は数を作らず、その絵を描かない側に倒れること。
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { buildHomeModel } from "../../site/assets/js/home-model.js";

const HERE = dirname(fileURLToPath(import.meta.url));
const FIXTURES = join(HERE, "fixtures/record-strip");
const readJson = (name) => JSON.parse(readFileSync(join(FIXTURES, name), "utf8"));
const readJsonLines = (name) => readFileSync(join(FIXTURES, name), "utf8")
  .split("\n").filter((line) => line.trim() !== "").map((line) => JSON.parse(line));

const KNOWN_OUTAGES = Object.freeze([
  { start: "2026-09-24T03:00:00Z", end: "2026-09-28T07:00:00Z", note: "fixture" },
]);

function freshFeeds() {
  return {
    validator: readJson("validator.json"),
    uptimeCycles: readJson("uptime-cycles.json"),
    anchorHistory: readJsonLines("anchor-history.jsonl"),
    knownOutages: structuredClone(KNOWN_OUTAGES),
  };
}
const BASE = freshFeeds();
const NOW_UNIX = Math.floor(Date.parse(BASE.validator.observedAt) / 1000);
const build = (feeds, lang = "en") => buildHomeModel(feeds, { nowUnix: NOW_UNIX, lang });

test("揃った JSON: 全ての数と絵の model が作られる", () => {
  const model = build(freshFeeds());
  assert.equal(model.uptimePct, BASE.validator.uptime.network);
  assert.ok(Number.isInteger(model.days.count) && model.days.count > 0);
  assert.equal(model.dayTicks.dayCount, model.days.count);
  assert.ok(model.dayTicks.cycleStarts.length >= BASE.uptimeCycles.cycles.length);
  assert.equal(model.outage.hours, 100);
  assert.equal(model.outageWeek.dayCount, 7);
  assert.ok(model.outageWeek.outageStartFraction < model.outageWeek.outageEndFraction);
  assert.equal(model.validatorCount, BASE.validator.networkSize.totalValidators);
  assert.equal(model.validatorField.validatorCount, model.validatorCount);
  assert.ok(model.anchors.count > 0);
  assert.equal(model.anchorTree.rootHashHead.length, 8);
  assert.equal(model.anchorChain.anchors.length, model.anchors.count);
  assert.equal(model.stake.max, BASE.validator.stake.self * 5);
  assert.equal(model.stakeLayers.maxStake, model.stake.max);
  assert.equal(model.feePct, BASE.validator.delegationFee.percent);
  for (const key of ["dayTicks", "cycleBars", "outageNet", "validatorField", "anchorTree", "anchorChain", "stakeLayers"]) {
    assert.equal(typeof model[key].label, "string", `${key}.label`);
    assert.equal(typeof model[key].description, "string", `${key}.description`);
  }
});

test("1: /uptime/network が無い・数でない → 1 の数は null", () => {
  for (const broken of [undefined, null, "99.9", Number.NaN]) {
    const feeds = freshFeeds();
    feeds.validator.uptime.network = broken;
    assert.equal(build(feeds).uptimePct, null, String(broken));
  }
  const feeds = freshFeeds();
  delete feeds.validator.uptime;
  assert.equal(build(feeds).uptimePct, null);
});

test("2: /cycles/0/start_unix が無い → 日数は null・目盛りを描かない", () => {
  for (const broken of [undefined, null, "1747612800"]) {
    const feeds = freshFeeds();
    feeds.uptimeCycles.cycles[0].start_unix = broken;
    const model = build(feeds);
    assert.equal(model.days, null, String(broken));
    assert.equal(model.dayTicks, null, String(broken));
  }
  const feeds = freshFeeds();
  feeds.uptimeCycles = undefined;
  assert.equal(build(feeds).dayTicks, null);
});

test("3: final_uptime_pct が 1 つ null → その cycle は値 null と「—」、他の cycle は値を持つ", () => {
  const feeds = freshFeeds();
  feeds.uptimeCycles.cycles[1].final_uptime_pct = null;
  const cycles = build(feeds).cycleBars.cycles;
  const broken = cycles.find((cycle) => cycle.cycleNumber === feeds.uptimeCycles.cycles[1].cycle_n);
  assert.equal(broken.uptimePct, null);
  assert.equal(broken.valueText, "—");
  const others = cycles.filter((cycle) => cycle !== broken && !cycle.isCurrent);
  assert.ok(others.length > 0 && others.every((cycle) => Number.isFinite(cycle.uptimePct)));
});

test("3: 今の cycle は「途中」の字を valueText に持ち、cycle が 1 つも無ければ棒を描かない", () => {
  const current = build(freshFeeds(), "ja").cycleBars.cycles.at(-1);
  assert.equal(current.isCurrent, true);
  assert.match(current.valueText, /途中/);
  const feeds = freshFeeds();
  feeds.uptimeCycles.cycles = [];
  assert.equal(build(feeds).cycleBars, null);
  assert.equal(build(feeds).cycleCount, null);
});

test("4: known-outages.json が無い・空・形が合わない → 時間は null・7 日の帯を描かない・網は描く", () => {
  for (const broken of [undefined, null, [], {}, [{ start: "x", end: "y" }], [{ start: "2026-09-28T00:00:00Z", end: "2026-09-24T00:00:00Z" }]]) {
    const feeds = freshFeeds();
    feeds.knownOutages = broken;
    const model = build(feeds);
    assert.equal(model.outage, null, JSON.stringify(broken));
    assert.equal(model.outageWeek, null, JSON.stringify(broken));
    assert.equal(typeof model.outageNet.label, "string");
  }
});

test("5: totalValidators が無い・0 以下・整数でない → 数は null・点を描かない", () => {
  for (const broken of [undefined, null, 0, -3, 185.5, "185"]) {
    const feeds = freshFeeds();
    feeds.validator.networkSize.totalValidators = broken;
    const model = build(feeds);
    assert.equal(model.validatorCount, null, String(broken));
    assert.equal(model.validatorField, null, String(broken));
  }
});

test("6・7: tx_id が 64 字の 16 進でない行は数えず鎖から外す。0 行なら 6・7 を描かない", () => {
  const feeds = freshFeeds();
  const total = feeds.anchorHistory.length;
  feeds.anchorHistory[0].tx_id = "not-a-hash";
  const model = build(feeds);
  assert.equal(model.anchors.count, total - 1);
  assert.equal(model.anchorChain.anchors.length, total - 1);
  for (const rows of [[], undefined, [{ tx_id: "x" }]]) {
    const empty = freshFeeds();
    empty.anchorHistory = rows;
    const emptyModel = build(empty);
    assert.equal(emptyModel.anchors, null, JSON.stringify(rows));
    assert.equal(emptyModel.anchorTree, null);
    assert.equal(emptyModel.anchorChain, null);
  }
});

test("7: 鎖は古い順・前の tx が無い行は null", () => {
  const anchors = build(freshFeeds()).anchorChain.anchors;
  const numbers = anchors.map((anchor) => anchor.cycleNumber);
  assert.deepEqual(numbers, [...numbers].sort((a, b) => a - b));
  assert.equal(anchors[0].txHead.length, 8);
  const feeds = freshFeeds();
  for (const row of feeds.anchorHistory) row.prev_anchor_tx_id = "short";
  assert.ok(build(feeds).anchorChain.anchors.every((anchor) => anchor.prevTxHead === null));
});

test("10: /stake/* のどれかが無い → 数は null・層を描かない", () => {
  for (const field of ["self", "totalReceived", "delegatorCount"]) {
    const feeds = freshFeeds();
    delete feeds.validator.stake[field];
    const model = build(feeds);
    assert.equal(model.stake, null, field);
    assert.equal(model.stakeLayers, null, field);
  }
  const feeds = freshFeeds();
  delete feeds.validator.stake;
  assert.equal(build(feeds).stakeLayers, null);
});

test("1: 稼働率の出所の決め方は安全な側（外の観測と確かめられた時だけ false・値が無ければ null）", () => {
  const cases = [
    [{ network: 99.5, source: "external-median", sampleSize: 1 }, false],
    [{ network: 99.5, source: "self-reported", sampleSize: 0 }, true],
    [{ network: 99.5, source: "external-median", sampleSize: 0 }, true],
    [{ network: 99.5 }, true],
    [{ network: null, source: "self-reported", sampleSize: 0 }, null],
  ];
  for (const [uptime, expected] of cases) {
    const feeds = freshFeeds();
    feeds.validator.uptime = uptime;
    assert.equal(build(feeds).uptimeSelfReported, expected, JSON.stringify(uptime));
  }
  assert.equal(build({}).uptimeSelfReported, null);
});

test("全ての JSON が無い時も投げず、全ての数が null", () => {
  const model = build({});
  for (const key of ["uptimePct", "uptimeSelfReported", "days", "dayTicks", "cycleBars", "cycleCount", "outage", "outageWeek", "validatorCount",
    "validatorField", "anchors", "anchorTree", "anchorChain", "stake", "stakeLayers", "feePct"]) {
    assert.equal(model[key], null, key);
  }
});

test("英語の label と description に日本語の字が無い", () => {
  const model = build(freshFeeds(), "en");
  const JA_CHARS = /[぀-ヿ㐀-䶿一-鿿＀-￯]/;
  for (const key of ["dayTicks", "cycleBars", "outageNet", "validatorField", "anchorTree", "anchorChain", "stakeLayers"]) {
    assert.ok(!JA_CHARS.test(model[key].label + model[key].description), key);
  }
});

test("2・3: cycle ごとに期間の字（始まりの日〜終わりの日）を持つ。今の cycle は validator の startTime〜endTime", () => {
  const feeds = freshFeeds();
  const model = build(feeds);
  const first = feeds.uptimeCycles.cycles[0];
  const day = (unix) => new Date(unix * 1000).toISOString().slice(0, 10);
  const expected = `${day(first.start_unix)} to ${day(first.end_unix)}`;
  assert.equal(model.cycleBars.cycles[0].dateText, expected);
  assert.equal(model.dayTicks.cycleStarts.find((start) => start.cycleNumber === first.cycle_n).dateText, expected);
  const current = model.cycleBars.cycles.at(-1);
  assert.equal(current.dateText, `${day(Number(feeds.validator.startTime))} to ${day(Number(feeds.validator.endTime))}`);
  assert.equal(build(feeds, "ja").cycleBars.cycles[0].dateText, `${day(first.start_unix)}〜${day(first.end_unix)}`);
  feeds.uptimeCycles.cycles[0].end_unix = null;
  assert.equal(build(feeds).cycleBars.cycles[0].dateText, `${day(first.start_unix)} to —`);
});

test("4: 外から届かなかった区間が始まった cycle に、棒の一言（noteText）と outage.cycleNumber を付ける。他の cycle は空", () => {
  const feeds = freshFeeds();
  const model = build(feeds);
  const startUnix = Date.parse(feeds.knownOutages[0].start) / 1000;
  const owner = feeds.uptimeCycles.cycles.find((cycle) => cycle.start_unix <= startUnix && startUnix < cycle.end_unix);
  assert.ok(owner, "fixture outage falls inside a finished cycle");
  assert.equal(model.outage.cycleNumber, owner.cycle_n);
  const noted = model.cycleBars.cycles.filter((cycle) => cycle.noteText);
  assert.deepEqual(noted.map((cycle) => cycle.cycleNumber), [owner.cycle_n]);
  assert.equal(noted[0].noteText, `About ${model.outage.hours} hours unreachable from outside`);
  feeds.knownOutages = [];
  const quiet = build(feeds);
  assert.ok(quiet.cycleBars.cycles.every((cycle) => !cycle.noteText));
});
