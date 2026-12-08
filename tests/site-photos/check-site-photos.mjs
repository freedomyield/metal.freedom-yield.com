// 写真の門（設計書 9 章「写真」）。使い方: node check-site-photos.mjs <repo の根>
// site/_data/photos.js の全ての行に元のページ・許諾（許された物だけ）・取った日・両言語の alt があり、
// 行の variants が PHOTO_VARIANT_WIDTHS_PX と過不足なく同じで、各版のファイルが置き場に在って
// 横が版の幅と同じ・PHOTO_MAX_WIDTH_PX・PHOTO_MAX_BYTES 以内。表に無いファイルが置き場に在れば落ちる。
// 版の幅の定数が無い・空なら落ちる（安全な側）。
import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import { readWebpWidthPx } from "./read-webp-width.mjs";

const root = process.argv[2];
const photosData = (await import(pathToFileURL(join(root, "site/_data/photos.js")).href)).default;
const paths = (await import(pathToFileURL(join(root, "site/_data/paths.js")).href)).default;
const { PHOTOS, PHOTO_MAX_WIDTH_PX, PHOTO_MAX_BYTES, PHOTO_ALLOWED_LICENSES, PHOTO_VARIANT_WIDTHS_PX } = photosData;
const DATE_PATTERN = /^\d{4}-\d{2}-\d{2}$/;
const URL_PATTERN = /^https:\/\/\S+$/;
const problems = [];
const check = (condition, what) => { if (!condition) problems.push(what); };
const isPositiveInteger = (value) => Number.isInteger(value) && value > 0;

function checkRowFields(photo, label) {
  check(PHOTO_ALLOWED_LICENSES.includes(photo?.license), `${label}: 許諾が許された物でない`);
  check(URL_PATTERN.test(photo?.sourceUrl ?? ""), `${label}: 元のページが無い`);
  check(DATE_PATTERN.test(photo?.retrievedOn ?? ""), `${label}: 取った日が無い`);
  for (const alt of ["altEn", "altJa"]) check(typeof photo?.[alt] === "string" && photo[alt].trim() !== "", `${label}: ${alt} が無い`);
}

function checkVariantSet(photo, label, widths) {
  const variantWidths = (photo?.variants ?? []).map((variant) => variant?.widthPx);
  check(JSON.stringify([...variantWidths].sort((a, b) => a - b)) === JSON.stringify(widths), `${label}: variants の幅が PHOTO_VARIANT_WIDTHS_PX と違う`);
  check(photo?.widthPx === Math.max(...widths), `${label}: 行の widthPx が一番大きい版の幅でない`);
}

function checkVariantFile(photo, variant, dir, listedFiles) {
  const file = variant?.file ?? "(no file)";
  listedFiles.add(file);
  check(file === `${photo.name}-${variant?.widthPx}.webp`, `${file}: ファイル名が <名>-<幅>.webp の形でない`);
  let bytes = null;
  try { bytes = readFileSync(join(dir, file)); } catch { problems.push(`${file}: 置き場に無い`); return; }
  check(bytes.length <= PHOTO_MAX_BYTES, `${file}: ${bytes.length} バイトで上限を超える`);
  const widthPx = readWebpWidthPx(bytes);
  check(widthPx !== null && widthPx <= PHOTO_MAX_WIDTH_PX, `${file}: 横の画素 ${widthPx} が読めないか上限を超える`);
  check(widthPx === variant.widthPx, `${file}: 表の幅と実物の横が違う`);
}

const widths = Array.isArray(PHOTO_VARIANT_WIDTHS_PX) ? [...PHOTO_VARIANT_WIDTHS_PX].sort((a, b) => a - b) : [];
check(widths.length > 0 && widths.every(isPositiveInteger), "photos.js: PHOTO_VARIANT_WIDTHS_PX が無いか空");
check(Array.isArray(PHOTOS) && PHOTOS.length > 0, "photos.js: PHOTOS が無い");
const dir = join(root, paths.photosDir);
const listedFiles = new Set();
if (widths.length > 0) {
  for (const photo of PHOTOS ?? []) {
    const label = photo?.name ?? "(no name)";
    checkRowFields(photo, label);
    checkVariantSet(photo, label, widths);
    for (const variant of photo?.variants ?? []) checkVariantFile(photo, variant, dir, listedFiles);
  }
}
for (const file of readdirSync(dir)) check(listedFiles.has(file), `${file}: 表に無いファイルが置き場に在る`);

if (problems.length > 0) {
  for (const problem of problems) console.log(`  ${problem}`);
  process.exit(1);
}
console.log(`photos: ${PHOTOS.length} rows, ${listedFiles.size} files checked`);
