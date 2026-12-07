// 委任の報酬の見込み。式は 旧の main.js（2026-12-07 に消した）の wireCalculator と同じ（変えていない）:
//   net = amount * apy * (days / 365) * uptimeFactor * (1 - delegationFee)
// DOM に触らない。

const APY_BY_DAYS = { 14: 0.055, 30: 0.064, 90: 0.077, 180: 0.085, 365: 0.096 };
const APY_FALLBACK = 0.06;
const PERIOD_DAYS_FALLBACK = 14;
const DELEGATION_FEE_PCT = 3;
const UPTIME_SCENARIOS = [
  { name: "lowEnd", uptimePct: 80 },
  { name: "expected", uptimePct: 95 },
  { name: "highEnd", uptimePct: 100 },
];

export function calculateReward({ amountMetal, periodDays }) {
  const amount = Number(amountMetal) || 0;
  const days = Number(periodDays) || PERIOD_DAYS_FALLBACK;
  const apy = APY_BY_DAYS[days] || APY_FALLBACK;
  const netMetalByScenario = {};
  for (const { name, uptimePct } of UPTIME_SCENARIOS) {
    netMetalByScenario[name] = amount * apy * (days / 365) * (uptimePct / 100) * (1 - DELEGATION_FEE_PCT / 100);
  }
  return { periodDays: days, apyPct: apy * 100, netMetalByScenario };
}
