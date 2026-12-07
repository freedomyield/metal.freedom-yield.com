// Eleventy settings for the public site. Output goes to public/, which also
// holds data that Eleventy must never own (public/api/, public/.well-known/,
// public/status/, robots.txt, llms.txt), so no clean-up is configured here.
// The copy of site/assets/ into public/assets/ is added together with the
// first generated page (the page-move lanes), not here.
import pages from "./site/_data/pages.js";
import i18n from "./site/_data/i18n.js";

const URL_FIELD_BY_LANG = { en: "urlEn", ja: "urlJa" };

// 辞書を引く。無い言語・無い鍵は build を止める（他の言語の辞書へは落ちない）。
export function translateKey(dictionaries, lang, key) {
  const dictionary = dictionaries[lang];
  if (!dictionary) throw new Error(`i18n: no dictionary for lang "${lang}" (key "${key}")`);
  if (!Object.hasOwn(dictionary, key)) throw new Error(`i18n: missing key "${key}" for lang "${lang}"`);
  return dictionary[key];
}

export function findPageBySlug(pageList, slug) {
  const page = pageList.find((candidate) => candidate.slug === String(slug));
  if (!page) throw new Error(`pages: unknown slug "${slug}"`);
  return page;
}

export function pageUrlFor(pageList, slug, lang) {
  const field = URL_FIELD_BY_LANG[lang];
  if (!field) throw new Error(`pages: unknown lang "${lang}"`);
  return findPageBySlug(pageList, slug)[field];
}

export default function (eleventyConfig) {
  eleventyConfig.addFilter("t", function (key) {
    return translateKey(i18n, this.ctx.lang, key);
  });
  eleventyConfig.addFilter("pageBySlug", (slug) => findPageBySlug(pages, slug));
  // pageUrl(slug) は今のページの言語の URL。pageUrl(slug, "ja") は言語を指す。
  eleventyConfig.addFilter("pageUrl", function (slug, lang) {
    return pageUrlFor(pages, slug, lang ?? this.ctx.lang);
  });
  return {
    dir: {
      input: "site",
      output: "public",
      includes: "_includes",
      layouts: "_layouts",
      data: "_data",
    },
    templateFormats: ["njk", "md"],
  };
}
