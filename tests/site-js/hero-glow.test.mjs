// hero-glow.js の試験。マウスの位置を -1〜1 にし、面に --hero-mx・--hero-my として少しずつ寄せて書く。
// 動きを減らす設定・マウス以外（指・ペン）では書かない。
import { test } from "node:test";
import assert from "node:assert/strict";
import { HERO_GLOW_SELECTOR, easeToward, pointerOffset, startHeroGlow } from "../../site/assets/js/hero-glow.js";
import { HERO_GLOW_SETTLE } from "../../site/assets/js/constants.js";
import { makeWindow } from "./motion-fakes.mjs";

const RECT = { left: 100, top: 50, width: 1000, height: 500 };

function makePlane() {
  const listeners = {};
  const writes = [];
  return {
    writes,
    style: { setProperty: (name, value) => writes.push([name, value]) },
    getBoundingClientRect: () => RECT,
    addEventListener: (name, listener) => { (listeners[name] ??= []).push(listener); },
    fire: (name, event = {}) => (listeners[name] ?? []).forEach((listener) => listener(event)),
  };
}

function setUp({ reduced }) {
  const plane = makePlane();
  const fake = makeWindow({ reduced });
  startHeroGlow({ querySelector: (selector) => (selector === HERO_GLOW_SELECTOR ? plane : null) }, { win: fake.win });
  return { plane, fake };
}

const lastValue = (plane, name) => Number(plane.writes.filter(([key]) => key === name).at(-1)?.[1]);

test("pointerOffset: 中心が 0、端が ±1、外は ±1 で止まり、数で無い・幅の無い面は 0", () => {
  assert.deepEqual(pointerOffset({ clientX: 600, clientY: 300, rect: RECT }), { x: 0, y: 0 });
  assert.deepEqual(pointerOffset({ clientX: 1100, clientY: 50, rect: RECT }), { x: 1, y: -1 });
  assert.deepEqual(pointerOffset({ clientX: 5000, clientY: -900, rect: RECT }), { x: 1, y: -1 });
  assert.deepEqual(pointerOffset({ clientX: Number.NaN, clientY: 0, rect: RECT }), { x: 0, y: 0 });
  assert.deepEqual(pointerOffset({ clientX: 10, clientY: 10, rect: { ...RECT, width: 0 } }), { x: 0, y: 0 });
});

test("easeToward: 1 歩で目標に近づき、差が小さくなったら目標そのものになる", () => {
  const next = easeToward(0, 1);
  assert.ok(next > 0 && next < 1);
  assert.equal(easeToward(1 - HERO_GLOW_SETTLE / 2, 1), 1);
});

test("マウスを動かすと、面に --hero-mx・--hero-my を書き、目標へ少しずつ寄せる", () => {
  const { plane, fake } = setUp({ reduced: false });
  plane.fire("pointermove", { pointerType: "mouse", clientX: 1100, clientY: 550 });
  fake.runFrames(); // 偽の requestAnimationFrame は止まるまで流す
  const xs = plane.writes.filter(([key]) => key === "--hero-mx").map(([, value]) => Number(value));
  assert.ok(xs.length > 10, `steps ${xs.length}`);
  assert.ok(xs[0] > 0 && xs[0] < 0.2, `first step ${xs[0]}`);
  assert.ok(xs.every((value, i) => i === 0 || value >= xs[i - 1]), "never moves back");
  assert.equal(lastValue(plane, "--hero-mx"), 1);
  assert.equal(lastValue(plane, "--hero-my"), 1);
  plane.fire("pointerleave");
  fake.runFrames();
  assert.equal(lastValue(plane, "--hero-mx"), 0);
});

test("指・ペンの動きでは書かない", () => {
  const { plane, fake } = setUp({ reduced: false });
  plane.fire("pointermove", { pointerType: "touch", clientX: 1100, clientY: 550 });
  fake.runFrames();
  assert.equal(plane.writes.length, 0);
});

test("動きを減らす設定: 1 度も書かない", () => {
  const { plane, fake } = setUp({ reduced: true });
  plane.fire("pointermove", { pointerType: "mouse", clientX: 1100, clientY: 550 });
  fake.runFrames();
  assert.equal(plane.writes.length, 0);
});
