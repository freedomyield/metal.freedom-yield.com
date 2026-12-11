// 台帳の項目と章の区切りは部品 1 つだけ（2026-12-11 経営幹部の通達「何度も出る部品は _includes に 1 つずつ置いて呼び、写さない」）。
// <article class="ledger__entry"> と <div class="ledger__chapter" を書くのは site/_includes/ledger-entry.njk だけ。
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const siteDir = fileURLToPath(new URL("../../site/", import.meta.url));
const ENTRY_OPEN = /<article\s+class="ledger__entry"/g;
const CHAPTER_OPEN = /<div\s+class="ledger__chapter"/g;
const pages = ["en", "ja"].map((lang) => siteDir + "content/" + lang + "/selection-evidence.njk");

test("ledger-entry.njk is the only place that opens an entry and a chapter break", () => {
  const owner = readFileSync(siteDir + "_includes/ledger-entry.njk", "utf8");
  assert.equal(owner.match(ENTRY_OPEN)?.length, 1, "項目の開きタグは 1 つ");
  assert.equal(owner.match(CHAPTER_OPEN)?.length, 1, "章の区切りの開きタグは 1 つ");
  for (const file of pages) {
    const page = readFileSync(file, "utf8");
    assert.doesNotMatch(page, new RegExp(ENTRY_OPEN.source), file);
    assert.doesNotMatch(page, new RegExp(CHAPTER_OPEN.source), file);
  }
});

test("both pages call the shared macros", () => {
  for (const file of pages) {
    const page = readFileSync(file, "utf8");
    assert.match(page, /\{%\s*from "ledger-entry\.njk" import ledgerEntry, ledgerChapter\s*%\}/, file);
    assert.equal(page.match(/\{%\s*call ledgerEntry\(/g)?.length, 14, file + " の項目");
    assert.equal(page.match(/\{\{\s*ledgerChapter\(/g)?.length, 3, file + " の章の区切り");
  }
});
