// 記録の帯のデータの形（純関数）の試験。実データの写しは fixtures/record-strip/。
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import {
  DAY_STATES,
  STRIP_WINDOW_DAYS,
  FIRST_ANCHORED_CYCLE,
  classifyDay,
  countSeriousDays,
  buildStripModel,
} from "../../site/assets/js/record-strip-model.js";

const FIXTURE_DIR = join(dirname(fileURLToPath(import.meta.url)), "fixtures", "record-strip");
const readJson = (name) => JSON.parse(readFileSync(join(FIXTURE_DIR, name), "utf8"));
const readJsonLines = (name) =>
  readFileSync(join(FIXTURE_DIR, name), "utf8").split("\n").filter(Boolean).map((l) => JSON.parse(l));

// 2026-10-10 12:00:00 UTC。fixture の最後の日（10-10）が窓の最後の日になる
const NOW_UNIX = Date.UTC(2026, 9, 10, 12, 0, 0) / 1000;

function loadInputs() {
  return {
    uptimeCycles: readJson("uptime-cycles.json"),
    uptimeRecent: readJson("uptime-recent.json"),
    nodeHealthRecent: readJson("node-health-recent.json"),
    anchorHistory: readJsonLines("anchor-history.jsonl"),
    validator: readJson("validator.json"),
  };
}

const dayOf = (model, dateUtc) => model.days.find((d) => d.dateUtc === dateUtc);

test("DAY_STATES は 4 つの値で凍結されている", () => {
  assert.deepEqual({ ...DAY_STATES }, {
    GOOD: "good", SERIOUS: "serious", NODATA: "nodata", UNKNOWN: "unknown",
  });
  assert.ok(Object.isFrozen(DAY_STATES));
});

// --- classifyDay: 指示書の 6 通り ---
test("classifyDay: running と peer 261 は good", () => {
  assert.equal(classifyDay({ container_status: "running", peer_count: 261 }), "good");
});
test("classifyDay: peer 0 は serious", () => {
  assert.equal(classifyDay({ container_status: "running", peer_count: 0 }), "serious");
});
test("classifyDay: stopped は serious", () => {
  assert.equal(classifyDay({ container_status: "stopped", peer_count: 261 }), "serious");
});
test("classifyDay: 行なしは nodata", () => {
  assert.equal(classifyDay(undefined), "nodata");
  assert.equal(classifyDay(null), "nodata");
});
test("classifyDay: peer null は nodata", () => {
  assert.equal(classifyDay({ container_status: "running", peer_count: null }), "nodata");
});
test("classifyDay: container_status が 42 は unknown", () => {
  assert.equal(classifyDay({ container_status: 42, peer_count: 261 }), "unknown");
});

// --- classifyDay: 欠けの表の残りの行（安全な側に倒れる） ---
test("classifyDay: 欠けの表の全行", () => {
  const table = [
    [{ peer_count: 261 }, "nodata", "container_status が無い"],
    [{ container_status: "running" }, "nodata", "peer_count が無い"],
    [{ container_status: null, peer_count: 261 }, "nodata", "container_status が null"],
    [{}, "nodata", "空の行"],
    [{ container_status: "running", peer_count: "261" }, "unknown", "peer が文字列"],
    [{ container_status: "running", peer_count: -1 }, "unknown", "peer が負"],
    [{ container_status: "running", peer_count: 1.5 }, "unknown", "peer が小数"],
    [{ container_status: "running", peer_count: NaN }, "unknown", "peer が NaN"],
    [{ container_status: "running", peer_count: true }, "unknown", "peer が真偽値"],
    [{ container_status: { s: "running" }, peer_count: 261 }, "unknown", "status が object"],
    [{ container_status: "stopped", peer_count: 0 }, "serious", "stopped かつ peer 0"],
    [{ container_status: "exited", peer_count: 5 }, "serious", "running 以外の文字列"],
    [{ container_status: "", peer_count: 5 }, "serious", "空文字の status"],
    [{ container_status: "running", peer_count: 1 }, "good", "peer 1 は good"],
    [42, "unknown", "行が object でない"],
    ["running", "unknown", "行が文字列"],
    [[], "unknown", "行が配列"],
  ];
  for (const [entry, expected, label] of table) {
    assert.equal(classifyDay(entry), expected, label);
  }
});

// --- buildStripModel: 実データの写し ---
test("buildStripModel: 09-25〜09-28 は serious（peer 0）", () => {
  const model = buildStripModel(loadInputs(), NOW_UNIX);
  for (const d of ["2026-09-25", "2026-09-26", "2026-09-27", "2026-09-28"]) {
    assert.equal(dayOf(model, d).state, "serious", d);
    assert.equal(dayOf(model, d).peerCount, 0, d);
  }
  assert.equal(dayOf(model, "2026-09-24").state, "good");
  assert.equal(dayOf(model, "2026-09-29").state, "good");
  assert.equal(dayOf(model, "2026-09-29").peerCount, 265);
  assert.equal(dayOf(model, "2026-09-29").containerStatus, "running");
});

test("buildStripModel: 日は今日（UTC）から遡る 90 日で、古い順・行の無い日は nodata", () => {
  const model = buildStripModel(loadInputs(), NOW_UNIX);
  assert.equal(STRIP_WINDOW_DAYS, 90);
  assert.equal(model.days.length, 90);
  assert.equal(model.days.at(-1).dateUtc, "2026-10-10");
  assert.equal(model.days[0].dateUtc, "2026-07-13");
  const early = model.days[0];
  assert.deepEqual(early, { dateUtc: "2026-07-13", state: "nodata", peerCount: null, containerStatus: null, pChainHeight: null });
  const dates = model.days.map((d) => d.dateUtc);
  assert.deepEqual(dates, [...dates].sort());
  assert.equal(new Set(dates).size, 90);
});

test("buildStripModel: 日の色は uptime の % で決めない（09-25〜09-28 は uptime 100 でも serious）", () => {
  const inputs = loadInputs();
  const pctOn0925 = inputs.uptimeRecent.entries.find((e) => e.date === "2026-09-25").uptime_pct;
  assert.equal(pctOn0925, 100);
  assert.equal(dayOf(buildStripModel(inputs, NOW_UNIX), "2026-09-25").state, "serious");
});

test("buildStripModel: 累積の線は 09-29 で 85.195", () => {
  const model = buildStripModel(loadInputs(), NOW_UNIX);
  const point = model.cumulative.find((p) => p.dateUtc === "2026-09-29");
  assert.equal(point.uptimePct, 85.195);
  assert.equal(point.periodStartUnix, 1788498830);
});

test("buildStripModel: period_start_unix が変わる所で segment が変わる", () => {
  const model = buildStripModel(loadInputs(), NOW_UNIX);
  const segments = model.cumulative.map((p) => p.segment);
  assert.deepEqual([...new Set(segments)], [0, 1]);
  // 10-07 は同じ日に cycle 5 の最後と cycle 6 の最初の 2 行がある
  const onTheDay = model.cumulative.filter((p) => p.dateUtc === "2026-10-07");
  assert.deepEqual(onTheDay.map((p) => p.segment), [0, 1]);
  // 同じ segment の中では period_start_unix が同じ
  for (const seg of [0, 1]) {
    const starts = new Set(model.cumulative.filter((p) => p.segment === seg).map((p) => p.periodStartUnix));
    assert.equal(starts.size, 1, `segment ${seg}`);
  }
  // segment は日付の順に減らない
  for (let i = 1; i < segments.length; i += 1) assert.ok(segments[i] >= segments[i - 1]);
});

test("buildStripModel: cycle の一覧は uptime-cycles の全 cycle・形は固定", () => {
  const model = buildStripModel(loadInputs(), NOW_UNIX);
  assert.deepEqual(model.cycles.map((c) => c.cycleN), [1, 2, 3, 4, 5, 6]);
  const c5 = model.cycles.find((c) => c.cycleN === 5);
  assert.deepEqual(Object.keys(c5).sort(), ["anchor", "cycleN", "endUnix", "finalUptimePct", "startUnix"]);
  assert.equal(c5.startUnix, 1788498830);
  assert.equal(c5.endUnix, 1791347408);
  assert.equal(c5.finalUptimePct, 87.3124);
});

test("buildStripModel: cycle 1・2 の anchor は null、cycle 3 からは tx のハッシュだけ", () => {
  const inputs = loadInputs();
  const model = buildStripModel(inputs, NOW_UNIX);
  assert.equal(FIRST_ANCHORED_CYCLE, 3);
  assert.equal(model.cycles[0].anchor, null);
  assert.equal(model.cycles[1].anchor, null);
  for (const cycle of model.cycles.filter((c) => c.cycleN >= 3)) {
    const expected = inputs.anchorHistory.find((a) => a.cycle_number === cycle.cycleN).tx_id;
    assert.match(expected, /^[0-9a-f]{64}$/);
    assert.equal(cycle.anchor, expected, `cycle ${cycle.cycleN}`);
  }
});

test("buildStripModel: cycle 1・2 に anchor-history の行があっても anchor は null", () => {
  const inputs = loadInputs();
  inputs.anchorHistory = [
    ...inputs.anchorHistory,
    { event_type: "cyclestart", cycle_number: 1, tx_id: "a".repeat(64) },
  ];
  assert.equal(buildStripModel(inputs, NOW_UNIX).cycles[0].anchor, null);
});

test("buildStripModel: tx_id が 63 字・大文字の行は刻印なし", () => {
  const inputs = loadInputs();
  const row = inputs.anchorHistory.find((a) => a.cycle_number === 4);
  inputs.anchorHistory = [
    ...inputs.anchorHistory.filter((a) => a.cycle_number !== 4),
    { ...row, tx_id: row.tx_id.slice(0, 63) },
  ];
  assert.equal(buildStripModel(inputs, NOW_UNIX).cycles.find((c) => c.cycleN === 4).anchor, null);
  inputs.anchorHistory = [
    ...inputs.anchorHistory.filter((a) => a.cycle_number !== 4),
    { ...row, tx_id: row.tx_id.toUpperCase() },
  ];
  assert.equal(buildStripModel(inputs, NOW_UNIX).cycles.find((c) => c.cycleN === 4).anchor, null);
});

test("buildStripModel: current は validator の startTime・endTime", () => {
  const inputs = loadInputs();
  const model = buildStripModel(inputs, NOW_UNIX);
  assert.equal(model.current.startUnix, inputs.validator.startTime);
  assert.equal(model.current.endUnix, inputs.validator.endTime);
});

test("buildStripModel: 出力のどこにも刻印のアカウント名の値・項目名が無い", () => {
  const inputs = loadInputs();
  const sentinel = "SENTINEL_ACTOR_VALUE_Q7";
  inputs.anchorHistory = inputs.anchorHistory.map((a) => ({ ...a, signing_actor: sentinel }));
  const text = JSON.stringify(buildStripModel(inputs, NOW_UNIX));
  assert.ok(!text.includes(sentinel));
  assert.ok(!text.includes("signing_actor"));
  assert.ok(!text.includes("masked"));
});

test("buildStripModel: 入力が欠けても落ちず、安全な側（nodata・空・null）に倒れる", () => {
  const model = buildStripModel({}, NOW_UNIX);
  assert.equal(model.days.length, 90);
  assert.ok(model.days.every((d) => d.state === "nodata"));
  assert.deepEqual(model.cycles, []);
  assert.deepEqual(model.cumulative, []);
  assert.deepEqual(model.current, { startUnix: null, endUnix: null, cycleNumber: null, anchor: null });
  const weird = buildStripModel(
    { uptimeCycles: { cycles: "x" }, uptimeRecent: { entries: [null, 5, { date: "2026-10-09" }] },
      nodeHealthRecent: { entries: [null, { date: 3 }] }, anchorHistory: "x", validator: [] },
    NOW_UNIX,
  );
  assert.deepEqual(weird.cycles, []);
  assert.deepEqual(weird.cumulative, []);
  assert.ok(weird.days.every((d) => d.state === "nodata"));
});

test("buildStripModel: nowUnix が数でなければ投げる", () => {
  assert.throws(() => buildStripModel(loadInputs(), "now"), TypeError);
});

// --- countSeriousDays・seriousDayCount（直近 90 日の重い日の数） ---
test("seriousDayCount: 実データで 4（09-25〜09-28）", () => {
  const model = buildStripModel(loadInputs(), NOW_UNIX);
  assert.equal(model.seriousDayCount, 4);
  assert.equal(countSeriousDays(model.days), 4);
});
test("countSeriousDays: 空の配列は 0", () => {
  assert.equal(countSeriousDays([]), 0);
});
test("countSeriousDays: nodata と unknown と good は数えない", () => {
  const days = ["nodata", "unknown", "good", "serious", "nodata"].map((state) => ({ state }));
  assert.equal(countSeriousDays(days), 1);
});
test("countSeriousDays: 配列でない入力で throw", () => {
  for (const bad of [undefined, null, "serious", 4, {}]) {
    assert.throws(() => countSeriousDays(bad), TypeError);
  }
});
test("seriousDayCount: 90 日の窓の外の重い日は数えない・入力が空なら 0", () => {
  const inputs = loadInputs();
  const shifted = Date.UTC(2026, 11, 1, 12, 0, 0) / 1000; // 窓は 09-03〜12-01 でも 09-25〜28 は窓の中
  assert.equal(buildStripModel(inputs, shifted).seriousDayCount, 4);
  const later = Date.UTC(2027, 0, 20, 12, 0, 0) / 1000; // 窓の始まりが 09-28 より後
  assert.equal(buildStripModel(inputs, later).seriousDayCount, 0);
  assert.equal(buildStripModel({}, NOW_UNIX).seriousDayCount, 0);
});

// --- pChainHeight（日）と current.cycleNumber・current.anchor ---
test("pChainHeight: 実データの写しの日に p_chain_height が入る・行の無い日は null", () => {
  const model = buildStripModel(loadInputs(), NOW_UNIX);
  assert.equal(dayOf(model, "2026-09-24").pChainHeight, 137609);
  assert.equal(dayOf(model, "2026-09-29").pChainHeight, 138227);
  assert.equal(model.days[0].pChainHeight, null);
});

test("pChainHeight: 欠け・負・小数・文字列・NaN・真偽値・object は null、0 は 0", () => {
  const table = [
    [undefined, null, "項目が無い"],
    [null, null, "null"],
    [-1, null, "負"],
    [137609.5, null, "小数"],
    ["137609", null, "文字列"],
    [NaN, null, "NaN"],
    [Infinity, null, "無限"],
    [true, null, "真偽値"],
    [{ n: 1 }, null, "object"],
    [0, 0, "0 は整数"],
    [137609, 137609, "正の整数"],
  ];
  for (const [value, expected, label] of table) {
    const inputs = loadInputs();
    inputs.nodeHealthRecent = { entries: [{
      date: "2026-10-10", container_status: "running", peer_count: 261, p_chain_height: value,
    }] };
    assert.equal(dayOf(buildStripModel(inputs, NOW_UNIX), "2026-10-10").pChainHeight, expected, label);
  }
});

test("current: 実データの写しで cycleNumber は 7・anchor は cycle 7 の刻印の tx", () => {
  const inputs = loadInputs();
  const { current } = buildStripModel(inputs, NOW_UNIX);
  assert.equal(current.cycleNumber, 7);
  const expected = inputs.anchorHistory.find((a) => a.cycle_number === 7).tx_id;
  assert.match(expected, /^[0-9a-f]{64}$/);
  assert.equal(current.anchor, expected);
  assert.notEqual(current.anchor, inputs.anchorHistory.find((a) => a.cycle_number === 6).tx_id);
});

test("current.anchor: 今の cycle の刻印の行が無ければ null（前の cycle の物を取らない）", () => {
  const inputs = loadInputs();
  inputs.anchorHistory = inputs.anchorHistory.filter((a) => a.cycle_number !== 7);
  const { current } = buildStripModel(inputs, NOW_UNIX);
  assert.equal(current.cycleNumber, 7);
  assert.equal(current.anchor, null);
});

test("current: cycle の番号を出せない時は cycleNumber も anchor も null", () => {
  const noValidator = loadInputs();
  noValidator.validator = {};
  assert.deepEqual(
    { n: buildStripModel(noValidator, NOW_UNIX).current.cycleNumber, a: buildStripModel(noValidator, NOW_UNIX).current.anchor },
    { n: null, a: null },
  );
  const noCycles = loadInputs();
  noCycles.uptimeCycles = { cycles: [] };
  const { current } = buildStripModel(noCycles, NOW_UNIX);
  assert.equal(current.cycleNumber, null);
  assert.equal(current.anchor, null);
});
