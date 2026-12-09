// 見えた時に 1 回だけ描く印の付け外し（Controller。設計書 6.4a・6.9・7.3）。
// JS が [data-draw] に待ちの印を付け、見えたら外して描き終えの印を付ける。描く動きそのものは CSS（.is-waiting の規則）。
// 動きを減らす設定・IntersectionObserver が無い・matchMedia が無い時は何もしない（印が無い＝描き終えた形＝安全な側）。

import { DRAW_VISIBLE_RATIO, REDUCED_MOTION_QUERY } from "./constants.eedc066d.js";

export const DRAW_SELECTOR = "[data-draw]";
export const WAITING_CLASS = "is-waiting";
export const DRAWN_CLASS = "is-drawn";

function markDrawn(element) {
  element.classList.remove(WAITING_CLASS);
  element.classList.add(DRAWN_CLASS);
}

export function startDrawOnView(doc, {
  matchMedia = globalThis.matchMedia?.bind(globalThis),
  IntersectionObserverImpl = globalThis.IntersectionObserver,
} = {}) {
  if (typeof matchMedia !== "function" || typeof IntersectionObserverImpl !== "function") return;
  const reducedMotion = matchMedia(REDUCED_MOTION_QUERY);
  if (reducedMotion.matches) return;
  const waiting = new Set(doc.querySelectorAll(DRAW_SELECTOR));
  const observer = new IntersectionObserverImpl((entries) => {
    for (const entry of entries) {
      if (!entry.isIntersecting) continue;
      markDrawn(entry.target);
      waiting.delete(entry.target);
      observer.unobserve(entry.target);
    }
  }, { threshold: DRAW_VISIBLE_RATIO });
  for (const element of waiting) {
    element.classList.add(WAITING_CLASS);
    observer.observe(element);
  }
  // 途中で動きを減らす設定に変わったら、待っている絵を全て描き終えの形にする（次の描きで止める）。
  reducedMotion.addEventListener?.("change", (event) => {
    if (!event.matches) return;
    for (const element of waiting) {
      markDrawn(element);
      observer.unobserve(element);
    }
    waiting.clear();
  });
}
