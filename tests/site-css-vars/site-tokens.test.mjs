// 設計書 6.2・6.3・6.9 の新しいトークン（W13T）の試験。site/assets/css を読むだけ。
// SITE_CSS_DIR を渡すと、その dir の写しを読む（壊しの試し用）。
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { contrastRatio } from "../../scripts/site/check-palette.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const CSS_DIR = process.env.SITE_CSS_DIR ? resolve(process.env.SITE_CSS_DIR) : resolve(HERE, "../../site/assets/css");
const MIN_TEXT_CONTRAST = 4.5;
const NARROW_WIDTH_PX = 390;
const WIDE_WIDTH_PX = 1440;
const REM_PX = 16;
const CLAMP_TOLERANCE_PX = 0.1;

const stripComments = (css) => css.replace(/\/\*[\s\S]*?\*\//g, "");
const readCss = (name) => stripComments(readFileSync(join(CSS_DIR, name), "utf8"));

function readDefinitions(css) {
  const definitions = new Map();
  for (const m of css.matchAll(/(?:^|[\s;{])(--[A-Za-z0-9_-]+)\s*:\s*([^;}]*);/g)) {
    definitions.set(m[1], [...(definitions.get(m[1]) ?? []), m[2].trim().replace(/\s+/g, " ")]);
  }
  return definitions;
}

const EXACT_TOKENS = {
  "--color-bg-page": "#FFFFFF",
  "--color-bg-quiet": "#F3F4F6",
  "--color-text-primary": "#15171C",
  "--color-text-secondary": "#565B64",
  "--color-line": "#D9DCE1",
  "--color-bar": "#C4C9D1",
  "--color-accent-solid": "#1747C7",
  "--color-accent-text": "#1747C7",
  "--font-sans": '-apple-system, BlinkMacSystemFont, "Hiragino Sans", "Hiragino Kaku Gothic ProN", "Noto Sans JP", "Yu Gothic UI", "Yu Gothic", "Meiryo", system-ui, sans-serif',
  "--font-mono": 'ui-monospace, "SF Mono", Menlo, Consolas, monospace',
  "--text-label": "0.8125rem",
  "--text-body": "1.0625rem",
  "--line-heading": "1.16",
  "--line-body": "1.7",
  "--line-lead": "1.6",
  "--tracking-heading": "-0.02em",
  "--tracking-figure": "-0.04em",
  "--weight-heading": "700",
  "--weight-figure": "600",
  "--weight-body": "400",
  "--weight-button": "600",
  "--ease-standard": "cubic-bezier(0.2, 0, 0, 1)",
  "--enter-duration": "700ms",
  "--enter-step": "100ms",
  "--focus-ring-width": "2px",
  "--focus-ring-offset": "3px",
  "--nav-height": "3.25rem",
  "--color-nav-bg": "rgb(255 255 255 / 0.78)",
  "--nav-blur": "saturate(180%) blur(20px)",
  "--color-nav-bg-solid": "#FFFFFF",
  "--nav-open-duration": "240ms",
};
const CLAMPED_TOKENS = {
  "--text-lead": [19, 24],
  "--text-section-title": [32, 56],
  "--text-hero-title": [36, 72],
  "--figure-hero": [88, 216],
  "--figure-side": [40, 64],
};
const SHARED_VALUE_TOKENS = ["--measure", "--gutter"];
const KEPT_RECORD_TOKENS = {
  "--ground-deep": "#070914",
  "--glow": "#D9F28F",
  "--glow-hot": "#FFF7CC",
  "--glow-cold": "#4C67B8",
  "--ember": "#FF8D47",
  "--nodata": "#6E7A96",
  "--unconfirmed": "#A9B9F2",
};
const OLD_TOKENS = [
  "--ground-lift", "--glass", "--paper-raised", "--paper", "--ink", "--paper-ink", "--live", "--live-dot",
  "--ink-soft", "--ink-faint", "--paper-ink-2", "--hairline", "--paper-rule", "--focus", "--paper-accent",
  "--step-0", "--step-1", "--step-2", "--step-3", "--step-4", "--step-5", "--step-6", "--step-7", "--step-8",
];
const RENAMED_ONLY_IN_VALUE = "--line-body"; // 古い名と新しい名が同じ（値だけ 1.7 に変わる）
const THEME_FILES = ["base.css", "theme-instrument.css", "theme-paper.css"];

function evaluateClampPx(value, widthPx) {
  const m = value.match(/^clamp\(\s*([\d.]+)rem\s*,\s*([\d.]+)rem\s*\+\s*([\d.]+)vw\s*,\s*([\d.]+)rem\s*\)$/);
  assert.ok(m, `clamp(<rem>, <rem> + <vw>, <rem>) の形: ${value}`);
  const [minPx, interceptPx, maxPx] = [m[1], m[2], m[4]].map((n) => Number(n) * REM_PX);
  const raw = interceptPx + (Number(m[3]) / 100) * widthPx;
  return Math.min(Math.max(raw, minPx), maxPx);
}

const definitions = readDefinitions(readCss("tokens.css"));
const only = (name) => {
  const values = definitions.get(name) ?? [];
  assert.equal(values.length, 1, `${name} は 1 回だけ定義する（今 ${values.length} 回）`);
  return values[0];
};

test("P1: 表の名が全て 1 回ずつ定義され、値が設計書のとおり", () => {
  for (const [name, want] of Object.entries(EXACT_TOKENS)) assert.equal(only(name), want, name);
  for (const name of [...Object.keys(CLAMPED_TOKENS), ...SHARED_VALUE_TOKENS]) only(name);
});

test("P1: 古い名は 1 つも定義しない", () => {
  for (const name of OLD_TOKENS.filter((n) => n !== RENAMED_ONLY_IN_VALUE)) {
    assert.equal(definitions.has(name), false, `${name} が残っている`);
  }
});

test("P1: 変えない 7 つ（記録の光の組）は今の値のまま、instrument の組に残る", () => {
  for (const [name, want] of Object.entries(KEPT_RECORD_TOKENS)) assert.equal(only(name), want, name);
  const block = readFileSync(join(CSS_DIR, "tokens.css"), "utf8").match(/[^{}]*\[data-theme="instrument"\][^{}]*\{([^}]*)\}/);
  assert.ok(block, '[data-theme="instrument"] の組が在る（門 check-palette が読む）');
  for (const name of Object.keys(KEPT_RECORD_TOKENS)) assert.ok(block[1].includes(`${name}:`), `${name} は instrument の組の中`);
  assert.equal(/\[data-theme="paper"\]/.test(readCss("tokens.css")), false, "paper の組は消す");
});

test("P2: 字・リンクの色が 2 つの地の上で 4.5:1 以上、白い字が青い面の上で 4.5:1 以上", () => {
  const color = (name) => only(name);
  for (const text of ["--color-text-primary", "--color-text-secondary", "--color-accent-text"]) {
    for (const ground of ["--color-bg-page", "--color-bg-quiet"]) {
      const ratio = contrastRatio(color(text), color(ground));
      assert.ok(ratio >= MIN_TEXT_CONTRAST, `${text} on ${ground} = ${ratio.toFixed(2)}`);
    }
  }
  const onSolid = contrastRatio("#FFFFFF", color("--color-accent-solid"));
  assert.ok(onSolid >= MIN_TEXT_CONTRAST, `white on --color-accent-solid = ${onSolid.toFixed(2)}`);
});

test("P5: 幅で変わる大きさは clamp で、幅 390 で下限・1440 で上限になる", () => {
  for (const [name, [minPx, maxPx]] of Object.entries(CLAMPED_TOKENS)) {
    const value = only(name);
    const atNarrow = evaluateClampPx(value, NARROW_WIDTH_PX);
    const atWide = evaluateClampPx(value, WIDE_WIDTH_PX);
    assert.ok(Math.abs(atNarrow - minPx) <= CLAMP_TOLERANCE_PX, `${name} 390px で ${atNarrow}（${minPx}）`);
    assert.ok(Math.abs(atWide - maxPx) <= CLAMP_TOLERANCE_PX, `${name} 1440px で ${atWide}（${maxPx}）`);
    const unclampedAtNarrow = value.match(/([\d.]+)rem \+ ([\d.]+)vw/);
    const rawNarrow = Number(unclampedAtNarrow[1]) * REM_PX + (Number(unclampedAtNarrow[2]) / 100) * NARROW_WIDTH_PX;
    assert.ok(Math.abs(rawNarrow - minPx) <= CLAMP_TOLERANCE_PX, `${name} の式そのものが 390px で下限`);
  }
});

test("base.css: 地・字・本文・焦点・skip-link・動きの止めが書かれている", () => {
  const base = readCss("base.css");
  assert.match(base, /background:\s*var\(--color-bg-page\)/);
  assert.match(base, /color:\s*var\(--color-text-primary\)/);
  assert.match(base, /font-family:\s*var\(--font-sans\)/);
  assert.match(base, /font-size:\s*var\(--text-body\)/);
  assert.match(base, /line-height:\s*var\(--line-body\)/);
  assert.match(base, /:lang\(ja\)[^{]*\{[^}]*font-feature-settings:\s*"palt"/);
  assert.equal(/(^|\})\s*body\s*\{[^}]*"palt"/.test(base), false, "palt は :lang(ja) だけ");
  assert.match(base, /text-wrap:\s*balance/);
  assert.match(base, /:lang\(ja\)[^{]*\{[^}]*word-break:\s*keep-all/);
  assert.match(base, /\.figure\s*\{[^}]*font-variant-numeric:\s*tabular-nums/);
  assert.match(base, /:focus-visible\s*\{[^}]*outline:\s*var\(--focus-ring-width\)\s+solid\s+var\(--color-accent-text\)[^}]*outline-offset:\s*var\(--focus-ring-offset\)/);
  assert.match(base, /\.skip-link/);
  assert.match(base, /(^|\})\s*html\s*\{[^}]*scroll-padding-block-start:\s*var\(--nav-height\)/);
  assert.match(base, /@media \(prefers-reduced-motion: reduce\)[\s\S]*scroll-behavior:\s*auto/);
  assert.match(base, /@media \(prefers-reduced-motion: reduce\)[\s\S]*animation-duration:\s*0\.01ms/);
});

test("地・字の 3 つの CSS: 古い名を使わず、色の値を書かない", () => {
  for (const file of THEME_FILES) {
    const css = readCss(file);
    for (const name of OLD_TOKENS.filter((n) => n !== RENAMED_ONLY_IN_VALUE)) assert.equal(css.includes(`var(${name})`), false, `${file} が ${name} を使っている`);
    assert.equal(/#[0-9A-Fa-f]{3,8}\b|rgba?\(/.test(css), false, `${file} に色の値`);
  }
});
