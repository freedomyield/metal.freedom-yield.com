// check-site-lang.mjs [<dir>] — 英語のページの門（設計書 C8・9 章）。
// dir（既定 public）の下の *.html のうち ja/・status/・api/ の下を除いた全て（英語のページ）について、
//   1. 注釈 <!-- --> を除いた全文に日本語の字（かな・漢字・全角形）が 1 字でもあれば FAIL
//   2. <details> の直後（空白を除く）の要素が <summary> でなければ FAIL
// 欠け・読めないファイル・html が 1 枚も無い dir は FAIL（安全側）。出力は ファイル:行 だけ（文字は出さない）。
import { readdirSync, readFileSync } from 'node:fs';
import { join, relative, sep } from 'node:path';

const DEFAULT_DIR = 'public';
const EXCLUDED_TOP_DIRS = new Set(['ja', 'status', 'api']);
const JAPANESE_CHAR = /[぀-ヿ㐀-䶿一-鿿＀-￯]/u;
const DETAILS_OPEN = /<details\b[^>]*>/gi;
const SUMMARY_NEXT = /^\s*<summary\b/i;

function stripComments(html) {
  // 注釈の中身を消し、改行だけ残す（行番号を保つ）。閉じていない注釈は末尾まで消す
  return html.replace(/<!--[\s\S]*?(-->|$)/g, (m) => m.replace(/[^\n]/g, ''));
}

function lineOf(text, index) {
  return text.slice(0, index).split('\n').length;
}

function findProblems(html) {
  const text = stripComments(html);
  const problems = [];
  text.split('\n').forEach((line, i) => {
    if (JAPANESE_CHAR.test(line)) problems.push({ line: i + 1, kind: 'japanese-char' });
  });
  for (const m of text.matchAll(DETAILS_OPEN)) {
    if (!SUMMARY_NEXT.test(text.slice(m.index + m[0].length))) {
      problems.push({ line: lineOf(text, m.index), kind: 'details-without-summary' });
    }
  }
  return problems;
}

function listEnglishHtml(root) {
  const found = [];
  const walk = (dir) => {
    for (const entry of readdirSync(dir, { withFileTypes: true })) {
      const path = join(dir, entry.name);
      const top = relative(root, path).split(sep)[0];
      if (EXCLUDED_TOP_DIRS.has(top)) continue;
      if (entry.isDirectory()) walk(path);
      else if (entry.name.endsWith('.html')) found.push(path);
    }
  };
  walk(root);
  return found.sort();
}

function main(root) {
  let files;
  try {
    files = listEnglishHtml(root);
  } catch {
    console.error(`FAIL: ${root} を読めない`);
    return 1;
  }
  if (files.length === 0) {
    console.error(`FAIL: ${root} に英語の html が 1 枚も無い`);
    return 1;
  }
  let failed = 0;
  for (const file of files) {
    let html;
    try {
      html = readFileSync(file, 'utf8');
    } catch {
      console.error(`${file}:0 読めない`);
      failed++;
      continue;
    }
    for (const p of findProblems(html)) {
      console.error(`${file}:${p.line} ${p.kind}`);
      failed++;
    }
  }
  console.log(`site-lang: ${files.length} files, ${failed} problems`);
  return failed === 0 ? 0 : 1;
}

process.exit(main(process.argv[2] ?? DEFAULT_DIR));
