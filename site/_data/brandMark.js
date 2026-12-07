// ロゴのマークの形（正本は paths.brandMarkSvg の SVG）。ヘッダーの型がこの viewBox と path を読んで、その場に SVG を描く。
// 色は SVG に持たせず、CSS の --color-brand-mark で塗る。
import { readFileSync } from "node:fs";
import paths from "./paths.js";

export function readBrandMark(svgFilePath) {
  const svgText = readFileSync(svgFilePath, "utf8");
  const viewBox = /viewBox="([^"]+)"/.exec(svgText)?.[1];
  const pathData = [...svgText.matchAll(/<path\b[^>]*\bd="([^"]+)"/g)].map((match) => match[1]);
  if (!viewBox || pathData.length === 0) throw new Error(`ロゴのマークを読めない: ${svgFilePath}`);
  return { viewBox, pathData };
}

export default readBrandMark(paths.brandMarkSvg);
