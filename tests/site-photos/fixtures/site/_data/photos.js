// fixture: 写真の門の自己試験用の表（本物の photos.js と同じ形。版の幅だけ小さい）。
const PHOTO_MAX_WIDTH_PX = 2000;
const PHOTO_MAX_BYTES = 300000;
const PHOTO_ALLOWED_LICENSES = Object.freeze(["Unsplash License", "Pexels License"]);
const PHOTO_VARIANT_WIDTHS_PX = Object.freeze([16, 32]);
const PHOTOS = Object.freeze([
  {
    name: "demo", widthPx: 32, heightPx: 24,
    variants: PHOTO_VARIANT_WIDTHS_PX.map((widthPx) => ({ widthPx, heightPx: widthPx * 0.75, file: `demo-${widthPx}.webp` })),
    altEn: "A demo", altJa: "試し",
    sourceUrl: "https://unsplash.com/photos/demo", license: "Unsplash License", retrievedOn: "2026-12-07",
  },
]);
export default Object.freeze({ PHOTO_MAX_WIDTH_PX, PHOTO_MAX_BYTES, PHOTO_ALLOWED_LICENSES, PHOTO_VARIANT_WIDTHS_PX, PHOTOS });
