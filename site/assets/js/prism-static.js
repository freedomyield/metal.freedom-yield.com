// 水晶の 2D の絵（canvas 2D。設計書 6.5・6.9・7.3）。入り口は WebGL の版と同じ形の createPrism。
// 色は呼ぶ側から渡る palette と SPECTRUM だけ。透明度は globalAlpha か withAlpha で付ける。
import {
  SPECTRUM,
  PRISM_ENTRANCE,
  PRISM_SPIN_PERIOD_SECONDS,
  PRISM_RESUME_SPIN_SECONDS,
  BEAM_ANGLE_RANGE_DEG,
} from "./constants.js";
import { t } from "./i18n.js";
import {
  layoutFor,
  buildPrismGeometry,
  hitTestFacet,
  pixelRatioFor,
  turnToFront,
  lightScaleFor,
  wrapAngle,
} from "./prism-geometry.js";

const TAU = Math.PI * 2;
const PIN_EASE_PER_SECOND = 3.2;
const INERTIA_DECAY_PER_SECOND = 2.6;
const INERTIA_STOP_RAD_PER_SECOND = 0.03;
const INERTIA_MAX_RAD_PER_SECOND = 6;
const CLICK_SLOP_PX = 4;
const DASH_PATTERN = [5, 6];
const PULSE_PERIOD_SECONDS = 2.6;
const PULSES_PER_PATH = 3;
const EDGE_BLINK_PERIOD_SECONDS = 2.4;
const FAN_START_RADIANS = -0.16;
const FAN_SPREAD_RADIANS = 0.5;
const START_OFFSET_STEPS = 0.35;
const TRANSPARENT = "transparent";
const FINISHED_MS = Number.MAX_SAFE_INTEGER / 2;
const HEX_COLOR = /^#([0-9a-f]{6})$/i;
const FUNCTION_COLOR = /^rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*(?:,\s*([\d.]+)\s*)?\)$/i;

const clamp01 = (value) => (Number.isFinite(value) ? Math.min(1, Math.max(0, value)) : 0);
const easeOut = (value) => 1 - Math.pow(1 - clamp01(value), 3);
const toByteHex = (value) => Math.round(clamp01(value) * 255).toString(16).padStart(2, "0");
const toChannelHex = (channel) => Math.min(255, Number(channel)).toString(16).padStart(2, "0");
const nowMs = () => globalThis.performance?.now?.() ?? Date.now();

// palette の色（#RRGGBB か rgba の文字）に透明度を掛け、8 桁の 16 進で返す。読めない色は透明。
export function withAlpha(color, alpha) {
  const hex = HEX_COLOR.exec(color);
  if (hex) return `#${hex[1]}${toByteHex(alpha)}`;
  const parts = FUNCTION_COLOR.exec(color);
  if (!parts) return TRANSPARENT;
  const own = parts[4] === undefined ? 1 : Number(parts[4]);
  return `#${toChannelHex(parts[1])}${toChannelHex(parts[2])}${toChannelHex(parts[3])}${toByteHex(clamp01(own) * clamp01(alpha))}`;
}

// ---- 動き（純粋に状態だけを進める。試験できる） ----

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

// ---- 描く ----

function tracePolygon(context, corners) {
  context.beginPath();
  corners.forEach((corner, cornerIndex) => (cornerIndex === 0 ? context.moveTo(corner.x, corner.y) : context.lineTo(corner.x, corner.y)));
  context.closePath();
}

function strokeWithAlpha(context, color, alpha, lineWidth) {
  context.globalAlpha = clamp01(alpha);
  context.strokeStyle = color;
  context.lineWidth = lineWidth;
  context.stroke();
  context.globalAlpha = 1;
}

function drawSide(view, side, facet, options) {
  const { context, palette } = view;
  const visibility = options.crystalAlpha * (side.isFront ? 1 : 0.35);
  tracePolygon(context, side.corners);
  if (facet.isAnchored) {
    const [topLeft, , bottomRight] = side.corners;
    const sheen = context.createLinearGradient(topLeft.x, topLeft.y, bottomRight.x, bottomRight.y);
    const strength = (0.1 + 0.22 * Math.max(0, side.facing) + 0.35 * side.lightFacing) * facet.light * view.lightScale;
    SPECTRUM.forEach((hex, stop) => sheen.addColorStop(stop / (SPECTRUM.length - 1), withAlpha(hex, strength * visibility * (options.isSelected ? 1.8 : 1))));
    context.globalAlpha = 0.12 * visibility;
    context.fillStyle = palette.glass;
    context.fill();
    context.globalAlpha = 1;
    context.fillStyle = sheen;
    context.fill();
    context.setLineDash([]);
  } else {
    context.setLineDash(DASH_PATTERN);
  }
  const blink = facet.isCurrent ? options.blink : 1;
  strokeWithAlpha(context, palette.ink, (options.isSelected ? 0.95 : 0.5) * visibility * blink, options.isSelected ? 2 : 1);
  context.setLineDash([]);
}

function drawCap(view, cap, crystalAlpha) {
  const { context, palette } = view;
  tracePolygon(context, cap.corners);
  if (cap.facing > 0) {
    context.globalAlpha = 0.1 * crystalAlpha;
    context.fillStyle = palette.glass;
    context.fill();
    context.globalAlpha = 1;
  }
  strokeWithAlpha(context, palette.ink, (cap.facing > 0 ? 0.32 : 0.14) * crystalAlpha, 1);
}

function drawSpark(view, point, radius, alpha) {
  const { context, palette } = view;
  const glow = context.createRadialGradient(point.x, point.y, 0, point.x, point.y, radius);
  glow.addColorStop(0, withAlpha(palette.ink, alpha));
  glow.addColorStop(1, withAlpha(palette.ink, 0));
  context.fillStyle = glow;
  context.fillRect(point.x - radius, point.y - radius, radius * 2, radius * 2);
}

function drawBeam(view, from, to, progress) {
  if (progress <= 0) return;
  const { context, palette } = view;
  const endX = from.x + (to.x - from.x) * progress;
  const endY = from.y + (to.y - from.y) * progress;
  [[14, 0.05], [6, 0.12], [1.6, 0.9]].forEach(([lineWidth, alpha]) => {
    context.beginPath();
    context.moveTo(from.x, from.y);
    context.lineTo(endX, endY);
    strokeWithAlpha(context, palette.ink, alpha * view.lightScale, lineWidth);
  });
}

function drawFan(view, exit, geometryState) {
  const { progress, timeSeconds, angleRadians } = geometryState;
  if (progress <= 0) return;
  const { context } = view;
  const length = (view.layout.widthPx - exit.x + view.layout.radius) * 1.2 * progress;
  const spread = FAN_SPREAD_RADIANS + 0.04 * Math.sin(timeSeconds * 0.4);
  const bandWidth = spread / SPECTRUM.length;
  SPECTRUM.forEach((hex, band) => {
    const shimmer = (0.82 + 0.18 * Math.sin(timeSeconds * 1.3 + band * 0.9)) * view.lightScale;
    const fromAngle = FAN_START_RADIANS + angleRadians + band * bandWidth;
    const toAngle = fromAngle + bandWidth * 1.08;
    const gradient = context.createLinearGradient(exit.x, exit.y, exit.x + length * Math.cos(fromAngle), exit.y + length * Math.sin(fromAngle));
    gradient.addColorStop(0, withAlpha(hex, 0.85 * shimmer));
    gradient.addColorStop(0.6, withAlpha(hex, 0.36 * shimmer));
    gradient.addColorStop(1, withAlpha(hex, 0));
    context.beginPath();
    context.moveTo(exit.x, exit.y);
    context.lineTo(exit.x + length * Math.cos(fromAngle), exit.y + length * Math.sin(fromAngle));
    context.lineTo(exit.x + length * Math.cos(toAngle), exit.y + length * Math.sin(toAngle));
    context.closePath();
    context.fillStyle = gradient;
    context.fill();
  });
}

// 光の道を流れる短い粒。
function drawPulses(view, path, timeSeconds, color, alpha, offset) {
  const { context } = view;
  for (let pulse = 0; pulse < PULSES_PER_PATH; pulse += 1) {
    const phase = (timeSeconds / PULSE_PERIOD_SECONDS + offset + pulse / PULSES_PER_PATH) % 1;
    const at = (progress) => ({ x: path.from.x + (path.to.x - path.from.x) * progress, y: path.from.y + (path.to.y - path.from.y) * progress });
    const head = at(phase);
    const tail = at(Math.max(0, phase - 0.06));
    const trail = context.createLinearGradient(tail.x, tail.y, head.x, head.y);
    trail.addColorStop(0, withAlpha(color, 0));
    trail.addColorStop(1, withAlpha(color, alpha * Math.sin(Math.PI * phase)));
    context.beginPath();
    context.moveTo(tail.x, tail.y);
    context.lineTo(head.x, head.y);
    context.lineWidth = 2.4;
    context.strokeStyle = trail;
    context.stroke();
  }
}

function drawInnerLine(view, entry, exit, progress) {
  if (progress <= 0) return;
  const { context, palette } = view;
  const inner = context.createLinearGradient(entry.x, entry.y, exit.x, exit.y);
  inner.addColorStop(0, withAlpha(palette.ink, 0.5 * progress * view.lightScale));
  SPECTRUM.forEach((hex, stop) => inner.addColorStop(0.35 + (0.65 * stop) / (SPECTRUM.length - 1), withAlpha(hex, 0.45 * progress * view.lightScale)));
  context.beginPath();
  context.moveTo(entry.x, entry.y);
  context.lineTo(exit.x, exit.y);
  context.lineWidth = 3;
  context.strokeStyle = inner;
  context.stroke();
}

// 入る光と出る虹の道（足し合わせて重ねる）。
function drawLightPaths(view, points, progress, timeSeconds, beamAngleRadians) {
  const { context, palette, layout } = view;
  const { entry, exit, beamStart } = points;
  context.globalCompositeOperation = "lighter";
  drawInnerLine(view, entry, exit, progress.fan);
  drawFan(view, exit, { progress: progress.fan, timeSeconds, angleRadians: beamAngleRadians });
  if (progress.beam >= 1) {
    drawPulses(view, { from: beamStart, to: entry }, timeSeconds, palette.ink, 0.9 * view.lightScale, 0);
  }
  if (progress.fan > 0) {
    const fanLength = (layout.widthPx - exit.x + layout.radius) * 1.1;
    SPECTRUM.forEach((hex, band) => {
      const angle = FAN_START_RADIANS + beamAngleRadians + (band + 0.5) * (FAN_SPREAD_RADIANS / SPECTRUM.length);
      const far = { x: exit.x + fanLength * Math.cos(angle), y: exit.y + fanLength * Math.sin(angle) };
      drawPulses(view, { from: exit, to: far }, timeSeconds, hex, 0.9 * progress.fan * view.lightScale, band * 0.17);
    });
  }
  context.globalCompositeOperation = "source-over";
}

function lightPoints(layout, beamAngleRadians) {
  const { centerX, centerY, radius } = layout;
  const entry = { x: centerX - radius * 0.92, y: centerY - radius * 0.12 };
  const exit = { x: centerX + radius * 0.88, y: centerY + radius * 0.08 };
  const baseAngle = Math.atan2(entry.y - layout.beamStartY, entry.x);
  return { entry, exit, beamStart: { x: 0, y: entry.y - entry.x * Math.tan(baseAngle + beamAngleRadians) } };
}

export function renderPrism(view, sinceStartMs, motion) {
  const { context, layout, facets } = view;
  const timeSeconds = sinceStartMs / 1000;
  const progress = {
    beam: easeOut(sinceStartMs / PRISM_ENTRANCE.beamMs),
    fan: easeOut((sinceStartMs - PRISM_ENTRANCE.fanDelayMs) / PRISM_ENTRANCE.fanMs),
  };
  const crystalAlpha = easeOut((sinceStartMs - PRISM_ENTRANCE.crystalDelayMs) / PRISM_ENTRANCE.crystalMs);
  const geometry = buildPrismGeometry(facets.length, motion.turn, layout);
  const points = lightPoints(layout, view.beamAngleRadians);
  const options = (side) => ({ crystalAlpha, isSelected: side.facetIndex === view.selectedIndex, blink: view.isReducedMotion ? 1 : 0.65 + 0.35 * Math.sin((TAU * timeSeconds) / EDGE_BLINK_PERIOD_SECONDS) });
  const byDepth = (sides) => [...sides].sort((a, b) => b.depth - a.depth);
  context.clearRect(0, 0, layout.widthPx, layout.heightPx);
  context.globalCompositeOperation = "lighter";
  drawSpark(view, { x: layout.centerX, y: layout.centerY }, layout.radius * 2.6, 0.05 * crystalAlpha);
  drawBeam(view, points.beamStart, points.entry, progress.beam);
  context.globalCompositeOperation = "source-over";
  [...geometry.top, ...geometry.bottom].filter((cap) => cap.facing <= 0).forEach((cap) => drawCap(view, cap, crystalAlpha));
  byDepth(geometry.sides).filter((side) => !side.isFront).forEach((side) => drawSide(view, side, facets[side.facetIndex], options(side)));
  drawLightPaths(view, points, progress, timeSeconds, view.beamAngleRadians);
  [...geometry.top, ...geometry.bottom].filter((cap) => cap.facing > 0).forEach((cap) => drawCap(view, cap, crystalAlpha));
  byDepth(geometry.sides).filter((side) => side.isFront).forEach((side) => drawSide(view, side, facets[side.facetIndex], options(side)));
  context.globalCompositeOperation = "lighter";
  drawSpark(view, points.entry, layout.radius * 0.22, 0.55 * progress.beam * view.lightScale);
  drawSpark(view, points.exit, layout.radius * 0.3, 0.45 * progress.fan * view.lightScale);
  context.globalCompositeOperation = "source-over";
  return geometry;
}

// ---- 入口 ----

function placeCanvas(canvas, context, view) {
  const rect = canvas.getBoundingClientRect();
  if (!(rect.width > 0) || !(rect.height > 0)) return false;
  const pixelRatio = pixelRatioFor(globalThis.devicePixelRatio, globalThis.innerWidth);
  canvas.width = Math.round(rect.width * pixelRatio);
  canvas.height = Math.round(rect.height * pixelRatio);
  context.setTransform(pixelRatio, 0, 0, pixelRatio, 0, 0);
  view.layout = layoutFor(rect.width, rect.height);
  return true;
}

function localPoint(canvas, event) {
  const rect = canvas.getBoundingClientRect();
  return { x: event.clientX - rect.left, y: event.clientY - rect.top };
}

export function createPrism(canvas, { facets, liveState, palette, lang, isReducedMotion, onSelect }) {
  const context = canvas.getContext("2d");
  canvas.setAttribute("role", "img");
  canvas.setAttribute("aria-label", t("prism.canvasLabel", lang));
  const motion = createMotionState(facets.length);
  const view = { context, palette, facets, layout: null, lightScale: lightScaleFor(liveState), selectedIndex: null, beamAngleRadians: 0, isReducedMotion };
  const run = { startedAtMs: null, lastFrameMs: null, frameRequest: null, isOnScreen: true, isDestroyed: false, geometry: null, targetBeamAngle: 0 };
  const drag = { start: null, lastTurn: 0, lastAtMs: 0, velocity: 0 };
  const beamRangeRadians = (BEAM_ANGLE_RANGE_DEG * Math.PI) / 180;

  const draw = (sinceStartMs) => {
    if (view.layout) run.geometry = renderPrism(view, sinceStartMs, motion);
  };
  const drawStill = () => draw(FINISHED_MS);
  const shouldRun = () => !isReducedMotion && run.isOnScreen && !run.isDestroyed && globalThis.document?.hidden !== true;
  const frame = (atMs) => {
    run.frameRequest = null;
    if (!shouldRun()) return;
    if (run.startedAtMs === null) run.startedAtMs = atMs;
    const elapsedSeconds = run.lastFrameMs === null ? 0 : Math.min(0.1, (atMs - run.lastFrameMs) / 1000);
    run.lastFrameMs = atMs;
    advanceMotion(motion, elapsedSeconds, atMs, facets.length);
    view.beamAngleRadians += (run.targetBeamAngle - view.beamAngleRadians) * Math.min(1, 6 * elapsedSeconds);
    draw(atMs - run.startedAtMs);
    run.frameRequest = globalThis.requestAnimationFrame(frame);
  };
  const syncRunning = () => {
    if (shouldRun() && run.frameRequest === null) {
      run.lastFrameMs = null;
      run.frameRequest = globalThis.requestAnimationFrame(frame);
    } else if (!shouldRun() && run.frameRequest !== null) {
      globalThis.cancelAnimationFrame(run.frameRequest);
      run.frameRequest = null;
    }
  };
  const redrawIfStill = () => {
    if (isReducedMotion && !run.isDestroyed) drawStill();
  };
  const selectIndex = (index) => {
    view.selectedIndex = index;
    motion.pinnedIndex = index;
    motion.velocity = 0;
    motion.lastTouchMs = nowMs();
    if (isReducedMotion) motion.turn = turnToFront(index, facets.length);
    redrawIfStill();
  };

  const onPointerDown = (event) => {
    if (event.pointerType === "mouse" && event.button !== 0) return;
    const point = localPoint(canvas, event);
    drag.start = { x: point.x, turn: motion.turn, atMs: nowMs(), pointerId: event.pointerId };
    drag.lastTurn = motion.turn;
    drag.lastAtMs = drag.start.atMs;
    drag.velocity = 0;
    canvas.setPointerCapture?.(event.pointerId);
  };
  const onPointerMove = (event) => {
    const point = localPoint(canvas, event);
    if (!isReducedMotion && view.layout) {
      run.targetBeamAngle = (point.y / view.layout.heightPx - 0.5) * 2 * beamRangeRadians;
    }
    if (!drag.start || !view.layout) return;
    const dx = point.x - drag.start.x;
    if (!motion.isDragging && Math.abs(dx) < CLICK_SLOP_PX) return;
    beginDrag(motion);
    motion.turn = drag.start.turn + dx / view.layout.radius;
    const atMs = nowMs();
    const seconds = Math.max(0.001, (atMs - drag.lastAtMs) / 1000);
    drag.velocity = 0.5 * drag.velocity + 0.5 * ((motion.turn - drag.lastTurn) / seconds);
    drag.lastTurn = motion.turn;
    drag.lastAtMs = atMs;
    redrawIfStill();
  };
  const onPointerUp = (event) => {
    if (!drag.start) return;
    const wasDragging = motion.isDragging;
    drag.start = null;
    if (wasDragging) {
      const limit = INERTIA_MAX_RAD_PER_SECOND;
      endDrag(motion, nowMs(), isReducedMotion ? 0 : Math.max(-limit, Math.min(limit, drag.velocity)));
      return;
    }
    motion.isDragging = false;
    const point = localPoint(canvas, event);
    const hitIndex = hitTestFacet(run.geometry, point.x, point.y);
    if (hitIndex === null) return;
    selectIndex(hitIndex);
    onSelect(facets[hitIndex].cycleNumber);
  };
  const onPointerCancel = () => {
    drag.start = null;
    if (motion.isDragging) endDrag(motion, nowMs(), 0);
  };
  const onPointerLeave = () => {
    run.targetBeamAngle = 0;
  };
  const onResize = () => {
    if (placeCanvas(canvas, context, view)) redrawIfStill();
  };
  const onVisibility = () => syncRunning();

  const listeners = [["pointerdown", onPointerDown], ["pointermove", onPointerMove], ["pointerup", onPointerUp], ["pointercancel", onPointerCancel], ["pointerleave", onPointerLeave]];
  listeners.forEach(([name, handler]) => canvas.addEventListener(name, handler));
  const resizeObserver = typeof ResizeObserver === "function" ? new ResizeObserver(onResize) : null;
  resizeObserver?.observe(canvas);
  if (!resizeObserver) globalThis.addEventListener?.("resize", onResize);
  globalThis.document?.addEventListener?.("visibilitychange", onVisibility);
  const intersectionObserver = typeof IntersectionObserver === "function"
    ? new IntersectionObserver((entries) => {
      run.isOnScreen = entries[entries.length - 1].isIntersecting;
      syncRunning();
    })
    : null;
  intersectionObserver?.observe(canvas);

  onResize();
  if (isReducedMotion) drawStill();
  syncRunning();

  return {
    select(cycleNumber) {
      const index = facets.findIndex((facet) => facet.cycleNumber === cycleNumber);
      if (index !== -1 && !run.isDestroyed) selectIndex(index);
    },
    setLiveState(nextState) {
      view.lightScale = lightScaleFor(nextState);
      redrawIfStill();
    },
    destroy() {
      run.isDestroyed = true;
      syncRunning();
      listeners.forEach(([name, handler]) => canvas.removeEventListener(name, handler));
      resizeObserver?.disconnect();
      if (!resizeObserver) globalThis.removeEventListener?.("resize", onResize);
      intersectionObserver?.disconnect();
      globalThis.document?.removeEventListener?.("visibilitychange", onVisibility);
    },
  };
}
