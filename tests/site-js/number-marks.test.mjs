// number-marks.js の切り分け（本文の中の数字と単位。2026-12-11 経営者「数字を際立たせるように」）。DOM を使わない部分だけを照らす。
import test from "node:test";
import assert from "node:assert/strict";
import { splitNumberRuns } from "../../site/assets/js/number-marks.js";

const numbers = (text) => splitNumberRuns(text).filter((p) => p.kind === "number").map((p) => `${p.prefix}[${p.digits}]${p.gap}${p.unit ? `<${p.unit}>` : ""}`);

test("percent, ranges and decimals in prose", () => {
  assert.deepEqual(numbers("2.0% exact (protocol floor)"), ["[2.0]<%>"]);
  assert.deepEqual(numbers("Above 2% to 5%"), ["[2]<%>", "[5]<%>"]);
  assert.deepEqual(numbers("Above 10%"), ["[10]<%>"]);
});

test("spaced units, Japanese counters and grouped digits", () => {
  assert.deepEqual(numbers("30 days left"), ["[30] <days>"]);
  assert.deepEqual(numbers("残り 30 日"), ["[30] <日>"]);
  assert.deepEqual(numbers("12,500 METAL staked"), ["[12,500] <METAL>"]);
  assert.deepEqual(numbers("Last observed 3 min ago"), ["[3] <min>"]);
  assert.deepEqual(numbers("$1,000 floor"), ["$[1,000]"]);
});

test("numbers inside names, ids, versions, dates and times are left alone", () => {
  for (const text of ["P2P", "SEV-1", "ML-DSA-87", "v1.14.2", "x402", "2026-05-19", "14:00", "#42", "/api/v2/x"]) {
    assert.deepEqual(numbers(text), [], text);
  }
});

test("a word that starts like a unit is not a unit", () => {
  assert.deepEqual(numbers("5 dayside"), ["[5]"]);
  assert.deepEqual(numbers("8 axes"), ["[8]"]);
});

test("the text around the numbers is kept as it was", () => {
  const text = "Above 2% to 5% and 30 days";
  const rebuilt = splitNumberRuns(text).map((p) => (p.kind === "text" ? p.value : p.prefix + p.digits + p.gap + p.unit)).join("");
  assert.equal(rebuilt, text);
});

test("a number without a unit that is part of a name is left alone", () => {
  for (const text of ["ML-DSA-87 (FIPS 204)", "ISO 8601 date", "OpenSSL 3.5 or later", "macOS 11+", "start in May 2026", "Phase 5", "§9", "cycle 2 → cycle 3", "block 390918553", "triggers are: (1) annual"]) {
    assert.deepEqual(numbers(text), [], text);
  }
});

test("a number with a unit is still marked after a name", () => {
  assert.deepEqual(numbers("Detect: ≤ 30 minutes"), ["[30] <minutes>"]);
  assert.deepEqual(numbers("up to 5 elected members, 8 vCPU"), ["[5]", "[8] <vCPU>"]);
});

test("a list or range that continues a name stays part of the name", () => {
  assert.deepEqual(numbers("runs steps 1–4 for each"), []);
  assert.deepEqual(numbers("ML-DSA-44・65・87"), []);
  assert.deepEqual(numbers("the last 24–30 entries"), ["[24]", "[30]"]);
});

test("years, bytes and vCPU are units", () => {
  assert.deepEqual(numbers("from 14 days to 1 year"), ["[14] <days>", "[1] <year>"]);
  assert.deepEqual(numbers("~150 bytes per day, 8 vCPU"), ["[150] <bytes>", "[8] <vCPU>"]);
});
