// ホームの絵 5「N 台のうちの 1 台」（設計書 6.4 の 5）。validator の数だけ点を黄金角（ひまわり）に並べ、1 つだけ黒くして輪を 1 つ付ける。
// 点の位置は個数だけで決まる（毎回同じ）。輪が 1 回縮んで止まる動きは CSS（home-art-record.css）。model だけを読む。
import { labelSvgImage, clearSvg, createSvgElement, isCountInRange } from "./svg-element.afcbb9b8.js";

const ID_PREFIX = "art-validator-field";
const VIEW_SIZE = 520;
const VIEW_CENTER = VIEW_SIZE / 2;
const MAX_RADIUS = 238; // 一番外の点の中心までの半径。点の数が変わっても、この円の中に収める
const DOT_RADIUS = 5;
const HALO_RADIUS = 16;
const OWN_RADIUS = 7;
const OWN_POSITION_FRACTION = 0.42; // 黒くする点の位置（並びの先頭から数えた割合。中心にも端にも寄らない）
const GOLDEN_ANGLE = Math.PI * (3 - Math.sqrt(5));
const VALIDATOR_COUNT_MAX = 2000;

function dotPosition(index, count) {
  const radius = MAX_RADIUS * Math.sqrt((index + 0.5) / count);
  const angle = index * GOLDEN_ANGLE;
  return { x: VIEW_CENTER + radius * Math.cos(angle), y: VIEW_CENTER + radius * Math.sin(angle) };
}

const fixed = (value) => value.toFixed(1);

function buildDots(svg, count) {
  const ownIndex = Math.floor(count * OWN_POSITION_FRACTION);
  const dots = [];
  let own = null;
  for (let index = 0; index < count; index += 1) {
    const { x, y } = dotPosition(index, count);
    const isOwn = index === ownIndex;
    const element = createSvgElement(svg, "circle", {
      class: isOwn ? "art-validator-field__dot art-validator-field__dot--ours" : "art-validator-field__dot",
      cx: fixed(x),
      cy: fixed(y),
      r: isOwn ? OWN_RADIUS : DOT_RADIUS,
    });
    if (isOwn) own = { element, x, y };
    else dots.push(element);
  }
  return { dots, own };
}

export function renderValidatorField(svg, model) {
  if (!model || !isCountInRange(model.validatorCount, VALIDATOR_COUNT_MAX)) return clearSvg(svg);
  const { dots, own } = buildDots(svg, model.validatorCount);
  const halo = createSvgElement(svg, "circle", { class: "art-pop art-validator-field__halo", cx: fixed(own.x), cy: fixed(own.y), r: HALO_RADIUS });
  svg.replaceChildren(...labelSvgImage(svg, { idBase: ID_PREFIX, viewBox: `0 0 ${VIEW_SIZE} ${VIEW_SIZE}`, label: model.label, description: model.description }), ...dots, halo, own.element);
}
