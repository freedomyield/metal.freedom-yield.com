import en from "./i18n/en.a1b1b50a.js";
import ja from "./i18n/ja.709da65a.js";

const DICTIONARIES = Object.freeze({ en, ja });
const PLACEHOLDER = /\{(\w+)\}/g;

export function t(key, lang, values = {}) {
  if (!Object.hasOwn(DICTIONARIES, lang)) {
    throw new Error(`i18n: unsupported lang`);
  }
  const dictionary = DICTIONARIES[lang];
  if (!Object.hasOwn(dictionary, key)) {
    throw new Error(`i18n: missing key ${key} (${lang})`);
  }
  return dictionary[key].replace(PLACEHOLDER, (_match, name) => {
    if (!Object.hasOwn(values, name)) {
      throw new Error(`i18n: missing value ${name} for ${key}`);
    }
    return String(values[name]);
  });
}

export function detectLang(doc = globalThis.document) {
  const htmlLang = doc?.documentElement?.lang;
  return typeof htmlLang === "string" && htmlLang.startsWith("ja") ? "ja" : "en";
}
