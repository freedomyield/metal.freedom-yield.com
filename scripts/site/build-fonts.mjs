// build-fonts.mjs <htmlDir> <fontSrcDir> <outDir>
// <htmlDir> の全 HTML（api/・status/ を除く）の本文と属性の値の字だけを残して、書体を woff2 にする。
// 出力: <outDir>/<名>.<sha256 の頭 8 字>.woff2 と、それを指す <outDir>/../css/fonts.css。
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync, readdirSync, rmSync, mkdirSync, statSync } from 'node:fs';
import { join } from 'node:path';
import subsetFont from 'subset-font';

const HASH_LENGTH = 8;
const SKIPPED_DIR_NAMES = ['api', 'status'];
const BASE_TEXT = Array.from({ length: 0x7e - 0x20 + 1 }, (_, i) => String.fromCharCode(0x20 + i)).join('');
const FONTS = [
  { name: 'mplus1', family: 'M PLUS 1', source: 'mplus1/MPLUS1[wght].ttf', weightRange: '100 900' },
  { name: 'mplus1-code', family: 'M PLUS 1 Code', source: 'mplus1code/MPLUS1Code[wght].ttf', weightRange: '100 700' },
];
const FONT_URL_PREFIX = '/assets/fonts/';
const CSS_RELATIVE_DIR = '../css';
const CSS_FILE_NAME = 'fonts.css';
const NAMED_ENTITIES = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ' };

function listHtmlFiles(root) {
  const found = [];
  for (const name of readdirSync(root).sort()) {
    const path = join(root, name);
    if (statSync(path).isDirectory()) {
      if (!SKIPPED_DIR_NAMES.includes(name)) found.push(...listHtmlFiles(path));
    } else if (name.endsWith('.html')) {
      found.push(path);
    }
  }
  return found;
}

function decodeEntities(text) {
  return text.replace(/&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);/g, (whole, body) => {
    if (body[0] === '#') {
      const code = body[1] === 'x' ? parseInt(body.slice(2), 16) : parseInt(body.slice(1), 10);
      return code > 0 && code <= 0x10ffff ? String.fromCodePoint(code) : '';
    }
    return NAMED_ENTITIES[body] ?? whole;
  });
}

// タグの名・属性の名は捨て、本文と属性の値（引用符の中）だけを返す
function textAndAttributeValues(html) {
  const parts = [];
  const withoutBlocks = html.replace(/<(script|style)\b[\s\S]*?<\/\1\s*>/gi, ' ').replace(/<!--[\s\S]*?-->/g, ' ');
  const tag = /<[^>]*>/g;
  let last = 0;
  for (const match of withoutBlocks.matchAll(tag)) {
    parts.push(withoutBlocks.slice(last, match.index));
    for (const value of match[0].matchAll(/=\s*(?:"([^"]*)"|'([^']*)')/g)) parts.push(value[1] ?? value[2]);
    last = match.index + match[0].length;
  }
  parts.push(withoutBlocks.slice(last));
  return decodeEntities(parts.join(' '));
}

function collectCharacters(htmlDir) {
  const set = new Set(BASE_TEXT);
  for (const file of listHtmlFiles(htmlDir)) {
    for (const ch of textAndAttributeValues(readFileSync(file, 'utf8'))) set.add(ch);
  }
  return Array.from(set).sort((a, b) => a.codePointAt(0) - b.codePointAt(0)).join('');
}

function removeStaleOutputs(outDir) {
  const stale = new RegExp(`^(${FONTS.map((f) => f.name).join('|')})\\.[0-9a-f]{${HASH_LENGTH}}\\.woff2$`);
  for (const name of readdirSync(outDir)) if (stale.test(name)) rmSync(join(outDir, name));
}

async function buildFontFile(font, fontSrcDir, text, outDir) {
  const source = readFileSync(join(fontSrcDir, font.source));
  const woff2 = await subsetFont(source, text, { targetFormat: 'woff2' });
  const hash = createHash('sha256').update(woff2).digest('hex').slice(0, HASH_LENGTH);
  const fileName = `${font.name}.${hash}.woff2`;
  writeFileSync(join(outDir, fileName), woff2);
  return fileName;
}

function fontFaceRule(font, fileName) {
  return [
    '@font-face {',
    `  font-family: "${font.family}";`,
    `  src: url("${FONT_URL_PREFIX}${fileName}") format("woff2");`,
    `  font-weight: ${font.weightRange};`,
    '  font-style: normal;',
    '  font-display: swap;',
    '}',
  ].join('\n');
}

async function main(argv) {
  if (argv.length !== 3) {
    console.error('usage: build-fonts.mjs <htmlDir> <fontSrcDir> <outDir>');
    return 2;
  }
  const [htmlDir, fontSrcDir, outDir] = argv;
  mkdirSync(outDir, { recursive: true });
  removeStaleOutputs(outDir);
  const text = collectCharacters(htmlDir);
  const rules = [];
  for (const font of FONTS) rules.push(fontFaceRule(font, await buildFontFile(font, fontSrcDir, text, outDir)));
  const cssDir = join(outDir, CSS_RELATIVE_DIR);
  mkdirSync(cssDir, { recursive: true });
  writeFileSync(join(cssDir, CSS_FILE_NAME), rules.join('\n\n') + '\n');
  return 0;
}

main(process.argv.slice(2)).then((code) => { process.exitCode = code; }, (error) => { console.error(error.message); process.exitCode = 1; });
