// data・verify の項目の骨組み（document__entry）は部品 1 つだけ（2026-12-11 経営幹部の通達「何度も出る部品は _includes に 1 つずつ置いて呼び、写さない」）。
// <article class="document__entry"> を書くのは site/_includes/document-entry.njk だけ。ページは call で呼ぶ。
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const siteDir = fileURLToPath(new URL("../../site/", import.meta.url));
const OPEN_TAG = /<article\s+class="document__entry"/;
const PAGES = ["en/data", "ja/data", "en/verify", "ja/verify"].map((p) => siteDir + "content/" + p + ".njk");

test("document-entry.njk is the only place that opens a document entry", () => {
  const owner = readFileSync(siteDir + "_includes/document-entry.njk", "utf8");
  assert.equal(owner.match(new RegExp(OPEN_TAG, "g"))?.length, 1, "document-entry.njk の開きタグは 1 つ");
  for (const file of PAGES) assert.doesNotMatch(readFileSync(file, "utf8"), OPEN_TAG, file);
});

test("every page calls the shared document entry", () => {
  for (const file of PAGES) {
    const src = readFileSync(file, "utf8");
    assert.match(src, /\{%\s*from\s+"document-entry\.njk"\s+import\s+documentEntry/, file);
    assert.match(src, /\{%\s*call\s+documentEntry\(/, file);
  }
});
