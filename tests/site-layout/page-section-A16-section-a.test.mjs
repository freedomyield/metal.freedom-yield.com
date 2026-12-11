// 方針のページの節の骨組みは部品 1 つだけ（2026-12-11 経営幹部の通達「何度も出る部品は _includes に 1 つずつ置いて呼び、写さない」）。
// <section class="page-section" ...> と policy__section-title の h2 を書くのは site/_includes/page-section.njk だけ。対象 6 ページは pageSection を呼ぶ。
// continuity の 3 つ目の節は h2 の前に div があり形が違うので、骨組みを直に残す（残す数を下の表で固定する）。
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const siteDir = fileURLToPath(new URL("../../site/", import.meta.url));
const SECTION_OPEN = /<section\s+class="page-section"/g;
const H2_TITLE = /<h2\s+class="policy__section-title"/g;
const ownerPath = process.env.PAGE_SECTION_OWNER ?? siteDir + "_includes/page-section.njk";
const pageDir = process.env.PAGE_SECTION_CONTENT ?? siteDir + "content/";
// ページ名 → [呼ぶ数, 骨組みを直に残す数]
const pages = { commitments: [2, 0], continuity: [5, 1], decommission: [6, 0], pledge: [7, 0], incidents: [4, 0], jurisdiction: [2, 0] };
const files = Object.entries(pages).flatMap(([name, counts]) => ["en", "ja"].map((lang) => [pageDir + lang + "/" + name + ".njk", counts]));

test("page-section.njk opens the section and its title once", () => {
  const owner = readFileSync(ownerPath, "utf8");
  assert.equal(owner.match(SECTION_OPEN)?.length, 1, "部品の section の開きタグは 1 つ");
  assert.equal(owner.match(H2_TITLE)?.length, 1, "部品の h2 は 1 つ");
});

test("the six pages call pageSection and keep no copied skeleton", () => {
  for (const [file, [calls, kept]] of files) {
    const src = readFileSync(file, "utf8");
    assert.match(src, /\{%\s*from\s+"page-section\.njk"\s+import\s+pageSection/, file);
    assert.equal((src.match(/\{%\s*call\s+pageSection\(/g) ?? []).length, calls, file + " の呼ぶ数");
    assert.equal((src.match(SECTION_OPEN) ?? []).length, kept, file + " の直の section の数");
    assert.equal((src.match(H2_TITLE) ?? []).length, kept, file + " の直の h2 の数");
  }
});
