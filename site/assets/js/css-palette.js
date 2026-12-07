// CSS の変数（tokens.css が正本）から palette を読む。canvas と WebGL の部品へ渡す色の束を作る。
// 色の値はここに書かない。1 つでも空なら例外（色の無い絵を描かない）。
const PALETTE_KEYS = Object.freeze([
  "ink", "inkSoft", "inkFaint", "hairline", "glass", "groundDeep", "groundLift",
  "focus", "glow", "glowHot", "glowCold", "ember", "nodata", "unconfirmed",
]);

function toCssVariableName(key) {
  return "--" + key.replace(/[A-Z]/g, (c) => "-" + c.toLowerCase());
}

export function readPalette(
  element = document.documentElement,
  { getComputedStyleImpl = globalThis.getComputedStyle } = {},
) {
  const style = getComputedStyleImpl(element);
  const palette = {};
  for (const key of PALETTE_KEYS) {
    const name = toCssVariableName(key);
    const value = String(style.getPropertyValue(name) ?? "").trim();
    if (value === "") throw new Error(`css-palette: ${name} is empty`);
    palette[key] = value;
  }
  return palette;
}
