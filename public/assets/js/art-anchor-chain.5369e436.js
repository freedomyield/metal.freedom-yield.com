// 刻印の鎖（ホームの絵 7）。箱 1 つ = 刻印 1 つ（古い順）。前の刻印がある箱は、前の箱へ線を引く。
// 並びは svg の data-layout="row"（横）か "column"（縦）で決まる（ページの入口が幅で決めて付ける。"column" 以外は横）。
// model だけを読んで描く（取得しない・色の値を書かない）。刻印のアカウント名は model に無く、描かない。
import { createSvgElement, clearSvg, labelSvgImage, MISSING_TEXT } from "./svg-element.afcbb9b8.js";

const PART_NAME = "art-anchor-chain";
const COLUMN_LAYOUT_NAME = "column";
const ROW_LAYOUT = { isColumn: false, boxWidth: 150, boxHeight: 110, linkLength: 40 };
const COLUMN_LAYOUT = { isColumn: true, boxWidth: 300, boxHeight: 110, linkLength: 36 };
const BOX_RADIUS = 20;
const TEXT_BASELINE_Y = { cycle: 30, tx: 66, date: 94 };

const textOrMissing = (value) => (typeof value === "string" && value !== "" ? value : MISSING_TEXT);
const hasPreviousAnchor = (anchor) => typeof anchor?.prevTxHead === "string" && anchor.prevTxHead !== "";

function pickLayout(svg) {
  return svg.getAttribute("data-layout") === COLUMN_LAYOUT_NAME ? COLUMN_LAYOUT : ROW_LAYOUT;
}

// 窓の外にまだ前の刻印がある先頭の箱のために、線 1 本ぶんの余白を前に取る。
function startMargin(layout, anchors) {
  return hasPreviousAnchor(anchors[0]) ? layout.linkLength : 0;
}

function boxOrigin(layout, index, margin) {
  const offset = margin + index * ((layout.isColumn ? layout.boxHeight : layout.boxWidth) + layout.linkLength);
  return layout.isColumn ? { x: 0, y: offset } : { x: offset, y: 0 };
}

function buildViewBox(layout, anchors) {
  const span = startMargin(layout, anchors) + anchors.length * (layout.isColumn ? layout.boxHeight : layout.boxWidth) + (anchors.length - 1) * layout.linkLength;
  return layout.isColumn ? `0 0 ${layout.boxWidth} ${span}` : `0 0 ${span} ${layout.boxHeight}`;
}

// 箱の前の縁から、前の箱の方へ線 1 本ぶん伸ばす。
function linkPath(layout, origin) {
  if (layout.isColumn) {
    const centerX = origin.x + layout.boxWidth / 2;
    return `M${centerX} ${origin.y} L${centerX} ${origin.y - layout.linkLength}`;
  }
  const centerY = origin.y + layout.boxHeight / 2;
  return `M${origin.x} ${centerY} L${origin.x - layout.linkLength} ${centerY}`;
}

function buildBox(svg, layout, anchor, origin) {
  const centerX = origin.x + layout.boxWidth / 2;
  const textAt = (kind, text) => createSvgElement(svg, "text", { class: `${PART_NAME}__${kind}`, x: centerX, y: origin.y + TEXT_BASELINE_Y[kind], "text-anchor": "middle" }, text);
  const cycleText = Number.isFinite(anchor?.cycleNumber) ? `cycle ${anchor.cycleNumber}` : `cycle ${MISSING_TEXT}`;
  const group = createSvgElement(svg, "g", { class: `${PART_NAME}__item` });
  group.append(
    createSvgElement(svg, "rect", { class: `${PART_NAME}__box`, x: origin.x, y: origin.y, width: layout.boxWidth, height: layout.boxHeight, rx: BOX_RADIUS }),
    textAt("cycle", cycleText),
    textAt("tx", textOrMissing(anchor?.txHead)),
    textAt("date", textOrMissing(anchor?.dateText)),
  );
  return group;
}

function buildBoxesAndLinks(svg, layout, anchors) {
  const margin = startMargin(layout, anchors);
  const boxes = createSvgElement(svg, "g", { class: `${PART_NAME}__boxes` });
  const links = createSvgElement(svg, "g", { class: `${PART_NAME}__links` });
  anchors.forEach((anchor, index) => {
    const origin = boxOrigin(layout, index, margin);
    boxes.append(buildBox(svg, layout, anchor, origin));
    if (hasPreviousAnchor(anchor)) links.append(createSvgElement(svg, "path", { class: `art-line ${PART_NAME}__link`, d: linkPath(layout, origin), pathLength: 1 }));
  });
  return [links, boxes];
}

export function renderAnchorChain(svg, model) {
  const { anchors, label, description } = model ?? {};
  if (!Array.isArray(anchors) || anchors.length === 0) {
    clearSvg(svg);
    return;
  }
  const layout = pickLayout(svg);
  const root = createSvgElement(svg, "g", { class: PART_NAME });
  root.append(...buildBoxesAndLinks(svg, layout, anchors));
  const idBase = svg.getAttribute("id") || PART_NAME;
  svg.replaceChildren(...labelSvgImage(svg, { idBase, viewBox: buildViewBox(layout, anchors), label, description, describeSeparately: true }), root);
}
