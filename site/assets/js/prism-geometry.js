// 水晶の形の計算（純関数。2D の部品と WebGL の部品が同じ形を使う。設計書 6.5・7.3）。
import { PIXEL_RATIO_MAX_NARROW, PIXEL_RATIO_MAX_WIDE, NARROW_VIEWPORT_MAX_PX } from "./constants.js";

const TAU = Math.PI * 2;
const TILT_RADIANS = -0.3;
export const HALF_HEIGHT_RATIO = 0.95;
export const CAP_HEIGHT_RATIO = 0.8;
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

// 水晶の輪の上の点 [x, y, z]。角 0 が手前（+z）、y は上が正。2D の部品は project に渡す前に y と z を反転し、
// WebGL の部品はそのまま three の座標に使う（角と 4 隅の組み立てはここだけ）。
export function ringPoint(radius, angle, y) {
  return [radius * Math.sin(angle), y, radius * Math.cos(angle)];
}

export function facetHalfStep(facetCount) {
  return Math.PI / facetCount;
}

// 面 1 枚の 4 隅（左上・右上・右下・左下の順。上が +halfHeight）。
export function sideCorners(radius, middleAngle, halfStep, halfHeight) {
  const left = middleAngle - halfStep;
  const right = middleAngle + halfStep;
  return [ringPoint(radius, left, halfHeight), ringPoint(radius, right, halfHeight), ringPoint(radius, right, -halfHeight), ringPoint(radius, left, -halfHeight)];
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
function buildSide(facetIndex, middle, corners) {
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
  const projectCorner = ([x, y, z]) => project(x, -y, -z);
  const topApex = project(0, -halfHeight - capHeight, 0);
  const bottomApex = project(0, halfHeight + capHeight, 0);
  const halfStep = facetHalfStep(facetCount);
  for (let facetIndex = 0; facetIndex < facetCount; facetIndex += 1) {
    const angle = facetIndex * (TAU / facetCount) + turnRadians;
    const side = buildSide(facetIndex, { angle }, sideCorners(radius, angle, halfStep, halfHeight).map(projectCorner));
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
