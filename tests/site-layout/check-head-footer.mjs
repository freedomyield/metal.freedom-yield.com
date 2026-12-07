// check-head-footer.mjs <out-dir> <old-home-html> <test-prefix> — 全ての生成ページの head と footer が旧と同じ働きを持つかを照らす（lane W03H）。
// (A) 全てのページの head に robots noindex, nofollow
// (B) 旧のホームの head の meta・link の name／property／rel の組（と GA の 2 本の script）が新しいホームに全て在る
// (C) 全てのページの footer に 3 つの外へのリンク
// (D) 全てのページにインラインの script／style が 0
// (E) 説明の meta（description・og:description・twitter:description）は 3 つ揃って在るか、揃って無い。
//     ページの文（front matter の description か summary）が在る試しのページには揃って在り、無い試しのページには無い。
//     旧の各ページの説明を front matter に写すのは各ページの lane の仕事なので、(B) はこの 3 つを数えない
// 失敗は ファイル:理由 だけを出す。1 つでも落ちたら exit 1。
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { join, relative } from 'node:path';

const ROBOTS_META = '<meta name="robots" content="noindex, nofollow">';
// 旧の footer と本文の外へのリンク（旧の HTML の値。新しい送り先を足さない）
const FOOTER_EXTERNAL_HREFS = [
  'https://explorer.metalblockchain.org/',
  'https://metalblockchain.org/',
  'https://metal.freedom-yield.com/calendar/schedule.ics',
];
// 旧の head のうち、作り直しで役を終えた物（旧の CSS と旧の JS）。href／src の一部で照らす
const RETIRED_HEAD_ASSETS = ['/styles.css', '/assets/main.js', '/assets/hero-3d/', '/assets/bg-3d.js', '/assets/vendor/leaflet/', '/assets/peer-map.js', '/assets/hero-3d-bg.svg'];
const HOME_FILE = 'index.html';
const DESCRIPTION_KEYS = ['meta:description', 'meta:og:description', 'meta:twitter:description'];
const SKIP_DIRS = new Set(['assets']);

const problems = [];
const fail = (where, why) => problems.push(`${where}: ${why}`);

function listHtmlFiles(dir) {
  return readdirSync(dir).flatMap((name) => {
    const path = join(dir, name);
    if (statSync(path).isDirectory()) return SKIP_DIRS.has(name) ? [] : listHtmlFiles(path);
    return name.endsWith('.html') ? [path] : [];
  });
}

function headOf(html) {
  const end = html.indexOf('</head>');
  return end === -1 ? '' : html.slice(0, end);
}

function attr(tag, name) {
  const match = tag.match(new RegExp(`\\s${name}="([^"]*)"`));
  return match ? match[1] : null;
}

function isRetired(tag) {
  const ref = attr(tag, 'href') ?? attr(tag, 'src') ?? '';
  return RETIRED_HEAD_ASSETS.some((part) => ref.includes(part));
}

// head の meta・link・script を「種類:名」の鍵の数にする（link の alternate は hreflang まで、script は src）
function headKeyCounts(head) {
  const counts = new Map();
  const add = (key) => counts.set(key, (counts.get(key) ?? 0) + 1);
  for (const tag of head.match(/<(meta|link|script)\b[^>]*>/gi) ?? []) {
    if (isRetired(tag)) continue;
    if (/^<meta/i.test(tag)) {
      const name = attr(tag, 'name') ?? attr(tag, 'property');
      if (name) add(`meta:${name}`);
    } else if (/^<link/i.test(tag)) {
      const rel = attr(tag, 'rel');
      if (rel && rel !== 'stylesheet') add(`link:${rel}${attr(tag, 'hreflang') ? `:${attr(tag, 'hreflang')}` : ''}`);
    } else {
      const src = attr(tag, 'src');
      if (src) add(`script:${src}`);
    }
  }
  return counts;
}

function checkHomeAgainstOld(outDir, oldHomeFile) {
  const oldCounts = headKeyCounts(headOf(readFileSync(oldHomeFile, 'utf8')));
  const newCounts = headKeyCounts(headOf(readFileSync(join(outDir, HOME_FILE), 'utf8')));
  if (oldCounts.size === 0) fail(oldHomeFile, '旧のホームの head が読めない');
  for (const [key, count] of oldCounts) {
    if (DESCRIPTION_KEYS.includes(key)) continue;
    if ((newCounts.get(key) ?? 0) < count) fail(HOME_FILE, `旧の head の ${key} が足りない（旧 ${count}・新 ${newCounts.get(key) ?? 0}）`);
  }
}

function countDescriptionKeys(head) {
  const counts = headKeyCounts(head);
  return DESCRIPTION_KEYS.filter((key) => counts.has(key)).length;
}

function checkDescriptions(outDir, file, head) {
  const where = relative(outDir, file);
  const present = countDescriptionKeys(head);
  if (present !== 0 && present !== DESCRIPTION_KEYS.length) fail(where, `説明の meta が ${present} つだけ（3 つ揃うか 0）`);
  if (DESCRIBED_FIXTURES.includes(where) && present !== DESCRIPTION_KEYS.length) fail(where, '説明を持つ試しのページに説明の meta が無い');
  if (UNDESCRIBED_FIXTURES.includes(where) && present !== 0) fail(where, '説明を持たない試しのページに説明の meta が在る');
}

function checkPage(outDir, file) {
  const html = readFileSync(file, 'utf8');
  const where = relative(outDir, file);
  checkDescriptions(outDir, file, headOf(html));
  if (!headOf(html).includes(ROBOTS_META)) fail(where, 'head に robots noindex, nofollow が無い');
  const footerStart = html.indexOf('<footer');
  const footer = footerStart === -1 ? '' : html.slice(footerStart, html.indexOf('</footer>', footerStart));
  for (const href of FOOTER_EXTERNAL_HREFS) if (!footer.includes(`href="${href}"`)) fail(where, `footer に外へのリンクが無い: ${href}`);
  if (/<[^>]*\sstyle=/i.test(html)) fail(where, 'インラインの style= がある');
  if (/<style\b/i.test(html)) fail(where, '<style> がある');
  if (/<script(?![^>]*\bsrc=)[^>]*>/i.test(html)) fail(where, 'src の無い <script> がある');
}

const [outDir, oldHomeFile, testPrefix] = process.argv.slice(2);
// test-site-layout.sh が接頭辞の下に作る試し専用のページ: sitemap の試しは description を持ち、verify の試しは持たない。本物のページは全て「3 つ揃うか 0」だけで照らす
const DESCRIBED_FIXTURES = [`${testPrefix}/sitemap/index.html`, `${testPrefix}/ja/sitemap/index.html`];
const UNDESCRIBED_FIXTURES = [`${testPrefix}/verify/index.html`, `${testPrefix}/ja/verify/index.html`];
const files = listHtmlFiles(outDir);
if (files.length === 0) fail(outDir, '生成ページが 0');
files.forEach((file) => checkPage(outDir, file));
[...DESCRIBED_FIXTURES, ...UNDESCRIBED_FIXTURES].forEach((fixture) => {
  if (!files.includes(join(outDir, fixture))) fail(fixture, '試しのページが無い');
});
checkHomeAgainstOld(outDir, oldHomeFile);
problems.forEach((p) => console.error(p));
console.log(`head-footer: ${files.length} pages, ${problems.length} problems`);
process.exit(problems.length === 0 ? 0 : 1);
