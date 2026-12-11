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
// 中のページの外枠の class（幅と左右の余白は base.css の .page-frame の 1 か所。テンプレートはこの class を付けるだけ）
const FRAME_TEMPLATES = {
  "_includes/page-head.njk": ["page-head__inner"],
  "_layouts/hub.njk": ["hub__body", "hub__machine-inner"],
  "_layouts/scorecard.njk": ["scorecard__layout"],
  "_layouts/policy.njk": ["page-layout"],
  "_layouts/document.njk": ["page-layout"],
  "_layouts/changelog.njk": ["page-layout"],
  "_layouts/ledger.njk": ["page-layout"],
  "content/en/network.njk": ["network"],
  "content/ja/network.njk": ["network"],
  "content/en/journal.njk": ["journal-page__body"],
  "content/ja/journal.njk": ["journal-page__body"],
  "content/en/delegate.njk": ["delegate-terms", "delegate-section"],
  "content/ja/delegate.njk": ["delegate-terms", "delegate-section"],
  "content/en/404.njk": ["notfound"],
  "content/ja/404.njk": ["notfound"],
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

test("one shared .page-frame rule sets the frame width and the side gutter", () => {
  const own = blocks(read("base.css")).filter((b) => b.selector === ".page-frame");
  assert.equal(own.length, 1, "base.css に .page-frame は 1 つ");
  assert.match(own[0].body, /max-inline-size:\s*var\(--page-wrap\)/);
  assert.match(own[0].body, /margin-inline:\s*auto/);
  assert.match(own[0].body, /padding-inline:\s*var\(--gutter\)/);
});

test("no other stylesheet copies the frame width or the side gutter", async () => {
  const { readdirSync } = await import("node:fs");
  for (const file of readdirSync(cssDir).filter((f) => f.endsWith(".css") && f !== "base.css" && f !== "tokens.css")) {
    assert.doesNotMatch(read(file), /max-inline-size:\s*var\(--page-wrap\)/, `${file} copies the frame width`);
  }
});

test("every inner page frame element carries the page-frame class", () => {
  const siteDir = fileURLToPath(new URL("../../site/", import.meta.url));
  for (const [file, names] of Object.entries(FRAME_TEMPLATES)) {
    const html = readFileSync(siteDir + file, "utf8");
    for (const name of names) {
      const tags = [...html.matchAll(/<(?:div|section)\s+class="([^"]*)"/g)].map((m) => m[1].split(/\s+/)).filter((c) => c.includes(name));
      assert.ok(tags.length > 0, `${file} has no .${name}`);
      for (const c of tags) assert.ok(c.includes("page-frame"), `${file} .${name} lacks page-frame`);
    }
  }
});

// 4) 中のページの頭は共通の部品 1 つだけ（2026-12-11 経営者「基本的なコンポーネントのルールがないのでは？」）。
//    題の上の余白は --page-head-top、題の下の余白は --page-title-gap。どちらも page-head.css だけが使う。
//    中のページの h1 は site/_includes/page-head.njk だけが書く（ホームの hero は別の作り）。
test("the shared page head sets the space above and under every title", () => {
  const head = blocks(read("page-head.css"));
  const inner = head.filter((b) => b.selector === ".page-head__inner");
  assert.ok(inner.some((b) => /padding-block:\s*var\(--page-head-top\)/.test(b.body)), "page-head__inner の上の余白");
  const title = head.filter((b) => b.selector === ".page-head__title");
  assert.ok(title.some((b) => /margin:\s*0 0 var\(--page-title-gap\)/.test(b.body)), "page-head__title の下の余白");
});

test("no page stylesheet sets the head spacing itself", async () => {
  const { readdirSync } = await import("node:fs");
  for (const file of readdirSync(cssDir).filter((f) => f.endsWith(".css") && f !== "page-head.css" && f !== "tokens.css")) {
    assert.doesNotMatch(read(file), /--page-head-top|--page-title-gap/, file);
  }
});

test("only the shared page head writes an h1 on an inner page", async () => {
  const { readdirSync } = await import("node:fs");
  const siteDir = fileURLToPath(new URL("../../site/", import.meta.url));
  const files = [
    ...readdirSync(siteDir + "_layouts").map((f) => siteDir + "_layouts/" + f),
    ...["en", "ja"].flatMap((l) => readdirSync(siteDir + "content/" + l).filter((f) => f.endsWith(".njk")).map((f) => siteDir + "content/" + l + "/" + f)),
  ];
  for (const file of files) assert.doesNotMatch(readFileSync(file, "utf8"), /<h1\b/, file);
});

// 5) 頭の下から本文の最初の物までは --page-body-top、節の見出し（h2）の下は --section-title-gap（base.css の h2 だけ）。
//    ページの CSS は h2・節の題の字の大きさ・行の高さ・下の余白を書かない（ハブのまとまりの題と機械の帯の題は別の部品）。
const BODY_TOP = {
  "page-toc.css": ".page-layout",
  "doc-hub.css": ".hub__body",
  "page-network.css": ".network",
  "page-journal.css": ".journal-page__body",
  "page-delegate.css": ".delegate-terms",
};
test("every inner page starts its body --page-body-top under the head", () => {
  for (const [file, selector] of Object.entries(BODY_TOP)) {
    const own = blocks(read(file)).filter((b) => b.selector.split(",").map((x) => x.trim()).includes(selector));
    assert.ok(own.some((b) => /padding(-block(-start)?)?:\s*var\(--page-body-top\)/.test(b.body)), `${file} ${selector}`);
  }
});

test("only base.css sets the section heading size and the space under it", () => {
  assert.match(read("base.css"), /\nh2 \{ margin-block-end: var\(--section-title-gap\); font-size: var\(--text-lead\); \}/);
  const OWN_PARTS = new Set([".hub__group-title", ".hub__machine-title"]);
  for (const file of PAGE_FILES) {
    for (const b of blocks(read(file))) {
      const selectors = b.selector.split(",").map((x) => x.trim());
      if (!selectors.some((x) => /(\bh2\b|section-title|section__title)/.test(x)) || selectors.every((x) => OWN_PARTS.has(x))) continue;
      assert.doesNotMatch(b.body, /font-size|line-height|margin-block-end|margin-bottom|margin:/, `${file} ${b.selector}`);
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
  assert.match(base, /\nh2 \{ margin-block-end: var\(--section-title-gap\); font-size: var\(--text-lead\); \}/);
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
