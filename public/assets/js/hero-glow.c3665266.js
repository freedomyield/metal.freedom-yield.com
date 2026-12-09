// 最初の画面の光（Controller）。マウスの位置を -1〜1 の 2 つの数にして、[data-hero-glow] の面に
// --hero-mx・--hero-my として書く。光の玉がどれだけ・どちらへ寄るかは CSS が決める（page-home.css）。
// 何もしない時のゆっくりした形の変化は CSS のアニメーションだけで、ここは触らない。
// 書くのは element.style.setProperty だけ（CSP: インラインの style 属性を型に書かない）。
// 動きを減らす設定・マウスの無い端末では何もしない。面が画面の外にある間は描かない。

import { HERO_GLOW_EASE, HERO_GLOW_SETTLE, REDUCED_MOTION_QUERY } from "./constants.b5581259.js";

export const HERO_GLOW_SELECTOR = "[data-hero-glow]";
const MOUSE_POINTER = "mouse";
const VALUE_DECIMALS = 3;

const clampUnit = (value) => Math.max(-1, Math.min(1, value));

// 面の中のマウスの位置 → 中心が 0、端が ±1。数で無い・幅の無い面は 0（動かさない側）
export function pointerOffset({ clientX, clientY, rect }) {
  if (![clientX, clientY, rect?.left, rect?.top, rect?.width, rect?.height].every(Number.isFinite)) return { x: 0, y: 0 };
  if (rect.width <= 0 || rect.height <= 0) return { x: 0, y: 0 };
  return {
    x: clampUnit(((clientX - rect.left) / rect.width) * 2 - 1),
    y: clampUnit(((clientY - rect.top) / rect.height) * 2 - 1),
  };
}

// 今の値を目標へ 1 歩寄せる。目標との差が HERO_GLOW_SETTLE より小さければ目標そのもの
export function easeToward(current, target) {
  const next = current + (target - current) * HERO_GLOW_EASE;
  return Math.abs(target - next) < HERO_GLOW_SETTLE ? target : next;
}

export function startHeroGlow(doc, { win = globalThis } = {}) {
  if (typeof win.matchMedia !== "function" || typeof win.requestAnimationFrame !== "function") return;
  const reducedMotion = win.matchMedia(REDUCED_MOTION_QUERY);
  if (reducedMotion.matches) return;
  const plane = doc.querySelector(HERO_GLOW_SELECTOR);
  if (!plane) return;
  const current = { x: 0, y: 0 };
  const target = { x: 0, y: 0 };
  let isVisible = true;
  let isFramePending = false;

  const write = () => {
    plane.style.setProperty("--hero-mx", current.x.toFixed(VALUE_DECIMALS));
    plane.style.setProperty("--hero-my", current.y.toFixed(VALUE_DECIMALS));
  };
  const paint = () => {
    isFramePending = false;
    if (!isVisible) return;
    if (reducedMotion.matches) {
      current.x = 0; current.y = 0; target.x = 0; target.y = 0;
      write();
      return;
    }
    current.x = easeToward(current.x, target.x);
    current.y = easeToward(current.y, target.y);
    write();
    if (current.x !== target.x || current.y !== target.y) requestPaint();
  };
  const requestPaint = () => {
    if (isFramePending || !isVisible) return;
    isFramePending = true;
    win.requestAnimationFrame(paint);
  };

  plane.addEventListener("pointermove", (event) => {
    if (event.pointerType !== MOUSE_POINTER || reducedMotion.matches) return;
    Object.assign(target, pointerOffset({ clientX: event.clientX, clientY: event.clientY, rect: plane.getBoundingClientRect() }));
    requestPaint();
  });
  plane.addEventListener("pointerleave", () => {
    target.x = 0; target.y = 0;
    requestPaint();
  });
  reducedMotion.addEventListener?.("change", requestPaint);
  if (typeof win.IntersectionObserver === "function") {
    new win.IntersectionObserver((entries) => {
      isVisible = entries.some((entry) => entry.isIntersecting);
      requestPaint();
    }).observe(plane);
  }
}
