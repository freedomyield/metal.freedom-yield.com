// ロゴのマークの SVG（正本は paths.brandMarkSvg・paths.brandMarkSmallSvg）から、viewBox と path の d を読む。
// ヘッダーの data（site/_data/brandMark.js）と、公開の物を作る台本（scripts/site/build-brand-assets.mjs）が使う。
import { readFileSync } from "node:fs";

export function readBrandMark(svgFilePath) {
  const svgText = readFileSync(svgFilePath, "utf8");
  const viewBox = /viewBox="([^"]+)"/.exec(svgText)?.[1];
  const pathData = [...svgText.matchAll(/<path\b[^>]*\bd="([^"]+)"/g)].map((match) => match[1]);
  if (!viewBox || pathData.length === 0) throw new Error(`ロゴのマークを読めない: ${svgFilePath}`);
  return { viewBox, pathData };
}
