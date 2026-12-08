// hash-assets.mjs <dir>
// <dir>/assets/{css,js}/ の .css・.js と <dir>/assets/photos/ の .webp を <名>.<sha256 の頭 8 字>.<拡張子> に替え、
// <dir> の下の全 HTML の src・href・srcset（カンマ区切りの複数の URL）と、JS の import／export from の指定子を書き換える。
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync, readdirSync, rmSync, statSync } from 'node:fs';
import { join, dirname, relative, resolve, posix } from 'node:path';

const ASSET_DIRS = ['assets/css', 'assets/js'];
const PHOTO_DIR = 'assets/photos';
const PHOTO_EXTENSION = '.webp';
const ASSET_EXTENSIONS = ['.css', '.js'];
const SKIPPED_DIR_NAMES = ['vendor', 'api'];
const HASH_LENGTH = 8;
const HASHED_NAME = new RegExp(`^(.+)\\.[0-9a-f]{${HASH_LENGTH}}(\\.(?:css|js|webp))$`);
const IMPORT_SPECIFIER = /(\b(?:import|export)\b[^'"`;]*?\bfrom\s*|\bimport\s*\(?\s*)(['"])([^'"]+)\2/g;
const HTML_REFERENCE = /\b(src|href)=(["'])(\/assets\/(?:css|js|photos)\/[^"'?#]+)([^"']*)\2/g;
const HTML_SRCSET = /\bsrcset=(["'])([^"']*)\1/g;
const SRCSET_URL = /\/assets\/photos\/[^\s,"']+/g;

function listFiles(root) {
  const found = [];
  let entries;
  try { entries = readdirSync(root); } catch { return found; }
  for (const name of entries.sort()) {
    const path = join(root, name);
    if (statSync(path).isDirectory()) {
      if (!SKIPPED_DIR_NAMES.includes(name)) found.push(...listFiles(path));
    } else {
      found.push(path);
    }
  }
  return found;
}

function toKey(rootDir, absPath) {
  return relative(rootDir, absPath).split('\\').join('/');
}

function hashedKey(key, content) {
  const hash = createHash('sha256').update(content).digest('hex').slice(0, HASH_LENGTH);
  const dot = key.lastIndexOf('.');
  return `${key.slice(0, dot)}.${hash}${key.slice(dot)}`;
}

function removeStaleOutputs(rootDir) {
  const files = [...ASSET_DIRS, PHOTO_DIR].flatMap((d) => listFiles(join(rootDir, d)));
  const present = new Set(files.map((f) => toKey(rootDir, f)));
  for (const file of files) {
    const key = toKey(rootDir, file);
    const match = HASHED_NAME.exec(posix.basename(key));
    if (match && present.has(posix.join(posix.dirname(key), match[1] + match[2]))) rmSync(file);
  }
}

function resolveSpecifier(specifier, fromKey, known) {
  let target;
  if (specifier.startsWith('/assets/')) target = specifier.slice(1);
  else if (specifier.startsWith('./') || specifier.startsWith('../')) target = posix.join(posix.dirname(fromKey), specifier);
  else return null;
  return known.has(target) ? target : null;
}

function dependenciesOf(source, key, known) {
  const deps = new Set();
  for (const m of source.matchAll(IMPORT_SPECIFIER)) {
    const target = resolveSpecifier(m[3], key, known);
    if (target) deps.add(target);
  }
  return [...deps];
}

function orderByDependency(sources) {
  const known = new Set(sources.keys());
  const order = [];
  const state = new Map();
  const visit = (key) => {
    if (state.get(key) === 'done') return;
    if (state.get(key) === 'visiting') throw new Error(`import の循環: ${key}`);
    state.set(key, 'visiting');
    for (const dep of dependenciesOf(sources.get(key), key, known)) visit(dep);
    state.set(key, 'done');
    order.push(key);
  };
  [...known].sort().forEach(visit);
  return order;
}

function rewriteImports(source, key, known, newKeyOf) {
  return source.replace(IMPORT_SPECIFIER, (whole, head, quote, specifier) => {
    const target = resolveSpecifier(specifier, key, known);
    if (!target) return whole;
    const base = posix.basename(newKeyOf.get(target));
    const rewritten = specifier.slice(0, specifier.lastIndexOf('/') + 1) + base;
    return `${head}${quote}${rewritten}${quote}`;
  });
}

function hashAssets(rootDir) {
  removeStaleOutputs(rootDir);
  const sources = new Map();
  for (const d of ASSET_DIRS) {
    for (const file of listFiles(join(rootDir, d))) {
      if (ASSET_EXTENSIONS.some((e) => file.endsWith(e))) sources.set(toKey(rootDir, file), readFileSync(file, 'utf8'));
    }
  }
  const known = new Set(sources.keys());
  const newKeyOf = new Map();
  for (const key of orderByDependency(sources)) {
    const content = key.endsWith('.js') ? rewriteImports(sources.get(key), key, known, newKeyOf) : sources.get(key);
    const newKey = hashedKey(key, content);
    writeFileSync(join(rootDir, newKey), content);
    rmSync(join(rootDir, key));
    newKeyOf.set(key, newKey);
  }
  return newKeyOf;
}

function hashPhotos(rootDir, newKeyOf) {
  for (const file of listFiles(join(rootDir, PHOTO_DIR))) {
    if (!file.endsWith(PHOTO_EXTENSION)) continue;
    const key = toKey(rootDir, file);
    const bytes = readFileSync(file);
    const newKey = hashedKey(key, bytes);
    writeFileSync(join(rootDir, newKey), bytes);
    rmSync(file);
    newKeyOf.set(key, newKey);
  }
}

function listHtml(rootDir) {
  const out = [];
  for (const name of readdirSync(rootDir).sort()) {
    const path = join(rootDir, name);
    if (statSync(path).isDirectory()) { if (!['assets', ...SKIPPED_DIR_NAMES].includes(name)) out.push(...listHtml(path)); }
    else if (name.endsWith('.html')) out.push(path);
  }
  return out;
}

function rewriteHtml(rootDir, newKeyOf) {
  for (const file of listHtml(rootDir)) {
    const html = readFileSync(file, 'utf8');
    const rewrittenUrl = (url) => { const newKey = newKeyOf.get(url.slice(1)); return newKey ? `/${newKey}` : url; };
    const next = html
      .replace(HTML_REFERENCE, (whole, attr, quote, path, rest) => {
        const newKey = newKeyOf.get(path.slice(1));
        return newKey ? `${attr}=${quote}/${newKey}${rest}${quote}` : whole;
      })
      .replace(HTML_SRCSET, (whole, quote, value) => `srcset=${quote}${value.replace(SRCSET_URL, rewrittenUrl)}${quote}`);
    if (next !== html) writeFileSync(file, next);
  }
}

function main(argv) {
  if (argv.length < 1) { console.error('usage: hash-assets.mjs <dir>'); return 2; }
  const rootDir = resolve(argv[0]);
  try {
    const newKeyOf = hashAssets(rootDir);
    hashPhotos(rootDir, newKeyOf);
    rewriteHtml(rootDir, newKeyOf);
  } catch (err) {
    console.error(err.message);
    return 1;
  }
  return 0;
}

process.exit(main(process.argv.slice(2)));
