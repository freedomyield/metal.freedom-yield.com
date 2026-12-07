import { test } from "node:test";
import assert from "node:assert/strict";
import { createMotionState, advanceMotion, beginDrag, endDrag } from "../../site/assets/js/prism-motion.js";
import { turnToFront, frontFacetIndex } from "../../site/assets/js/prism-geometry.js";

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
