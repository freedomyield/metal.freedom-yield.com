// 水晶の形の計算（純関数。2D の部品と WebGL の部品が同じ形を使う。設計書 6.5・7.3）。
import { PIXEL_RATIO_MAX_NARROW, PIXEL_RATIO_MAX_WIDE, NARROW_VIEWPORT_MAX_PX, UNCONFIRMED_LIGHT_SCALE } from "./constants.js";

const TAU = Math.PI * 2;
const TILT_RADIANS = -0.3;
const HALF_HEIGHT_RATIO = 0.95;
const CAP_HEIGHT_RATIO = 0.8;
const CAMERA_DISTANCE_RATIO = 7;
const RADIUS_WIDTH_RATIO = 0.2;
const RADIUS_HEIGHT_RATIO = 0.26;
const BEAM_START_HEIGHT_RATIO = 0.12;

export function wrapAngle(angle) {
  const wrapped = Math.atan2(Math.sin(angle), Math.cos(angle));
  return wrapped <= -Math.PI ? Math.PI : wrapped;
}

export function layoutFor(widthPx, heightPx) {
  return {
    widthPx,
    heightPx,
    radius: Math.min(widthPx * RADIUS_WIDTH_RATIO, heightPx * RADIUS_HEIGHT_RATIO),
    centerX: widthPx * 0.5,
    centerY: heightPx * 0.5,
    beamStartY: heightPx * BEAM_START_HEIGHT_RATIO,
  };
}

function makeProjector(layout) {
  const { radius, centerX, centerY } = layout;
  const cameraDistance = radius * CAMERA_DISTANCE_RATIO;
  return (x, y, z) => {
    const tiltedY = y * Math.cos(TILT_RADIANS) - z * Math.sin(TILT_RADIANS);
    const tiltedZ = y * Math.sin(TILT_RADIANS) + z * Math.cos(TILT_RADIANS);
    const scale = cameraDistance / (cameraDistance + tiltedZ);
    return { x: centerX + x * scale, y: centerY + tiltedY * scale, depth: tiltedZ };
  };
}

function averageDepth(corners) {
  return corners.reduce((sum, corner) => sum + corner.depth, 0) / corners.length;
}

// 面 1 枚（facing: 1 = こちらを向く・-1 = 背を向ける。lightFacing: 左から入る光を受ける強さ）。
function buildSide(facetIndex, middle, ringPoint, halfHeight) {
  const halfStep = middle.halfStep;
  const left = middle.angle - halfStep;
  const right = middle.angle + halfStep;
  const corners = [ringPoint(left, -halfHeight), ringPoint(right, -halfHeight), ringPoint(right, halfHeight), ringPoint(left, halfHeight)];
  const facing = Math.cos(middle.angle) * Math.cos(TILT_RADIANS);
  const lightFacing = Math.max(0, -Math.sin(middle.angle)) * Math.max(0, Math.cos(middle.angle) + 0.35);
  return { facetIndex, corners, isFront: facing > 0, facing, lightFacing, depth: averageDepth(corners) };
}

function buildCap(corners, apex, middleAngle, offset) {
  const triangle = [...corners, apex];
  return { corners: triangle, depth: averageDepth(triangle), facing: Math.cos(middleAngle) * 0.6 + offset };
}

export function buildPrismGeometry(facetCount, turnRadians, layout) {
  const geometry = { sides: [], top: [], bottom: [] };
  if (!Number.isInteger(facetCount) || facetCount < 1) return geometry;
  const { radius } = layout;
  const project = makeProjector(layout);
  const halfHeight = radius * HALF_HEIGHT_RATIO;
  const capHeight = radius * CAP_HEIGHT_RATIO;
  const ringPoint = (angle, y) => project(radius * Math.sin(angle), y, -radius * Math.cos(angle));
  const topApex = project(0, -halfHeight - capHeight, 0);
  const bottomApex = project(0, halfHeight + capHeight, 0);
  const halfStep = Math.PI / facetCount;
  for (let facetIndex = 0; facetIndex < facetCount; facetIndex += 1) {
    const angle = facetIndex * (TAU / facetCount) + turnRadians;
    const side = buildSide(facetIndex, { angle, halfStep }, ringPoint, halfHeight);
    geometry.sides.push(side);
    geometry.top.push(buildCap([side.corners[0], side.corners[1]], topApex, angle, 0.3));
    geometry.bottom.push(buildCap([side.corners[3], side.corners[2]], bottomApex, angle, -0.3));
  }
  return geometry;
}

function isInsidePolygon(pointX, pointY, corners) {
  let isInside = false;
  for (let current = 0, previous = corners.length - 1; current < corners.length; previous = current, current += 1) {
    const a = corners[current];
    const b = corners[previous];
    const crosses = (a.y > pointY) !== (b.y > pointY) && pointX < ((b.x - a.x) * (pointY - a.y)) / (b.y - a.y) + a.x;
    if (crosses) isInside = !isInside;
  }
  return isInside;
}

// 前を向いた面だけが答える。手前（depth が小さい）から調べる。
export function hitTestFacet(geometry, x, y) {
  if (!geometry || !Array.isArray(geometry.sides) || !Number.isFinite(x) || !Number.isFinite(y)) return null;
  const frontSides = geometry.sides.filter((side) => side.isFront === true).sort((a, b) => a.depth - b.depth);
  const hit = frontSides.find((side) => isInsidePolygon(x, y, side.corners));
  return hit ? hit.facetIndex : null;
}

export function pixelRatioFor(devicePixelRatio, viewportWidthPx) {
  const wanted = Number.isFinite(devicePixelRatio) && devicePixelRatio > 1 ? devicePixelRatio : 1;
  const cap = viewportWidthPx <= NARROW_VIEWPORT_MAX_PX ? PIXEL_RATIO_MAX_NARROW : PIXEL_RATIO_MAX_WIDE;
  return Math.min(wanted, cap);
}

export function frontFacetIndex(turnRadians, facetCount) {
  if (!Number.isInteger(facetCount) || facetCount < 1) return null;
  let nearest = 0;
  let nearestFacing = -Infinity;
  for (let index = 0; index < facetCount; index += 1) {
    const facing = Math.cos(index * (TAU / facetCount) + turnRadians);
    if (facing > nearestFacing + 1e-12) {
      nearest = index;
      nearestFacing = facing;
    }
  }
  return nearest;
}

export function turnToFront(facetIndex, facetCount) {
  return wrapAngle(-facetIndex * (TAU / facetCount));
}

// 入る光の強さ。「稼働中」だけ 1。それ以外（想定外を含む）は安全な側。
export function lightScaleFor(liveState) {
  return liveState === "active" ? 1 : UNCONFIRMED_LIGHT_SCALE;
}
