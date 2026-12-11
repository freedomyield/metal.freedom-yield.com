// tests/site-layout/check-policy-head.mjs — 規程の型の頭（設計書 6.8）を nunjucks で読んで照らす（Eleventy は走らせない）。
// 使い方: node check-policy-head.mjs [型のファイル]（既定は site/_layouts/policy.njk）。壊した写しを渡して落とす時は第 1 引数に写しの道を渡す。
// 欠けた項目（version なし・publishedOn が null）は、その欄ごと出ない。出る時は 1 回ずつ。
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";
import nunjucks from "nunjucks";
import i18n from "../../site/_data/i18n.js";
import { translateKey } from "../../eleventy.config.mjs";

const here = path.dirname(fileURLToPath(import.meta.url));
const layoutPath = process.argv[2] ?? path.join(here, "../../site/_layouts/policy.njk");
const FRONT_MATTER = /^---\n[\s\S]*?\n---\n/;
const LANGS = ["en", "ja"];

let failed = 0;
const check = (name, ok, why = "") => {
  if (ok) console.log(`PASS  ${name}`);
  else { failed += 1; console.error(`FAIL  ${name}${why ? `  (${why})` : ""}`); }
};

function renderPolicy({ lang, version, publishedOn }) {
  const env = new nunjucks.Environment(new nunjucks.FileSystemLoader(path.join(here, "../../site/_includes")), { autoescape: true });
  env.addFilter("t", function (key) { return translateKey(i18n, this.ctx.lang, key); });
  env.addFilter("pageBySlug", () => ({ publishedOn }));
  const source = readFileSync(layoutPath, "utf8").replace(FRONT_MATTER, "");
  return env.renderString(source, {
    lang, slug: "pledge", title: "Head test", summary: "One line.", updated: "2026-10-29",
    version, sections: [{ id: "s1", heading: "One" }], content: "<p>body</p>",
  });
}

const headOf = (html) => html.split('<div class="page-layout">')[0];
const count = (haystack, needle) => haystack.split(needle).length - 1;
const label = (lang, key) => `<dt>${translateKey(i18n, lang, key)}</dt>`;

for (const lang of LANGS) {
  const full = headOf(renderPolicy({ lang, version: "1.2", publishedOn: "2026-11-01" }));
  check(`${lang}: 版と公開日が在る時は 1 回ずつ出る`, count(full, label(lang, "policy.version")) === 1 && count(full, label(lang, "policy.published")) === 1);
  check(`${lang}: 版の値が出る`, full.includes("<dd>1.2</dd>"));
  check(`${lang}: 最終の更新と発行は必ず出る`, count(full, label(lang, "policy.updated")) === 1 && count(full, label(lang, "policy.issuer")) === 1);

  const noVersion = headOf(renderPolicy({ lang, version: undefined, publishedOn: "2026-11-01" }));
  check(`${lang}: version が無い時 版の名が 0 回`, count(noVersion, label(lang, "policy.version")) === 0);
  check(`${lang}: version が無くても公開日は出る`, count(noVersion, label(lang, "policy.published")) === 1);

  const noDate = headOf(renderPolicy({ lang, version: "1.2", publishedOn: null }));
  check(`${lang}: publishedOn が null の時 公開日の名が 0 回`, count(noDate, label(lang, "policy.published")) === 0);

  const bare = headOf(renderPolicy({ lang, version: undefined, publishedOn: null }));
  check(`${lang}: 版も公開日も無い時 頭書きは 2 項目だけ（欄を作らない）`, count(bare, 'class="page-head__meta-item"') === 2);
  check(`${lang}: 「記載なし」を書かない`, !bare.includes("記載なし") && !bare.toLowerCase().includes("not stated"));

  const html = renderPolicy({ lang, version: "1.2", publishedOn: "2026-11-01" });
  check(`${lang}: 暗い板の飾り（paper-head__edge）が出ない`, !html.includes("paper-head__edge"));
  check(`${lang}: 施行日の欄が無い`, !/effective|施行/i.test(headOf(html)));
}

if (failed > 0) { console.error(`check-policy-head: FAIL=${failed}`); process.exit(1); }
console.log("check-policy-head: all PASS");
