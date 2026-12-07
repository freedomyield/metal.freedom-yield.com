import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  layoutFor,
  buildPrismGeometry,
  hitTestFacet,
  pixelRatioFor,
  frontFacetIndex,
  turnToFront,
  lightScaleFor,
} from "../../site/assets/js/prism-geometry.js";
import { withAlpha, createMotionState, advanceMotion, beginDrag, endDrag } from "../../site/assets/js/prism-static.js";

const LAYOUT = layoutFor(600, 520);

function centroid(corners) {
  return {
    x: corners.reduce((sum, corner) => sum + corner.x, 0) / corners.length,
    y: corners.reduce((sum, corner) => sum + corner.y, 0) / corners.length,
  };
}

// (A) 面の数・前を向いた面・角の数
test("buildPrismGeometry(7, 0): 7 sides, at least one front, every corner finite", () => {
  const geometry = buildPrismGeometry(7, 0, LAYOUT);
  assert.equal(geometry.sides.length, 7);
  assert.ok(geometry.sides.filter((side) => side.isFront).length >= 1);
  const everyPoint = [...geometry.sides.flatMap((side) => side.corners), ...geometry.top.flatMap((cap) => cap.corners), ...geometry.bottom.flatMap((cap) => cap.corners)];
  assert.ok(everyPoint.length >= 7 * 4);
  for (const point of everyPoint) {
    assert.ok(Number.isFinite(point.x) && Number.isFinite(point.y));
  }
  geometry.sides.forEach((side) => {
    assert.equal(side.corners.length, 4);
    assert.ok(Number.isFinite(side.depth));
  });
  assert.equal(geometry.top.length, 7);
  assert.equal(geometry.bottom.length, 7);
});

test("buildPrismGeometry with no facets returns empty parts (safe side)", () => {
  for (const count of [0, -1, Number.NaN]) {
    const geometry = buildPrismGeometry(count, 0, LAYOUT);
    assert.deepEqual(geometry.sides, []);
  }
});

// (B) 当たり判定
test("hitTestFacet: the centre of a front facet hits that facet", () => {
  const geometry = buildPrismGeometry(7, 0.4, LAYOUT);
  const fronts = geometry.sides.filter((side) => side.isFront);
  assert.ok(fronts.length >= 1);
  for (const side of fronts) {
    const middle = centroid(side.corners);
    assert.equal(hitTestFacet(geometry, middle.x, middle.y), side.facetIndex);
  }
});

test("hitTestFacet: a point outside the crystal is null", () => {
  const geometry = buildPrismGeometry(7, 0.4, LAYOUT);
  assert.equal(hitTestFacet(geometry, -50, -50), null);
  assert.equal(hitTestFacet(geometry, 5000, 5000), null);
});

test("hitTestFacet: a back-facing side alone is never hit", () => {
  const square = [{ x: 0, y: 0 }, { x: 10, y: 0 }, { x: 10, y: 10 }, { x: 0, y: 10 }];
  const backOnly = { sides: [{ facetIndex: 3, corners: square, isFront: false, depth: 1 }], top: [], bottom: [] };
  assert.equal(hitTestFacet(backOnly, 5, 5), null);
  const frontOnly = { sides: [{ facetIndex: 3, corners: square, isFront: true, depth: 1 }], top: [], bottom: [] };
  assert.equal(hitTestFacet(frontOnly, 5, 5), 3);
});

test("hitTestFacet: wherever it answers on the real crystal, the answer is a front side", () => {
  const geometry = buildPrismGeometry(7, 1.1, LAYOUT);
  const frontIndexes = new Set(geometry.sides.filter((side) => side.isFront).map((side) => side.facetIndex));
  for (let x = 0; x < 600; x += 6) {
    for (let y = 0; y < 520; y += 6) {
      const hit = hitTestFacet(geometry, x, y);
      assert.ok(hit === null || frontIndexes.has(hit));
    }
  }
});

test("hitTestFacet: missing geometry or non-finite point is null", () => {
  assert.equal(hitTestFacet(null, 1, 1), null);
  assert.equal(hitTestFacet(buildPrismGeometry(7, 0, LAYOUT), Number.NaN, 1), null);
});

// (C) 画素の比
test("pixelRatioFor: wide caps at 2, narrow caps at 1.5, never below 1", () => {
  assert.equal(pixelRatioFor(3, 1440), 2);
  assert.equal(pixelRatioFor(3, 390), 1.5);
  assert.equal(pixelRatioFor(1, 390), 1);
  assert.equal(pixelRatioFor(3, 760), 1.5);
  assert.equal(pixelRatioFor(3, 761), 2);
  assert.equal(pixelRatioFor(0.5, 1440), 1);
  assert.equal(pixelRatioFor(Number.NaN, 1440), 1);
  assert.equal(pixelRatioFor(undefined, 390), 1);
});

// (D) 前に回す角度
test("turnToFront then frontFacetIndex returns the same index for n = 3..12", () => {
  for (let count = 3; count <= 12; count += 1) {
    for (let index = 0; index < count; index += 1) {
      assert.equal(frontFacetIndex(turnToFront(index, count), count), index, `n=${count} i=${index}`);
    }
  }
});

test("frontFacetIndex follows the geometry's front side", () => {
  for (const turn of [0, 0.3, 1.7, -2.2, 5.9]) {
    const geometry = buildPrismGeometry(7, turn, LAYOUT);
    const nearest = geometry.sides.reduce((front, side) => (side.facing > front.facing ? side : front));
    assert.equal(frontFacetIndex(turn, 7), nearest.facetIndex);
  }
});

test("turnToFront stays within one half turn either way", () => {
  for (let index = 0; index < 7; index += 1) {
    const turn = turnToFront(index, 7);
    assert.ok(turn > -Math.PI - 1e-9 && turn <= Math.PI + 1e-9);
  }
});

// 光の強さ（安全な側）
test("lightScaleFor: active is 1, everything else is the unconfirmed scale", () => {
  assert.equal(lightScaleFor("active"), 1);
  for (const state of ["unconfirmed", "stale", "weird", undefined, null, ""]) {
    assert.equal(lightScaleFor(state), 0.35);
  }
});

// 色の文字を作る道
test("withAlpha: hex and rgba palette values become 8-digit hex with the alpha applied", () => {
  assert.equal(withAlpha("#102030", 1), "#102030ff");
  assert.equal(withAlpha("#102030", 0), "#10203000");
  assert.equal(withAlpha("#102030", 0.5), "#10203080");
  assert.equal(withAlpha("rgba(16, 32, 48, 0.5)", 0.5), "#10203040");
  assert.equal(withAlpha("#102030", 2), "#102030ff");
  assert.equal(withAlpha("#102030", Number.NaN), "#10203000");
});

// 動き（入力の優先。設計書 6.9 の暫定の決まり）
const SPIN_PER_SECOND = (Math.PI * 2) / 60;

test("advanceMotion: spins right away at first, and a drag blocks every other movement", () => {
  const motion = createMotionState(7);
  const before = motion.turn;
  advanceMotion(motion, 1, 1000, 7);
  assert.ok(Math.abs(motion.turn - before - SPIN_PER_SECOND) < 1e-9);
  motion.isDragging = true;
  motion.pinnedIndex = 2;
  motion.velocity = 3;
  const frozen = motion.turn;
  advanceMotion(motion, 1, 2000, 7);
  assert.equal(motion.turn, frozen);
});

test("advanceMotion: a touched state holds still for 3 seconds, then the spin returns", () => {
  const motion = createMotionState(7);
  motion.lastTouchMs = 10000;
  const held = motion.turn;
  advanceMotion(motion, 1, 12900, 7);
  assert.equal(motion.turn, held);
  advanceMotion(motion, 1, 13000, 7);
  assert.ok(Math.abs(motion.turn - held - SPIN_PER_SECOND) < 1e-9);
});

test("(F) advanceMotion: a facet chosen by tab or key stays in front, with no spin, until a drag begins", () => {
  const motion = createMotionState(7);
  motion.lastTouchMs = 0;
  motion.pinnedIndex = 3;
  for (let step = 1; step <= 200; step += 1) advanceMotion(motion, 0.05, step * 50, 7);
  const gap = motion.turn - turnToFront(3, 7);
  assert.ok(Math.abs(Math.atan2(Math.sin(gap), Math.cos(gap))) < 0.01);
  assert.equal(frontFacetIndex(motion.turn, 7), 3);
  assert.equal(motion.pinnedIndex, 3);
});

test("(G) a drag releases the pin, and the spin returns 3 seconds after the drag (and inertia) ends", () => {
  const motion = createMotionState(7);
  motion.pinnedIndex = 3;
  beginDrag(motion);
  assert.equal(motion.pinnedIndex, null);
  assert.equal(motion.isDragging, true);
  endDrag(motion, 10000, 0);
  const held = motion.turn;
  advanceMotion(motion, 1, 12900, 7);
  assert.equal(motion.turn, held);
  advanceMotion(motion, 1, 13000, 7);
  assert.ok(Math.abs(motion.turn - held - SPIN_PER_SECOND) < 1e-9);
});

test("advanceMotion: inertia fades to a stop and with no facets nothing moves", () => {
  const motion = createMotionState(7);
  motion.lastTouchMs = 0;
  motion.velocity = 4;
  for (let step = 1; step <= 400; step += 1) advanceMotion(motion, 0.05, step * 50, 7);
  assert.equal(motion.velocity, 0);
  const empty = createMotionState(0);
  advanceMotion(empty, 1, 5000, 0);
  assert.equal(empty.turn, 0);
});

// (E) 色の文字を部品に書かない
test("prism-static.js and prism-geometry.js contain no colour literal", () => {
  for (const file of ["prism-static.js", "prism-geometry.js"]) {
    const source = readFileSync(new URL(`../../site/assets/js/${file}`, import.meta.url), "utf8");
    assert.equal((source.match(/#[0-9A-Fa-f]{3,8}/g) ?? []).length, 0, `${file}: hex`);
    assert.equal((source.match(/rgba?\(/g) ?? []).length, 0, `${file}: rgb(a)`);
  }
});

test("prism.css uses variables only (no colour literal)", () => {
  const source = readFileSync(new URL("../../site/assets/css/prism.css", import.meta.url), "utf8");
  assert.equal((source.match(/#[0-9A-Fa-f]{3,8}\b/g) ?? []).length, 0);
  assert.equal((source.match(/rgba?\(/g) ?? []).length, 0);
  assert.ok(!/style\s*=/.test(source));
});
