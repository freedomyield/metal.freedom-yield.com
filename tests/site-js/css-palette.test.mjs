import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { readPalette } from "../../site/assets/js/css-palette.js";
import { FEED_URLS } from "../../site/assets/js/feed-urls.js";

const PALETTE_KEYS = [
  "colorTextPrimary", "colorTextSecondary", "colorLine", "colorAccentText",
  "glow", "glowHot", "glowCold", "ember", "nodata", "unconfirmed",
];
const REMOVED_KEYS = ["ink", "inkSoft", "inkFaint", "hairline", "glass", "groundDeep", "groundLift", "focus"];
const toKebab = (key) => key.replace(/[A-Z]/g, (c) => "-" + c.toLowerCase());

function fakeGetComputedStyle(overrides = {}) {
  return () => ({
    getPropertyValue(name) {
      if (name in overrides) return overrides[name];
      return "  #000000 ";
    },
  });
}

test("A: all 10 keys are filled and trimmed, and the old keys are gone", () => {
  const palette = readPalette({}, { getComputedStyleImpl: fakeGetComputedStyle() });
  assert.deepEqual(Object.keys(palette).sort(), [...PALETTE_KEYS].sort());
  for (const key of PALETTE_KEYS) assert.equal(palette[key], "#000000");
  for (const key of REMOVED_KEYS) assert.equal(key in palette, false, key);
});

test("A2: each key reads the kebab-case CSS variable", () => {
  const asked = [];
  const impl = () => ({ getPropertyValue(name) { asked.push(name); return "#111111"; } });
  readPalette({}, { getComputedStyleImpl: impl });
  assert.deepEqual(asked.sort(), PALETTE_KEYS.map((k) => "--" + toKebab(k)).sort());
});

test("B: one empty value throws", () => {
  for (const key of PALETTE_KEYS) {
    const impl = fakeGetComputedStyle({ ["--" + toKebab(key)]: "   " });
    assert.throws(() => readPalette({}, { getComputedStyleImpl: impl }), undefined, key);
  }
});

test("C: the part has no color literal", () => {
  const source = readFileSync(new URL("../../site/assets/js/css-palette.js", import.meta.url), "utf8");
  assert.equal((source.match(/#[0-9A-Fa-f]{3,8}\b|rgba?\(|hsla?\(/g) || []).length, 0);
});

test("D: FEED_URLS has incidents", () => {
  assert.equal(FEED_URLS.incidents, "/api/incidents.json");
});
