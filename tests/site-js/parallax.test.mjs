// parallax.js の試験（P3）。動きを減らす設定の時は視差の面の transform を書かない。動く距離は 80px まで。
import { test } from "node:test";
import assert from "node:assert/strict";
import { PARALLAX_SELECTOR, parallaxShiftPx, startParallax } from "../../site/assets/js/parallax.js";
import { PARALLAX_MAX_SHIFT_PX } from "../../site/assets/js/constants.js";
import { makeDoc, makeElement, makeWindow } from "./motion-fakes.mjs";

function setUp({ reduced }) {
  const planes = [makeElement({ parentTopPx: 1400, parentHeightPx: 600, parallax: "0.18" }), makeElement({ parallax: "0.12" })];
  const fake = makeWindow({ reduced });
  startParallax(makeDoc({ [PARALLAX_SELECTOR]: planes }), { win: fake.win });
  fake.runFrames();
  return { planes, fake };
}

test("動く量 =（親の中心 − 画面の中心）× 比、上下 80px で止まる", () => {
  assert.equal(parallaxShiftPx({ boxTopPx: 300, boxHeightPx: 400, viewportHeightPx: 800, rate: 0.1 }), 10);
  assert.equal(parallaxShiftPx({ boxTopPx: 5000, boxHeightPx: 400, viewportHeightPx: 800, rate: 0.18 }), PARALLAX_MAX_SHIFT_PX);
  assert.equal(parallaxShiftPx({ boxTopPx: -5000, boxHeightPx: 400, viewportHeightPx: 800, rate: 0.18 }), -PARALLAX_MAX_SHIFT_PX);
  assert.equal(parallaxShiftPx({ boxTopPx: 300, boxHeightPx: 400, viewportHeightPx: 800, rate: Number.NaN }), 0);
});

test("動きを減らす設定: 視差の面の transform を 1 度も書かない", () => {
  const { planes, fake } = setUp({ reduced: true });
  fake.fire("scroll");
  fake.runFrames();
  assert.ok(planes.every((plane) => plane.transforms.length === 0));
});

test("動きを許す設定: 面に translate3d を書き、上限を超えない", () => {
  const { planes } = setUp({ reduced: false });
  assert.match(planes[0].style.transform, /^translate3d\(0, -?\d+(\.\d+)?px, 0\)$/);
  const shift = Number.parseFloat(planes[0].style.transform.split(",")[1]);
  assert.ok(Math.abs(shift) <= PARALLAX_MAX_SHIFT_PX);
});

test("スクロールの度に、次の 1 コマで 1 回だけ書く", () => {
  const { planes, fake } = setUp({ reduced: false });
  const before = planes[0].transforms.length;
  fake.fire("scroll");
  fake.fire("scroll");
  fake.runFrames();
  assert.equal(planes[0].transforms.length, before + 1);
});

test("途中で動きを減らす設定に変わったら、次の描きで面を元の位置に戻し、その後は書かない", () => {
  const { planes, fake } = setUp({ reduced: false });
  fake.media.query.flip(true);
  fake.runFrames();
  assert.equal(planes[0].style.transform, "");
  const count = planes[0].transforms.length;
  fake.fire("scroll");
  fake.runFrames();
  assert.equal(planes[0].transforms.length, count);
});
