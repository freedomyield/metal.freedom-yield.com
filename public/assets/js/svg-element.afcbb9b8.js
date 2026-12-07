// ホームの絵の 7 部品が共有する SVG の道具。SVG の要素を作る場所はここだけ。
// 取得しない・色の値を持たない。model を読む部品の側が、ここの 4 関数と 2 定数を使って描く。

export const SVG_NS = "http://www.w3.org/2000/svg";
export const MISSING_TEXT = "—";

const LABELLED_ATTRIBUTES = ["viewBox", "role", "aria-labelledby", "aria-describedby"];

export function createSvgElement(svg, tagName, attributes = {}, text) {
  const element = svg.ownerDocument.createElementNS(SVG_NS, tagName);
  for (const [name, value] of Object.entries(attributes)) element.setAttribute(name, String(value));
  if (text !== undefined && text !== null) element.textContent = text;
  return element;
}

// 外から来た数は、有限の整数で 1 以上・上限以下の時だけ使う（それ以外は描かない）。
export function isCountInRange(value, max) {
  return Number.isInteger(value) && value >= 1 && value <= max;
}

// 子を全て消し、描かなかった時に読み上げに出ない形にする（何も描かない時の安全な側）。
export function clearSvg(svg) {
  svg.replaceChildren();
  for (const name of LABELLED_ATTRIBUTES) svg.removeAttribute(name);
  svg.setAttribute("aria-hidden", "true");
}

// 図の役（role="img"・viewBox・題・説明）を svg に付け、題と説明の要素を返す（呼ぶ側が子の先頭に置く）。
// describeSeparately が真なら、題は aria-labelledby・説明は aria-describedby が指す。偽なら aria-labelledby が両方を指す。
export function labelSvgImage(svg, { idBase, viewBox, label, description, describeSeparately = false }) {
  const title = createSvgElement(svg, "title", { id: `${idBase}-title` }, String(label ?? ""));
  const desc = createSvgElement(svg, "desc", { id: `${idBase}-desc` }, String(description ?? ""));
  svg.removeAttribute("aria-hidden");
  svg.setAttribute("viewBox", viewBox);
  svg.setAttribute("role", "img");
  svg.setAttribute("aria-labelledby", describeSeparately ? `${idBase}-title` : `${idBase}-title ${idBase}-desc`);
  if (describeSeparately) svg.setAttribute("aria-describedby", `${idBase}-desc`);
  return [title, desc];
}
