// 毎日の記録を、光る字の粒の野として描く部品（設計書 6.5・6.9）。Canvas 2D の 1 枚。
// 描くだけ: 配置は glyph-field-layout.js が決め、色は呼ぶ側の palette だけから取る（色の文字をここに書かない）。
// 1 日 1 列。列の高さは peer 数、明るい粒の字は P-Chain の高さの下 4 桁、重い日は 0 の短い柱と ▲、データ無しは / の柱。
import { t } from "./i18n.js";
import { DAY_STATES } from "./record-strip-model.js";
import {
  GLYPH_REDRAW_MAX_PER_SECOND,
  NARROW_VIEWPORT_MAX_PX,
  PIXEL_RATIO_MAX_NARROW,
  PIXEL_RATIO_MAX_WIDE,
  STRIP_ENTRANCE_COLUMN_DELAY_MS,
  STRIP_ENTRANCE_MS,
} from "./constants.js";

const PALETTE_KEYS = Object.freeze(["colorTextPrimary", "colorTextSecondary", "colorLine", "glow", "glowHot", "glowCold", "ember", "nodata", "unconfirmed"]);
const GLYPH_FONT_FAMILY = "ui-monospace, SFMono-Regular, Menlo, monospace";
const DIM_RAMP = Object.freeze(["·", ":", "-", "=", "+", "*"]);
const SERIOUS_GLYPH = "0";
const SERIOUS_TIP_GLYPH = "▲";
const NODATA_GLYPH = "/";
const UNKNOWN_GLYPH = "?";
const FUTURE_GLYPH = "·";
const MARK_GLYPH = "◆ ";
const SERIOUS_STUB_ROWS = 5;
const NODATA_HEIGHT_RATIO = 0.38;
const FUTURE_ROW_STEP = 3;
const FUTURE_ALPHA = 0.28;
const GLOW_LEVELS = 24;
const HOT_START = 0.62;
const FONT_PX_MIN = 9;
const FONT_PX_MAX = 15;
const FONT_PER_COLUMN = 1.7;
const ROW_PER_FONT = 1.02;
const MIN_PLOT_ROWS = 4;
const BLOOM_SHRINK = 5;
const BLOOM_BLUR_PX = 3;
const LIGHT_EASE = 0.12;
const SHIMMER_AMOUNT = 0.16;
const TODAY_LIGHT_BACK_COLUMNS = 9;
const LABEL_FONT_PX = 11;
const SELECTED_BOOST = 0.5;

const clamp = (value, low, high) => Math.min(high, Math.max(low, value));
const easeOutCubic = (progress) => 1 - (1 - clamp(progress, 0, 1)) ** 3;
const mixNumber = (from, to, ratio) => from + (to - from) * ratio;
const mixColor = (a, b, ratio) => ({ r: mixNumber(a.r, b.r, ratio), g: mixNumber(a.g, b.g, ratio), b: mixNumber(a.b, b.b, ratio) });
const toHexByte = (value) => Math.round(clamp(value, 0, 255)).toString(16).padStart(2, "0");
const cssOf = (color, alpha = 1) =>
  "#" + toHexByte(color.r) + toHexByte(color.g) + toHexByte(color.b) + (alpha < 1 ? toHexByte(alpha * 255) : "");
// 列と行ごとに決まる、0〜2π の位相（粒のゆらぎをずらす）。
const phaseOf = (column, row) => {
  const hash = Math.sin(column * 12.9898 + row * 78.233) * 43758.5453;
  return (hash - Math.floor(hash)) * Math.PI * 2;
};

const HEX_COLOR = /^#([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/i;
const RGB_COLOR = /^rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)/i;

// palette の値（16 進の 6 桁か、関数の形の色）を {r,g,b} にする。読めない値は呼ぶ側の誤りなので投げる。
function parseColor(text) {
  const hex = typeof text === "string" ? HEX_COLOR.exec(text.trim()) : null;
  if (hex) return { r: parseInt(hex[1], 16), g: parseInt(hex[2], 16), b: parseInt(hex[3], 16) };
  const rgb = typeof text === "string" ? RGB_COLOR.exec(text.trim()) : null;
  if (rgb) return { r: Number(rgb[1]), g: Number(rgb[2]), b: Number(rgb[3]) };
  throw new TypeError("palette color must be a six-digit hex or a functional color");
}

function parsePalette(palette) {
  return Object.fromEntries(PALETTE_KEYS.map((key) => [key, parseColor(palette?.[key])]));
}

// 光の強さ 0〜1 を、冷たい色 → 光 → 芯の色の 24 段の塗りにする。
function buildGlowStyles(colors) {
  return Array.from({ length: GLOW_LEVELS }, (_, level) => {
    const intensity = level / (GLOW_LEVELS - 1);
    const color = intensity < HOT_START
      ? mixColor(colors.glowCold, colors.glow, intensity / HOT_START)
      : mixColor(colors.glow, colors.glowHot, (intensity - HOT_START) / (1 - HOT_START));
    return cssOf(color, 0.07 + 0.93 * intensity ** 1.15);
  });
}

function pixelRatioFor(widthPx) {
  const cap = widthPx <= NARROW_VIEWPORT_MAX_PX ? PIXEL_RATIO_MAX_NARROW : PIXEL_RATIO_MAX_WIDE;
  return Math.min(globalThis.devicePixelRatio || 1, cap);
}

// layout が変わるたびに作り直す、描くための寸法。
function measureGeometry(layout) {
  const fontPx = clamp(layout.columnPx * FONT_PER_COLUMN, FONT_PX_MIN, FONT_PX_MAX);
  const rowPx = fontPx * ROW_PER_FONT;
  return { fontPx, rowPx, plotRows: Math.max(MIN_PLOT_ROWS, Math.floor(layout.plotHeightPx / rowPx)) };
}

function heightRowsOf(column, geometry) {
  if (column.state === DAY_STATES.GOOD) return Math.max(2, Math.round(column.peerHeightPx / geometry.rowPx));
  if (column.state === DAY_STATES.SERIOUS) return SERIOUS_STUB_ROWS;
  return Math.round(geometry.plotRows * NODATA_HEIGHT_RATIO);
}

export function createGlyphField(canvas, { layout, palette, lang, isReducedMotion, onSelect }) {
  const colors = parsePalette(palette);
  const glowStyles = buildGlowStyles(colors);
  const screen = canvas.getContext("2d");
  const doc = canvas.ownerDocument;
  const layer = doc.createElement("canvas");
  const context = layer.getContext("2d");
  const bloom = doc.createElement("canvas");
  const bloomContext = bloom.getContext("2d");
  const frameMs = 1000 / GLYPH_REDRAW_MAX_PER_SECOND;
  const state = {
    layout, geometry: measureGeometry(layout), selected: -1, destroyed: false, isVisible: true, frameId: 0,
    lastFrameMs: 0, startMs: performance.now(),
    light: { x: 0, y: 0, strength: 0 }, target: { x: 0, y: 0, strength: 0 },
  };

  function resizeSurface() {
    const { widthPx, heightPx } = state.layout;
    const ratio = pixelRatioFor(widthPx);
    canvas.width = Math.round(widthPx * ratio);
    canvas.height = Math.round(heightPx * ratio);
    layer.width = canvas.width;
    layer.height = canvas.height;
    bloom.width = Math.max(1, Math.round(widthPx / BLOOM_SHRINK));
    bloom.height = Math.max(1, Math.round(heightPx / BLOOM_SHRINK));
    context.setTransform(ratio, 0, 0, ratio, 0, 0);
    screen.setTransform(1, 0, 0, 1, 0, 0);
  }

  const columnX = (index) => state.layout.columns[clamp(index, 0, state.layout.columns.length - 1)]?.x ?? 0;
  const plotTopY = () => state.layout.baseY - state.geometry.plotRows * state.geometry.rowPx;
  const lastIndex = () => state.layout.columns.length - 1;

  // 今日の近くの光（動かない中心）とカーソルの光の、その点での強さ。
  function lightAt(x, y) {
    const { widthPx } = state.layout;
    const nowSigma = widthPx * 0.15;
    const nowX = columnX(lastIndex() - TODAY_LIGHT_BACK_COLUMNS);
    const nowY = state.layout.baseY - state.geometry.plotRows * state.geometry.rowPx * 0.66;
    const nowDistance = ((x - nowX) ** 2 + ((y - nowY) * 1.4) ** 2) / (2 * nowSigma * nowSigma);
    const cursorSigma = widthPx * 0.085;
    const cursorDistance = ((x - state.light.x) ** 2 + (y - state.light.y) ** 2) / (2 * cursorSigma * cursorSigma);
    return 0.78 * Math.exp(-nowDistance) + 0.9 * state.light.strength * Math.exp(-cursorDistance);
  }

  function paintHalo(timeMs) {
    const { widthPx, heightPx, baseY } = state.layout;
    const breathe = isReducedMotion ? 1 : 0.85 + 0.15 * Math.sin(timeMs * 0.0009);
    const nowX = columnX(lastIndex() - TODAY_LIGHT_BACK_COLUMNS);
    const nowY = baseY - state.geometry.plotRows * state.geometry.rowPx * 0.62;
    context.globalCompositeOperation = "lighter";
    const nowHalo = context.createRadialGradient(nowX, nowY, 0, nowX, nowY, widthPx * 0.3);
    nowHalo.addColorStop(0, cssOf(colors.glow, 0.16 * breathe));
    nowHalo.addColorStop(0.5, cssOf(colors.glowCold, 0.08 * breathe));
    nowHalo.addColorStop(1, cssOf(colors.glowCold, 0));
    context.fillStyle = nowHalo;
    context.fillRect(0, 0, widthPx, heightPx);
    if (state.light.strength > 0.01) {
      const { x, y, strength } = state.light;
      const cursorHalo = context.createRadialGradient(x, y, 0, x, y, widthPx * 0.14);
      cursorHalo.addColorStop(0, cssOf(colors.glowHot, 0.14 * strength));
      cursorHalo.addColorStop(1, cssOf(colors.glow, 0));
      context.fillStyle = cursorHalo;
      context.fillRect(0, 0, widthPx, heightPx);
    }
    context.globalCompositeOperation = "source-over";
  }

  // 良い日の粒 1 つ。強い光の所は P-Chain の高さの字、弱い所は · : - = + *。
  function glyphAndStyle(column, row, rowCount, timeMs) {
    const { geometry } = state;
    const y = state.layout.baseY - row * geometry.rowPx;
    const crest = row / Math.max(1, rowCount - 1);
    const shimmer = isReducedMotion ? 0 : SHIMMER_AMOUNT * Math.sin(timeMs * 0.0021 + phaseOf(column.index, row));
    const selectedBoost = column.index === state.selected ? SELECTED_BOOST : 0;
    const intensity = clamp(0.02 + 0.16 * crest * crest + lightAt(column.x, y) + shimmer + selectedBoost, 0, 1);
    const hasDigits = column.glyphs.length > 0 && intensity > 0.6;
    const glyph = hasDigits
      ? column.glyphs[Math.floor(phaseOf(column.index + 3, row) * 7) % column.glyphs.length]
      : DIM_RAMP[Math.min(DIM_RAMP.length - 1, Math.floor(intensity * 1.66 * DIM_RAMP.length))];
    return { glyph, y, fill: glowStyles[Math.round(intensity * (GLOW_LEVELS - 1))] };
  }

  function paintSimpleColumn(column, rowCount, shownRows) {
    const isSelected = column.index === state.selected;
    const isSerious = column.state === DAY_STATES.SERIOUS;
    const isNodata = column.state === DAY_STATES.NODATA;
    const color = isSerious ? colors.ember : isNodata ? colors.nodata : colors.unconfirmed;
    context.fillStyle = cssOf(color);
    context.globalAlpha = isSerious ? (isSelected ? 1 : 0.9) : (isSelected ? 0.95 : 0.5);
    for (let row = 0; row < shownRows; row += 1) {
      const y = state.layout.baseY - row * state.geometry.rowPx;
      const isTip = isSerious && row === rowCount - 1;
      context.fillText(isTip ? SERIOUS_TIP_GLYPH : isSerious ? SERIOUS_GLYPH : isNodata ? NODATA_GLYPH : UNKNOWN_GLYPH, column.x, y);
    }
    context.globalAlpha = 1;
  }

  function paintColumn(column, timeMs, riseProgress) {
    const rowCount = heightRowsOf(column, state.geometry);
    const shownRows = Math.ceil(rowCount * riseProgress);
    if (column.state !== DAY_STATES.GOOD) {
      paintSimpleColumn(column, rowCount, shownRows);
      return;
    }
    for (let row = 0; row < shownRows; row += 1) {
      const { glyph, y, fill } = glyphAndStyle(column, row, rowCount, timeMs);
      context.fillStyle = fill;
      context.fillText(glyph, column.x, y);
    }
  }

  function paintFutureColumns() {
    context.fillStyle = cssOf(colors.unconfirmed);
    context.globalAlpha = FUTURE_ALPHA;
    for (const future of state.layout.futureColumns) {
      for (let row = 0; row < state.geometry.plotRows * 0.9; row += FUTURE_ROW_STEP) {
        context.fillText(FUTURE_GLYPH, future.x, state.layout.baseY - row * state.geometry.rowPx);
      }
    }
    context.globalAlpha = 1;
  }

  function paintFrame() {
    const { columns, columnPx, baseY, widthPx } = state.layout;
    const axisY = baseY + state.geometry.rowPx * 0.5;
    const totalColumns = columns.length + state.layout.futureColumns.length;
    context.strokeStyle = cssOf(colors.colorLine, 0.4);
    context.lineWidth = 1;
    context.beginPath();
    context.moveTo(0, axisY);
    context.lineTo(Math.min(widthPx, totalColumns * columnPx), axisY);
    context.stroke();
    context.font = `300 ${LABEL_FONT_PX}px ${GLYPH_FONT_FAMILY}`;
    context.textAlign = "left";
    context.fillStyle = cssOf(colors.colorTextSecondary);
    for (const mark of state.layout.cycleMarks) {
      context.setLineDash([2, 4]);
      context.beginPath();
      context.moveTo(mark.x, baseY - state.geometry.plotRows * state.geometry.rowPx * 0.18);
      context.lineTo(mark.x, axisY + 14);
      context.stroke();
      context.setLineDash([]);
      context.fillText(`${mark.hasAnchor ? MARK_GLYPH : ""}c${mark.cycleNumber}`, mark.x + 5, axisY + 16);
    }
  }

  function paintSelection() {
    if (state.selected < 0 || state.selected > lastIndex()) return;
    const x = columnX(state.selected);
    context.strokeStyle = cssOf(colors.glowHot, 0.35);
    context.beginPath();
    context.moveTo(x, plotTopY() - 6);
    context.lineTo(x, state.layout.baseY + state.geometry.rowPx * 0.5);
    context.stroke();
    context.textAlign = "right";
    context.fillStyle = cssOf(colors.colorTextSecondary);
    context.font = `300 ${LABEL_FONT_PX}px ${GLYPH_FONT_FAMILY}`;
    context.fillText(t("strip.today", lang), columnX(lastIndex()) + state.layout.columnPx * 0.5, plotTopY() - 12);
  }

  // 粒の層を小さくぼかして足し、光のにじみにする。
  function compose() {
    bloomContext.clearRect(0, 0, bloom.width, bloom.height);
    bloomContext.filter = `blur(${BLOOM_BLUR_PX}px)`;
    bloomContext.drawImage(layer, 0, 0, bloom.width, bloom.height);
    bloomContext.filter = "none";
    screen.clearRect(0, 0, canvas.width, canvas.height);
    screen.globalCompositeOperation = "lighter";
    screen.imageSmoothingEnabled = true;
    screen.drawImage(bloom, 0, 0, canvas.width, canvas.height);
    screen.drawImage(bloom, 0, 0, canvas.width, canvas.height);
    screen.drawImage(layer, 0, 0);
    screen.globalCompositeOperation = "source-over";
  }

  function render(timeMs) {
    context.clearRect(0, 0, state.layout.widthPx, state.layout.heightPx);
    paintHalo(timeMs);
    paintFrame();
    context.font = `300 ${state.geometry.fontPx.toFixed(1)}px ${GLYPH_FONT_FAMILY}`;
    context.textAlign = "center";
    context.textBaseline = "alphabetic";
    const elapsedMs = isReducedMotion ? Infinity : timeMs - state.startMs;
    for (const column of state.layout.columns) {
      const rise = isReducedMotion ? 1 : easeOutCubic((elapsedMs - column.index * STRIP_ENTRANCE_COLUMN_DELAY_MS) / STRIP_ENTRANCE_MS);
      paintColumn(column, timeMs, rise);
    }
    paintFutureColumns();
    paintSelection();
    compose();
  }

  function tick(timeMs) {
    state.frameId = 0;
    if (state.destroyed || !state.isVisible) return;
    if (timeMs - state.lastFrameMs >= frameMs) {
      state.lastFrameMs = timeMs;
      for (const axis of ["x", "y", "strength"]) state.light[axis] += (state.target[axis] - state.light[axis]) * LIGHT_EASE;
      render(timeMs);
    }
    state.frameId = requestAnimationFrame(tick);
  }

  // 動きを止める設定の時は、描き直しが要る時だけその場で 1 枚描く。
  function requestDraw() {
    if (state.destroyed || !state.isVisible) return;
    if (isReducedMotion) {
      state.light = { ...state.target };
      render(performance.now());
      return;
    }
    if (!state.frameId) state.frameId = requestAnimationFrame(tick);
  }

  function selectDay(index) {
    const columns = state.layout.columns;
    if (columns.length === 0) return;
    const clamped = clamp(Math.trunc(index), 0, columns.length - 1);
    if (clamped === state.selected) return;
    state.selected = clamped;
    onSelect(columns[clamped]);
    requestDraw();
  }

  function setLayout(nextLayout) {
    state.layout = nextLayout;
    state.geometry = measureGeometry(nextLayout);
    resizeSurface();
    if (state.selected > lastIndex()) state.selected = lastIndex();
    requestDraw();
  }

  function handlePointerMove(event) {
    const rect = canvas.getBoundingClientRect();
    const x = event.clientX - rect.left;
    state.target = { x, y: event.clientY - rect.top, strength: 1 };
    const column = Math.floor(x / state.layout.columnPx);
    if (column >= 0 && column <= lastIndex()) selectDay(column);
    requestDraw();
  }

  function handlePointerLeave() {
    state.target = { ...state.target, strength: 0 };
    requestDraw();
  }

  function handleVisibilityChange() {
    state.isVisible = !doc.hidden && state.isIntersecting !== false;
    if (state.isVisible) requestDraw();
  }

  const observer = typeof IntersectionObserver === "function"
    ? new IntersectionObserver((entries) => {
      state.isIntersecting = entries[entries.length - 1].isIntersecting;
      handleVisibilityChange();
    })
    : null;

  function destroy() {
    state.destroyed = true;
    if (state.frameId) cancelAnimationFrame(state.frameId);
    state.frameId = 0;
    canvas.removeEventListener("pointermove", handlePointerMove);
    canvas.removeEventListener("pointerdown", handlePointerMove);
    canvas.removeEventListener("pointerleave", handlePointerLeave);
    doc.removeEventListener("visibilitychange", handleVisibilityChange);
    observer?.disconnect();
  }

  canvas.addEventListener("pointermove", handlePointerMove);
  canvas.addEventListener("pointerdown", handlePointerMove);
  canvas.addEventListener("pointerleave", handlePointerLeave);
  doc.addEventListener("visibilitychange", handleVisibilityChange);
  observer?.observe(canvas);
  resizeSurface();
  state.light = { x: columnX(lastIndex() - TODAY_LIGHT_BACK_COLUMNS), y: plotTopY(), strength: 0 };
  state.target = { ...state.light };
  selectDay(lastIndex());
  requestDraw();
  return { setLayout, selectDay, destroy };
}
