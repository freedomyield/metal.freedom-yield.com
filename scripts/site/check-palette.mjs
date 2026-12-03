// scripts/site/check-palette.mjs <tokens.css>
// Status colors vs surface: contrast >= 3:1 (WCAG 2.1 SC 1.4.11) in both themes,
// and the four status colors of a theme must differ. Anything missing or not
// #RRGGBB fails (exit 1).
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

export const MIN_CONTRAST = 3;
export const STATUS_NAMES = ["--status-good", "--status-serious", "--status-nodata", "--status-unknown"];
export const THEMES = [
  { name: "instrument", surfaceName: "--instrument-surface" },
  { name: "paper", surfaceName: "--paper-surface" },
];
const HEX6 = /^#[0-9A-Fa-f]{6}$/;

function channelLuminance(byte) {
  const c = byte / 255;
  return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
}

export function relativeLuminance(hex) {
  const [r, g, b] = [1, 3, 5].map((i) => channelLuminance(parseInt(hex.slice(i, i + 2), 16)));
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

export function contrastRatio(hexA, hexB) {
  const [hi, lo] = [relativeLuminance(hexA), relativeLuminance(hexB)].sort((x, y) => y - x);
  return (hi + 0.05) / (lo + 0.05);
}

function readThemeBlock(css, themeName) {
  const m = css.match(new RegExp(`\\[data-theme="${themeName}"\\]\\s*\\{([^}]*)\\}`));
  return m ? m[1] : null;
}

function readVariable(block, varName) {
  const m = block.match(new RegExp(`(?:^|[\\s;{])${varName}\\s*:\\s*([^;}]*)`));
  return m ? m[1].trim() : null;
}

function checkTheme(css, theme) {
  const block = readThemeBlock(css, theme.name);
  if (block === null) return [`FAIL ${theme.name} (block) missing -`];
  const surface = readVariable(block, theme.surfaceName);
  if (surface === null || !HEX6.test(surface)) {
    return [`FAIL ${theme.name} ${theme.surfaceName} ${surface ?? "missing"} -`];
  }
  const failures = [];
  const seen = new Map();
  for (const name of STATUS_NAMES) {
    const value = readVariable(block, name);
    if (value === null || !HEX6.test(value)) {
      failures.push(`FAIL ${theme.name} ${name} ${value ?? "missing"} -`);
      continue;
    }
    const ratio = contrastRatio(value, surface);
    if (ratio < MIN_CONTRAST) failures.push(`FAIL ${theme.name} ${name} ${value} ${ratio.toFixed(2)}`);
    const key = value.toUpperCase();
    if (seen.has(key)) failures.push(`FAIL ${theme.name} ${name} ${value} same-as-${seen.get(key)}`);
    else seen.set(key, name);
  }
  return failures;
}

export function checkTokens(css) {
  return THEMES.flatMap((theme) => checkTheme(css, theme));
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
  if (failures.length === 0) console.log("PASS status colors");
  return failures.length === 0 ? 0 : 1;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) process.exitCode = main(process.argv.slice(2));
