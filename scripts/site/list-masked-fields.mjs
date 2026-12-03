// 使い方: node scripts/site/list-masked-fields.mjs [<schema の dir>]   （既定 public/api）
// *.schema.v*.json を読み、刻印のアカウント・署名の主体・送り主・受け取り手を表す項目の名を、
// 重ならない昇順の JSON の配列で stdout に出す。結果は constants.js の MASKED_FIELD_NAMES に写す（人が照らす）。
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { pathToFileURL } from "node:url";

const DEFAULT_SCHEMA_DIR = "public/api";
const SCHEMA_FILE_PATTERN = /\.schema\.v[0-9]+\.json$/;
// 項目の名が、署名の主体・アカウント・送り主・受け取り手を表す形（全体一致）
const MASKED_NAME_PATTERN = /^(.*_)?(actor|account|signer|sender|recipient)$|^(from|to)$/;
// 項目の description が、署名のアカウント・送り主・受け取り手を指す句
const MASKED_DESCRIPTION_PATTERN =
  /signing account|account name of the signer|source XPR account|destination XPR account/i;

function isMaskedProperty(name, definition) {
  if (MASKED_NAME_PATTERN.test(name)) return true;
  const description = definition !== null && typeof definition === "object" ? definition.description : undefined;
  return typeof description === "string" && MASKED_DESCRIPTION_PATTERN.test(description);
}

function collectFrom(node, found) {
  if (Array.isArray(node)) {
    for (const item of node) collectFrom(item, found);
    return;
  }
  if (node === null || typeof node !== "object") return;
  const properties = node.properties;
  if (properties !== null && typeof properties === "object" && !Array.isArray(properties)) {
    for (const [name, definition] of Object.entries(properties)) {
      if (isMaskedProperty(name, definition)) found.add(name);
    }
  }
  for (const child of Object.values(node)) collectFrom(child, found);
}

// schema の docs（JSON を読んだ物の配列）から、伏せる項目の名の昇順の配列を返す
export function collectMaskedFieldNames(schemaDocs) {
  if (!Array.isArray(schemaDocs)) throw new TypeError("schemaDocs must be an array");
  const found = new Set();
  for (const schema of schemaDocs) {
    if (schema === null || typeof schema !== "object") throw new TypeError("schema must be an object");
    collectFrom(schema, found);
  }
  return [...found].sort();
}

function readSchemaDocs(schemaDir) {
  const files = readdirSync(schemaDir).filter((name) => SCHEMA_FILE_PATTERN.test(name)).sort();
  if (files.length === 0) throw new Error(`no schema files in ${schemaDir}`);
  return files.map((name) => JSON.parse(readFileSync(join(schemaDir, name), "utf8")));
}

function main() {
  const schemaDir = process.argv[2] ?? DEFAULT_SCHEMA_DIR;
  process.stdout.write(`${JSON.stringify(collectMaskedFieldNames(readSchemaDocs(schemaDir)))}\n`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) main();
