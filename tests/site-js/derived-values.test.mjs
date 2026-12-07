// derived-values.js の試験。欠けの表の全行を試す（欠け・想定外は unconfirmed / null に倒れる）。
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  deriveLiveState,
  deriveCycleNumber,
  deriveDaysLeft,
  deriveOperatingDays,
  DERIVED_FORMULAS,
} from "../../site/assets/js/derived-values.js";
import {
  OBSERVATION_STALE_SECONDS,
  MASKED_FIELD_NAMES,
  LIVE_REFRESH_SECONDS,
  MOBILE_STRIP_DAYS,
  REWARD_UPTIME_PCT,
  SECONDS_PER_DAY,
} from "../../site/assets/js/constants.js";

const NOW_UNIX = 1_800_000_000;
const isoAt = (unix) => new Date(unix * 1000).toISOString();

function makeValidator(overrides = {}) {
  return {
    bootstrap: { pChain: true, xChain: true, cChain: true },
    startTime: NOW_UNIX - 10 * SECONDS_PER_DAY,
    endTime: NOW_UNIX + 20 * SECONDS_PER_DAY,
    observedAt: isoAt(NOW_UNIX - 30),
    ...overrides,
  };
}

test("constants: 設計書 7.2 の値", () => {
  assert.equal(LIVE_REFRESH_SECONDS, 60);
  assert.equal(OBSERVATION_STALE_SECONDS, 1200);
  assert.equal(MOBILE_STRIP_DAYS, 30);
  assert.equal(REWARD_UPTIME_PCT, 80.0);
  assert.equal(SECONDS_PER_DAY, 86400);
  assert.deepEqual([...MASKED_FIELD_NAMES], ["signing_actor", "actor", "account", "from", "to"]);
  assert.ok(Object.isFrozen(MASKED_FIELD_NAMES));
});

test("deriveLiveState: 全て揃う -> active", () => {
  assert.deepEqual(deriveLiveState(makeValidator(), NOW_UNIX), { state: "active", reasons: [] });
});

test("deriveLiveState: 文字列の unix 秒の startTime/endTime も読める", () => {
  const v = makeValidator({ startTime: String(NOW_UNIX - 5), endTime: String(NOW_UNIX + 5) });
  assert.equal(deriveLiveState(v, NOW_UNIX).state, "active");
});

test("deriveLiveState: validator が null / undefined / 配列 / 文字列 -> unconfirmed", () => {
  for (const bad of [null, undefined, [], "x", 42]) {
    const r = deriveLiveState(bad, NOW_UNIX);
    assert.equal(r.state, "unconfirmed");
    assert.ok(r.reasons.length > 0);
  }
});

test("deriveLiveState: bootstrap が無い -> unconfirmed(bootstrap)", () => {
  const v = makeValidator();
  delete v.bootstrap;
  const r = deriveLiveState(v, NOW_UNIX);
  assert.equal(r.state, "unconfirmed");
  assert.deepEqual(r.reasons, ["pChain", "xChain", "cChain"]);
});

test("deriveLiveState: cChain が false -> unconfirmed(cChain)", () => {
  const v = makeValidator({ bootstrap: { pChain: true, xChain: true, cChain: false } });
  assert.deepEqual(deriveLiveState(v, NOW_UNIX), { state: "unconfirmed", reasons: ["cChain"] });
});

test('deriveLiveState: cChain が文字列 "true" -> unconfirmed(cChain)', () => {
  const v = makeValidator({ bootstrap: { pChain: true, xChain: true, cChain: "true" } });
  assert.deepEqual(deriveLiveState(v, NOW_UNIX), { state: "unconfirmed", reasons: ["cChain"] });
});

test("deriveLiveState: pChain / xChain が false -> それぞれ理由に出る", () => {
  const v = makeValidator({ bootstrap: { pChain: false, xChain: 1, cChain: true } });
  assert.deepEqual(deriveLiveState(v, NOW_UNIX), { state: "unconfirmed", reasons: ["pChain", "xChain"] });
});

test("deriveLiveState: observedAt が無い -> unconfirmed(observedAt)", () => {
  const v = makeValidator();
  delete v.observedAt;
  assert.deepEqual(deriveLiveState(v, NOW_UNIX), { state: "unconfirmed", reasons: ["observedAt"] });
});

test("deriveLiveState: observedAt が読めない・型違い -> unconfirmed(observedAt)", () => {
  for (const bad of ["not-a-date", "", 12345, null, {}, "1"]) {
    const r = deriveLiveState(makeValidator({ observedAt: bad }), NOW_UNIX);
    assert.deepEqual(r, { state: "unconfirmed", reasons: ["observedAt"] }, JSON.stringify(bad));
  }
});

test("deriveLiveState: observedAt が未来 -> unconfirmed(observedAt)", () => {
  const v = makeValidator({ observedAt: isoAt(NOW_UNIX + 60) });
  assert.deepEqual(deriveLiveState(v, NOW_UNIX), { state: "unconfirmed", reasons: ["observedAt"] });
});

test("deriveLiveState: observedAt が 21 分前 -> stale", () => {
  const v = makeValidator({ observedAt: isoAt(NOW_UNIX - 21 * 60) });
  assert.deepEqual(deriveLiveState(v, NOW_UNIX), { state: "stale", reasons: ["observedAt"] });
});

test("deriveLiveState: observedAt がちょうど 20 分前は stale にしない（超えた時だけ）", () => {
  const v = makeValidator({ observedAt: isoAt(NOW_UNIX - OBSERVATION_STALE_SECONDS) });
  assert.equal(deriveLiveState(v, NOW_UNIX).state, "active");
});

test("deriveLiveState: 古い観測は他の条件が揃っていても stale（active と言わない）", () => {
  const v = makeValidator({ observedAt: isoAt(NOW_UNIX - 3600) });
  assert.equal(deriveLiveState(v, NOW_UNIX).state, "stale");
});

test("deriveLiveState: startTime が無い -> unconfirmed(window)", () => {
  const v = makeValidator();
  delete v.startTime;
  assert.deepEqual(deriveLiveState(v, NOW_UNIX), { state: "unconfirmed", reasons: ["window"] });
});

test("deriveLiveState: endTime が無い・読めない -> unconfirmed(window)", () => {
  for (const bad of [undefined, null, "abc", "", NaN, "1.5e9x"]) {
    const v = makeValidator({ endTime: bad });
    assert.deepEqual(deriveLiveState(v, NOW_UNIX), { state: "unconfirmed", reasons: ["window"] }, String(bad));
  }
});

test("deriveLiveState: endTime を過ぎた -> unconfirmed(window)", () => {
  const v = makeValidator({ endTime: NOW_UNIX - 1 });
  assert.deepEqual(deriveLiveState(v, NOW_UNIX), { state: "unconfirmed", reasons: ["window"] });
});

test("deriveLiveState: endTime ちょうどは期間の外（今 < endTime）", () => {
  const v = makeValidator({ endTime: NOW_UNIX });
  assert.deepEqual(deriveLiveState(v, NOW_UNIX), { state: "unconfirmed", reasons: ["window"] });
});

test("deriveLiveState: startTime が未来 -> unconfirmed(window)", () => {
  const v = makeValidator({ startTime: NOW_UNIX + 1 });
  assert.deepEqual(deriveLiveState(v, NOW_UNIX), { state: "unconfirmed", reasons: ["window"] });
});

test("deriveLiveState: nowUnix が数でない -> unconfirmed", () => {
  for (const bad of [undefined, null, NaN, "1800000000"]) {
    assert.equal(deriveLiveState(makeValidator(), bad).state, "unconfirmed");
  }
});

test("deriveCycleNumber: 合う -> 最後の cycle_n + 1", () => {
  const cycles = [
    { cycle_n: 6, end_unix: NOW_UNIX - 30 * SECONDS_PER_DAY },
    { cycle_n: 7, end_unix: NOW_UNIX - 11 * SECONDS_PER_DAY },
  ];
  assert.equal(deriveCycleNumber(cycles, makeValidator()), 8);
});

test("deriveCycleNumber: 最後の end_unix が startTime 以後 -> null", () => {
  const v = makeValidator();
  const same = [{ cycle_n: 7, end_unix: v.startTime }];
  const after = [{ cycle_n: 7, end_unix: v.startTime + 1 }];
  assert.equal(deriveCycleNumber(same, v), null);
  assert.equal(deriveCycleNumber(after, v), null);
});

test("deriveCycleNumber: 空・配列でない・validator 欠け -> null", () => {
  assert.equal(deriveCycleNumber([], makeValidator()), null);
  assert.equal(deriveCycleNumber(null, makeValidator()), null);
  assert.equal(deriveCycleNumber({}, makeValidator()), null);
  assert.equal(deriveCycleNumber([{ cycle_n: 1, end_unix: 1 }], null), null);
  assert.equal(deriveCycleNumber([{ cycle_n: 1, end_unix: 1 }], makeValidator({ startTime: undefined })), null);
});

test("deriveCycleNumber: cycle_n が文字列・小数・null -> null", () => {
  for (const bad of ["7", 7.5, null, undefined, NaN]) {
    assert.equal(deriveCycleNumber([{ cycle_n: bad, end_unix: 1 }], makeValidator()), null, String(bad));
  }
});

test("deriveCycleNumber: end_unix が数でない -> null", () => {
  for (const bad of ["1", null, undefined, NaN]) {
    assert.equal(deriveCycleNumber([{ cycle_n: 7, end_unix: bad }], makeValidator()), null, String(bad));
  }
});

test("deriveDaysLeft: 切り捨て・0 で止める・読めない -> null", () => {
  assert.equal(deriveDaysLeft(makeValidator(), NOW_UNIX), 20);
  assert.equal(deriveDaysLeft(makeValidator({ endTime: NOW_UNIX + SECONDS_PER_DAY - 1 }), NOW_UNIX), 0);
  assert.equal(deriveDaysLeft(makeValidator({ endTime: NOW_UNIX - 5 * SECONDS_PER_DAY }), NOW_UNIX), 0);
  assert.equal(deriveDaysLeft(makeValidator({ endTime: String(NOW_UNIX + 3 * SECONDS_PER_DAY) }), NOW_UNIX), 3);
  assert.equal(deriveDaysLeft(makeValidator({ endTime: null }), NOW_UNIX), null);
  assert.equal(deriveDaysLeft(makeValidator({ endTime: "x" }), NOW_UNIX), null);
  assert.equal(deriveDaysLeft(null, NOW_UNIX), null);
  assert.equal(deriveDaysLeft(makeValidator(), undefined), null);
});

test("DERIVED_FORMULAS: 5 つの式・入力は JSON Pointer・ASCII だけ・凍結", () => {
  assert.deepEqual(Object.keys(DERIVED_FORMULAS).sort(), ["anchorCount", "cycleNumber", "daysLeft", "liveState", "operatingDays"]);
  assert.ok(Object.isFrozen(DERIVED_FORMULAS));
  assert.deepEqual(DERIVED_FORMULAS.daysLeft.inputs, ["/endTime"]);
  assert.equal(DERIVED_FORMULAS.daysLeft.formula, "floor((endTime - now) / 86400)");
  for (const { inputs, formula } of Object.values(DERIVED_FORMULAS)) {
    assert.ok(inputs.length > 0);
    for (const p of inputs) assert.match(p, /^\/[\x20-\x7e]*$/);
    assert.match(formula, /^[\x20-\x7e]+$/);
  }
});

// ---- 稼働の日数（水晶のホームの数字。W06P）----
const OPERATING_CYCLES = JSON.parse(
  readFileSync(new URL("./fixtures/record-strip/uptime-cycles.json", import.meta.url), "utf8"),
).cycles;

test("deriveOperatingDays: 実データで 1 以上の整数、切り捨て", () => {
  const firstStart = OPERATING_CYCLES[0].start_unix;
  assert.equal(deriveOperatingDays(OPERATING_CYCLES, firstStart + 3 * SECONDS_PER_DAY + 86399), 3);
  const days = deriveOperatingDays(OPERATING_CYCLES, firstStart + 202 * SECONDS_PER_DAY + 5);
  assert.ok(Number.isInteger(days) && days >= 1);
});

test("deriveOperatingDays: 欠け・未来・型違いは null", () => {
  const firstStart = OPERATING_CYCLES[0].start_unix;
  assert.equal(deriveOperatingDays([], firstStart + SECONDS_PER_DAY), null);
  assert.equal(deriveOperatingDays(null, firstStart + SECONDS_PER_DAY), null);
  assert.equal(deriveOperatingDays([{ cycle_n: 1 }], firstStart + SECONDS_PER_DAY), null);
  assert.equal(deriveOperatingDays([{ start_unix: "1779174614" }], firstStart + SECONDS_PER_DAY), null);
  assert.equal(deriveOperatingDays(OPERATING_CYCLES, firstStart - 1), null);
  assert.equal(deriveOperatingDays(OPERATING_CYCLES, "x"), null);
  assert.equal(deriveOperatingDays(OPERATING_CYCLES, NaN), null);
  assert.equal(deriveOperatingDays(OPERATING_CYCLES, undefined), null);
});

test("DERIVED_FORMULAS: operatingDays は JSON Pointer の入力と ASCII の式", () => {
  const entry = DERIVED_FORMULAS.operatingDays;
  assert.deepEqual([...entry.inputs], ["/cycles/0/start_unix"]);
  assert.match(entry.formula, /^[\x20-\x7e]+$/);
});

test("DERIVED_FORMULAS: anchorCount は刻印の行の項目を入力に持ち、式は ASCII", () => {
  const entry = DERIVED_FORMULAS.anchorCount;
  assert.deepEqual([...entry.inputs], ["/event_type", "/cycle_number", "/tx_id"]);
  assert.match(entry.formula, /^[\x20-\x7e]+$/);
  assert.match(entry.formula, /cyclestart/);
  assert.match(entry.formula, /64/);
});
