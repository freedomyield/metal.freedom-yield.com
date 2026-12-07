import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { loadPrismRenderer, detectWebGl } from "../../site/assets/js/prism-loader.js";
import { createPrism } from "../../site/assets/js/prism-webgl.js";
import { turnToFront } from "../../site/assets/js/prism-geometry.js";

const FAKE_THREE_LIKE = { WebGLRenderer: class {} };

test("(A1) import 成功 + WebGL 在り → webgl", async () => {
  const result = await loadPrismRenderer({ importImpl: async () => FAKE_THREE_LIKE, hasWebGl: () => true });
  assert.equal(result.kind, "webgl");
  assert.equal(typeof result.createPrism, "function");
});

test("(A2) import が reject → static（例外を外に出さない）", async () => {
  const result = await loadPrismRenderer({ importImpl: async () => { throw new Error("offline"); }, hasWebGl: () => true });
  assert.deepEqual(result, { kind: "static" });
});

test("(A3) WebGL 無し → static・import を呼ばない", async () => {
  let called = 0;
  const result = await loadPrismRenderer({ importImpl: async () => { called += 1; return FAKE_THREE_LIKE; }, hasWebGl: () => false });
  assert.deepEqual(result, { kind: "static" });
  assert.equal(called, 0);
});

test("(A4) import が three でない物 → static", async () => {
  for (const notThree of [{}, null, undefined, { WebGLRenderer: 1 }, "x"]) {
    const result = await loadPrismRenderer({ importImpl: async () => notThree, hasWebGl: () => true });
    assert.deepEqual(result, { kind: "static" }, String(notThree));
  }
});

test("(A5) WebGL の検出が例外 → static / importImpl が同期の例外 → static", async () => {
  const detectThrows = await loadPrismRenderer({ importImpl: async () => FAKE_THREE_LIKE, hasWebGl: () => { throw new Error("x"); } });
  assert.deepEqual(detectThrows, { kind: "static" });
  const importThrows = await loadPrismRenderer({ importImpl: () => { throw new Error("sync"); }, hasWebGl: () => true });
  assert.deepEqual(importThrows, { kind: "static" });
});

test("(A6) 読む URL は THREE_MODULE_URL", async () => {
  let seen = null;
  await loadPrismRenderer({ importImpl: async (url) => { seen = url; return FAKE_THREE_LIKE; }, hasWebGl: () => true });
  assert.equal(seen, "/assets/vendor/three.module.min.js");
});

test("(A7) detectWebGl: document が無い・context が取れない → false、webgl2 か webgl が取れる → true", () => {
  assert.equal(detectWebGl(undefined), false);
  assert.equal(detectWebGl({ createElement: () => ({ getContext: () => null }) }), false);
  assert.equal(detectWebGl({ createElement: () => ({ getContext: (kind) => (kind === "webgl" ? {} : null) }) }), true);
  assert.equal(detectWebGl({ createElement: () => { throw new Error("x"); } }), false);
});

test("(B) 部品に色の 16 進・rgb(・rgba(・パスの文字列が無い", () => {
  for (const file of ["prism-webgl.js", "prism-loader.js"]) {
    const source = readFileSync(new URL(`../../site/assets/js/${file}`, import.meta.url), "utf8");
    assert.equal((source.match(/#[0-9a-fA-F]{3,8}\b/g) || []).length, 0, `${file}: #hex`);
    assert.equal((source.match(/\b0x[0-9a-fA-F]{6}\b/g) || []).length, 0, `${file}: 0xhex`);
    assert.equal((source.match(/rgba?\(/gi) || []).length, 0, `${file}: rgb(`);
    assert.equal((source.match(/["'`]\/assets\//g) || []).length, 0, `${file}: /assets/`);
  }
});

// ---- createPrism の煙の試験: 本物の three（r170）の名前空間に、WebGLRenderer だけ偽物を差す ----
async function loadSmokeThree() {
  const real = await import("../../public/assets/vendor/three.module.min.js");
  const log = { rendererDisposed: 0, renders: 0, geometryDisposed: 0, materialDisposed: 0, textureDisposed: 0 };
  class FakeRenderer {
    constructor() { this.domElement = null; }
    setClearColor() {}
    setPixelRatio(ratio) { log.pixelRatio = ratio; }
    setSize() {}
    render() { log.renders += 1; }
    dispose() { log.rendererDisposed += 1; }
  }
  for (const [kind, proto] of [["geometryDisposed", real.BufferGeometry.prototype], ["materialDisposed", real.Material.prototype], ["textureDisposed", real.Texture.prototype]]) {
    const original = proto.dispose;
    proto.dispose = function patched() { log[kind] += 1; return original.call(this); };
  }
  return { THREE: { ...real, WebGLRenderer: FakeRenderer }, log };
}

function makeEnvironment() {
  const listeners = new Map();
  const add = (target) => (type, fn) => { listeners.set(`${target}:${type}`, (listeners.get(`${target}:${type}`) || new Set()).add(fn)); };
  const remove = (target) => (type, fn) => { listeners.get(`${target}:${type}`)?.delete(fn); };
  const frames = new Set();
  let frameId = 0;
  globalThis.window = {
    devicePixelRatio: 3, innerHeight: 800,
    addEventListener: add("window"), removeEventListener: remove("window"),
    requestAnimationFrame: (fn) => { frameId += 1; frames.add(frameId); return frameId; },
    cancelAnimationFrame: (id) => { frames.delete(id); },
  };
  globalThis.document = { hidden: false, addEventListener: add("document"), removeEventListener: remove("document") };
  const canvas = {
    classList: { toggle() {} }, addEventListener: add("canvas"), removeEventListener: remove("canvas"),
    getBoundingClientRect: () => ({ left: 0, top: 0, width: 1000, height: 600 }),
    setPointerCapture() {}, style: {},
  };
  const count = () => [...listeners.values()].reduce((sum, set) => sum + set.size, 0);
  return { canvas, frames, count, listeners };
}

const PALETTE = Object.fromEntries(["ink", "inkSoft", "inkFaint", "hairline", "glass", "groundDeep", "groundLift", "focus", "glow", "glowHot", "glowCold", "ember", "nodata", "unconfirmed"].map((key) => [key, "#000000"]));
const FACETS = [1, 2, 3].map((cycleNumber, at) => ({ cycleNumber, isCurrent: at === 2, uptimePct: 99, light: 0.9, startUnix: null, endUnix: null, isAnchored: at !== 0, txHead: null }));

test("(S) createPrism: 面の数だけ描き、select・setLiveState が通り、destroy で listener・フレーム・資源を全て外す", async () => {
  const { THREE, log } = await loadSmokeThree();
  const env = makeEnvironment();
  const picked = [];
  const prism = createPrism(env.canvas, { facets: FACETS, liveState: "active", palette: PALETTE, lang: "en", isReducedMotion: false, onSelect: (n) => picked.push(n) }, THREE);
  assert.deepEqual(Object.keys(prism).sort(), ["destroy", "select", "setLiveState"]);
  assert.equal(log.pixelRatio, 2, "広い画面は 2 まで");
  assert.ok(env.count() > 0 && env.frames.size === 1, "listener とフレームが付く");
  prism.select(2);
  prism.select(999);
  prism.setLiveState("stale");
  prism.setLiveState("nonsense");
  prism.destroy();
  prism.destroy();
  assert.equal(env.count(), 0, "listener が全て外れる");
  assert.equal(env.frames.size, 0, "フレームが外れる");
  assert.equal(log.rendererDisposed, 1);
  assert.ok(log.geometryDisposed > 0 && log.materialDisposed > 0 && log.textureDisposed > 0, JSON.stringify(log));
  assert.deepEqual(picked, []);
});

test("(S2) 面が 0 枚でも落ちない・reduced-motion はフレームを回さない", async () => {
  const { THREE } = await loadSmokeThree();
  const env = makeEnvironment();
  const prism = createPrism(env.canvas, { facets: [], liveState: "unconfirmed", palette: PALETTE, lang: "ja", isReducedMotion: true, onSelect() {} }, THREE);
  assert.equal(env.frames.size, 0);
  prism.destroy();
});

test("(S3) context を失ったら描くのを止めて onContextLost を呼ぶ", async () => {
  const { THREE } = await loadSmokeThree();
  const env = makeEnvironment();
  let lost = 0;
  createPrism(env.canvas, { facets: FACETS, liveState: "active", palette: PALETTE, lang: "en", isReducedMotion: false, onSelect() {}, onContextLost: () => { lost += 1; } }, THREE);
  let prevented = false;
  for (const fn of env.listeners.get("canvas:webglcontextlost")) fn({ preventDefault() { prevented = true; } });
  assert.equal(lost, 1);
  assert.ok(prevented);
  assert.equal(env.frames.size, 0, "フレームが止まる");
});

test("(S4) onContextLost を渡さなくても落ちない（既定は何もしない）", async () => {
  const { THREE } = await loadSmokeThree();
  const env = makeEnvironment();
  createPrism(env.canvas, { facets: FACETS, liveState: "active", palette: PALETTE, lang: "en", isReducedMotion: false, onSelect() {} }, THREE);
  for (const fn of env.listeners.get("canvas:webglcontextlost")) fn({ preventDefault() {} });
});

// ---- (B) 札で選んだ面は、10 秒進めても前のまま（W06S の (F) と同じ性質を WebGL の版で）----
function makeFrameDriver() {
  const pending = [];
  let frameId = 0;
  globalThis.window.requestAnimationFrame = (fn) => { frameId += 1; pending.push(fn); return frameId; };
  globalThis.window.cancelAnimationFrame = () => {};
  return {
    // 16ms 刻みで seconds 秒ぶん進める。startMs は rAF の時刻（performance.now と同じ時計）。
    run(startMs, seconds) {
      const steps = Math.round((seconds * 1000) / 16);
      for (let step = 1; step <= steps; step += 1) {
        const callback = pending.shift();
        if (callback) callback(startMs + step * 16);
      }
      return startMs + steps * 16;
    },
  };
}

async function loadTurnRecordingThree() {
  const { THREE, log } = await loadSmokeThree();
  const turns = [];
  class RecordingRenderer extends THREE.WebGLRenderer {
    render(scene) { super.render(scene); turns.push(scene.children[2].rotation.y); }
  }
  return { THREE: { ...THREE, WebGLRenderer: RecordingRenderer }, log, turns };
}

const angleGap = (a, b) => Math.abs(Math.atan2(Math.sin(a - b), Math.cos(a - b)));

test("(B) WebGL: 札で選んだ面は、10 秒進めても前のまま（自転に戻らない）", async () => {
  const { THREE, turns } = await loadTurnRecordingThree();
  const env = makeEnvironment();
  const driver = makeFrameDriver();
  const prism = createPrism(env.canvas, { facets: FACETS, liveState: "active", palette: PALETTE, lang: "en", isReducedMotion: false, onSelect() {} }, THREE);
  let clockMs = driver.run(performance.now(), 5);
  const spinning = turns.slice(-300);
  assert.ok(Math.max(...spinning) - Math.min(...spinning) > 0.05, "選ぶ前は自転している");
  prism.select(2);
  clockMs = driver.run(clockMs, 4);
  const target = turnToFront(1, FACETS.length);
  assert.ok(angleGap(turns[turns.length - 1], target) < 0.01, "選んだ面（cycle 2）が前に来る");
  const settled = turns.length;
  driver.run(clockMs, 10);
  const later = turns.slice(settled);
  assert.ok(later.length > 500, "10 秒ぶんのフレームが回った");
  for (const turn of later) assert.ok(angleGap(turn, target) < 0.01, "10 秒の間、前の面が変わらない");
  prism.destroy();
});
