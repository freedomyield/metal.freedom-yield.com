// scripts/site/check-palette.mjs <tokens.css>
// The four state colors (--glow --ember --nodata --unconfirmed) of the instrument block:
//   1. each is #RRGGBB and has contrast >= 3:1 against --ground-deep (WCAG 2.1 SC 1.4.11)
//   2. every pair is told apart for normal vision (OKLab dE x100 >= 15)
//   3. every pair is told apart under protan and deutan simulation (dE x100 >= 8)
// Brightness range and chroma floor are not gated (design 6.2: records only).
// Anything missing or not #RRGGBB fails (exit 1).
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

export const MIN_CONTRAST = 3;
export const MIN_NORMAL_DELTA = 15;
export const MIN_CVD_DELTA = 8;
export const GROUND_NAME = "--ground-deep";
export const STATE_NAMES = ["--glow", "--ember", "--nodata", "--unconfirmed"];
const BLOCK_THEME = "instrument";
const HEX6 = /^#[0-9A-Fa-f]{6}$/;

// Machado, Oliveira & Fernandes (2009), severity 1.0, linear RGB.
const CVD_MATRICES = {
  protan: [[0.152286, 1.052583, -0.204868], [0.114503, 0.786281, 0.099216], [-0.003882, -0.048116, 1.051998]],
  deutan: [[0.367322, 0.860646, -0.227968], [0.280085, 0.672501, 0.047413], [-0.01182, 0.04294, 0.968881]],
};

const toByte = (hex, i) => parseInt(hex.slice(i, i + 2), 16);
const toLinear = (byte) => {
  const c = byte / 255;
  return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
};
const linearRgb = (hex) => [1, 3, 5].map((i) => toLinear(toByte(hex, i)));
const clamp01 = (x) => Math.max(0, Math.min(1, x));

export function relativeLuminance(hex) {
  const [r, g, b] = linearRgb(hex);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

export function contrastRatio(hexA, hexB) {
  const [hi, lo] = [relativeLuminance(hexA), relativeLuminance(hexB)].sort((x, y) => y - x);
  return (hi + 0.05) / (lo + 0.05);
}

function toOklab([r, g, b]) {
  const l = Math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
  const m = Math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
  const s = Math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
  return [
    0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s,
    1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s,
    0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s,
  ];
}

function simulate(rgb, kind) {
  return CVD_MATRICES[kind].map((row) => clamp01(row[0] * rgb[0] + row[1] * rgb[1] + row[2] * rgb[2]));
}

export function colorDistance(hexA, hexB, kind = null) {
  const [a, b] = [hexA, hexB].map((hex) => toOklab(kind ? simulate(linearRgb(hex), kind) : linearRgb(hex)));
  return 100 * Math.hypot(a[0] - b[0], a[1] - b[1], a[2] - b[2]);
}

function readBlock(css, themeName) {
  const m = css.match(new RegExp(`[^{}]*\\[data-theme="${themeName}"\\][^{}]*\\{([^}]*)\\}`));
  return m ? m[1] : null;
}

function readVariable(block, varName) {
  const m = block.match(new RegExp(`(?:^|[\\s;{])${varName}\\s*:\\s*([^;}]*)`));
  return m ? m[1].trim() : null;
}

function readHex(block, name) {
  const value = readVariable(block, name);
  return value !== null && HEX6.test(value) ? { value } : { value, bad: true };
}

function checkPairs(colors) {
  const failures = [];
  for (let i = 0; i < colors.length; i++) {
    for (let j = i + 1; j < colors.length; j++) {
      const [a, b] = [colors[i], colors[j]];
      const normal = colorDistance(a.value, b.value);
      if (normal < MIN_NORMAL_DELTA) failures.push(`FAIL ${a.name}/${b.name} ${a.value}/${b.value} normal ${normal.toFixed(1)}`);
      for (const kind of Object.keys(CVD_MATRICES)) {
        const d = colorDistance(a.value, b.value, kind);
        if (d < MIN_CVD_DELTA) failures.push(`FAIL ${a.name}/${b.name} ${a.value}/${b.value} cvd-${kind} ${d.toFixed(1)}`);
      }
    }
  }
  return failures;
}

export function checkTokens(css) {
  const block = readBlock(css, BLOCK_THEME);
  if (block === null) return [`FAIL ${BLOCK_THEME} (block) missing -`];
  const ground = readHex(block, GROUND_NAME);
  if (ground.bad) return [`FAIL ${GROUND_NAME} ${ground.value ?? "missing"} -`];
  const failures = [];
  const colors = [];
  for (const name of STATE_NAMES) {
    const color = readHex(block, name);
    if (color.bad) {
      failures.push(`FAIL ${name} ${color.value ?? "missing"} -`);
      continue;
    }
    const ratio = contrastRatio(color.value, ground.value);
    if (ratio < MIN_CONTRAST) failures.push(`FAIL ${name} ${color.value} contrast ${ratio.toFixed(2)}`);
    colors.push({ name, value: color.value });
  }
  return [...failures, ...checkPairs(colors)];
}

function main(argv) {
  if (argv.length !== 1) {
    console.error("usage: check-palette.mjs <tokens.css>");
    return 1;
  }
  let css;
  try {
    css = readFileSync(argv[0], "utf8");
  } catch {
    console.error("FAIL cannot read tokens file");
    return 1;
  }
  const failures = checkTokens(css);
  failures.forEach((line) => console.log(line));
  if (failures.length === 0) console.log("PASS state colors");
  return failures.length === 0 ? 0 : 1;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) process.exitCode = main(process.argv.slice(2));
