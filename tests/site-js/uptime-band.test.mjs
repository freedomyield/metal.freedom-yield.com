// 累積の稼働の線の描く部品（uptime-band.js の renderUptimeBand）の試験。偽の SVG で回す。
// 線の割り付け（buildDayStripUptimeBand）の試験は day-strip-journal.test.mjs。
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import { renderUptimeBand } from "../../site/assets/js/uptime-band.js";

const HERE = dirname(fileURLToPath(import.meta.url));
const UPTIME_BAND_PATH = join(HERE, "..", "..", "site", "assets", "js", "uptime-band.js");

function fakeSvg() {
  const makeElement = (tag) => ({ tag, attrs: {}, children: [],
    setAttribute(name, value) { this.attrs[name] = String(value); },
    replaceChildren(...nodes) { this.children = nodes; } });
  const svg = makeElement("svg");
  svg.ownerDocument = { createElementNS: (_ns, tag) => makeElement(tag) };
  return svg;
}

test("renderUptimeBand は 目安の線 1 本と segment ごとの path を作り、1 点の segment も点になる", () => {
  const svg = fakeSvg();
  renderUptimeBand(svg, { segments: [[{ x: 1, y: 2 }, { x: 3, y: 4 }], [{ x: 5, y: 6 }]], rewardLineY: 7, widthPx: 100, heightPx: 20 });
  assert.equal(svg.attrs.viewBox, "0 0 100 20");
  assert.equal(svg.children.filter((n) => n.tag === "line").length, 1);
  const paths = svg.children.filter((n) => n.tag === "path");
  assert.equal(paths.length, 2);
  assert.equal(paths[0].attrs.d, "M1 2 L3 4");
  assert.equal(paths[1].attrs.d, "M5 6 L5 6");
  assert.ok(svg.children.every((n) => !("style" in n.attrs)));
});

test("renderUptimeBand を 2 回呼んでも前の子が残らない", () => {
  const svg = fakeSvg();
  const band = { segments: [[{ x: 1, y: 2 }]], rewardLineY: 3, widthPx: 10, heightPx: 10 };
  renderUptimeBand(svg, band);
  renderUptimeBand(svg, band);
  assert.equal(svg.children.length, 2);
});

test("uptime-band.js に色の 16 進・rgb(・rgba(・hsl( が無い", () => {
  const source = readFileSync(UPTIME_BAND_PATH, "utf8");
  assert.equal(/#[0-9a-fA-F]{3,8}\b|rgba?\(|hsla?\(/.test(source), false);
});
