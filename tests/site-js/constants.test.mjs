import { test } from "node:test";
import assert from "node:assert/strict";
import * as constants from "../../site/assets/js/constants.js";

// 設計書 7.2 の新しい定数の表（名と値）。
const EXPECTED_SCALARS = {
  FACE_LIGHT_FLOOR_PCT: 85,
  FACE_LIGHT_MIN: 0.15,
  UNCONFIRMED_LIGHT_SCALE: 0.35,
  PIXEL_RATIO_MAX_WIDE: 2,
  PIXEL_RATIO_MAX_NARROW: 1.5,
  NARROW_VIEWPORT_MAX_PX: 760,
  GLYPH_REDRAW_MAX_PER_SECOND: 30,
  PEER_SCALE_MAX: 300,
  CUMULATIVE_BAND_MIN_PCT: 75,
  CUMULATIVE_BAND_MAX_PCT: 100,
  STRIP_ENTRANCE_MS: 1500,
  STRIP_ENTRANCE_COLUMN_DELAY_MS: 7,
  COUNT_UP_MS: 1400,
  DRAWER_TRANSITION_MS: 240,
  TX_HEAD_CHARS: 12,
  PARALLAX_MAX_SHIFT_PX: 80,
  DRAW_VISIBLE_RATIO: 0.35,
  HASH_HEAD_CHARS: 8,
  MAX_STAKE_TO_SELF_RATIO: 5,
  OUTAGE_WEEK_DAYS: 7,
};

test("(A) 表の数と文字列の定数が export され、値が表と同じ", () => {
  for (const [name, value] of Object.entries(EXPECTED_SCALARS)) {
    assert.ok(name in constants, `${name} が無い`);
    assert.strictEqual(constants[name], value, name);
  }
});

test("既にある定数を変えていない", () => {
  assert.equal(constants.LIVE_REFRESH_SECONDS, 60);
  assert.equal(constants.OBSERVATION_STALE_SECONDS, 1200);
  assert.equal(constants.MOBILE_STRIP_DAYS, 30);
  assert.equal(constants.REWARD_UPTIME_PCT, 80.0);
  assert.equal(constants.SECONDS_PER_DAY, 86400);
});

test("(A) 計算機の範囲と地図の URL の形", () => {
  assert.equal(constants.AMOUNT_MIN_METAL, 25);
  assert.equal(constants.AMOUNT_MAX_METAL, 3000000);
  assert.equal(constants.TILE_URL_TEMPLATE, "https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png");
});

test("(B) 25 と 3000000 の文字は site/assets/js/ で constants.js にだけ在る", async () => {
  const { readdirSync, readFileSync } = await import("node:fs");
  const dir = new URL("../../site/assets/js/", import.meta.url);
  const holders = readdirSync(dir).filter((f) => f.endsWith(".js")).filter((f) => {
    const text = readFileSync(new URL(f, dir), "utf8");
    return /\b25\b/.test(text) || /\b3,?000,?000\b/.test(text);
  });
  assert.deepEqual(holders, ["constants.js"]);
});
