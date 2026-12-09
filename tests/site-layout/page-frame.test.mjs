// 中のページの枠と見出しの決まり（2026-12-09 経営者「ページによって横幅を変える理由は？」「揃えて」）。
// 1) 中のページの外枠は全て var(--page-wrap) で幅を決める（ページごとの rem を書かない）
// 2) 見出し（h1〜h3・__title・__heading）の太さを細くしない（--weight-heading のまま）
// 3) 見出しの段は base.css の 3 つ（h1 = section-title・h2 = lead・h3 以下 = body）
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const cssDir = fileURLToPath(new URL("../../site/assets/css/", import.meta.url));
const read = (name) => readFileSync(cssDir + name, "utf8");
const FRAME_SELECTORS = {
  "doc-document.css": [".document__head-inner"],
  "doc-hub.css": [".hub__head-inner"],
  "doc-policy.css": [".policy__head-inner"],
  "page-network.css": [".network"],
  "page-journal.css": [".journal-page"],
  "page-delegate.css": [".delegate-hero"],
};
const PAGE_FILES = ["doc-document.css", "doc-hub.css", "doc-policy.css", "doc-scorecard.css", "doc-ledger.css", "page-network.css", "page-journal.css", "page-delegate.css"];

function blocks(css) {
  const out = [];
  const re = /([^{}]+)\{([^{}]*)\}/g;
  let m;
  while ((m = re.exec(css)) !== null) out.push({ selector: m[1].replace(/\/\*[\s\S]*?\*\//g, "").trim(), body: m[2] });
  return out;
}

test("tokens.css defines one page width", () => {
  assert.match(read("tokens.css"), /--page-wrap:\s*72rem;/);
});

test("every inner page frame takes its width from --page-wrap", () => {
  for (const [file, selectors] of Object.entries(FRAME_SELECTORS)) {
    const all = blocks(read(file));
    for (const selector of selectors) {
      const own = all.filter((b) => b.selector.split(",").map((s) => s.trim()).includes(selector) && /max-inline-size/.test(b.body));
      assert.ok(own.length > 0, `${file} ${selector} has no max-inline-size`);
      for (const b of own) assert.match(b.body, /max-inline-size:\s*var\(--page-wrap\)/, `${file} ${selector}`);
    }
  }
});

test("no heading on an inner page is set lighter than the heading weight", () => {
  for (const file of PAGE_FILES) {
    for (const b of blocks(read(file))) {
      if (!/(\bh[1-3]\b|__title|__heading|section-title)/.test(b.selector)) continue;
      assert.doesNotMatch(b.body, /font-weight:\s*[1-5]00\b/, `${file} ${b.selector}`);
    }
  }
});

test("base.css keeps three heading steps", () => {
  const base = read("base.css");
  assert.match(base, /\nh1 \{ font-size: var\(--text-section-title\); \}/);
  assert.match(base, /\nh2 \{ font-size: var\(--text-lead\); \}/);
  assert.match(base, /\nh3, h4, h5, h6 \{ font-size: var\(--text-body\); \}/);
});
