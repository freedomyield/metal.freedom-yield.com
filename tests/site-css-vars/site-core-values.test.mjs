// コアの値の試験。tokens.css の外の CSS に、font-family・font-weight の直書きと、色の直書きが無いことを照らす。
// SITE_CSS_DIR を渡すと、その dir の写しを読む（壊しの試し用）。
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const CSS_DIR = process.env.SITE_CSS_DIR ? resolve(process.env.SITE_CSS_DIR) : resolve(HERE, "../../site/assets/css");
const TOKEN_FILE = "tokens.css";
const CORE_FONT_PROPERTIES = ["font-family", "font-weight"];
const COLOR_PROPERTIES = ["color", "background", "background-color", "border(?:-[a-z-]+)?", "fill", "stroke", "outline(?:-[a-z-]+)?", "box-shadow", "text-decoration-color"];
const ALLOWED_KEYWORDS = ["transparent", "currentColor", "inherit", "none"];
const CSS_COLOR_NAMES = ("aliceblue antiquewhite aqua aquamarine azure beige bisque black blanchedalmond blue blueviolet brown burlywood cadetblue chartreuse chocolate coral cornflowerblue cornsilk crimson cyan darkblue darkcyan darkgoldenrod darkgray darkgreen darkgrey darkkhaki darkmagenta darkolivegreen darkorange darkorchid darkred darksalmon darkseagreen darkslateblue darkslategray darkslategrey darkturquoise darkviolet deeppink deepskyblue dimgray dimgrey dodgerblue firebrick floralwhite forestgreen fuchsia gainsboro ghostwhite gold goldenrod gray green greenyellow grey honeydew hotpink indianred indigo ivory khaki lavender lavenderblush lawngreen lemonchiffon lightblue lightcoral lightcyan lightgoldenrodyellow lightgray lightgreen lightgrey lightpink lightsalmon lightseagreen lightskyblue lightslategray lightslategrey lightsteelblue lightyellow lime limegreen linen magenta maroon mediumaquamarine mediumblue mediumorchid mediumpurple mediumseagreen mediumslateblue mediumspringgreen mediumturquoise mediumvioletred midnightblue mintcream mistyrose moccasin navajowhite navy oldlace olive olivedrab orange orangered orchid palegoldenrod palegreen paleturquoise palevioletred papayawhip peachpuff peru pink plum powderblue purple rebeccapurple red rosybrown royalblue saddlebrown salmon sandybrown seagreen seashell sienna silver skyblue slateblue slategray slategrey snow springgreen steelblue tan teal thistle tomato turquoise violet wheat white whitesmoke yellow yellowgreen").split(" ");
const FONT_DECLARATION = new RegExp(`(^|[\\s;{])(${CORE_FONT_PROPERTIES.join("|")})\\s*:\\s*([^;}]+)`, "g");
const COLOR_DECLARATION = new RegExp(`(^|[\\s;{])(${COLOR_PROPERTIES.join("|")})\\s*:\\s*([^;}]+)`, "g");
const COLOR_LITERAL = new RegExp(`#[0-9a-fA-F]{3,8}\\b|\\b(?:rgba?|hsla?)\\(|\\b(?:${CSS_COLOR_NAMES.join("|")})\\b`, "i");

const stripComments = (css) => css.replace(/\/\*[\s\S]*?\*\//g, (c) => c.replace(/[^\n]/g, " "));
const lineAt = (css, index) => css.slice(0, index).split("\n").length;
// var(...) の中身（フォールバックを含む）は変数の名前の側で守るので、値から var(...) を除いて調べる
const withoutVars = (value) => value.replace(/var\((?:[^()]|\([^()]*\))*\)/g, " ");

export function findCoreValueLiterals(cssText) {
  const found = [];
  const css = stripComments(cssText);
  for (const m of css.matchAll(FONT_DECLARATION)) {
    const rest = withoutVars(m[3]).trim();
    if (rest !== "" && rest !== "inherit") found.push({ line: lineAt(css, m.index + m[1].length), property: m[2], value: m[3].trim() });
  }
  for (const m of css.matchAll(COLOR_DECLARATION)) {
    const rest = withoutVars(m[3]).replace(new RegExp(`\\b(?:${ALLOWED_KEYWORDS.join("|")})\\b`, "gi"), " ");
    if (COLOR_LITERAL.test(rest)) found.push({ line: lineAt(css, m.index + m[1].length), property: m[2], value: m[3].trim() });
  }
  return found;
}

const checkedFiles = () => readdirSync(CSS_DIR).filter((n) => n.endsWith(".css") && n !== TOKEN_FILE);

test("the finder catches literal font and colour values", () => {
  const css = ".a { font-weight: 600; font-family: serif; color: #333; background: rgb(1,2,3); border: 1px solid red; fill: hsl(0 0% 0%); }";
  assert.deepEqual(findCoreValueLiterals(css).map((f) => f.property), ["font-weight", "font-family", "color", "background", "border", "fill"]);
});

test("the finder lets variables and the allowed keywords through", () => {
  const css = ".a { font-weight: var(--weight-body); font-family: var(--font-sans); font-weight: inherit; color: currentColor; background: transparent; border: 1px solid var(--color-line); stroke: none; outline: 2px solid var(--color-accent-solid); box-shadow: 0 0 0 1px var(--color-line); }";
  assert.deepEqual(findCoreValueLiterals(css), []);
});

test("the checked CSS files exist (the scan is not empty)", () => {
  assert.ok(checkedFiles().length > 10);
});

for (const name of readdirSync(CSS_DIR).filter((n) => n.endsWith(".css") && n !== TOKEN_FILE)) {
  test(`${name}: font and colour values come from variables`, () => {
    const found = findCoreValueLiterals(readFileSync(join(CSS_DIR, name), "utf8"));
    assert.deepEqual(found, [], `${name}: ${found.map((f) => `${f.line} ${f.property} ${f.value}`).join(", ")}`);
  });
}
