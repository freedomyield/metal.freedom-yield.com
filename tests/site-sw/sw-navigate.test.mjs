// 組み上がった public/sw.js を node の vm で動かし、ページ（navigate）の取り方と Range の付いた要求の扱いを確かめる（2026-12-09）。
// 保存した古いページを先に出すと、出した後も前の見た目のままになる（経営者の画面で地図と数字の色が古いまま見えた）。
// Range の付いた要求（地図のファイルの一部読み）に service worker が答えると、まるごと返すか溜めてしまう。触らずブラウザに任せる。
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";

const swSource = readFileSync(new URL("../../public/sw.js", import.meta.url), "utf8");

function loadWorker({ cached, network }) {
  const listeners = {};
  const stored = [];
  const caches = {
    match: async () => cached,
    open: async () => ({ put: async (req, res) => { stored.push(res); }, addAll: async () => {} }),
    keys: async () => [],
    delete: async () => true,
  };
  const self = {
    location: { origin: "https://example.test" },
    addEventListener: (type, fn) => { listeners[type] = fn; },
    skipWaiting() {}, clients: { claim() {} },
  };
  vm.runInNewContext(swSource, { self, caches, fetch: network, URL, Promise, console });
  return { listeners, stored };
}

async function respond(listeners, request) {
  let answer;
  listeners.fetch({ request, respondWith: (p) => { answer = p; } });
  return answer;
}

const page = (path) => ({ method: "GET", url: "https://example.test" + path, mode: "navigate", cache: "default", headers: new Headers() });
const fresh = { ok: true, tag: "network", clone() { return { tag: "copy" }; } };
const old = { ok: true, tag: "cache" };

test("a page comes from the network even when an older copy is cached", async () => {
  const { listeners, stored } = loadWorker({ cached: old, network: async () => fresh });
  const res = await respond(listeners, page("/network/"));
  assert.equal(res.tag, "network");
  await new Promise((r) => setTimeout(r, 0));
  assert.equal(stored.length, 1, "the fresh page is kept for offline");
});

test("offline, the cached page is served", async () => {
  const { listeners } = loadWorker({ cached: old, network: async () => { throw new Error("offline"); } });
  const res = await respond(listeners, page("/network/"));
  assert.equal(res.tag, "cache");
});

test("a hashed asset is still served from the cache first", async () => {
  let fetched = 0;
  const { listeners } = loadWorker({ cached: old, network: async () => { fetched += 1; return fresh; } });
  const res = await respond(listeners, { method: "GET", url: "https://example.test/assets/css/base.12345678.css", mode: "no-cors", cache: "default", headers: new Headers() });
  assert.equal(res.tag, "cache");
  assert.equal(fetched, 0);
});

const mapFile = (headers) => ({ method: "GET", url: "https://example.test/assets/vendor/map/world-z5.pmtiles", mode: "cors", cache: "default", headers: new Headers(headers) });

test("a request with a Range header is left to the browser (no respondWith)", async () => {
  const { listeners } = loadWorker({ cached: old, network: async () => fresh });
  const res = await respond(listeners, mapFile({ range: "bytes=0-16383" }));
  assert.equal(res, undefined);
});

test("the same address without Range is still answered as before", async () => {
  const { listeners } = loadWorker({ cached: old, network: async () => fresh });
  const res = await respond(listeners, mapFile({}));
  assert.equal(res.tag, "cache");
});

test("the pre-cache list holds nothing under /assets/vendor/", () => {
  const listed = /const SHELL_ASSETS = (\[[^\]]*\]);/.exec(swSource);
  assert.ok(listed, "SHELL_ASSETS is found in sw.js");
  const urls = JSON.parse(listed[1]);
  assert.ok(urls.length > 0);
  assert.deepEqual(urls.filter((u) => u.startsWith("/assets/vendor/")), []);
});
