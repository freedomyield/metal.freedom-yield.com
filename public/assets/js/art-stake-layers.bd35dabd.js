// 預けられた量の層（ホームの絵 10）。黒＝自分の stake・灰＝預けられた量・点線の枠＝受け入れられる上限。
// 幅は上限に対する割合。model だけを読んで描く（取得しない・色の値を書かない・字は model の label と description だけ）。
import { createSvgElement, clearSvg, labelSvgImage } from "./svg-element.afcbb9b8.js";

const PART_NAME = "art-stake-layers";
const BAR = { x: 20, y: 15, width: 720, height: 56, radius: 14 };
const VIEWBOX = `0 0 ${BAR.width + 2 * BAR.x} ${BAR.height + 2 * BAR.y}`;
const LAYER_GAP = 2; // 自分の層と預けられた層の間のすき間

const isAmount = (value) => typeof value === "number" && Number.isFinite(value) && value >= 0;

function isDrawable({ selfStake, delegatedStake, maxStake }) {
  return isAmount(selfStake) && isAmount(delegatedStake) && isAmount(maxStake) && maxStake > 0;
}

// 上限の枠で止める: 自分の層を先に取り、預けられた層は残りまで。
function buildLayerWidths({ selfStake, delegatedStake, maxStake }) {
  const selfAmount = Math.min(selfStake, maxStake);
  const delegatedAmount = Math.min(delegatedStake, maxStake - selfAmount);
  return { selfWidth: (selfAmount / maxStake) * BAR.width, delegatedWidth: (delegatedAmount / maxStake) * BAR.width };
}

const formatWidth = (value) => Number(value.toFixed(1));

function layerRect(svg, className, x, width) {
  return createSvgElement(svg, "rect", { class: `${PART_NAME}__${className}`, x: formatWidth(x), y: BAR.y, width: formatWidth(width), height: BAR.height, rx: BAR.radius });
}

function buildLayers(svg, widths) {
  const group = createSvgElement(svg, "g", { class: `art-grow ${PART_NAME}__fill` });
  if (widths.selfWidth > 0) group.append(layerRect(svg, "self", BAR.x, widths.selfWidth));
  const delegatedX = BAR.x + widths.selfWidth + LAYER_GAP;
  const delegatedWidth = widths.delegatedWidth - LAYER_GAP;
  if (delegatedWidth > 0) group.append(layerRect(svg, "delegated", delegatedX, delegatedWidth));
  return group;
}

export function renderStakeLayers(svg, model) {
  const { selfStake, delegatedStake, maxStake, label, description } = model ?? {};
  if (!isDrawable({ selfStake, delegatedStake, maxStake })) {
    clearSvg(svg);
    return;
  }
  const root = createSvgElement(svg, "g", { class: PART_NAME });
  root.append(
    createSvgElement(svg, "rect", { class: `${PART_NAME}__cap`, x: BAR.x, y: BAR.y, width: BAR.width, height: BAR.height, rx: BAR.radius }),
    buildLayers(svg, buildLayerWidths({ selfStake, delegatedStake, maxStake })),
  );
  const idBase = svg.getAttribute("id") || PART_NAME;
  svg.replaceChildren(...labelSvgImage(svg, { idBase, viewBox: VIEWBOX, label, description, describeSeparately: true }), root);
}
