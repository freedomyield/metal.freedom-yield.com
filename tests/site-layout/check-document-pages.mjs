// check-document-pages.mjs <dir> — 文書の型（lane W09D）のページ 5 つ（en と ja）の生成物を検査する。
// 型 document の layout で出ている・部品の CSS の link・目次の全ての項が本文の h2 の id を指す・頭に更新日と発行がある。
// 失敗は 場所:理由 だけを出す。1 つでも落ちたら exit 1。
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import pages from '../../site/_data/pages.js';

const URL_FIELD = { en: 'urlEn', ja: 'urlJa' };
const DOCUMENT_TYPE = 'document';
const STYLE_LINK = '<link rel="stylesheet" href="/assets/css/doc-document.css">';
const problems = [];
const fail = (where, why) => problems.push(`${where}: ${why}`);

function checkOne(root, page, lang) {
  const url = page[URL_FIELD[lang]];
  const where = `${lang}/${page.slug}`;
  let html;
  try { html = readFileSync(join(root, url, 'index.html'), 'utf8'); } catch { return fail(where, '読めない'); }
  if (!html.includes('<article class="document">')) fail(where, '型 document の layout で出ていない');
  if (html.includes('class="policy"')) fail(where, '規程の型で出ている');
  if (!html.includes(STYLE_LINK)) fail(where, 'doc-document.css の link が無い');
  if (!/<h1 class="document__title">[^<]+<\/h1>/.test(html)) fail(where, '題の h1 が無い');
  if (!/<dt>[^<]+<\/dt><dd><time datetime="\d{4}-\d{2}-\d{2}">/.test(html)) fail(where, '頭書きの更新日が無い');
  const tocIds = [...html.matchAll(/class="document__toc-link" href="#([^"]+)"/g)].map((x) => x[1]);
  if (tocIds.length === 0) fail(where, '目次の項が 0');
  for (const id of tocIds) if (!new RegExp(`<h2\\b[^>]*\\sid="${id}"`).test(html)) fail(where, `目次の #${id} を指す本文の見出しが無い`);
  const bodyH2 = (html.match(/<h2\b[^>]*\sid="part-\d+"/g) ?? []).length;
  if (bodyH2 !== tocIds.length) fail(where, `目次の項 ${tocIds.length} と本文の h2 ${bodyH2} が合わない`);
}

const root = process.argv[2];
const documentPages = pages.filter((page) => page.type === DOCUMENT_TYPE);
for (const page of documentPages) for (const lang of Object.keys(URL_FIELD)) checkOne(root, page, lang);
problems.forEach((p) => console.error(p));
console.log(`site-layout documents: ${documentPages.length * 2} pages, ${problems.length} problems`);
process.exit(problems.length === 0 && documentPages.length === 5 ? 0 : 1);
