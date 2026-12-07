// 視差（Controller。設計書 6.9・7.3）。[data-parallax] の面だけを、スクロールに対して遅らせて動かす。
// 動く量 =（面の親の中心 − 画面の中心）× 比（data-parallax）。上下 PARALLAX_MAX_SHIFT_PX まで。
// 書くのは element.style.transform だけ（CSP: インラインの style 属性を型に書かない）。動きを減らす設定では書かない。

import { PARALLAX_MAX_SHIFT_PX, REDUCED_MOTION_QUERY } from "./constants.6d7ff6b4.js";

export const PARALLAX_SELECTOR = "[data-parallax]";
const SHIFT_DECIMALS = 1;

export function parallaxShiftPx({ boxTopPx, boxHeightPx, viewportHeightPx, rate }) {
  if (![boxTopPx, boxHeightPx, viewportHeightPx, rate].every(Number.isFinite)) return 0;
  const distanceFromCentrePx = boxTopPx + boxHeightPx / 2 - viewportHeightPx / 2;
  return Math.max(-PARALLAX_MAX_SHIFT_PX, Math.min(PARALLAX_MAX_SHIFT_PX, distanceFromCentrePx * rate));
}

function shiftForPlane(plane, viewportHeightPx) {
  const box = plane.parentElement.getBoundingClientRect();
  const rate = Number.parseFloat(plane.dataset.parallax);
  return parallaxShiftPx({ boxTopPx: box.top, boxHeightPx: box.height, viewportHeightPx, rate });
}

export function startParallax(doc, { win = globalThis } = {}) {
  if (typeof win.matchMedia !== "function" || typeof win.requestAnimationFrame !== "function") return;
  const reducedMotion = win.matchMedia(REDUCED_MOTION_QUERY);
  if (reducedMotion.matches) return;
  const planes = [...doc.querySelectorAll(PARALLAX_SELECTOR)];
  if (planes.length === 0) return;
  let isStopped = false;
  let isFramePending = false;
  const paint = () => {
    isFramePending = false;
    if (isStopped) return;
    if (reducedMotion.matches) {
      isStopped = true;
      for (const plane of planes) plane.style.transform = "";
      return;
    }
    for (const plane of planes) {
      plane.style.transform = `translate3d(0, ${shiftForPlane(plane, win.innerHeight).toFixed(SHIFT_DECIMALS)}px, 0)`;
    }
  };
  const requestPaint = () => {
    if (isFramePending || isStopped) return;
    isFramePending = true;
    win.requestAnimationFrame(paint);
  };
  win.addEventListener("scroll", requestPaint, { passive: true });
  win.addEventListener("resize", requestPaint);
  reducedMotion.addEventListener?.("change", requestPaint);
  requestPaint();
}
