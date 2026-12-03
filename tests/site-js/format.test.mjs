import { test } from "node:test";
import assert from "node:assert/strict";
import { formatPercent, formatDate, formatAgo, formatMetal } from "../../site/assets/js/format.js";

const DASH = "—";
const LANGS = ["en", "ja"];

test("formatPercent: two decimals and % in both languages", () => {
  for (const l of LANGS) {
    assert.equal(formatPercent(99.99, l), "99.99%");
    assert.equal(formatPercent(85.2, l), "85.20%");
    assert.equal(formatPercent(100, l), "100.00%");
    assert.equal(formatPercent(80.004, l), "80.00%");
    assert.equal(formatPercent(80.006, l), "80.01%");
  }
});

test("formatDate: UTC YYYY-MM-DD", () => {
  for (const l of LANGS) {
    assert.equal(formatDate("2026-12-07T13:00:21Z", l), "2026-12-07");
    assert.equal(formatDate("2026-12-07", l), "2026-12-07");
    assert.equal(formatDate("2026-12-07T23:30:00-05:00", l), "2026-12-08");
  }
});

test("formatAgo: unit boundaries (floor)", () => {
  const rows = [
    [0, "0 s ago", "0 秒前"], [59, "59 s ago", "59 秒前"],
    [59.9, "59 s ago", "59 秒前"],
    [60, "1 min ago", "1 分前"], [3599, "59 min ago", "59 分前"],
    [3600, "1 h ago", "1 時間前"], [86399, "23 h ago", "23 時間前"],
    [86400, "1 d ago", "1 日前"], [400000, "4 d ago", "4 日前"],
  ];
  for (const [s, en, ja] of rows) {
    assert.equal(formatAgo(s, "en"), en);
    assert.equal(formatAgo(s, "ja"), ja);
  }
});

test("formatMetal: rounded integer, thousands separator", () => {
  for (const l of LANGS) {
    assert.equal(formatMetal(33835, l), "33,835 METAL");
    assert.equal(formatMetal(33834.5, l), "33,835 METAL");
    assert.equal(formatMetal(0, l), "0 METAL");
    assert.equal(formatMetal(1234567, l), "1,234,567 METAL");
    assert.equal(formatMetal(999.4, l), "999 METAL");
  }
});

test("missing table: invalid values give the dash", () => {
  const bad = [NaN, Infinity, -Infinity, null, undefined, "12", {}];
  for (const l of LANGS) {
    for (const v of bad) {
      assert.equal(formatPercent(v, l), DASH);
      assert.equal(formatAgo(v, l), DASH);
      assert.equal(formatMetal(v, l), DASH);
    }
    assert.equal(formatAgo(-1, l), DASH);
    assert.equal(formatMetal(-1, l), DASH);
    for (const v of ["", "garbage", "2026-13-45", null, undefined, 5, "99999-01-01", "December 7, 2026", "12/07/2026"]) {
      assert.equal(formatDate(v, l), DASH);
    }
  }
});

test("unknown lang throws", () => {
  for (const l of ["fr", "EN", "", undefined, null]) {
    assert.throws(() => formatPercent(1, l));
    assert.throws(() => formatDate("2026-12-07", l));
    assert.throws(() => formatAgo(1, l));
    assert.throws(() => formatMetal(1, l));
    assert.throws(() => formatPercent(NaN, l));
  }
});

test("en output is ASCII or the dash only", () => {
  const out = [
    formatPercent(99.99, "en"), formatPercent(NaN, "en"),
    formatDate("2026-12-07T00:00:00Z", "en"), formatDate("x", "en"),
    ...[0, 59, 60, 3600, 86400, 999999, NaN].map((s) => formatAgo(s, "en")),
    formatMetal(33835, "en"), formatMetal(NaN, "en"),
  ];
  for (const s of out) assert.match(s, /^[\x20-\x7E—]+$/, s);
});
