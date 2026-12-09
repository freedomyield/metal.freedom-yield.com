// 絵の吹き出し（Controller）。svg の中の [data-tip-value] の要素に、マウスが乗った時・キーボードで選んだ時、
// 1 つの吹き出しに値（太字）と名前（その下）を出す。字は textContent だけで入れる（外から来た字を HTML にしない）。
// 位置は element.style.setProperty で --tip-x・--tip-y に書く（CSP）。吹き出しを置く親は svg の親の要素。
export const TIP_TARGET_SELECTOR = "[data-tip-value]";
const TIP_CLASS = "chart-tip";

function makeLine(doc, className, text) {
  const line = doc.createElement("span");
  line.className = className;
  line.textContent = text;
  return line;
}

function fillTip(tip, target) {
  const doc = tip.ownerDocument;
  const lines = [makeLine(doc, "chart-tip__value", target.dataset.tipValue ?? "")];
  for (const text of [target.dataset.tipLabel, target.dataset.tipDetail, target.dataset.tipNote]) {
    if (text) lines.push(makeLine(doc, "chart-tip__label", text));
  }
  tip.replaceChildren(...lines);
}

// 要素の上の真ん中（親の要素の左上からの px）
export function tipAnchor(targetRect, hostRect) {
  return { x: targetRect.left + targetRect.width / 2 - hostRect.left, y: targetRect.top - hostRect.top };
}

export function bindChartTip(svg) {
  const host = svg?.parentElement;
  if (!host || svg.dataset.tipBound || !svg.querySelector(TIP_TARGET_SELECTOR)) return; // 吹き出しの要素が無い絵には付けない
  svg.dataset.tipBound = "true";
  const tip = svg.ownerDocument.createElement("div");
  tip.className = TIP_CLASS;
  tip.setAttribute("aria-hidden", "true"); // 読み上げは要素の aria-label が持つ
  tip.hidden = true;
  host.append(tip);
  const show = (event) => {
    const target = event.target.closest?.(TIP_TARGET_SELECTOR);
    if (!target || !svg.contains(target)) return;
    fillTip(tip, target);
    const { x, y } = tipAnchor(target.querySelector(".chart-hit, rect")?.getBoundingClientRect() ?? target.getBoundingClientRect(), host.getBoundingClientRect());
    tip.style.setProperty("--tip-x", `${x.toFixed(1)}px`);
    tip.style.setProperty("--tip-y", `${y.toFixed(1)}px`);
    tip.hidden = false;
  };
  const hide = (event) => {
    if (event.relatedTarget && event.relatedTarget.closest?.(TIP_TARGET_SELECTOR) && svg.contains(event.relatedTarget)) return;
    tip.hidden = true;
  };
  svg.addEventListener("pointerover", show);
  svg.addEventListener("focusin", show);
  svg.addEventListener("pointerout", hide);
  svg.addEventListener("focusout", hide);
}
