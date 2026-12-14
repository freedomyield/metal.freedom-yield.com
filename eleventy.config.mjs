// Eleventy settings for the public site. Output goes to public/, which also
// holds data that Eleventy must never own (public/api/, public/.well-known/,
// public/status/, robots.txt), so no clean-up is configured here. llms.txt is built
// from site/content/en/llms.txt.njk (its front matter turns the page layout off).
// site/assets/css and site/assets/js are copied as they are to public/assets/.
import pages from "./site/_data/pages.js";
import i18n from "./site/_data/i18n.js";
import paths from "./site/_data/paths.js";
import commitments from "./site/_data/commitments.js";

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

// claim.* の文の {名前} を約束の正本で埋める。名前が正本に無い・数でない物は build を止める。
// （真偽の値を文にするのは辞書の言い方の側。他の鍵の {date} などはブラウザの JS が埋める）
export function fillClaimText(text, commitmentValues, key) {
  return text.replace(/\{([A-Za-z0-9_]+)\}/g, (_, name) => {
    const value = commitmentValues[name];
    if (typeof value !== "number" && typeof value !== "string") {
      throw new Error(`i18n: key "${key}" uses {${name}} which is not a number or string in commitments`);
    }
    return String(value);
  });
}

const CLAIM_KEY_PREFIX = "claim.";

// t の本体。claim. で始まる鍵だけ正本で埋め、他の鍵は辞書の値のまま返す。
export function translateText(dictionaries, commitmentValues, lang, key) {
  const text = translateKey(dictionaries, lang, key);
  return key.startsWith(CLAIM_KEY_PREFIX) ? fillClaimText(text, commitmentValues, key) : text;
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
    return translateText(i18n, commitments, this.ctx.lang, key);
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
