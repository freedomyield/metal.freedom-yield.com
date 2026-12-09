// 内側のページは h1 の上に何も置かない（2026-12-09 経営者が journal の題の上の小さな文字を「勝手につけた決まり」と叱った。手本は Delegate のページ: h1 → 導入の文）。
// 決まり: home 以外の全てのページ（pages.js の slug が home でないもの × en・ja）の build の出力で、<main の開き tag から最初の <h1 までに、目に見える文字が 0。
// 安全な側に倒す: ファイルが読めない・<main が無い・main の中に <h1 が無い・調べた数が EXPECTED_PAGE_COUNT でない、は全て落とす。
// 壊しの試し用に、調べる root は環境変数 TITLE_FIRST_PUBLIC_DIR で差し替えられる。
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import pages from "../../site/_data/pages.js";

const PUBLIC_DIR = process.env.TITLE_FIRST_PUBLIC_DIR || fileURLToPath(new URL("../../public/", import.meta.url));
const EXPECTED_PAGE_COUNT = 44;
const EXCLUDED_SLUG = "home";
const SHOWN_CHARS = 60;

function outputPath(url) {
  return PUBLIC_DIR.replace(/\/$/, "") + (url.endsWith(".html") ? url : url + "index.html");
}

function readPageHtml(path) {
  try {
    return readFileSync(path, "utf8");
  } catch {
    return null;
  }
}

// main の開き tag の後から最初の h1 までの、目に見える文字。main か h1 が無ければ null。
function textBeforeTitle(html) {
  const main = /<main[\s>]/.exec(html);
  if (!main) return null;
  const afterMainTag = html.indexOf(">", main.index);
  if (afterMainTag < 0) return null;
  const rest = html.slice(afterMainTag + 1);
  const h1 = /<h1[\s>]/.exec(rest);
  if (!h1) return null;
  return rest
    .slice(0, h1.index)
    .replace(/<script[\s\S]*?<\/script>/gi, "")
    .replace(/<[^>]*>/g, "")
    .replace(/\s+/g, " ")
    .trim();
}

test("no inner page shows any text above its h1", () => {
  const failures = [];
  let checked = 0;
  for (const page of pages.filter((p) => p.slug !== EXCLUDED_SLUG)) {
    for (const [lang, url] of [["en", page.urlEn], ["ja", page.urlJa]]) {
      const label = `${lang}/${page.slug}`;
      const html = readPageHtml(outputPath(url));
      if (html === null) { failures.push(`${label}: 読めない (${outputPath(url)})`); continue; }
      const text = textBeforeTitle(html);
      if (text === null) { failures.push(`${label}: main の中に h1 が無い`); continue; }
      checked += 1;
      if (text !== "") failures.push(`${label}: ${text.slice(0, SHOWN_CHARS)}`);
    }
  }
  if (checked !== EXPECTED_PAGE_COUNT) failures.push(`調べた数が ${EXPECTED_PAGE_COUNT} でない: ${checked}`);
  assert.deepEqual(failures, []);
});
