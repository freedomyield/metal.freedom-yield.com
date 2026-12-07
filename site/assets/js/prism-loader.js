// 水晶の描き方の選び方（設計書 6.5）。three を後から読み、WebGL で描けるなら { kind: "webgl" }、
// 読めない・WebGL が無い・何かが失敗した時は { kind: "static" }（2D の絵のまま。エラーは画面に出さない）。

import { THREE_MODULE_URL } from "./constants.js";
import { createPrism } from "./prism-webgl.js";

const STATIC_RESULT = Object.freeze({ kind: "static" });

export function detectWebGl(documentImpl = globalThis.document) {
  try {
    const canvas = documentImpl.createElement("canvas");
    return Boolean(canvas.getContext("webgl2") || canvas.getContext("webgl"));
  } catch {
    return false;
  }
}

function looksLikeThree(moduleNamespace) {
  return Boolean(moduleNamespace) && typeof moduleNamespace.WebGLRenderer === "function";
}

export async function loadPrismRenderer({ importImpl = (url) => import(url), hasWebGl = detectWebGl } = {}) {
  try {
    if (!hasWebGl()) return STATIC_RESULT;
    const THREE = await importImpl(THREE_MODULE_URL);
    if (!looksLikeThree(THREE)) return STATIC_RESULT;
    return { kind: "webgl", createPrism: (canvas, options) => createPrism(canvas, options, THREE) };
  } catch {
    return STATIC_RESULT;
  }
}
