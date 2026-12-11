// subnet-readiness の表の行の骨組みは部品 1 つだけ（2026-12-11 A12）。
// <tr class="scorecard__row ...> を書くのは site/_includes/scorecard-row.njk だけ。en・ja のページは scorecardRow を呼ぶ。
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const siteDir = process.env.SCORECARD_SITE_DIR ?? fileURLToPath(new URL("../../site/", import.meta.url));
const OPEN_TAG = /<tr\s+class="scorecard__row/g;
const PAGES = ["content/en/subnet-readiness.njk", "content/ja/subnet-readiness.njk"];

test("scorecard-row.njk is the only place that opens a scorecard row", () => {
  const owner = readFileSync(siteDir + "_includes/scorecard-row.njk", "utf8");
  assert.equal(owner.match(OPEN_TAG)?.length, 1, "scorecard-row.njk の開きタグは 1 つ");
  for (const page of PAGES) assert.equal(readFileSync(siteDir + page, "utf8").match(OPEN_TAG)?.length ?? 0, 0, page);
});

test("both pages call scorecardRow for all eight rows", () => {
  for (const page of PAGES) {
    const src = readFileSync(siteDir + page, "utf8");
    assert.match(src, /\{%\s*from\s+"scorecard-row\.njk"\s+import\s+scorecardRow\s*%\}/, page);
    assert.equal(src.match(/\{%\s*call\s+scorecardRow\(/g)?.length, 8, page);
  }
});
