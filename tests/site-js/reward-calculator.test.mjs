// 期待の値の出し方: 旧の main.js（2026-12-07 に消した）の wireCalculator の式（538〜543 行）
// `amount * apy * (days/365) * factor * (1 - 0.03)` を、同じ APY 表で node -e に写して計算し、toFixed(2) した値を書いた。
import { test } from "node:test";
import assert from "node:assert/strict";
import { calculateReward } from "../../site/assets/js/reward-calculator.js";

function rounded(result) {
  return {
    apyPct: Number(result.apyPct.toFixed(1)),
    lowEndMetal: Number(result.netMetalByScenario.lowEnd.toFixed(2)),
    expectedMetal: Number(result.netMetalByScenario.expected.toFixed(2)),
    highEndMetal: Number(result.netMetalByScenario.highEnd.toFixed(2)),
  };
}

test("今の画面の既定（10,000 METAL・180 日）", () => {
  assert.deepEqual(rounded(calculateReward({ amountMetal: 10000, periodDays: 180 })), {
    apyPct: 8.5, lowEndMetal: 325.28, expectedMetal: 386.27, highEndMetal: 406.6,
  });
});

test("最小（25 METAL・14 日）", () => {
  assert.deepEqual(rounded(calculateReward({ amountMetal: 25, periodDays: 14 })), {
    apyPct: 5.5, lowEndMetal: 0.04, expectedMetal: 0.05, highEndMetal: 0.05,
  });
});

test("最大（3,000,000 METAL・365 日）", () => {
  assert.deepEqual(rounded(calculateReward({ amountMetal: 3000000, periodDays: 365 })), {
    apyPct: 9.6, lowEndMetal: 223488, expectedMetal: 265392, highEndMetal: 279360,
  });
});

test("今の画面と同じ既定: 期間が 0 や数でないなら 14 日・表に無い期間は 6%・数でない額は 0", () => {
  assert.equal(calculateReward({ amountMetal: 100, periodDays: 0 }).periodDays, 14);
  assert.equal(calculateReward({ amountMetal: 100, periodDays: Number.NaN }).periodDays, 14);
  assert.equal(calculateReward({ amountMetal: 100, periodDays: 45 }).apyPct, 6);
  assert.equal(calculateReward({ amountMetal: Number.NaN, periodDays: 30 }).netMetalByScenario.expected, 0);
});
