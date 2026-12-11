// check-home-output.mjs <build の出力の dir> <repo の根> — ホーム（/ と /ja/）の生成物を照らす（lane W10H・W13H）。
// lang・theme・JS と CSS・部品の付け先・数字の箱は「—」だけ・写真の alt と道・日本語なし・インラインなし。失敗は 場所: 理由 だけ。
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { pathToFileURL } from "node:url";

const [out, root] = process.argv.slice(2);
const { HOME_SELECTORS, ART_BINDINGS } = await import(pathToFileURL(join(root, "site/assets/js/page-home.js")).href);
const paths = (await import(pathToFileURL(join(root, "site/_data/paths.js")).href)).default;
const { PHOTOS } = (await import(pathToFileURL(join(root, "site/_data/photos.js")).href)).default;
const STYLES = ["live-status.css", "source-drawer.css", "page-home.css", "home-art-record.css", "home-art-anchor.css"];
const SOURCE_VALUE_COUNT = 5;
const JA_CHARS = /[　-ヿ一-鿿＀-￯]/;
const problems = [];
// ホームに置く写真の名の正本は site/content/<lang>/index.njk（photos.byName["名"]）。ここには一覧を持たない。
const homePhotoNames = (lang) => [...readFileSync(join(root, "site/content", lang, "index.njk"), "utf8").matchAll(/photos\.byName\["([^"]+)"\]/g)].map((m) => m[1]);
const attributeOf = (tag, name) => tag.match(new RegExp(`\\s${name}="([^"]*)"`))?.[1];
const check = (condition, what) => { if (!condition) problems.push(what); };

for (const [lang, file] of [["en", "index.html"], ["ja", "ja/index.html"]]) {
  let html;
  try { html = readFileSync(join(out, file), "utf8"); } catch { problems.push(`${file}: missing`); continue; }
  check(html.includes(`<html lang="${lang}">`), `${file}: html lang`);
  check(/<body data-theme="[a-z]+" data-page="home">/.test(html), `${file}: body page`);
  check(html.includes('<script type="module" src="/assets/js/page-home.js"></script>'), `${file}: page-home.js`);
  const hrefs = [...html.matchAll(/<link rel="stylesheet" href="([^"]+)">/g)].map((m) => m[1]);
  check(JSON.stringify(hrefs.slice(-STYLES.length)) === JSON.stringify(STYLES.map((s) => `/assets/css/${s}`)), `${file}: pageStyles links in order`);
  for (const [key, selector] of Object.entries(HOME_SELECTORS)) {
    const attr = selector.replace(/^\[|\]$/g, "");
    check(new RegExp(`\\s${attr}(?=[\\s=>])`).test(html), `${file}: ${key} (${attr})`);
  }
  for (const art of Object.keys(ART_BINDINGS)) {
    check(html.includes(`data-home-art="${art}"`) && html.includes(`data-home-status="${art}"`), `${file}: art ${art}`);
  }
  const values = [...html.matchAll(/<button[^>]*class="source-value[^"]*"[^>]*>([^<]*)<\/button>/g)].map((m) => m[1]);
  check(values.length === SOURCE_VALUE_COUNT, `${file}: ${SOURCE_VALUE_COUNT} source values (found ${values.length})`);
  for (const value of values) check(value === "—", `${file}: number written in HTML: ${value}`);
  const expectedNames = homePhotoNames(lang);
  check(expectedNames.length > 0, `${file}: the home source names no photo`);
  const images = [...html.matchAll(/<img [^>]*>/g)].map((m) => m[0]);
  check(images.length === expectedNames.length, `${file}: ${expectedNames.length} photos (found ${images.length})`);
  expectedNames.forEach((name, index) => {
    const photo = PHOTOS.find((row) => row.name === name);
    if (!photo) { problems.push(`${file}: photo name not in the table: ${name}`); return; }
    const tag = images[index] ?? "";
    const largest = photo.variants[photo.variants.length - 1];
    check(attributeOf(tag, "src") === `${paths.photosUrl}${largest.file}`, `${file}: src of ${name}`);
    const srcsetUrls = (attributeOf(tag, "srcset") ?? "").split(",").map((entry) => entry.trim().split(/\s+/)[0]);
    check(JSON.stringify(srcsetUrls) === JSON.stringify(photo.variants.map((v) => `${paths.photosUrl}${v.file}`)), `${file}: srcset of ${name}`);
    check(attributeOf(tag, "alt") === (lang === "ja" ? photo.altJa : photo.altEn), `${file}: alt of ${name}`);
  });
  const captionTag = html.match(/<p[^>]*data-home-uptime-caption[^>]*>([^<]*)<\/p>/);
  check(captionTag !== null && !/external|外の/i.test(captionTag[1]), `${file}: first uptime caption names an external observation`);
  check(!html.includes("{n}") && !html.includes("{date}"), `${file}: placeholder left in HTML`);
  check(!/\sstyle=/.test(html) && !/<style[\s>]/.test(html), `${file}: inline style`);
  check(![...html.matchAll(/<script(?![^>]*\ssrc=)[^>]*>/g)].length, `${file}: inline script`);
  if (lang === "en") {
    check(!JA_CHARS.test(html.replace(/<link rel="alternate"[^>]*>/g, "")), `${file}: Japanese characters on the English page`);
  } else {
    check(JA_CHARS.test(html), `${file}: Japanese page has Japanese text`);
  }
}
for (const photo of PHOTOS) {
  for (const variant of photo.variants) {
    try { readFileSync(join(out, paths.photosUrl, variant.file)); } catch { problems.push(`${variant.file}: not copied to the output`); }
  }
}
if (problems.length > 0) { problems.forEach((problem) => console.log(`  ${problem}`)); process.exit(1); }
console.log("home output: ok");
