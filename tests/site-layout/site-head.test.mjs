// 頭（header）は部品 1 つだけ（2026-12-11 経営幹部の通達「header・footer などの何度も出る部品は _includes に 1 つずつ置いて呼び、写さない」）。
// <header class="site-head ...> を書くのは site/_includes/site-head.njk だけ。layout と本文は include で呼ぶ。
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { fileURLToPath } from "node:url";

const siteDir = fileURLToPath(new URL("../../site/", import.meta.url));
const OPEN_TAG = /<header\s+class="site-head/;
const njkFiles = (dir) => readdirSync(siteDir + dir, { recursive: true }).filter((f) => f.endsWith(".njk")).map((f) => siteDir + dir + "/" + f);

test("site-head.njk is the only place that opens the site head", () => {
  const owner = readFileSync(siteDir + "_includes/site-head.njk", "utf8");
  assert.equal(owner.match(new RegExp(OPEN_TAG, "g"))?.length, 1, "site-head.njk の開きタグは 1 つ");
  for (const file of [...njkFiles("_layouts"), ...njkFiles("content")]) assert.doesNotMatch(readFileSync(file, "utf8"), OPEN_TAG, file);
});

test("both themes call the shared site head", () => {
  for (const name of ["theme-instrument.njk", "theme-paper.njk"]) {
    assert.match(readFileSync(siteDir + "_layouts/" + name, "utf8"), /\{%\s*include\s+"site-head\.njk"\s*%\}/, name);
  }
});
