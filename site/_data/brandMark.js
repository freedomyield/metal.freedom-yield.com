// ロゴのマークの形（正本は paths.brandMarkSvg の SVG）。ヘッダーの型がこの viewBox と path を読んで、その場に SVG を描く。
// 色は SVG に持たせず、CSS の --color-brand-mark で塗る。
import paths from "./paths.js";
import { readBrandMark } from "../_lib/brand-mark.js";

export default readBrandMark(paths.brandMarkSvg);
