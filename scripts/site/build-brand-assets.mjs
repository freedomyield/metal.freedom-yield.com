// build-brand-assets.mjs <出力の dir（ふつうは public）>
// ロゴのマークの正本（paths.brandMarkSvg・paths.brandMarkSmallSvg）から、公開の物を作り直す:
//   logo.svg（favicon の SVG・manifest の SVG のアイコン）・favicon.ico（16・32・48）・apple-touch-icon.png（180）・
//   icon-192.png・icon-512.png（manifest の icons。白の地に紫のマーク）・og.png（1200×630。Slack・X などは SVG の OGP 画像を出さないので PNG）。
// 色は site/assets/css/tokens.css の値を読む。出力の URL は site.js と manifest.json の値を読む（URL はここで決めない）。
// PNG と ico は magick で作る（og.png の文字は rsvg-convert で描いてから magick で日付の塊を外す）。日付の塊を入れないので、2 回流しても同じバイトになる。
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { execFileSync } from 'node:child_process';
import paths from '../../site/_data/paths.js';
import site from '../../site/_data/site.js';
import { readBrandMark } from '../../site/_lib/brand-mark.js';

const TOKENS_CSS = 'site/assets/css/tokens.css';
const MANIFEST_FILE = 'manifest.json';
const BRAND_NAME = 'Metal Freedom Yield';
const MAGICK_BIN = 'magick';
const RSVG_BIN = 'rsvg-convert';        // 文字を含む SVG（og）は librsvg で描く。magick の内蔵の SVG は font-family の並びを読めない
const SVG_DENSITY_DPI = 96;            // magick の SVG は 96dpi で 1 単位 = 1px
const FAVICON_SIZES_PX = [16, 32, 48]; // 16 は 16 の格子の形、32・48 は 64 の格子の形
const APPLE_TOUCH_ICON_PX = 180;
// アプリのアイコンの中のマークの箱（64 の格子の全体）の一辺。4 単位が整数の px になる大きさにして、縁をにじませない
const ICON_MARK_BOX_PX = { 180: 112, 192: 128, 512: 320 };
const PNG_DETERMINISTIC_ARGS = ['-strip', '-define', 'png:exclude-chunks=date,time'];

function readTokenColor(cssText, tokenName) {
  const value = new RegExp(`${tokenName}:\\s*(#[0-9A-Fa-f]{6})\\s*;`).exec(cssText)?.[1];
  if (!value) throw new Error(`tokens.css に ${tokenName} が無い`);
  return value;
}

function readColors() {
  const cssText = readFileSync(TOKENS_CSS, 'utf8');
  return {
    mark: readTokenColor(cssText, '--color-brand-mark'),
    page: readTokenColor(cssText, '--color-bg-page'),
    textPrimary: readTokenColor(cssText, '--color-text-primary'),
    textSecondary: readTokenColor(cssText, '--color-text-secondary'),
  };
}

function markPaths(mark, fillColor) {
  return mark.pathData.map((pathData) => `<path fill="${fillColor}" d="${pathData}"/>`).join('');
}

function markSvg(mark, fillColor) {
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="${mark.viewBox}" role="img" aria-label="${BRAND_NAME}">\n  ${markPaths(mark, fillColor).replaceAll('><', '>\n  <')}\n</svg>\n`;
}

function viewBoxSide(mark) {
  return Number(mark.viewBox.split(/\s+/)[2]);
}

// 一辺 sizePx の正方形の SVG。地（無ければ透明）の真ん中に、一辺 markBoxPx のマークを置く
function squareSvg(mark, { sizePx, markBoxPx, fillColor, groundColor }) {
  const scale = markBoxPx / viewBoxSide(mark);
  const offsetPx = (sizePx - markBoxPx) / 2;
  const ground = groundColor ? `<rect width="${sizePx}" height="${sizePx}" fill="${groundColor}"/>` : '';
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${sizePx}" height="${sizePx}" viewBox="0 0 ${sizePx} ${sizePx}">${ground}<g transform="translate(${offsetPx} ${offsetPx}) scale(${scale})">${markPaths(mark, fillColor)}</g></svg>`;
}

function rasterizeSvg(svgText, outFile, workDir) {
  const svgFile = join(workDir, 'in.svg');
  writeFileSync(svgFile, svgText);
  execFileSync(MAGICK_BIN, ['-background', 'none', '-density', String(SVG_DENSITY_DPI), svgFile, ...PNG_DETERMINISTIC_ARGS, `PNG32:${outFile}`]);
}

function rasterizeTextSvg(svgText, outFile, workDir) {
  const svgFile = join(workDir, 'text.svg');
  const rawPng = join(workDir, 'text-raw.png');
  writeFileSync(svgFile, svgText);
  execFileSync(RSVG_BIN, ['-o', rawPng, svgFile]);
  execFileSync(MAGICK_BIN, [rawPng, ...PNG_DETERMINISTIC_ARGS, `PNG24:${outFile}`]);
}

function writeFavicon(marks, colors, outFile, workDir) {
  const pngFiles = FAVICON_SIZES_PX.map((sizePx) => {
    const mark = sizePx === 16 ? marks.small : marks.main;
    const pngFile = join(workDir, `favicon-${sizePx}.png`);
    rasterizeSvg(squareSvg(mark, { sizePx, markBoxPx: sizePx, fillColor: colors.mark }), pngFile, workDir);
    return pngFile;
  });
  execFileSync(MAGICK_BIN, [...pngFiles, ...PNG_DETERMINISTIC_ARGS, outFile]);
}

function writeAppIcon(mark, colors, sizePx, outFile, workDir) {
  const svgText = squareSvg(mark, { sizePx, markBoxPx: ICON_MARK_BOX_PX[sizePx], fillColor: colors.mark, groundColor: colors.page });
  rasterizeSvg(svgText, outFile, workDir);
}

function ogSvg(mark, colors) {
  const font = '-apple-system,BlinkMacSystemFont,Segoe UI,sans-serif';
  const mono = 'ui-monospace,SFMono-Regular,Menlo,monospace';
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${site.openGraph.imageWidthPx}" height="${site.openGraph.imageHeightPx}" viewBox="0 0 1200 630" role="img" aria-label="${BRAND_NAME}: Metal Blockchain Validator">
	<rect width="1200" height="630" fill="${colors.page}"/>
	<g transform="translate(80 104) scale(1.5)">${markPaths(mark, colors.mark)}</g>
	<text x="200" y="152" font-family="${font}" font-size="38" font-weight="600" fill="${colors.textPrimary}">${BRAND_NAME}</text>
	<text x="200" y="192" font-family="${font}" font-size="22" fill="${colors.textSecondary}">Metal Blockchain Validator</text>
	<text x="80" y="370" font-family="${font}" font-size="56" font-weight="600" fill="${colors.textPrimary}">Open infrastructure.</text>
	<text x="80" y="440" font-family="${font}" font-size="56" font-weight="600" fill="${colors.textPrimary}">Public uptime.</text>
	<text x="80" y="550" font-family="${mono}" font-size="22" fill="${colors.textSecondary}">metal.freedom-yield.com</text>
</svg>
`;
}

function manifestIconUrl(outDir, sizePx) {
  const manifest = JSON.parse(readFileSync(join(outDir, MANIFEST_FILE), 'utf8'));
  const icon = manifest.icons.find((entry) => entry.sizes === `${sizePx}x${sizePx}` && entry.type === 'image/png');
  if (!icon) throw new Error(`manifest.json に ${sizePx}x${sizePx} の PNG のアイコンが無い`);
  return icon.src;
}

function main(outDir) {
  if (!outDir) throw new Error('使い方: node scripts/site/build-brand-assets.mjs <出力の dir>');
  const marks = { main: readBrandMark(paths.brandMarkSvg), small: readBrandMark(paths.brandMarkSmallSvg) };
  const colors = readColors();
  const ogFile = join(outDir, new URL(site.openGraph.imageUrl).pathname);
  const workDir = mkdtempSync(join(tmpdir(), 'brand-assets-'));
  try {
    writeFileSync(join(outDir, site.head.iconSvgPath), markSvg(marks.main, colors.mark));
    writeFavicon(marks, colors, join(outDir, site.head.faviconPath), workDir);
    writeAppIcon(marks.main, colors, APPLE_TOUCH_ICON_PX, join(outDir, site.head.appleTouchIconPath), workDir);
    for (const sizePx of [192, 512]) writeAppIcon(marks.main, colors, sizePx, join(outDir, manifestIconUrl(outDir, sizePx)), workDir);
    rasterizeTextSvg(ogSvg(marks.main, colors), ogFile, workDir);
  } finally {
    rmSync(workDir, { recursive: true, force: true });
  }
}

main(process.argv[2]);
