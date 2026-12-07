// draw-on-view.js の試験（P3）。動きを減らす設定の時は待ちの印を 1 つも付けない。
// 印が付くのは JS が付けた時だけで、見えたら外して描き終えの印にする。
import { test } from "node:test";
import assert from "node:assert/strict";
import { DRAW_SELECTOR, DRAWN_CLASS, WAITING_CLASS, startDrawOnView } from "../../site/assets/js/draw-on-view.js";
import { makeDoc, makeElement, makeMedia, makeObserverClass } from "./motion-fakes.mjs";

function setUp({ reduced, withObserver = true }) {
  const elements = [makeElement(), makeElement(), makeElement()];
  const media = makeMedia(reduced);
  const observers = makeObserverClass();
  startDrawOnView(makeDoc({ [DRAW_SELECTOR]: elements }), {
    matchMedia: media.matchMedia,
    IntersectionObserverImpl: withObserver ? observers.FakeObserver : undefined,
  });
  return { elements, media, observers };
}

test("動きを減らす設定: 待ちの印を 1 つも付けず、見張りも作らない", () => {
  const { elements, observers } = setUp({ reduced: true });
  assert.ok(elements.every((element) => !element.classList.contains(WAITING_CLASS)));
  assert.equal(observers.instances.length, 0);
});

test("IntersectionObserver が無い: 待ちの印を付けない（描き終えた形のまま）", () => {
  const { elements } = setUp({ reduced: false, withObserver: false });
  assert.ok(elements.every((element) => !element.classList.contains(WAITING_CLASS)));
});

test("matchMedia が無い: 何もしない（安全な側）", () => {
  const element = makeElement();
  const { FakeObserver, instances } = makeObserverClass();
  startDrawOnView(makeDoc({ [DRAW_SELECTOR]: [element] }), { matchMedia: undefined, IntersectionObserverImpl: FakeObserver });
  assert.equal(element.classList.contains(WAITING_CLASS), false);
  assert.equal(instances.length, 0);
});

test("動きを許す設定: 待ちの印を付け、見えたら外して描き終えの印にし、見張りを外す", () => {
  const { elements, observers } = setUp({ reduced: false });
  assert.ok(elements.every((element) => element.classList.contains(WAITING_CLASS)));
  const observer = observers.instances[0];
  observer.reveal(elements[1]);
  assert.equal(elements[1].classList.contains(WAITING_CLASS), false);
  assert.equal(elements[1].classList.contains(DRAWN_CLASS), true);
  assert.equal(observer.watched.has(elements[1]), false);
  assert.equal(elements[0].classList.contains(WAITING_CLASS), true);
});

test("途中で動きを減らす設定に変わったら、待っている絵を全て描き終えの形にする", () => {
  const { elements, media } = setUp({ reduced: false });
  media.query.flip(true);
  assert.ok(elements.every((element) => !element.classList.contains(WAITING_CLASS)));
  assert.ok(elements.every((element) => element.classList.contains(DRAWN_CLASS)));
});
