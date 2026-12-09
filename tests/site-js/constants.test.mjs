import { test } from "node:test";
import assert from "node:assert/strict";
import * as constants from "../../site/assets/js/constants.js";

// 設計書 7.2 の新しい定数の表（名と値）。
const EXPECTED_SCALARS = {
  FACE_LIGHT_FLOOR_PCT: 85,
  FACE_LIGHT_MIN: 0.15,
  UNCONFIRMED_LIGHT_SCALE: 0.35,
  NARROW_VIEWPORT_MAX_PX: 760,
  CUMULATIVE_BAND_MIN_PCT: 75,
  CUMULATIVE_BAND_MAX_PCT: 100,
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

test("(A) 計算機の範囲", () => {
  assert.equal(constants.AMOUNT_MIN_METAL, 25);
  assert.equal(constants.AMOUNT_MAX_METAL, 3000000);
});

// 地図の設計書 2 の定義の表
const MAP_ADDRESSES = {
  MAP_DATA_URL: "/assets/vendor/map/world-z5.pmtiles",
  MAP_GLYPHS_URL: "/assets/vendor/map/fonts/{fontstack}/{range}.pbf",
  MAP_SPRITE_URL: "/assets/vendor/map/sprites/v4/dark",
  MAPLIBRE_MODULE_URL: "/assets/vendor/maplibre/maplibre-gl.mjs",
  MAPLIBRE_WORKER_URL: "/assets/vendor/maplibre/maplibre-gl-worker.mjs",
};

test("(P2) 地図の住所の定数は表の値で、全てこのサイトの /assets/vendor/ の下（外の住所が無い）", () => {
  for (const [name, value] of Object.entries(MAP_ADDRESSES)) {
    assert.strictEqual(constants[name], value, name);
    assert.ok(constants[name].startsWith("/assets/vendor/") && !constants[name].includes("://"), name);
  }
});

test("地図の型の名・言語・出典の定数", () => {
  assert.equal(constants.MAP_FLAVOR, "dark");
  assert.equal(constants.MAP_LABEL_LANG, "en");
  assert.match(constants.MAP_ATTRIBUTION, /Protomaps/);
  assert.match(constants.MAP_ATTRIBUTION, /href="https:\/\/www\.openstreetmap\.org\/copyright"/);
});

test("(P2) OSM のタイルの定数は消えた（外のタイルの通信先が constants に無い）", () => {
  for (const name of Object.keys(constants)) assert.ok(!name.startsWith("TILE_"), `${name} が残っている`);
  for (const [name, value] of Object.entries(constants)) {
    if (typeof value === "string" && name.startsWith("MAP")) assert.ok(!value.includes("tile.openstreetmap"), name);
  }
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
