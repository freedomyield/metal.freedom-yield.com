// 委任のページの入口（page-delegate.js）と、build した /delegate/・/404.html の試験（lane W10D）。
// 生成物の検査は環境変数 DELEGATE_OUT（build の出力の dir）がある時だけ走る。test-page-delegate.sh が必ず付ける。
import { test } from "node:test";
import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import pages from "../../site/_data/pages.js";
import site from "../../site/_data/site.js";
import { mountDelegatePage } from "../../site/assets/js/page-delegate.js";

const OUT = process.env.DELEGATE_OUT;
const DASH = "—";
const SOURCE_VALUE_COUNT = 3;
const CALC_OUT_NAMES = ["expected", "lowEnd", "highEnd", "apy", "period"];
// 全てのページの決まり（lane W03H）: head に noindex、script は GA の 2 本（site.js の値）の他に無い
const ROBOTS_NOINDEX = '<meta name="robots" content="noindex, nofollow">';
const GA_SCRIPT_SRCS = [site.analytics.gtagScriptUrl, site.analytics.gtagInitPath].sort();
// ナビは全ページで同じ（設計書 5.1a。404 も）なので、ナビの script 1 本（hash-assets 後は名にハッシュが付く）は許す
const NAV_SCRIPT_PATTERN = /^\/assets\/js\/site-nav(\.[0-9a-f]{8})?\.js$/;
// 全てのページに載る本文の数字の印（2026-12-11）
const NUMBER_MARKS_PATTERN = /^\/assets\/js\/number-marks(\.[0-9a-f]{8})?\.js$/;
const headOf = (html) => html.slice(0, html.indexOf("</head>"));

function fakeButton() {
  return { textContent: "…", dataset: {} };
}

function fakeDocument({ lang = "en", withCalc = true, withMain = true } = {}) {
  const calcRoot = { kind: "calc" };
  const buttons = [fakeButton(), fakeButton()];
  const main = { kind: "main", querySelectorAll: () => buttons };
  return {
    calcRoot, main, buttons,
    documentElement: { lang },
    querySelector(selector) {
      if (selector === "[data-reward-calc]") return withCalc ? calcRoot : null;
      if (selector === "main") return withMain ? main : null;
      return null;
    },
  };
}

test("(A) 計算機の要素に mountRewardCalculator を lang と t 付きで 1 回付ける", async () => {
  const doc = fakeDocument({ lang: "ja" });
  const calls = [];
  await mountDelegatePage(doc, {
    mountCalculator: (root, options) => calls.push({ root, options }),
    renderValues: async () => {},
  });
  assert.equal(calls.length, 1);
  assert.equal(calls[0].root, doc.calcRoot);
  assert.equal(calls[0].options.lang, "ja");
  assert.equal(typeof calls[0].options.t, "function");
});

test("(B) 数字の描き方は main と lang で呼ぶ", async () => {
  const doc = fakeDocument({ lang: "en" });
  const calls = [];
  await mountDelegatePage(doc, {
    mountCalculator: () => {},
    renderValues: async (root, lang) => { calls.push({ root, lang }); },
  });
  assert.deepEqual(calls, [{ root: doc.main, lang: "en" }]);
});

test("(C) 計算機の要素が無くても落ちず、数字は描く", async () => {
  const doc = fakeDocument({ withCalc: false });
  let mounted = 0; let rendered = 0;
  await mountDelegatePage(doc, {
    mountCalculator: () => { mounted += 1; },
    renderValues: async () => { rendered += 1; },
  });
  assert.equal(mounted, 0);
  assert.equal(rendered, 1);
});

test("(D) feed が取れない（描く部品が失敗）時は数字を「—」＋取れない印へ倒す", async () => {
  const doc = fakeDocument();
  await mountDelegatePage(doc, {
    mountCalculator: () => {},
    renderValues: async () => { throw new Error("fetch failed"); },
  });
  for (const button of doc.buttons) {
    assert.equal(button.textContent, DASH);
    assert.equal(button.dataset.sourceMissing, "true");
  }
});

test("(E) main が無くても落ちない", async () => {
  const doc = fakeDocument({ withMain: false });
  let rendered = 0;
  await mountDelegatePage(doc, {
    mountCalculator: () => {},
    renderValues: async () => { rendered += 1; },
  });
  assert.equal(rendered, 0);
});

// ---- 生成物 ----
const generated = { skip: OUT ? false : "DELEGATE_OUT が無い" };
const URL_FIELD = { en: "urlEn", ja: "urlJa" };
const STYLE_ORDER = ["reward-calculator.css", "source-drawer.css", "page-delegate.css"];

function readOut(slug, lang) {
  const page = pages.find((candidate) => candidate.slug === slug);
  const url = page[URL_FIELD[lang]];
  return readFileSync(join(OUT, url.endsWith("/") ? `${url}index.html` : url), "utf8");
}

function commonChecks(html, lang) {
  assert.ok(html.includes(`<html lang="${lang}">`), "html lang");
  assert.ok(!/<[^>]*\sstyle=/i.test(html), "インラインの style=");
  assert.ok(!/<style\b/i.test(html), "<style>");
  assert.ok(!/<script(?![^>]*\bsrc=)[^>]*>/i.test(html), "src の無い <script>");
  if (lang === "en") assert.ok(!/[\u3040-\u30ff\u3400-\u9fff\uff00-\uffef]/.test(html), "英語のページに日本語の字");
}

for (const lang of ["en", "ja"]) {
  test(`(F) /delegate/ ${lang}: 型・script・CSS の順・計算機の要素・数字は空`, generated, () => {
    const html = readOut("delegate", lang);
    commonChecks(html, lang);
    assert.ok(html.includes('<body data-theme="instrument" data-page="delegate">'));
    const marks = [
      ...STYLE_ORDER.map((name) => `<link rel="stylesheet" href="/assets/css/${name}">`),
      '<script type="module" src="/assets/js/page-delegate.js"></script>',
    ];
    const positions = marks.map((mark) => html.indexOf(mark));
    positions.forEach((position, index) => assert.ok(position >= 0, `無い: ${marks[index]}`));
    positions.forEach((position, index) => { if (index > 0) assert.ok(position > positions[index - 1], "順"); });
    assert.ok(html.includes("data-reward-calc"));
    assert.match(html, /<input[^>]*data-calc="amount"/);
    assert.match(html, /<select[^>]*data-calc="period"/);
    assert.ok(html.includes("data-calc-results"));
    assert.ok(html.includes("data-calc-hint"));
    for (const name of CALC_OUT_NAMES) assert.match(html, new RegExp(`data-calc-out="${name}"[^>]*>${DASH}<`), `calc out ${name}`);
    const buttons = [...html.matchAll(/<button[^>]*class="source-value[^"]*"[^>]*>([^<]*)<\/button>/g)];
    assert.equal(buttons.length, SOURCE_VALUE_COUNT);
    for (const [tag, inner] of buttons) {
      assert.equal(inner, DASH, "source-value の中は「—」");
      assert.match(tag, /data-source-file="validator\.json"/);
      assert.match(tag, /data-source-pointer="\/[^"]+"/);
      assert.match(tag, /data-format="[a-z]+"/);
    }
  });

  test(`(G) /delegate/ ${lang}: 手順・よくある質問が在る`, generated, () => {
    const html = readOut("delegate", lang);
    assert.ok(html.includes('<ol class="delegate-steps">'));
    assert.ok((html.match(/<details class="delegate-faq__item">/g) ?? []).length >= 4);
  });

  test(`(H) 404 ${lang}: ナビと GA の他の JS 無し・戻る道が在る・noindex の備え`, generated, () => {
    const html = readOut("404", lang);
    commonChecks(html, lang);
    assert.ok(html.includes('<body data-theme="instrument" data-page="404">'));
    const scriptSrcs = [...html.matchAll(/<script\b[^>]*>/gi)].map(([tag]) => (tag.match(/\ssrc="([^"]*)"/) ?? [])[1]);
    const navScripts = scriptSrcs.filter((src) => NAV_SCRIPT_PATTERN.test(src ?? ""));
    assert.equal(navScripts.length, 1, "404 にナビの script がちょうど 1 本在る（設計書 5.1a）");
    assert.equal(scriptSrcs.filter((src) => NUMBER_MARKS_PATTERN.test(src ?? "")).length, 1, "404 に数字の印の script がちょうど 1 本在る");
    const otherScripts = scriptSrcs.filter((src) => !NAV_SCRIPT_PATTERN.test(src ?? "") && !NUMBER_MARKS_PATTERN.test(src ?? ""));
    assert.deepEqual(otherScripts.sort(), GA_SCRIPT_SRCS, "404 に GA の 2 本・ナビ・数字の印の他の script が在る");
    for (const robotsSlug of ["404", "delegate"]) {
      assert.ok(headOf(readOut(robotsSlug, lang)).includes(ROBOTS_NOINDEX), `${robotsSlug} の head に noindex が無い（全てのページの決まり）`);
    }
    const mainHtml = html.slice(html.indexOf("<main"), html.indexOf("</main>"));
    for (const slug of ["home", "data", "selection-evidence", "subnet-readiness"]) {
      const target = pages.find((page) => page.slug === slug)[URL_FIELD[lang]];
      assert.ok(mainHtml.includes(`href="${target}"`), `404 の本文にリンクが無い: ${slug}`);
    }
  });
}

test("(I) 生成物の dir が在る", generated, () => {
  assert.ok(existsSync(join(OUT, "assets/js/page-delegate.js")));
});
