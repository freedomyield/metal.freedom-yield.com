import { FEED_URLS } from "./feed-urls.817e08a2.js";

const JSONL_FEED_NAMES = Object.freeze(["anchorHistory"]);
const ARRAY_INDEX_PATTERN = /^(0|[1-9][0-9]*)$/;
const VALID_ESCAPE_PATTERN = /~(?![01])/;

// 同じページの中で 1 回だけ取るための Promise の置き場（name → Promise）
const feedPromises = new Map();

export function resetFeedCacheForTest() {
  feedPromises.clear();
}

function decodePointerToken(token) {
  return token.replace(/~1/g, "/").replace(/~0/g, "~");
}

function stepInto(node, token) {
  if (Array.isArray(node)) {
    return ARRAY_INDEX_PATTERN.test(token) ? node[Number(token)] : undefined;
  }
  if (node !== null && typeof node === "object" && Object.hasOwn(node, token)) {
    return node[token];
  }
  return undefined;
}

// RFC 6901。読めない pointer・無い道は全て undefined
export function readPointer(doc, pointer) {
  if (typeof pointer !== "string" || doc === null || doc === undefined) return undefined;
  if (pointer === "") return doc;
  if (!pointer.startsWith("/") || VALID_ESCAPE_PATTERN.test(pointer)) return undefined;
  let node = doc;
  for (const rawToken of pointer.slice(1).split("/")) {
    node = stepInto(node, decodePointerToken(rawToken));
    if (node === undefined) return undefined;
  }
  return node;
}

function parseJsonLines(text) {
  return text.split("\n").filter((line) => line.trim() !== "").map((line) => JSON.parse(line));
}

async function requestFeed(name, fetchImpl) {
  const response = await fetchImpl(FEED_URLS[name], { cache: "no-store" });
  if (!response.ok) throw new Error(`feed ${name}: HTTP ${response.status}`);
  const text = await response.text();
  return JSONL_FEED_NAMES.includes(name) ? parseJsonLines(text) : JSON.parse(text);
}

export function fetchFeed(name, { fresh = false, fetchImpl = globalThis.fetch } = {}) {
  if (!Object.hasOwn(FEED_URLS, name)) return Promise.reject(new Error(`unknown feed: ${name}`));
  if (!fresh && feedPromises.has(name)) return feedPromises.get(name);
  const promise = requestFeed(name, fetchImpl);
  feedPromises.set(name, promise);
  promise.catch(() => {
    if (feedPromises.get(name) === promise) feedPromises.delete(name);
  });
  return promise;
}
