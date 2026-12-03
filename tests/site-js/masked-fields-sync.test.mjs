// 伏せる名の一覧の食い違いの門: schema から洗った一覧（list-masked-fields.mjs）と、
// 画面の constants.js の MASKED_FIELD_NAMES が同じであること。
// MASKED_CONSTANTS_PATH があれば、その constants.js を読む（壊しの試し用の写しを渡す）。
import { test } from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { resolve } from "node:path";
import { pathToFileURL } from "node:url";

const REPO_ROOT = resolve(import.meta.dirname, "../..");
const LIST_SCRIPT_PATH = resolve(REPO_ROOT, "scripts/site/list-masked-fields.mjs");
const SCHEMA_DIR_PATH = resolve(REPO_ROOT, "public/api");
const CONSTANTS_PATH = process.env.MASKED_CONSTANTS_PATH ?? resolve(REPO_ROOT, "site/assets/js/constants.js");

function listSchemaMaskedNames() {
  const stdout = execFileSync(process.execPath, [LIST_SCRIPT_PATH, SCHEMA_DIR_PATH], { encoding: "utf8" });
  return JSON.parse(stdout);
}

async function readConstantsMaskedNames() {
  const constants = await import(pathToFileURL(CONSTANTS_PATH).href);
  return [...constants.MASKED_FIELD_NAMES].sort();
}

test("MASKED_FIELD_NAMES in constants.js equals the names found in public/api schemas", async () => {
  const fromSchemas = listSchemaMaskedNames();
  const fromConstants = await readConstantsMaskedNames();
  assert.deepEqual(
    fromConstants,
    fromSchemas,
    `masked names differ\n  schemas   : ${JSON.stringify(fromSchemas)}\n  constants : ${JSON.stringify(fromConstants)}`,
  );
});
