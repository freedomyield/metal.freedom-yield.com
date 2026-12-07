// 2 つの言語のページの共通のデータ（permalink・theme・type・layout）を 1 か所で作る。
// layout は site/_layouts/<type>.njk が在ればそれ、無ければ theme-<theme>.njk。在るかは読み込みの時に 1 回だけ見る。
import { existsSync } from "node:fs";
import { fileURLToPath } from "node:url";
import pages from "../_data/pages.js";

const LAYOUTS_DIR = fileURLToPath(new URL("../_layouts/", import.meta.url));
const URL_FIELD = { en: "urlEn", ja: "urlJa" };

function pageOf(data) {
  const page = pages.find((candidate) => candidate.slug === String(data.slug));
  if (!page) throw new Error(`pages.js has no slug "${data.slug}"`);
  return page;
}

function layoutOf(page) {
  const typeLayout = `${page.type}.njk`;
  return existsSync(`${LAYOUTS_DIR}${typeLayout}`) ? typeLayout : `theme-${page.theme}.njk`;
}

export function buildPageData(lang) {
  const urlField = URL_FIELD[lang];
  if (!urlField) throw new Error(`unknown lang "${lang}"`);
  return {
    lang,
    eleventyComputed: {
      permalink: (data) => pageOf(data)[urlField],
      theme: (data) => pageOf(data).theme,
      type: (data) => pageOf(data).type,
      layout: (data) => layoutOf(pageOf(data)),
    },
  };
}
