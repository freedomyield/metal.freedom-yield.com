// 写真の門（設計書 9 章「写真」）。使い方: node check-site-photos.mjs <repo の根>
// site/_data/photos.js の全ての行に元のページ・許諾（許された物だけ）・取った日・両言語の alt があり、
// ファイルが置き場に在って横 PHOTO_MAX_WIDTH_PX・PHOTO_MAX_BYTES 以内。表に無いファイルが置き場に在れば落ちる。
import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import { readWebpWidthPx } from "./read-webp-width.mjs";

const root = process.argv[2];
const photosData = (await import(pathToFileURL(join(root, "site/_data/photos.js")).href)).default;
const paths = (await import(pathToFileURL(join(root, "site/_data/paths.js")).href)).default;
const { PHOTOS, PHOTO_MAX_WIDTH_PX, PHOTO_MAX_BYTES, PHOTO_ALLOWED_LICENSES } = photosData;
const DATE_PATTERN = /^\d{4}-\d{2}-\d{2}$/;
const URL_PATTERN = /^https:\/\/\S+$/;
const problems = [];
const check = (condition, what) => { if (!condition) problems.push(what); };

check(Array.isArray(PHOTOS) && PHOTOS.length > 0, "photos.js: PHOTOS が無い");
const dir = join(root, paths.photosDir);
for (const photo of PHOTOS ?? []) {
  const name = photo?.file ?? "(no file)";
  check(PHOTO_ALLOWED_LICENSES.includes(photo?.license), `${name}: 許諾が許された物でない`);
  check(URL_PATTERN.test(photo?.sourceUrl ?? ""), `${name}: 元のページが無い`);
  check(DATE_PATTERN.test(photo?.retrievedOn ?? ""), `${name}: 取った日が無い`);
  for (const alt of ["altEn", "altJa"]) check(typeof photo?.[alt] === "string" && photo[alt].trim() !== "", `${name}: ${alt} が無い`);
  let bytes = null;
  try { bytes = readFileSync(join(dir, name)); } catch { problems.push(`${name}: 置き場に無い`); continue; }
  check(bytes.length <= PHOTO_MAX_BYTES, `${name}: ${bytes.length} バイトで上限を超える`);
  const widthPx = readWebpWidthPx(bytes);
  check(widthPx !== null && widthPx <= PHOTO_MAX_WIDTH_PX, `${name}: 横の画素 ${widthPx} が読めないか上限を超える`);
  check(widthPx === photo.widthPx, `${name}: 表の widthPx と実物の横が違う`);
}
const listed = new Set((PHOTOS ?? []).map((photo) => photo?.file));
for (const file of readdirSync(dir)) check(listed.has(file), `${file}: 表に無いファイルが置き場に在る`);

if (problems.length > 0) {
  for (const problem of problems) console.log(`  ${problem}`);
  process.exit(1);
}
console.log(`photos: ${PHOTOS.length} rows checked`);
