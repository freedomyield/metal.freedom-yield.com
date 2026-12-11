// 節の骨組みは部品 1 つだけ（2026-12-11 経営幹部の通達「何度も出る部品は _includes に 1 つずつ置いて呼び、写さない」）。
// <h2 class="policy__section-title"> を書くのは site/_includes/page-section.njk だけ。4 ページ（en・ja）は pageSection を呼ぶ。
// 移す前の節の数: security-posture 6・risk-disclosure 2・reference-architecture 9・subnet-pilot 6。
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const siteDir = fileURLToPath(new URL("../../site/", import.meta.url));
const H2_TAG = /class="policy__section-title"/g;
const sectionCounts = { "security-posture": 6, "risk-disclosure": 2, "reference-architecture": 9, "subnet-pilot": 6 };
const pages = Object.entries(sectionCounts).flatMap(([name, count]) =>
  ["en", "ja"].map((lang) => ({ file: siteDir + "content/" + lang + "/" + name + ".njk", count })));

test("page-section.njk is the only place that writes the section h2", () => {
  const owner = readFileSync(siteDir + "_includes/page-section.njk", "utf8");
  assert.equal(owner.match(H2_TAG)?.length, 1, "page-section.njk の h2 は 1 つ");
  for (const { file } of pages) assert.equal(readFileSync(file, "utf8").match(H2_TAG), null, file);
});

test("pages call pageSection once per section, ids matching the front matter", () => {
  for (const { file, count } of pages) {
    const src = readFileSync(file, "utf8");
    assert.match(src, /\{%\s*from\s+"page-section\.njk"\s+import\s+pageSection/, file);
    const ids = [...src.matchAll(/\{%\s*call\s+pageSection\("([^"]+)"/g)].map((m) => m[1]);
    const fmIds = [...src.matchAll(/^\s+- \{ id: ([\w-]+),/gm)].map((m) => m[1]);
    assert.equal(ids.length, count, file);
    assert.deepEqual(ids, fmIds, file);
    assert.equal((src.match(/\{%\s*endcall\s*%\}/g) ?? []).length >= count, true, file);
  }
});
