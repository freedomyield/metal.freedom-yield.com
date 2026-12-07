// scripts/site/check-css-vars.mjs [--tokens <path>] [<css file> ...]
// Every var(--name) in a css file must be defined in tokens.css or in the same file.
// No css file given: every site/assets/css/*.css. Prints "file:line --name" per miss and exits 1.
// An unreadable tokens file, an unreadable css file or a bad flag also exits 1.
import { readFileSync, readdirSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const SCRIPT_DIR = dirname(fileURLToPath(import.meta.url));
export const CSS_DIR = resolve(SCRIPT_DIR, "../../site/assets/css");
export const TOKENS_PATH = join(CSS_DIR, "tokens.css");
const USE_PATTERN = /var\(\s*(--[A-Za-z0-9_-]+)/g;
const DEFINITION_PATTERN = /(?:^|[\s;{])(--[A-Za-z0-9_-]+)\s*:/g;

// Blank out comments but keep newlines, so line numbers stay true.
const stripComments = (css) => css.replace(/\/\*[\s\S]*?\*\//g, (c) => c.replace(/[^\n]/g, " "));

export function collectDefinitions(css) {
  return new Set([...stripComments(css).matchAll(DEFINITION_PATTERN)].map((m) => m[1]));
}

export function findUndefinedUses(css, tokenNames) {
  const own = collectDefinitions(css);
  const misses = [];
  stripComments(css).split("\n").forEach((text, index) => {
    for (const m of text.matchAll(USE_PATTERN)) {
      if (!tokenNames.has(m[1]) && !own.has(m[1])) misses.push({ line: index + 1, name: m[1] });
    }
  });
  return misses;
}

function parseArgs(argv) {
  const files = [];
  let tokens = TOKENS_PATH;
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === "--tokens") {
      if (i + 1 >= argv.length) return null;
      tokens = argv[++i];
    } else if (argv[i].startsWith("--")) return null;
    else files.push(argv[i]);
  }
  return { tokens, files };
}

const defaultFiles = () =>
  readdirSync(CSS_DIR).filter((f) => f.endsWith(".css")).sort().map((f) => join(CSS_DIR, f));

function main(argv) {
  const args = parseArgs(argv);
  if (args === null) {
    console.error("usage: check-css-vars.mjs [--tokens <path>] [<css file> ...]");
    return 1;
  }
  let failed = false;
  try {
    const tokenNames = collectDefinitions(readFileSync(args.tokens, "utf8"));
    const files = args.files.length > 0 ? args.files : defaultFiles();
    for (const file of files) {
      for (const miss of findUndefinedUses(readFileSync(file, "utf8"), tokenNames)) {
        console.log(`${file}:${miss.line} ${miss.name}`);
        failed = true;
      }
    }
  } catch {
    console.error("FAIL cannot read tokens or css file");
    return 1;
  }
  if (!failed) console.log("PASS css vars");
  return failed ? 1 : 0;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) process.exitCode = main(process.argv.slice(2));
