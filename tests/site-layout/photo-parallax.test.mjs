// 写真は全てパララックスで動く（2026-12-09 経営者「写真がある場合は、パララックスで動きをつけて」）。
// 組み上がった public/ の全てのページを読み、(1) 写真の帯の img は全て data-parallax を持つ
// (2) 写真のあるページは全て、視差の入口（site-parallax.*.js）を読み込む、を確かめる。
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync, statSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const publicDir = fileURLToPath(new URL("../../public/", import.meta.url));

function htmlFiles(dir) {
  return readdirSync(dir).flatMap((name) => {
    const path = join(dir, name);
    if (statSync(path).isDirectory()) return name === "api" || name === "assets" ? [] : htmlFiles(path);
    return name.endsWith(".html") ? [path] : [];
  });
}

const pagesWithPhotos = htmlFiles(publicDir).filter((path) => readFileSync(path, "utf8").includes("photo-band__img"));

test("the site has pages with photos to check", () => {
  assert.ok(pagesWithPhotos.length >= 5, String(pagesWithPhotos.length));
});

test("every photo band image moves with parallax", () => {
  for (const path of pagesWithPhotos) {
    const imgs = readFileSync(path, "utf8").match(/<img class="photo-band__img"[^>]*>/g) ?? [];
    assert.ok(imgs.length > 0, path);
    for (const img of imgs) assert.match(img, /\sdata-parallax="0\.\d+"/, path);
  }
});

test("every page with a photo loads the site-wide parallax entry", () => {
  for (const path of pagesWithPhotos) {
    assert.match(readFileSync(path, "utf8"), /<script type="module" src="\/assets\/js\/site-parallax\.[0-9a-f]+\.js"><\/script>/, path);
  }
});
