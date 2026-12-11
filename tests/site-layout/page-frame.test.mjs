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

// 4) 中のページの h1 の上の余白は var(--page-head-top) の 1 つだけ（2026-12-11 経営者「ページによって、メインタイトルの位置が違う」）
const HEAD_TOP = {
  "doc-document.css": ".document__head-inner",
  "doc-hub.css": ".hub__head-inner",
  "doc-policy.css": ".policy__head-inner",
  "page-network.css": ".network",
  "page-journal.css": ".journal-page",
  "page-delegate.css": ".delegate-hero",
};
test("every inner page sets the space above its title from --page-head-top", () => {
  assert.match(read("tokens.css"), /--page-head-top:\s*clamp\(/);
  for (const [file, selector] of Object.entries(HEAD_TOP)) {
    const own = blocks(read(file)).filter((b) => b.selector.split(",").map((s) => s.trim()).includes(selector));
    const top = own.filter((b) => /padding(-block-start)?:\s*var\(--page-head-top\)/.test(b.body));
    assert.ok(top.length > 0, `${file} ${selector} does not use --page-head-top`);
  }
});

// 5) 中のページの h1 の下の余白は var(--page-title-gap) の 1 つだけ（2026-12-11 経営者「タイトルに対しての余白は統一して」）
const TITLE_GAP = {
  "doc-document.css": ".document__title",
  "doc-hub.css": ".hub__title",
  "doc-policy.css": ".policy__title",
  "page-network.css": ".network__head h1",
  "page-journal.css": ".journal-page__title",
  "page-delegate.css": ".delegate-hero h1",
};
test("every inner page sets the space under its title from --page-title-gap", () => {
  assert.match(read("tokens.css"), /--page-title-gap:/);
  for (const [file, selector] of Object.entries(TITLE_GAP)) {
    const own = blocks(read(file)).filter((b) => b.selector.split(",").map((s) => s.trim()).includes(selector));
    assert.ok(own.some((b) => /margin(-block-end)?:[^;]*var\(--page-title-gap\)/.test(b.body)), `${file} ${selector} does not use --page-title-gap`);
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

// 画面の幅の切り替えは 3 つだけ（2026-12-09 経営者「画面幅もな。きちんとルール作りや」）:
//   40rem = スマホ（縦 1 列）・60rem = 2 列の並び・64rem = 上のメニューを全部並べる（site-nav だけ）。
//   書き方は範囲の形（width < X / width >= X）だけ。境の幅がどちらにも当たらないようにするため。
const ALLOWED_WIDTH_QUERIES = new Set(["(width < 40rem)", "(width < 60rem)", "(width >= 60rem)"]);
const NAV_WIDTH_QUERIES = new Set(["(width < 64rem)"]);
test("every width breakpoint is one of the three steps", async () => {
  const { readdirSync } = await import("node:fs");
  for (const file of readdirSync(cssDir).filter((f) => f.endsWith(".css"))) {
    const css = read(file).replace(/\/\*[\s\S]*?\*\//g, "");
    for (const m of css.matchAll(/@(?:media|container)\s+([^{]*)\{/g)) {
      const query = m[1].trim();
      if (!/width/.test(query)) continue;
      const allowed = file === "site-nav.css" ? NAV_WIDTH_QUERIES : ALLOWED_WIDTH_QUERIES;
      assert.ok(allowed.has(query), `${file}: ${query}`);
    }
  }
});
