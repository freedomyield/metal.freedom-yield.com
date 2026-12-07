// check-layout-select.mjs <dir> — 型の名で layout が選ばれていることを生成物で見る（lane W09Y）。
// (A) pledge は型 policy の layout（上書き無し）。(B) 型のファイルが無い本物のページ（404 の型 guide）は theme の layout（build の出力の根に在る）。
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

const root = process.argv[2];
const POLICY_MARK = 'class="policy"';
const THEME_MARK = 'data-theme="instrument"';
const CASES = [
  { file: 'pledge/index.html', mustHave: POLICY_MARK, why: '型 policy の layout が選ばれない' },
  { file: 'ja/pledge/index.html', mustHave: POLICY_MARK, why: '型 policy の layout が選ばれない' },
  { file: '404.html', mustNotHave: POLICY_MARK, mustHave: THEME_MARK, why: '型のファイルが無いのに theme の layout にならない' },
  { file: 'ja/404.html', mustNotHave: POLICY_MARK, mustHave: THEME_MARK, why: '型のファイルが無いのに theme の layout にならない' },
];
const problems = [];
for (const c of CASES) {
  let html;
  try { html = readFileSync(join(root, c.file), 'utf8'); } catch { problems.push(`${c.file}: 読めない`); continue; }
  if (c.mustHave && !html.includes(c.mustHave)) problems.push(`${c.file}: ${c.why}`);
  if (c.mustNotHave && html.includes(c.mustNotHave)) problems.push(`${c.file}: ${c.why}`);
  if (!html.includes('<html')) problems.push(`${c.file}: 土台が無い`);
}
for (const p of problems) console.error(p);
process.exit(problems.length ? 1 : 0);
