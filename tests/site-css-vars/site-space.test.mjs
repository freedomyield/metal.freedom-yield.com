// 余白の段（--space-N）の試験。余白の性質に、段に乗る値（0.25rem の倍数の rem・4 の倍数の px）の直書きが無いことを照らす。
// SITE_CSS_DIR を渡すと、その dir の写しを読む（壊しの試し用）。
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const CSS_DIR = process.env.SITE_CSS_DIR ? resolve(process.env.SITE_CSS_DIR) : resolve(HERE, "../../site/assets/css");
const SPACE_STEP_REM = 0.25;
const REM_PX = 16;
const SPACE_STEP_PX = SPACE_STEP_REM * REM_PX;
const DEFERRED_FILES = ["doc-policy.css", "doc-changelog.css", "journal.css", "source-drawer.css", "site-nav.css"];
const TOKEN_FILE = "tokens.css";
const SPACING_DECLARATION = /(^|[\s;{])((?:margin|padding)(?:-[a-z-]+)?|gap|row-gap|column-gap)\s*:\s*([^;}]+)/g;
const LENGTH_LITERAL = /^(\d*\.?\d+)(rem|px)$/;
const GRID_EPSILON = 1e-9;

const stripComments = (css) => css.replace(/\/\*[\s\S]*?\*\//g, (c) => c.replace(/[^\n]/g, " "));

function splitTopLevel(value) {
  const parts = [];
  let depth = 0;
  let current = "";
  for (const ch of value) {
    if (ch === "(") depth++;
    if (ch === ")") depth--;
    if (/\s/.test(ch) && depth === 0) {
      if (current) parts.push(current);
      current = "";
    } else current += ch;
  }
  if (current) parts.push(current);
  return parts;
}

function isOnGrid(literal) {
  const m = LENGTH_LITERAL.exec(literal);
  if (!m) return false;
  const amount = parseFloat(m[1]);
  if (amount === 0) return false;
  const steps = m[2] === "rem" ? amount / SPACE_STEP_REM : amount / SPACE_STEP_PX;
  return Math.abs(steps - Math.round(steps)) < GRID_EPSILON;
}

export function findOnGridSpacingLiterals(cssText) {
  const found = [];
  const css = stripComments(cssText);
  for (const m of css.matchAll(SPACING_DECLARATION)) {
    const line = css.slice(0, m.index + m[1].length).split("\n").length;
    for (const token of splitTopLevel(m[3])) {
      if (isOnGrid(token)) found.push({ line, property: m[2], value: token });
    }
  }
  return found;
}

const checkedFiles = () => readdirSync(CSS_DIR).filter((n) => n.endsWith(".css") && n !== TOKEN_FILE && !DEFERRED_FILES.includes(n));

test("the finder sees on-grid literals and skips off-grid ones", () => {
  const css = ".a { margin: 0 0 1.25rem; padding: 0.375rem 8px; gap: 0.5rem 1px; margin-top: 0; padding-inline: var(--space-2); margin: calc(1rem + 2px) clamp(1rem, 2vw, 2rem); }";
  assert.deepEqual(findOnGridSpacingLiterals(css).map((f) => f.value), ["1.25rem", "8px", "0.5rem"]);
});

test("the finder ignores custom properties, comments and other properties", () => {
  const css = "/* margin: 1rem */\n.a { --x-padding: 1rem; scroll-margin-top: 1rem; width: 4rem; border-radius: 1rem; }";
  assert.deepEqual(findOnGridSpacingLiterals(css), []);
});

test("the checked CSS files exist (the scan is not empty)", () => {
  assert.ok(checkedFiles().length > 10);
});

for (const name of readdirSync(CSS_DIR).filter((n) => n.endsWith(".css") && n !== TOKEN_FILE && !DEFERRED_FILES.includes(n))) {
  test(`${name}: spacing uses --space-N for on-grid values`, () => {
    const found = findOnGridSpacingLiterals(readFileSync(join(CSS_DIR, name), "utf8"));
    assert.deepEqual(found, [], `${name}: ${found.map((f) => `${f.line} ${f.property} ${f.value}`).join(", ")}`);
  });
}
