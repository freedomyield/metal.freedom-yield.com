import { test } from "node:test";
import assert from "node:assert/strict";
import { buildPolicyOutline } from "../../site/_lib/policy-outline.js";

const EN = [
  "What it is", "Why", "The five articles", "Freedom Yield as specimen",
  "License", "Adopting it", "Contributing",
].map((title, i) => ({ id: `s${i + 1}`, title }));
const JA = [
  "これは何か", "動機", "5 つの条文", "Freedom Yield は実装例として",
  "ライセンス", "採用方法", "貢献",
].map((title, i) => ({ id: `s${i + 1}`, title }));

test("seven headings get 1. to 7. in both languages", () => {
  for (const headings of [EN, JA]) {
    const labels = buildPolicyOutline(headings).map((row) => row.sectionLabel);
    assert.deepEqual(labels, ["1.", "2.", "3.", "4.", "5.", "6.", "7."]);
  }
});

test("title and id are passed through unchanged", () => {
  for (const headings of [EN, JA]) {
    const outline = buildPolicyOutline(headings);
    assert.deepEqual(outline.map((r) => r.title), headings.map((h) => h.title));
    assert.deepEqual(outline.map((r) => r.id), headings.map((h) => h.id));
  }
});

test("section labels never use the article word in either language", () => {
  for (const headings of [EN, JA]) {
    for (const row of buildPolicyOutline(headings)) {
      assert.doesNotMatch(row.sectionLabel, /条|Article/i);
    }
  }
});

test("empty input gives an empty outline", () => {
  assert.deepEqual(buildPolicyOutline([]), []);
});

test("a missing id throws (fail closed)", () => {
  assert.throws(() => buildPolicyOutline([{ title: "x" }]));
  assert.throws(() => buildPolicyOutline([{ id: "", title: "x" }]));
  assert.throws(() => buildPolicyOutline([{ id: null, title: "x" }]));
});

test("a missing title throws; non-array input throws", () => {
  assert.throws(() => buildPolicyOutline([{ id: "a" }]));
  assert.throws(() => buildPolicyOutline(undefined));
  assert.throws(() => buildPolicyOutline(null));
});

test("a heading that already starts with a number keeps it and gets a null label", () => {
  const outline = buildPolicyOutline([
    { id: "a", title: "Intro" },
    { id: "b", title: "1. Scope" },
    { id: "c", title: "第 2 条 範囲" },
    { id: "d", title: "Article 3 Scope" },
    { id: "e", title: "Closing" },
  ]);
  assert.deepEqual(outline.map((r) => r.sectionLabel), ["1.", null, null, null, "2."]);
  assert.equal(outline[1].title, "1. Scope");
});
