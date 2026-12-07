// 水晶の WebGL の版（設計書 6.5・6.9・7.3）。three の名前空間は 3 つ目の引数で受ける（自分で import しない）。
// canvas 1 枚・WebGLRenderer 1 つ。addons は持たない（ドラッグ・慣性・にじみはここで書く）。
// 色は呼ぶ側の palette と SPECTRUM だけ。値の置き場は constants.js。

import {
  BEAM_ANGLE_RANGE_DEG, NARROW_VIEWPORT_MAX_PX, PIXEL_RATIO_MAX_NARROW, PIXEL_RATIO_MAX_WIDE,
  PRISM_RESUME_SPIN_SECONDS, PRISM_SPIN_PERIOD_SECONDS, SPECTRUM, UNCONFIRMED_LIGHT_SCALE,
} from "./constants.js";

// ---- この部品だけの定義（見た目の調整値。状態の意味は持たない）----
const BASE_TILT_RADIANS = 0.3;
const DRAG_TILT_RANGE_RADIANS = 0.15;
const DRAG_RADIANS_PER_PX = 0.009;
const INERTIA_DECAY_PER_SECOND = 2.4;
const SPIN_CATCH_UP_PER_SECOND = 1.2;
const CLICK_MAX_TRAVEL_PX = 5;
const BEAM_FOLLOW_PER_SECOND = 4;
const PIN_EASE_PER_SECOND = 3.2;
const FAN_START_RADIANS = 0.16;
const FAN_SPREAD_RADIANS = 0.5;
const PULSE_PERIOD_SECONDS = 2.6;
const BLINK_PERIOD_SECONDS = 2.4;
const CAMERA_FOV_DEGREES = 30;
const MAX_FRAME_SECONDS = 0.1;
const CRYSTAL = Object.freeze({ radius: 1, halfHeight: 0.95, capHeight: 0.8 });
const OUTLINE_OPACITY = 0.5;
const GLOW_TEXTURE_PX = 64;
const TAU = Math.PI * 2;

const wrapAngle = (angle) => Math.atan2(Math.sin(angle), Math.cos(angle));
const clamp = (value, low, high) => Math.max(low, Math.min(high, value));

// 光の強さ。active の時だけ 1。それ以外と想定外は安全な側（落とす）。
export function lightScaleForLiveState(liveState) {
  return liveState === "active" ? 1 : UNCONFIRMED_LIGHT_SCALE;
}

// 画面の中の置き場所（広い画面は右寄り）。
export function placementFor(widthPx, heightPx) {
  const isWide = widthPx > NARROW_VIEWPORT_MAX_PX;
  const radiusPx = isWide ? Math.min(widthPx, heightPx) * 0.17 : Math.min(widthPx * 0.2, heightPx * 0.24);
  const centerX = isWide ? widthPx * 0.66 : widthPx * 0.5;
  const centerY = isWide ? heightPx * 0.42 : heightPx * 0.5;
  const beamStartY = isWide ? heightPx * 0.06 : heightPx * 0.12;
  const cameraDistance = heightPx / (2 * Math.tan((CAMERA_FOV_DEGREES * Math.PI) / 360) * radiusPx);
  const toWorld = (px, py) => ({ x: (px - centerX) / radiusPx, y: (centerY - py) / radiusPx });
  return { isWide, centerX, centerY, cameraDistance, beamStart: toWorld(0, beamStartY), rightEdgeX: toWorld(widthPx, 0).x };
}

// ---- 色 ----
// ShaderMaterial は色の変換を通さないので、見た目どおりの sRGB の成分を渡す。
function shaderColorComponents(THREE, cssColor) {
  const color = new THREE.Color(cssColor); // three は内部で線形に直す。見た目の値へ戻す
  return [color.r, color.g, color.b].map(linearToDisplayChannel);
}

function linearToDisplayChannel(linear) {
  return linear <= 0.0031308 ? 12.92 * linear : 1.055 * Math.pow(linear, 1 / 2.4) - 0.055;
}

function additive(THREE) {
  return { transparent: true, depthWrite: false, blending: THREE.AdditiveBlending };
}

// ---- 光の道の shader ----
const FACE_VERTEX = `
  varying vec3 vColor; varying vec3 vNormal; varying vec3 vView; varying float vHeight;
  void main() {
    vColor = color; vHeight = position.y;
    vec4 viewPosition = modelViewMatrix * vec4(position, 1.0);
    vNormal = normalize(normalMatrix * normal); vView = normalize(-viewPosition.xyz);
    gl_Position = projectionMatrix * viewPosition;
  }`;
const FACE_FRAGMENT = `
  uniform float uLight; uniform float uFill; uniform float uHighlight; uniform float uTime; uniform float uPhase;
  varying vec3 vColor; varying vec3 vNormal; varying vec3 vView; varying float vHeight;
  void main() {
    float fresnel = pow(1.0 - abs(dot(normalize(vNormal), normalize(vView))), 2.0);
    float sheen = exp(-pow((vHeight - 0.9 * sin(uTime * 0.35 + uPhase)) * 2.6, 2.0));
    float side = gl_FrontFacing ? 1.0 : 0.35;
    float alpha = uFill * side * (0.04 + uLight * (0.16 + 0.62 * fresnel + 0.2 * sheen) + 0.06 * uHighlight);
    gl_FragColor = vec4(vColor, alpha);
  }`;
const LIGHT_VERTEX = `
  attribute float aAlong; attribute vec3 aColor; attribute float aBand;
  varying float vAlong; varying vec3 vColor; varying float vBand; varying vec2 vUv;
  void main() {
    vAlong = aAlong; vColor = aColor; vBand = aBand; vUv = uv;
    gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);
  }`;
const BEAM_FRAGMENT = `
  uniform vec3 uBeamColor; uniform float uStrength; uniform float uTime;
  varying float vAlong; varying vec2 vUv;
  void main() {
    float across = abs(vUv.y - 0.5) * 2.0;
    float core = exp(-across * across * 90.0);
    float glow = exp(-across * across * 7.0) * 0.16;
    float packet = pow(fract(vAlong * 3.0 - uTime / ${PULSE_PERIOD_SECONDS.toFixed(2)}), 24.0);
    gl_FragColor = vec4(uBeamColor, (core * (1.0 + 1.4 * packet) + glow) * uStrength);
  }`;
const FAN_FRAGMENT = `
  uniform float uStrength; uniform float uTime;
  varying float vAlong; varying vec3 vColor; varying float vBand;
  void main() {
    float shimmer = 0.82 + 0.18 * sin(uTime * 1.3 + vBand * 0.9);
    float front = pow(0.5 + 0.5 * sin(6.2832 * (vAlong * 2.0 - uTime / ${PULSE_PERIOD_SECONDS.toFixed(2)})), 8.0);
    float alpha = pow(1.0 - vAlong, 1.4) * 0.8 * shimmer * (1.0 + 0.55 * front);
    gl_FragColor = vec4(vColor, alpha * uStrength);
  }`;

// ---- 形（W06S の prism-geometry.js と重なる所: ringPoint の角の計算・面の 4 隅の座標。W06S が持つなら後で寄せる）----
function ringPoint(angle, y) {
  return [CRYSTAL.radius * Math.sin(angle), y, CRYSTAL.radius * Math.cos(angle)];
}

function makeGlowTexture(THREE) {
  const size = GLOW_TEXTURE_PX;
  const pixels = new Uint8Array(size * size * 4);
  for (let row = 0; row < size; row += 1) {
    for (let column = 0; column < size; column += 1) {
      const distance = Math.hypot(column - size / 2 + 0.5, row - size / 2 + 0.5) / (size / 2);
      pixels.set([255, 255, 255, Math.round(255 * Math.pow(Math.max(0, 1 - distance), 2.2))], (row * size + column) * 4);
    }
  }
  const texture = new THREE.DataTexture(pixels, size, size, THREE.RGBAFormat);
  texture.needsUpdate = true;
  return texture;
}

function buildSideGeometry(THREE, index, facetCount, spectrumRgb) {
  const middle = index * (TAU / facetCount);
  const [left, right] = [middle - Math.PI / facetCount, middle + Math.PI / facetCount];
  const positions = [];
  const colors = [];
  const normals = [];
  const indices = [];
  spectrumRgb.forEach((rgb, row) => {
    const y = CRYSTAL.halfHeight - (2 * CRYSTAL.halfHeight * row) / (spectrumRgb.length - 1);
    [left, right].forEach((angle) => {
      positions.push(...ringPoint(angle, y));
      colors.push(...rgb);
      normals.push(Math.sin(middle), 0, Math.cos(middle));
    });
    if (row > 0) {
      const top = (row - 1) * 2;
      indices.push(top, top + 2, top + 1, top + 1, top + 2, top + 3);
    }
  });
  const geometry = new THREE.BufferGeometry();
  geometry.setAttribute("position", new THREE.Float32BufferAttribute(positions, 3));
  geometry.setAttribute("color", new THREE.Float32BufferAttribute(colors, 3));
  geometry.setAttribute("normal", new THREE.Float32BufferAttribute(normals, 3));
  geometry.setIndex(indices);
  return geometry;
}

function buildSideOutline(THREE, index, facetCount, facet, palette) {
  const middle = index * (TAU / facetCount);
  const [left, right] = [middle - Math.PI / facetCount, middle + Math.PI / facetCount];
  const corners = [
    ringPoint(left, CRYSTAL.halfHeight), ringPoint(right, CRYSTAL.halfHeight),
    ringPoint(right, -CRYSTAL.halfHeight), ringPoint(left, -CRYSTAL.halfHeight),
  ];
  const geometry = new THREE.BufferGeometry();
  geometry.setAttribute("position", new THREE.Float32BufferAttribute([0, 1, 1, 2, 2, 3, 3, 0].flatMap((corner) => corners[corner]), 3));
  const common = { color: new THREE.Color(palette.ink), opacity: OUTLINE_OPACITY, ...additive(THREE) };
  // 刻印の無い面は縁の点線だけ（塗らない）。
  const material = facet.isAnchored
    ? new THREE.LineBasicMaterial(common)
    : new THREE.LineDashedMaterial({ ...common, dashSize: 0.07, gapSize: 0.07 });
  const outline = new THREE.LineSegments(geometry, material);
  if (!facet.isAnchored) outline.computeLineDistances();
  return outline;
}

function buildCaps(THREE, facetCount, palette) {
  const apexes = [[0, CRYSTAL.halfHeight + CRYSTAL.capHeight, 0], [0, -CRYSTAL.halfHeight - CRYSTAL.capHeight, 0]];
  const linePoints = [];
  const fillPoints = [];
  for (let index = 0; index < facetCount; index += 1) {
    const left = index * (TAU / facetCount) - Math.PI / facetCount;
    const right = left + TAU / facetCount;
    [CRYSTAL.halfHeight, -CRYSTAL.halfHeight].forEach((y, capIndex) => {
      linePoints.push(...ringPoint(left, y), ...apexes[capIndex]);
      fillPoints.push(...ringPoint(left, y), ...ringPoint(right, y), ...apexes[capIndex]);
    });
  }
  const lineGeometry = new THREE.BufferGeometry();
  lineGeometry.setAttribute("position", new THREE.Float32BufferAttribute(linePoints, 3));
  const fillGeometry = new THREE.BufferGeometry();
  fillGeometry.setAttribute("position", new THREE.Float32BufferAttribute(fillPoints, 3));
  const lines = new THREE.LineSegments(lineGeometry, new THREE.LineBasicMaterial({ color: new THREE.Color(palette.ink), opacity: 0.28, ...additive(THREE) }));
  const fill = new THREE.Mesh(fillGeometry, new THREE.MeshBasicMaterial({ color: new THREE.Color(palette.glowCold), opacity: 0.05, side: THREE.DoubleSide, ...additive(THREE) }));
  return [lines, fill];
}

function buildCrystal(THREE, facets, palette, spectrumRgb) {
  const group = new THREE.Group();
  const sides = facets.map((facet, index) => {
    const material = new THREE.ShaderMaterial({
      vertexShader: FACE_VERTEX, fragmentShader: FACE_FRAGMENT, vertexColors: true, side: THREE.DoubleSide, ...additive(THREE),
      uniforms: { uLight: { value: facet.light }, uFill: { value: facet.isAnchored ? 1 : 0 }, uHighlight: { value: 0 }, uTime: { value: 0 }, uPhase: { value: index * 0.9 } },
    });
    const mesh = new THREE.Mesh(buildSideGeometry(THREE, index, facets.length, spectrumRgb), material);
    mesh.userData.facetIndex = index;
    const outline = buildSideOutline(THREE, index, facets.length, facet, palette);
    group.add(mesh, outline);
    return { mesh, outline, facet };
  });
  group.add(...buildCaps(THREE, facets.length, palette));
  return { group, sides };
}

function buildBeam(THREE, palette) {
  const geometry = new THREE.PlaneGeometry(1, 1);
  geometry.translate(0.5, 0, 0);
  const uvs = geometry.getAttribute("uv");
  geometry.setAttribute("aAlong", new THREE.Float32BufferAttribute(Array.from({ length: uvs.count }, (_, at) => 1 - uvs.getX(at)), 1));
  const material = new THREE.ShaderMaterial({
    vertexShader: LIGHT_VERTEX, fragmentShader: BEAM_FRAGMENT, side: THREE.DoubleSide, ...additive(THREE),
    uniforms: { uBeamColor: { value: shaderColorComponents(THREE, palette.ink) }, uStrength: { value: 1 }, uTime: { value: 0 } },
  });
  return new THREE.Mesh(geometry, material);
}

function buildFan(THREE, spectrumRgb) {
  const positions = [];
  const along = [];
  const colors = [];
  const bands = [];
  const bandWidth = FAN_SPREAD_RADIANS / spectrumRgb.length;
  spectrumRgb.forEach((rgb, band) => {
    const fromAngle = FAN_START_RADIANS - band * bandWidth;
    const toAngle = fromAngle - bandWidth * 1.08;
    positions.push(0, 0, 0, Math.cos(fromAngle), Math.sin(fromAngle), 0, Math.cos(toAngle), Math.sin(toAngle), 0);
    along.push(0, 1, 1);
    colors.push(...rgb, ...rgb, ...rgb);
    bands.push(band, band, band);
  });
  const geometry = new THREE.BufferGeometry();
  geometry.setAttribute("position", new THREE.Float32BufferAttribute(positions, 3));
  geometry.setAttribute("aAlong", new THREE.Float32BufferAttribute(along, 1));
  geometry.setAttribute("aColor", new THREE.Float32BufferAttribute(colors, 3));
  geometry.setAttribute("aBand", new THREE.Float32BufferAttribute(bands, 1));
  const material = new THREE.ShaderMaterial({
    vertexShader: LIGHT_VERTEX, fragmentShader: FAN_FRAGMENT, side: THREE.DoubleSide, ...additive(THREE),
    uniforms: { uStrength: { value: 1 }, uTime: { value: 0 } },
  });
  return new THREE.Mesh(geometry, material);
}

function buildGlows(THREE, palette) {
  const texture = makeGlowTexture(THREE);
  const glow = (opacity) => new THREE.Sprite(new THREE.SpriteMaterial({ map: texture, color: new THREE.Color(palette.ink), opacity, ...additive(THREE) }));
  return { entry: glow(0.75), exit: glow(0.6), halo: glow(0.07) };
}

// 子の geometry・材質・texture を全て dispose する。
function disposeScene(scene) {
  const textures = new Set();
  scene.traverse((object) => {
    if (object.geometry) object.geometry.dispose();
    const materials = [].concat(object.material || []);
    materials.forEach((material) => {
      if (material.map) textures.add(material.map);
      material.dispose();
    });
  });
  textures.forEach((texture) => texture.dispose());
}

// ---- 舞台（three の scene・camera・renderer。動きの値は draw で受ける）----
function createStage(THREE, canvas, facets, palette) {
  const spectrumRgb = SPECTRUM.map((hex) => shaderColorComponents(THREE, hex));
  const renderer = new THREE.WebGLRenderer({ canvas, antialias: true, alpha: true, powerPreference: "low-power" });
  renderer.setClearColor(new THREE.Color(palette.groundDeep), 0);
  const scene = new THREE.Scene();
  const camera = new THREE.PerspectiveCamera(CAMERA_FOV_DEGREES, 1, 0.1, 100);
  const crystal = buildCrystal(THREE, facets, palette, spectrumRgb);
  const beam = buildBeam(THREE, palette);
  const fan = buildFan(THREE, spectrumRgb);
  const glows = buildGlows(THREE, palette);
  const beamPivot = new THREE.Group();
  const fanPivot = new THREE.Group();
  beamPivot.add(beam, glows.entry);
  fanPivot.add(fan, glows.exit);
  scene.add(glows.halo, beamPivot, crystal.group, fanPivot);
  const raycaster = new THREE.Raycaster();
  let placement = placementFor(1, 1);

  function layoutLight() {
    const entry = { x: -0.92, y: 0.12 };
    const exit = { x: 0.88, y: -0.08 };
    const toStart = { x: placement.beamStart.x - entry.x, y: placement.beamStart.y - entry.y };
    beamPivot.position.set(entry.x, entry.y, 0);
    beam.rotation.z = Math.atan2(toStart.y, toStart.x);
    beam.scale.set(Math.hypot(toStart.x, toStart.y), 0.2, 1);
    glows.entry.scale.setScalar(0.55);
    fanPivot.position.set(exit.x, exit.y, 0);
    fan.scale.setScalar((placement.rightEdgeX - exit.x) * 1.3);
    glows.exit.scale.setScalar(0.7);
    glows.halo.scale.setScalar(6);
  }

  function resize() {
    const rect = canvas.getBoundingClientRect();
    if (!(rect.width > 0 && rect.height > 0)) return;
    placement = placementFor(rect.width, rect.height);
    renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, placement.isWide ? PIXEL_RATIO_MAX_WIDE : PIXEL_RATIO_MAX_NARROW));
    renderer.setSize(rect.width, rect.height, false);
    camera.aspect = rect.width / rect.height;
    camera.position.set(0, 0, placement.cameraDistance);
    camera.setViewOffset(rect.width, rect.height, rect.width / 2 - placement.centerX, rect.height / 2 - placement.centerY, rect.width, rect.height);
    camera.updateProjectionMatrix();
    layoutLight();
  }

  function draw({ timeSeconds, motion, lightScale, highlightedIndex, isReducedMotion }) {
    crystal.group.rotation.set(BASE_TILT_RADIANS + motion.tiltOffset, motion.turn, 0);
    beamPivot.rotation.z = motion.swing;
    fanPivot.rotation.z = motion.swing;
    beam.material.uniforms.uStrength.value = lightScale;
    fan.material.uniforms.uStrength.value = lightScale;
    glows.entry.material.opacity = 0.75 * lightScale;
    glows.exit.material.opacity = 0.6 * lightScale;
    [beam, fan].forEach((mesh) => { mesh.material.uniforms.uTime.value = timeSeconds; });
    const blink = isReducedMotion ? 1 : 0.55 + 0.45 * Math.sin((timeSeconds * TAU) / BLINK_PERIOD_SECONDS);
    crystal.sides.forEach(({ mesh, outline, facet }, index) => {
      const isHighlighted = index === highlightedIndex;
      mesh.material.uniforms.uTime.value = timeSeconds;
      mesh.material.uniforms.uHighlight.value = isHighlighted ? 1 : 0;
      outline.material.opacity = isHighlighted ? 1 : OUTLINE_OPACITY * (facet.isCurrent ? blink : 1);
    });
    renderer.render(scene, camera);
  }

  function pickAt(clientX, clientY) {
    const rect = canvas.getBoundingClientRect();
    const pointer = new THREE.Vector2(((clientX - rect.left) / rect.width) * 2 - 1, -((clientY - rect.top) / rect.height) * 2 + 1);
    raycaster.setFromCamera(pointer, camera);
    const [hit] = raycaster.intersectObjects(crystal.sides.map((side) => side.mesh), false);
    return hit ? hit.object.userData.facetIndex : null;
  }

  function dispose() {
    disposeScene(scene);
    renderer.dispose();
  }

  return { resize, draw, pickAt, dispose };
}

// ---- 動き（回転・慣性・固定・ドラッグ。DOM に触らない）----
function createMotion(facetCount, isReducedMotion) {
  const stepRadians = TAU / Math.max(1, facetCount);
  const spinRadiansPerSecond = TAU / PRISM_SPIN_PERIOD_SECONDS;
  const state = {
    turn: -Math.max(0, facetCount - 1) * stepRadians, velocity: spinRadiansPerSecond, tiltOffset: 0,
    swing: 0, swingTarget: 0, pinnedIndex: null, lastTouchMs: -Infinity, drag: null,
  };

  function advance(nowMs, elapsedSeconds) {
    if (state.drag) return;
    if (state.pinnedIndex !== null) {
      const gap = wrapAngle(-state.pinnedIndex * stepRadians - state.turn);
      state.turn += isReducedMotion ? gap : gap * Math.min(1, PIN_EASE_PER_SECOND * elapsedSeconds);
      state.velocity = 0;
      return;
    }
    if (isReducedMotion) return;
    const isResting = nowMs - state.lastTouchMs < PRISM_RESUME_SPIN_SECONDS * 1000;
    state.velocity = isResting
      ? state.velocity * Math.exp(-INERTIA_DECAY_PER_SECOND * elapsedSeconds)
      : state.velocity + (spinRadiansPerSecond - state.velocity) * Math.min(1, SPIN_CATCH_UP_PER_SECOND * elapsedSeconds);
    state.turn += state.velocity * elapsedSeconds;
    state.swing += (state.swingTarget - state.swing) * Math.min(1, BEAM_FOLLOW_PER_SECOND * elapsedSeconds);
  }

  function beginDrag(event) {
    state.drag = { startX: event.clientX, startY: event.clientY, startTurn: state.turn, lastX: event.clientX, lastMs: event.timeStamp, travel: 0 };
  }

  function dragTo(event) {
    const drag = state.drag;
    drag.travel = Math.max(drag.travel, Math.hypot(event.clientX - drag.startX, event.clientY - drag.startY));
    if (drag.travel < CLICK_MAX_TRAVEL_PX) return;
    state.pinnedIndex = null; // 次のドラッグが始まったら、選んだ面の固定を外す
    const elapsedSeconds = Math.max(0.001, (event.timeStamp - drag.lastMs) / 1000);
    state.velocity = ((event.clientX - drag.lastX) * DRAG_RADIANS_PER_PX) / elapsedSeconds;
    drag.lastX = event.clientX;
    drag.lastMs = event.timeStamp;
    state.turn = drag.startTurn + (event.clientX - drag.startX) * DRAG_RADIANS_PER_PX;
    state.tiltOffset = clamp((event.clientY - drag.startY) * DRAG_RADIANS_PER_PX * 0.5, -DRAG_TILT_RANGE_RADIANS, DRAG_TILT_RANGE_RADIANS);
  }

  // ドラッグを終える。押しただけ（動きが小さい）なら true。
  function endDrag(nowMs) {
    const drag = state.drag;
    state.drag = null;
    state.lastTouchMs = nowMs;
    if (isReducedMotion) state.velocity = 0;
    return Boolean(drag) && drag.travel < CLICK_MAX_TRAVEL_PX;
  }

  function followPointerHeight(clientY, viewportHeight) {
    if (isReducedMotion) return;
    state.swingTarget = (clientY / viewportHeight - 0.5) * 2 * ((BEAM_ANGLE_RANGE_DEG * Math.PI) / 180);
  }

  return { state, advance, beginDrag, dragTo, endDrag, followPointerHeight, pin(index) { state.pinnedIndex = index; } };
}

// ---- 入口 ----
export function createPrism(canvas, options, THREE) {
  const { facets, palette, isReducedMotion, onSelect } = options;
  const onContextLost = options.onContextLost || (() => {});
  const stage = createStage(THREE, canvas, facets, palette);
  const motion = createMotion(facets.length, isReducedMotion);
  let lightScale = lightScaleForLiveState(options.liveState);
  let highlightedIndex = null;
  let pendingPinIndex = null;
  let frameRequest = null;
  let lastFrameMs = null;
  let isOnScreen = true;
  let isDestroyed = false;
  let isLost = false;

  const isRunning = () => !isDestroyed && !isLost && !isReducedMotion && isOnScreen && !document.hidden;
  const drawAt = (nowMs) => stage.draw({
    timeSeconds: isReducedMotion ? 0 : nowMs / 1000, motion: motion.state, lightScale, highlightedIndex, isReducedMotion,
  });

  function frame(nowMs) {
    frameRequest = null;
    if (!isRunning()) { lastFrameMs = null; return; }
    const elapsedSeconds = lastFrameMs === null ? 0 : Math.min(MAX_FRAME_SECONDS, (nowMs - lastFrameMs) / 1000);
    lastFrameMs = nowMs;
    motion.advance(nowMs, elapsedSeconds);
    drawAt(nowMs);
    frameRequest = window.requestAnimationFrame(frame);
  }

  function startFrames() {
    if (isRunning() && frameRequest === null) frameRequest = window.requestAnimationFrame(frame);
  }

  function stopFrames() {
    if (frameRequest !== null) window.cancelAnimationFrame(frameRequest);
    frameRequest = null;
    lastFrameMs = null;
  }

  // 動きを止めている時（reduced-motion・画面の外）は、操作のたびに 1 枚だけ描く。
  function requestStill() {
    if (isDestroyed || isLost || isRunning()) return;
    motion.advance(performance.now(), 0);
    drawAt(0);
  }

  function pinFacet(index) {
    motion.pin(index);
    highlightedIndex = index;
    requestStill();
  }

  function onPointerDown(event) {
    canvas.setPointerCapture(event.pointerId);
    motion.beginDrag(event);
  }

  function onPointerMove(event) {
    motion.followPointerHeight(event.clientY, window.innerHeight);
    if (motion.state.drag) { motion.dragTo(event); requestStill(); return; }
    if (event.target === canvas) canvas.classList.toggle("is-pointing", stage.pickAt(event.clientX, event.clientY) !== null);
  }

  function onPointerUp(event) {
    if (motion.endDrag(performance.now())) {
      const index = stage.pickAt(event.clientX, event.clientY);
      if (index !== null) onSelect(facets[index].cycleNumber);
    }
    if (pendingPinIndex !== null) { pinFacet(pendingPinIndex); pendingPinIndex = null; }
    requestStill();
  }

  function onContextLostEvent(event) {
    event.preventDefault();
    isLost = true;
    stopFrames();
    onContextLost();
  }

  function onVisibilityChange() {
    if (isRunning()) startFrames(); else stopFrames();
  }

  canvas.addEventListener("pointerdown", onPointerDown);
  canvas.addEventListener("pointermove", onPointerMove);
  window.addEventListener("pointermove", onPointerMove);
  canvas.addEventListener("pointerup", onPointerUp);
  canvas.addEventListener("pointercancel", onPointerUp);
  canvas.addEventListener("webglcontextlost", onContextLostEvent);
  document.addEventListener("visibilitychange", onVisibilityChange);
  const resizeObserver = typeof ResizeObserver === "function" ? new ResizeObserver(() => { stage.resize(); requestStill(); }) : null;
  if (resizeObserver) resizeObserver.observe(canvas);
  const visibilityObserver = typeof IntersectionObserver === "function"
    ? new IntersectionObserver((entries) => { isOnScreen = entries.every((entry) => entry.isIntersecting); onVisibilityChange(); })
    : null;
  if (visibilityObserver) visibilityObserver.observe(canvas);

  stage.resize();
  startFrames();
  requestStill();

  return {
    select(cycleNumber) {
      const index = facets.findIndex((facet) => facet.cycleNumber === cycleNumber);
      if (index < 0 || isDestroyed) return;
      // ドラッグの間は面を回さず、ドラッグが終わってから効かせる。
      if (motion.state.drag) { pendingPinIndex = index; return; }
      pinFacet(index);
    },
    setLiveState(liveState) {
      lightScale = lightScaleForLiveState(liveState);
      requestStill();
    },
    destroy() {
      if (isDestroyed) return;
      isDestroyed = true;
      stopFrames();
      canvas.removeEventListener("pointerdown", onPointerDown);
      canvas.removeEventListener("pointermove", onPointerMove);
      window.removeEventListener("pointermove", onPointerMove);
      canvas.removeEventListener("pointerup", onPointerUp);
      canvas.removeEventListener("pointercancel", onPointerUp);
      canvas.removeEventListener("webglcontextlost", onContextLostEvent);
      document.removeEventListener("visibilitychange", onVisibilityChange);
      if (resizeObserver) resizeObserver.disconnect();
      if (visibilityObserver) visibilityObserver.disconnect();
      stage.dispose();
    },
  };
}
