// 水晶の動きの状態（2D の部品と WebGL の部品が同じ物を使う。設計書 6.9）。DOM に触らない。状態だけを進める。
import { PRISM_SPIN_PERIOD_SECONDS, PRISM_RESUME_SPIN_SECONDS } from "./constants.js";
import { turnToFront, wrapAngle } from "./prism-geometry.js";

const TAU = Math.PI * 2;
const PIN_EASE_PER_SECOND = 3.2;
const INERTIA_DECAY_PER_SECOND = 2.6;
const INERTIA_STOP_RAD_PER_SECOND = 0.03;
const START_OFFSET_STEPS = 0.35;

export function createMotionState(facetCount) {
  const startIndex = Math.max(0, facetCount - 1);
  const stepRadians = facetCount > 0 ? TAU / facetCount : 0;
  return {
    turn: facetCount > 0 ? turnToFront(startIndex, facetCount) + stepRadians * START_OFFSET_STEPS : 0,
    velocity: 0,
    pinnedIndex: null,
    isDragging: false,
    lastTouchMs: -Infinity,
  };
}

// 札・キー・面の押しで選んだ面を前に固定する（reduced-motion は即座に回す）。
export function pinFacet(motion, index, atMs, facetCount, isReducedMotion) {
  motion.pinnedIndex = index;
  motion.velocity = 0;
  motion.lastTouchMs = atMs;
  if (isReducedMotion) motion.turn = turnToFront(index, facetCount);
}

// 札・キーで選んだ面は、次のドラッグが始まるまで前に保つ（自転しない）。
// 自転に戻るのは、ドラッグ（と慣性）が終わってから PRISM_RESUME_SPIN_SECONDS 後。ドラッグの間は進めない。
export function beginDrag(motion) {
  motion.isDragging = true;
  motion.pinnedIndex = null;
  motion.velocity = 0;
}

export function endDrag(motion, atMs, velocity) {
  motion.isDragging = false;
  motion.lastTouchMs = atMs;
  motion.velocity = velocity;
}

export function advanceMotion(motion, elapsedSeconds, atMs, facetCount) {
  if (motion.isDragging || facetCount < 1) return;
  const sinceTouchSeconds = (atMs - motion.lastTouchMs) / 1000;
  if (motion.pinnedIndex !== null) {
    const gap = wrapAngle(turnToFront(motion.pinnedIndex, facetCount) - motion.turn);
    motion.turn += gap * Math.min(1, PIN_EASE_PER_SECOND * elapsedSeconds);
    return;
  }
  if (motion.velocity !== 0) {
    motion.turn += motion.velocity * elapsedSeconds;
    motion.velocity *= Math.exp(-INERTIA_DECAY_PER_SECOND * elapsedSeconds);
    if (Math.abs(motion.velocity) < INERTIA_STOP_RAD_PER_SECOND) motion.velocity = 0;
    return;
  }
  if (sinceTouchSeconds >= PRISM_RESUME_SPIN_SECONDS) motion.turn += (TAU / PRISM_SPIN_PERIOD_SECONDS) * elapsedSeconds;
}
