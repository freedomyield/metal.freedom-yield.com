// 写真の表の正本（設計書 6.4a・7.2）。許諾と出どころ・両言語の alt・大きさ・版（variants）。型（site/_includes/photo-band.njk）と
// 写真の門（tests/site-photos/）がここを読む。ページには出典を出さない（許諾で要らないため）。行に無いファイルを置き場に置かない。
// 決まり（経営者 2026-12-07 の依頼）: 写すのは「人がスマホを見て、自然に喜んでいる場面」。家族・友人・仕事の仲間、年齢と地域に幅を持たせる。
// 避ける物: 作り笑いの素材写真・札束・チャート・金融の記号・目立つ商標。位置の情報は -strip で消してある。

const PHOTO_MAX_WIDTH_PX = 2000;
const PHOTO_MAX_BYTES = 300000;
const PHOTO_ALLOWED_LICENSES = Object.freeze(["Unsplash License", "Pexels License"]);
const PHOTO_VARIANT_WIDTHS_PX = Object.freeze([800, 1600]);

// 一番大きい版（1600）の縦横から、各版の縦を比で出し、ファイル名を「名-横幅.webp」で組む。名の組み立てはここだけ。
function buildVariants(name, largestWidthPx, largestHeightPx) {
  return Object.freeze(PHOTO_VARIANT_WIDTHS_PX.map((widthPx) => Object.freeze({
    widthPx,
    heightPx: Math.floor((largestHeightPx * widthPx) / largestWidthPx),
    file: `${name}-${widthPx}.webp`,
  })));
}

const PHOTO_ROWS = [
  {
    name: "together-at-home", widthPx: 1600, heightPx: 900,
    altEn: "A woman and a man laughing together at one smartphone on a sofa at home", altJa: "ソファで、女性と男性が 1 つのスマホを見て一緒に笑っている",
    sourceUrl: "https://unsplash.com/photos/Mq3HfpG5DkM", license: "Unsplash License", retrievedOn: "2026-12-07",
  },
  {
    name: "good-news-outdoors", widthPx: 1600, heightPx: 945,
    altEn: "Two friends outdoors laughing at their phones", altJa: "屋外で、2 人の友人がそれぞれのスマホを見て笑っている",
    sourceUrl: "https://unsplash.com/photos/aM-BRQtrng8", license: "Unsplash License", retrievedOn: "2026-12-07",
  },
  {
    name: "colleagues-at-work", widthPx: 1600, heightPx: 900,
    altEn: "A man smiling at his phone at a desk in a bright shared office", altJa: "明るい共有オフィスの机で、スマホを見て微笑む男性",
    sourceUrl: "https://unsplash.com/photos/gDjp2CiOMc0", license: "Unsplash License", retrievedOn: "2026-12-07",
  },
  {
    name: "checking-together", widthPx: 1600, heightPx: 1200,
    altEn: "Two women in a cafe looking at one smartphone with a smile", altJa: "カフェで、2 人の女性が 1 つのスマホを見て微笑んでいる",
    sourceUrl: "https://unsplash.com/photos/S-GwgDw0vjg", license: "Unsplash License", retrievedOn: "2026-12-07",
  },
  {
    name: "calm-morning", widthPx: 1600, heightPx: 900,
    altEn: "A woman smiling at her phone in a morning kitchen while a man cooks", altJa: "朝の台所で、男性が料理をする横で、スマホを手に微笑む女性",
    sourceUrl: "https://unsplash.com/photos/fgjuVSoM4Kc", license: "Unsplash License", retrievedOn: "2026-12-07",
  },
  {
    name: "community-outdoors", widthPx: 1600, heightPx: 900,
    altEn: "A group of friends laughing together around a phone in a park", altJa: "公園で、友人たちがスマホを囲んで笑っている",
    sourceUrl: "https://unsplash.com/photos/QbY3bj_8Zhk", license: "Unsplash License", retrievedOn: "2026-12-07",
  },
];

const PHOTOS = Object.freeze(PHOTO_ROWS.map((row) => Object.freeze({
  ...row,
  variants: buildVariants(row.name, row.widthPx, row.heightPx),
})));

// export は default の 1 つだけ（Eleventy は default だけの時に中身を global data の photos にする）。
// 型は名で引く（photos.byName["together-at-home"]）。写真の門は PHOTOS と上限・版の幅を読む。
export default Object.freeze({
  PHOTO_MAX_WIDTH_PX,
  PHOTO_MAX_BYTES,
  PHOTO_ALLOWED_LICENSES,
  PHOTO_VARIANT_WIDTHS_PX,
  PHOTOS,
  byName: Object.freeze(Object.fromEntries(PHOTOS.map((photo) => [photo.name, photo]))),
});
