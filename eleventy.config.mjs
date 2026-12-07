// Eleventy settings for the public site. Output goes to public/, which also
// holds data that Eleventy must never own (public/api/, public/.well-known/,
// public/status/, robots.txt, llms.txt), so no clean-up is configured here.
// site/assets/css and site/assets/js are copied as they are to public/assets/.
// Fonts are not copied: scripts/site/build-fonts.mjs writes the subset woff2
// files and fonts.css into public/assets/ after the build.
import pages from "./site/_data/pages.js";
import i18n from "./site/_data/i18n.js";
import paths from "./site/_data/paths.js";

const URL_FIELD_BY_LANG = { en: "urlEn", ja: "urlJa" };
const CSS_URL_DIR = "/assets/css/";
const PAGE_STYLE_NAME = /^[A-Za-z0-9][A-Za-z0-9._-]*\.css$/;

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

// 部品の CSS の名（front matter pageStyles の 1 つ）を href にする。
// 名は assets/css の中のファイル名だけ。/・.. が入る・形が合わない物は build を止める。
export function pageStyleHref(name) {
  if (typeof name !== "string" || name.includes("..") || !PAGE_STYLE_NAME.test(name)) {
    throw new Error(`pageStyles: invalid css name ${JSON.stringify(name)}`);
  }
  return `${CSS_URL_DIR}${name}`;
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
  eleventyConfig.addFilter("pageStyleHref", pageStyleHref);
  // site/assets/ の中は部品の置き場で、ページではない（fonts/SOURCES.md を ページにしない）。
  eleventyConfig.ignores.add("site/assets/**/*.md");
  eleventyConfig.addPassthroughCopy({ "site/assets/css": "assets/css", "site/assets/js": "assets/js" });
  eleventyConfig.addPassthroughCopy({ [paths.photosDir]: paths.photosUrl.replace(/^\/|\/$/g, "") });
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
