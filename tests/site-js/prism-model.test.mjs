// prism-model.js の試験。刻印の有無・欠け・想定外が安全な側（縁の線だけ・暗い・弱い光）に倒れることを試す。
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { fileURLToPath } from "node:url";
import {
  faceLight,
  isAnchorRow,
  buildFacets,
  lightScaleFor,
  countAnchors,
  firstAnchoredCycle,
} from "../../site/assets/js/prism-model.js";
import { FACE_LIGHT_MIN, TX_HEAD_CHARS, UNCONFIRMED_LIGHT_SCALE } from "../../site/assets/js/constants.js";

const FIXTURE_DIR = fileURLToPath(new URL("./fixtures/record-strip/", import.meta.url));
const readFixture = (name) => readFileSync(FIXTURE_DIR + name, "utf8");
const cycles = JSON.parse(readFixture("uptime-cycles.json")).cycles;
const validator = JSON.parse(readFixture("validator.json"));
const anchorRows = readFixture("anchor-history.jsonl")
  .split("\n")
  .filter((line) => line.trim() !== "")
  .map((line) => JSON.parse(line));

const VALID_TX_ID = "0b70d2aa1d20bc5c4eca8ce7888a7ab6edb02316e927209f524114f1b647938f";
const makeRow = (overrides = {}) => ({ event_type: "cyclestart", cycle_number: 3, tx_id: VALID_TX_ID, ...overrides });

// (A) 実データの写し
test("buildFacets: 面の数は終わった cycle の数 + 1、最後が今の cycle", () => {
  const facets = buildFacets(cycles, anchorRows, validator);
  assert.equal(facets.length, cycles.length + 1);
  assert.equal(facets.at(-1).isCurrent, true);
  assert.equal(facets.at(-1).cycleNumber, cycles.at(-1).cycle_n + 1);
  assert.equal(facets.slice(0, -1).every((facet) => facet.isCurrent === false), true);
  assert.deepEqual(facets.map((facet) => facet.cycleNumber), [1, 2, 3, 4, 5, 6, 7]);
});

test("buildFacets: cycle 5 は稼働が低く light が 0.4 未満", () => {
  const facet5 = buildFacets(cycles, anchorRows, validator).find((facet) => facet.cycleNumber === 5);
  assert.ok(facet5.light < 0.4, `light=${facet5.light}`);
  assert.ok(facet5.light > FACE_LIGHT_MIN);
});

test("buildFacets: cycle 1・2 は刻印なし、刻印のある cycle は txHead が TX_HEAD_CHARS 字", () => {
  const facets = buildFacets(cycles, anchorRows, validator);
  for (const n of [1, 2]) {
    const facet = facets.find((f) => f.cycleNumber === n);
    assert.equal(facet.isAnchored, false);
    assert.equal(facet.txHead, null);
  }
  const anchored = facets.filter((facet) => facet.isAnchored);
  assert.ok(anchored.length > 0);
  for (const facet of anchored) {
    assert.equal(facet.txHead.length, TX_HEAD_CHARS);
    const row = anchorRows.find((r) => r.cycle_number === facet.cycleNumber);
    assert.equal(facet.txHead, row.tx_id.slice(0, TX_HEAD_CHARS));
  }
});

test("buildFacets: 今の cycle の面は validator の稼働と期間を持つ", () => {
  const current = buildFacets(cycles, anchorRows, validator).at(-1);
  assert.equal(current.uptimePct, validator.uptime.network);
  assert.equal(current.startUnix, validator.startTime);
  assert.equal(current.endUnix, validator.endTime);
});

test("buildFacets: 今の cycle の番号が決まらない（開始が前の終わりより前）時は今の面を足さない", () => {
  const early = { ...validator, startTime: cycles.at(-1).end_unix - 1 };
  const facets = buildFacets(cycles, anchorRows, early);
  assert.equal(facets.length, cycles.length);
  assert.equal(facets.some((facet) => facet.isCurrent), false);
  assert.equal(buildFacets(cycles, anchorRows, null).length, cycles.length);
});

test("buildFacets: 稼働の欠け・型違いは null で、light は最小", () => {
  const broken = [{ cycle_n: 1, start_unix: 1, end_unix: 2, final_uptime_pct: "99" }, { cycle_n: 2, start_unix: 3, end_unix: 4 }];
  const facets = buildFacets(broken, [], { startTime: 10, endTime: 20, uptime: {} });
  assert.equal(facets.length, 3);
  for (const facet of facets) {
    assert.equal(facet.uptimePct, null);
    assert.equal(facet.light, FACE_LIGHT_MIN);
  }
});

test("buildFacets: 配列でない入力は面なし", () => {
  assert.deepEqual(buildFacets(null, null, null), []);
  assert.deepEqual(buildFacets(undefined, undefined, undefined), []);
});

test("buildFacets: 刻印の行が欠け・形が違うと刻印なし", () => {
  const rows = [makeRow({ cycle_number: 3, tx_id: VALID_TX_ID.toUpperCase() }), makeRow({ cycle_number: "4" }), null, "x"];
  const facets = buildFacets(cycles, rows, validator);
  assert.equal(facets.every((facet) => facet.isAnchored === false && facet.txHead === null), true);
  assert.equal(buildFacets(cycles, null, validator).every((facet) => facet.isAnchored === false), true);
});

// (B)
test("faceLight: 写像", () => {
  assert.equal(faceLight(85), FACE_LIGHT_MIN);
  assert.equal(faceLight(50), FACE_LIGHT_MIN);
  assert.equal(faceLight(100), 1);
  assert.equal(faceLight(120), 1);
  assert.ok(Math.abs(faceLight(92.5) - 0.575) < 1e-9);
});

test("faceLight: null・NaN・文字列・undefined は最小", () => {
  for (const bad of [null, NaN, "99", undefined, Infinity, {}, []]) {
    assert.equal(faceLight(bad), FACE_LIGHT_MIN, String(bad));
  }
});

// (C)
test("isAnchorRow: 正しい行だけ true", () => {
  assert.equal(isAnchorRow(makeRow()), true);
});

test("isAnchorRow: event_type・cycle_number・tx_id が正しくなければ false", () => {
  const bad = [
    makeRow({ event_type: "cycleend" }),
    makeRow({ event_type: undefined }),
    makeRow({ cycle_number: 3.5 }),
    makeRow({ cycle_number: "3" }),
    makeRow({ cycle_number: null }),
    makeRow({ tx_id: VALID_TX_ID.slice(0, 63) }),
    makeRow({ tx_id: VALID_TX_ID + "0" }),
    makeRow({ tx_id: VALID_TX_ID.toUpperCase() }),
    makeRow({ tx_id: undefined }),
    makeRow({ tx_id: null }),
    makeRow({ tx_id: 5 }),
    null,
    undefined,
    "row",
    [],
  ];
  for (const row of bad) assert.equal(isAnchorRow(row), false, JSON.stringify(row));
});

// (D)
test("lightScaleFor: active だけ 1、他は弱い光", () => {
  assert.equal(lightScaleFor("active"), 1);
  for (const other of ["unconfirmed", "stale", undefined, null, "ACTIVE", "", 1, {}]) {
    assert.equal(lightScaleFor(other), UNCONFIRMED_LIGHT_SCALE, String(other));
  }
});

test("countAnchors・firstAnchoredCycle: 実データと欠け", () => {
  assert.equal(countAnchors(anchorRows), anchorRows.filter((row) => isAnchorRow(row)).length);
  assert.equal(firstAnchoredCycle(anchorRows), Math.min(...anchorRows.map((row) => row.cycle_number)));
  assert.equal(countAnchors(null), 0);
  assert.equal(countAnchors([makeRow({ tx_id: "x" })]), 0);
  assert.equal(firstAnchoredCycle([]), null);
  assert.equal(firstAnchoredCycle(undefined), null);
  assert.equal(firstAnchoredCycle([makeRow({ cycle_number: 9 }), makeRow({ cycle_number: 4 })]), 4);
});

test("buildFacets: 今の面の期間は文字列の unix 秒を数にし、null・欠けは null（0 にしない）", () => {
  const withStrings = buildFacets(cycles, anchorRows, { ...validator, startTime: String(validator.startTime), endTime: "1800000000" }).at(-1);
  assert.equal(withStrings.startUnix, validator.startTime);
  assert.equal(withStrings.endUnix, 1800000000);
  const withNull = buildFacets(cycles, anchorRows, { ...validator, endTime: null }).at(-1);
  assert.equal(withNull.endUnix, null);
});

// (C) 光の倍率の関数の定義は 1 か所（site/assets/js/ の中で prism-model.js だけ）
test("(C) lightScale の関数の定義が site/assets/js/ に 1 つだけ（prism-model.js）", () => {
  const dir = new URL("../../site/assets/js/", import.meta.url);
  const definition = /function\s+lightScale\w*|(?:const|let)\s+lightScale\w*\s*=\s*(?:\([^)]*\)|\w+)\s*=>/g;
  const found = [];
  for (const file of readdirSync(dir).filter((name) => name.endsWith(".js"))) {
    const hits = readFileSync(new URL(file, dir), "utf8").match(definition) ?? [];
    for (const hit of hits) found.push(`${file}: ${hit}`);
  }
  assert.deepEqual(found, ["prism-model.js: function lightScaleFor"]);
});
