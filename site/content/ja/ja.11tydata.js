// 日本語のページの共通のデータ。front matter は slug と title だけ。型・明るさ・URL は pages.js から引く。
import pages from "../../_data/pages.js";

const lang = "ja";

function pageOf(data) {
  const page = pages.find((candidate) => candidate.slug === String(data.slug));
  if (!page) throw new Error(`pages.js has no slug "${data.slug}"`);
  return page;
}

export default {
  lang,
  eleventyComputed: {
    permalink: (data) => pageOf(data).urlJa,
    theme: (data) => pageOf(data).theme,
    type: (data) => pageOf(data).type,
    layout: (data) => `theme-${pageOf(data).theme}.njk`,
  },
};
