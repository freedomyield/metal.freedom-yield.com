// 開示の文を書き換えていない門。旧の <main> の文の塊が、新の <main> の本文に順に現れるかを照らす。
// 使い方: node check-site-content.mjs --old <dir> --new <dir> [--pages <slug,…>] [--changed <file>]
import { readFileSync, existsSync, readdirSync, statSync } from 'node:fs';
import { join, dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const DEFAULT_CHANGED_TEXT_FILE = join(HERE, 'changed-text.json');
const PAGE_FILE_NAME = 'index.html';
const JA_DIR_NAME = 'ja';
const HEAD_CHARS = 40;
// 中身を読まない要素。それ以外の要素の文字は全て本文に数える。
// nav（パンくず・節の目次）と aside（元のページでは全て機関向けのページの一覧の横の欄）は道案内で開示の文ではない。
// 新の nav・aside に移した文も本文に数えない（安全な側）。
const SKIPPED_ELEMENTS = ['script', 'style', 'template', 'nav', 'aside'];
// 開閉で文の塊を区切る要素。これ以外（a・span・strong など）は区切らない。
const BLOCK_ELEMENTS = new Set([
  'address', 'article', 'aside', 'blockquote', 'body', 'br', 'caption', 'dd', 'details', 'dialog', 'div',
  'dl', 'dt', 'fieldset', 'figcaption', 'figure', 'footer', 'form', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6',
  'header', 'hgroup', 'hr', 'legend', 'li', 'main', 'nav', 'ol', 'option', 'p', 'pre', 'section',
  'summary', 'table', 'tbody', 'td', 'tfoot', 'th', 'thead', 'tr', 'ul',
]);
const NAMED_ENTITIES = {
  amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ', mdash: '—', ndash: '–', hellip: '…',
  lsquo: '‘', rsquo: '’', ldquo: '“', rdquo: '”', middot: '·', copy: '©', larr: '←', rarr: '→',
};
// ブロックの境の印。ソースの改行は文の中の空白なので、境に使わない。
const BLOCK_BREAK = '\u0000';

const TAG_PATTERN = /<(\/?)([a-zA-Z][a-zA-Z0-9-]*)(?:"[^"]*"|'[^']*'|[^'">])*>/g;
const COMMENT_PATTERN = /<!--[\s\S]*?-->/g;
const ENTITY_PATTERN = /&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z][a-zA-Z0-9]*);/g;
const MAIN_PATTERN = /<main\b[^>]*>([\s\S]*)<\/main\s*>/i;

function decodeEntities(text) {
  return text.replace(ENTITY_PATTERN, (whole, body) => {
    if (body[0] === '#') {
      const code = body[1] === 'x' || body[1] === 'X' ? parseInt(body.slice(2), 16) : parseInt(body.slice(1), 10);
      return Number.isInteger(code) && code >= 0 && code <= 0x10ffff ? String.fromCodePoint(code) : whole;
    }
    return Object.hasOwn(NAMED_ENTITIES, body) ? NAMED_ENTITIES[body] : whole;
  });
}

function collapseSpaces(text) {
  return text.replace(/\s+/g, ' ').trim();
}

// <main> の中身を取り出す。無ければ null。
export function extractMainHtml(html) {
  const found = MAIN_PATTERN.exec(html);
  return found ? found[1] : null;
}

// main の中身を、ブロックの境で区切った文の塊（空白を詰め、文字参照を解いたもの）の並びにする。
export function splitIntoBlocks(mainHtml) {
  let skipUntil = null;
  let marked = '';
  let cursor = 0;
  const source = mainHtml.replace(COMMENT_PATTERN, '');
  for (const tag of source.matchAll(TAG_PATTERN)) {
    const name = tag[2].toLowerCase();
    const isClose = tag[1] === '/';
    if (skipUntil === null) marked += source.slice(cursor, tag.index);
    cursor = tag.index + tag[0].length;
    if (skipUntil !== null) {
      if (isClose && name === skipUntil) skipUntil = null;
      continue;
    }
    if (!isClose && SKIPPED_ELEMENTS.includes(name)) skipUntil = name;
    else if (BLOCK_ELEMENTS.has(name)) marked += BLOCK_BREAK;
  }
  if (skipUntil === null) marked += source.slice(cursor);
  return marked.split(BLOCK_BREAK).map((part) => collapseSpaces(decodeEntities(part))).filter((part) => part !== '');
}

// 新の塊を " " でつないだ本文の中で、塊の始まりと終わりの位置の集合。
function blockEdges(newBlocks) {
  const starts = new Set();
  const ends = new Set();
  let position = 0;
  for (const block of newBlocks) {
    starts.add(position);
    position += block.length;
    ends.add(position);
    position += 1;
  }
  return { starts, ends };
}

// cursor 以降で、text が新の塊の境で始まり境で終わる最初の位置。無ければ -1。境が分からない形（空の text）も -1。
function findAtBlockEdges(newText, text, cursor, edges) {
  if (text === '') return -1;
  for (let at = newText.indexOf(text, cursor); at >= 0; at = newText.indexOf(text, at + 1)) {
    if (edges.starts.has(at) && edges.ends.has(at + text.length)) return at;
  }
  return -1;
}

// 旧の塊の並びが、新の塊の並びを " " でつないだ本文に、新の塊の境で始まり境で終わる形で順に現れるか。
// 1 つの旧の塊が 2 つ以上の新の塊にまたがるのは許す。表の対（旧→新）で置き換わった塊も同じ境で照らす。
// 戻り値: 現れなかった旧の塊の並び。
export function findMissingBlocks(oldBlocks, newBlocks, changedEntries) {
  const newText = newBlocks.join(' ');
  const edges = blockEdges(newBlocks);
  const missing = [];
  let cursor = 0;
  for (const oldBlock of oldBlocks) {
    const at = findAtBlockEdges(newText, oldBlock, cursor, edges);
    if (at >= 0) { cursor = at + oldBlock.length; continue; }
    const pairEnd = changedEntries
      .filter((entry) => entry.old === oldBlock)
      .map((entry) => { const where = findAtBlockEdges(newText, entry.new, cursor, edges); return where < 0 ? -1 : where + entry.new.length; })
      .find((end) => end >= 0);
    if (pairEnd === undefined) missing.push(oldBlock);
    else cursor = pairEnd;
  }
  return missing;
}

function readJsonList(path) {
  const parsed = JSON.parse(readFileSync(path, 'utf8'));
  if (!Array.isArray(parsed)) throw new Error(`${path}: 配列ではない`);
  return parsed.map((entry) => ({
    page: String(entry.page ?? ''), old: collapseSpaces(String(entry.old ?? '')), new: collapseSpaces(String(entry.new ?? '')),
  })).filter((entry) => entry.old !== '' && entry.new !== '');
}

// <dir> の下の全ページの識別（"pledge"・"ja/pledge"・ホームは "index"・"ja/index"）。
function listPageIds(dir) {
  const ids = [];
  const walk = (relative) => {
    const here = join(dir, relative);
    if (existsSync(join(here, PAGE_FILE_NAME))) ids.push(relative === '' ? 'index' : relative);
    for (const name of readdirSync(here).sort()) {
      if (statSync(join(here, name)).isDirectory()) walk(relative === '' ? name : `${relative}/${name}`);
    }
  };
  walk('');
  return ids;
}

function pageFilePath(dir, pageId) {
  return join(dir, pageId === 'index' ? '' : pageId, PAGE_FILE_NAME);
}

function slugOf(pageId) {
  return pageId === `${JA_DIR_NAME}/index` ? 'index' : pageId.replace(new RegExp(`^${JA_DIR_NAME}/`), '');
}

function selectPageIds(oldDir, slugs) {
  const all = listPageIds(oldDir);
  if (slugs === null) return all;
  return all.filter((id) => slugs.includes(slugOf(id)) || slugs.includes(id));
}

function parseArgs(argv) {
  const options = { old: null, new: null, pages: null, changed: DEFAULT_CHANGED_TEXT_FILE };
  const names = { '--old': 'old', '--new': 'new', '--pages': 'pages', '--changed': 'changed' };
  for (let i = 0; i < argv.length; i += 2) {
    const key = names[argv[i]];
    if (!key || argv[i + 1] === undefined) throw new Error(`引数が正しくない: ${argv[i]}`);
    options[key] = key === 'pages' ? argv[i + 1].split(',').filter(Boolean) : resolve(argv[i + 1]);
  }
  if (!options.old || !options.new) throw new Error('--old と --new が要る');
  return options;
}

// 1 ページを照らす。戻り値: 出す行（問題の無い時は空）。
function checkPage(pageId, options, changedAll) {
  const oldFile = pageFilePath(options.old, pageId);
  const newFile = pageFilePath(options.new, pageId);
  const oldMain = extractMainHtml(readFileSync(oldFile, 'utf8'));
  if (oldMain === null) return [`${pageId}: 旧に <main> が無い`];
  if (!existsSync(newFile)) return [`${pageId}: 新のページが無い`];
  const newMain = extractMainHtml(readFileSync(newFile, 'utf8'));
  if (newMain === null) return [`${pageId}: 新に <main> が無い`];
  const entries = changedAll.filter((entry) => entry.page === pageId);
  const missing = findMissingBlocks(splitIntoBlocks(oldMain), splitIntoBlocks(newMain), entries);
  return missing.map((block) => `${pageId}: ${block.slice(0, HEAD_CHARS)}`);
}

function main() {
  const options = parseArgs(process.argv.slice(2));
  const changedAll = readJsonList(options.changed);
  const pageIds = selectPageIds(options.old, options.pages);
  if (pageIds.length === 0) { console.error('照らすページが 1 つも無い'); return 1; }
  const problems = pageIds.flatMap((pageId) => checkPage(pageId, options, changedAll));
  problems.forEach((line) => console.error(line));
  if (problems.length > 0) return 1;
  console.log(`site-content: ${pageIds.length} ページ 全ての塊が順に現れた`);
  return 0;
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try { process.exitCode = main(); } catch (error) { console.error(error.message); process.exitCode = 1; }
}
