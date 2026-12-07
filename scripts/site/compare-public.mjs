// 旧の public/（git が持つ一覧）と新しい build の出力の差を JSON で出す。
// 使い方: node scripts/site/compare-public.mjs <tracked-list> <built-dir>
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { join } from 'node:path';

const PUBLIC_PREFIX = 'public/';
const EXIT_BAD_ARGS = 2;

function fail(message) {
  process.stderr.write(`compare-public: ${message}\n`);
  process.exit(EXIT_BAD_ARGS);
}

function readTrackedList(listPath) {
  return readFileSync(listPath, 'utf8').split('\n').filter((line) => line !== '');
}

function listBuiltFiles(builtDir, relativeDir = '') {
  const found = [];
  for (const entry of readdirSync(join(builtDir, relativeDir), { withFileTypes: true })) {
    const relativePath = relativeDir === '' ? entry.name : `${relativeDir}/${entry.name}`;
    if (entry.isDirectory()) found.push(...listBuiltFiles(builtDir, relativePath));
    else found.push(PUBLIC_PREFIX + relativePath);
  }
  return found;
}

export function compareLists(trackedFiles, builtFiles) {
  const tracked = new Set(trackedFiles);
  const built = new Set(builtFiles);
  const sorted = (names) => [...names].sort();
  return {
    both: sorted(trackedFiles.filter((name) => built.has(name))),
    oldOnly: sorted(trackedFiles.filter((name) => !built.has(name))),
    newOnly: sorted(builtFiles.filter((name) => !tracked.has(name))),
  };
}

function main(args) {
  if (args.length !== 2) fail('usage: compare-public.mjs <tracked-list> <built-dir>');
  const [listPath, builtDir] = args;
  let trackedFiles;
  let builtFiles;
  try {
    trackedFiles = readTrackedList(listPath);
    if (!statSync(builtDir).isDirectory()) fail('built-dir is not a directory');
    builtFiles = listBuiltFiles(builtDir);
  } catch (error) {
    fail(`cannot read input: ${error.code ?? 'error'}`);
  }
  process.stdout.write(`${JSON.stringify(compareLists(trackedFiles, builtFiles))}\n`);
}

main(process.argv.slice(2));
