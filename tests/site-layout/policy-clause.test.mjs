// 条項の骨組みは部品 1 つだけ（2026-12-11 経営幹部の通達「何度も出る部品は _includes に 1 つずつ置いて呼び、写さない」）。
// <article class="policy__clause"> を書くのは site/_includes/policy-clause.njk だけ。risk-disclosure は policyClause を呼ぶ。
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const siteDir = fileURLToPath(new URL("../../site/", import.meta.url));
const OPEN_TAG = /<article\s+class="policy__clause"/g;
const pages = ["en", "ja"].map((lang) => siteDir + "content/" + lang + "/risk-disclosure.njk");

test("policy-clause.njk is the only place that opens a policy clause", () => {
  const owner = readFileSync(siteDir + "_includes/policy-clause.njk", "utf8");
  assert.equal(owner.match(OPEN_TAG)?.length, 1, "policy-clause.njk の開きタグは 1 つ");
  for (const file of pages) assert.equal(readFileSync(file, "utf8").match(OPEN_TAG), null, file);
});

test("risk-disclosure pages call policyClause", () => {
  for (const file of pages) {
    const src = readFileSync(file, "utf8");
    assert.match(src, /\{%\s*from\s+"policy-clause\.njk"\s+import\s+policyClause/, file);
    assert.ok((src.match(/\{%\s*call\s+policyClause\(/g) ?? []).length >= 1, file);
  }
});
