import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readPointer, fetchFeed, resetFeedCacheForTest } from "../../site/assets/js/feed-client.js";
import { FEED_URLS } from "../../site/assets/js/feed-urls.js";

const doc = { stake: { self: 33835 }, bootstrap: { pChain: true }, "a/b": 1, "c~d": 2, list: ["x", "y"] };

test("readPointer: 値の道", () => {
  assert.equal(readPointer(doc, "/stake/self"), 33835);
  assert.equal(readPointer(doc, "/bootstrap/pChain"), true);
  assert.equal(readPointer(doc, ""), doc);
});
test("readPointer: 無い道・不正は undefined", () => {
  for (const p of ["/nope", "/stake/nope/deeper", "stake", "/c~2d", "/c~", "/list/01", "/list/-", "/list/2", "/list/1.0", "/list/+1"]) {
    assert.equal(readPointer(doc, p), undefined, p);
  }
});
test("readPointer: / で始まらない・~ の後が 0/1 でないものは、同名の鍵があっても undefined", () => {
  assert.equal(readPointer({ take: 1 }, "stake"), undefined);
  assert.equal(readPointer({ "c~2d": 1 }, "/c~2d"), undefined);
  assert.equal(readPointer({ "c~": 1 }, "/c~"), undefined);
});
test("readPointer: ~1 と ~0 と添字", () => {
  assert.equal(readPointer(doc, "/a~1b"), 1);
  assert.equal(readPointer(doc, "/c~0d"), 2);
  assert.equal(readPointer(doc, "/list/0"), "x");
  assert.equal(readPointer(doc, "/list/1"), "y");
});
test("readPointer: 解く順（~01 は ~1 という鍵）", () => {
  assert.equal(readPointer({ "~1": 7 }, "/~01"), 7);
});
test("readPointer: 入力の欠け", () => {
  assert.equal(readPointer(null, "/a"), undefined);
  assert.equal(readPointer(undefined, ""), undefined);
  assert.equal(readPointer(doc, null), undefined);
  assert.equal(readPointer(doc, 5), undefined);
});

const okJson = (body) => ({ ok: true, status: 200, text: async () => body, json: async () => JSON.parse(body) });
function makeFetch(body = '{"a":1}', ok = true) {
  const calls = [];
  const impl = async (url, opts) => { calls.push({ url, opts }); return ok ? okJson(body) : { ok: false, status: 500, text: async () => body }; };
  impl.calls = calls;
  return impl;
}
beforeEach(() => resetFeedCacheForTest());

test("fetchFeed: 同じ name は 1 回だけ", async () => {
  const f = makeFetch();
  const a = await fetchFeed("validator", { fetchImpl: f });
  const b = await fetchFeed("validator", { fetchImpl: f });
  assert.deepEqual(a, { a: 1 });
  assert.deepEqual(b, { a: 1 });
  assert.equal(f.calls.length, 1);
  assert.equal(f.calls[0].url, FEED_URLS.validator);
  assert.equal(f.calls[0].opts.cache, "no-store");
});
test("fetchFeed: fresh で取り直す", async () => {
  const f = makeFetch();
  await fetchFeed("validator", { fetchImpl: f });
  await fetchFeed("validator", { fresh: true, fetchImpl: f });
  assert.equal(f.calls.length, 2);
  await fetchFeed("validator", { fetchImpl: f });
  assert.equal(f.calls.length, 2);
});
test("fetchFeed: 知らない name は throw", async () => {
  await assert.rejects(fetchFeed("nope", { fetchImpl: makeFetch() }));
});
test("fetchFeed: HTTP 500 で throw し次は取り直す", async () => {
  const bad = makeFetch('{"a":1}', false);
  await assert.rejects(fetchFeed("validator", { fetchImpl: bad }));
  const good = makeFetch();
  assert.deepEqual(await fetchFeed("validator", { fetchImpl: good }), { a: 1 });
  assert.equal(good.calls.length, 1);
});
test("fetchFeed: anchorHistory は JSONL（空行は飛ばす）", async () => {
  const f = makeFetch('{"n":1}\n\n{"n":2}\n');
  assert.deepEqual(await fetchFeed("anchorHistory", { fetchImpl: f }), [{ n: 1 }, { n: 2 }]);
});
test("fetchFeed: JSONL に読めない行が 1 つでもあれば全体を throw", async () => {
  const f = makeFetch('{"n":1}\nnot json\n{"n":2}\n');
  await assert.rejects(fetchFeed("anchorHistory", { fetchImpl: f }));
});
