// 写真の表の正本（設計書 6.4a・7.2）。許諾と出どころ・両言語の alt・大きさ。型（site/_includes/home/photo-band.njk）と写真の門
// （tests/site-photos/）がここを読む。ページには出典を出さない（許諾で要らないため）。行に無いファイルを置き場に置かない。
// 確かめたこと（2026-12-07 設計室 D3、目で）: 顔・全身・複数の人・オフィスの全景・会議・商標・場所の分かる物は写っていない。

const PHOTO_MAX_WIDTH_PX = 2000;
const PHOTO_MAX_BYTES = 300000;
const PHOTO_ALLOWED_LICENSES = Object.freeze(["Unsplash License", "Pexels License"]);

const PHOTOS = Object.freeze([
  {
    name: "code-colour-screen", file: "code-colour-screen.webp", widthPx: 2000, heightPx: 1500,
    altEn: "Colour-coded program code on a dark screen", altJa: "暗い画面に色分けされたプログラムのコード",
    sourceUrl: "https://unsplash.com/photos/g5jpH62pwes", license: "Unsplash License", retrievedOn: "2026-12-07",
  },
  {
    name: "hand-dark-keyboard", file: "hand-dark-keyboard.webp", widthPx: 2000, heightPx: 1333,
    altEn: "Close-up of fingers typing on a keyboard", altJa: "キーボードを打つ指の近写し",
    sourceUrl: "https://unsplash.com/photos/Qh1degtlisQ", license: "Unsplash License", retrievedOn: "2026-12-07",
  },
  {
    name: "code-python-screen", file: "code-python-screen.webp", widthPx: 2000, heightPx: 1335,
    altEn: "Lines of program code on a screen", altJa: "画面に映るプログラムのコードの行",
    sourceUrl: "https://unsplash.com/photos/ieic5Tq8YMk", license: "Unsplash License", retrievedOn: "2026-12-07",
  },
  {
    name: "hands-white-keyboard", file: "hands-white-keyboard.webp", widthPx: 2000, heightPx: 1333,
    altEn: "Two hands typing on a white keyboard on a white marble desk", altJa: "白い大理石の机の上で、白いキーボードを打つ両手",
    sourceUrl: "https://unsplash.com/photos/16XP6JpbcAk", license: "Unsplash License", retrievedOn: "2026-12-07",
  },
  {
    name: "hand-writing-notebook", file: "hand-writing-notebook.webp", widthPx: 2000, heightPx: 2996,
    altEn: "A hand writing in a notebook with a pen at a desk by a window", altJa: "窓辺の机で、ノートにペンで書く手",
    sourceUrl: "https://unsplash.com/photos/8eSrC43qdro", license: "Unsplash License", retrievedOn: "2026-12-07",
  },
  {
    name: "notebook-at-night", file: "notebook-at-night.webp", widthPx: 2000, heightPx: 1125,
    altEn: "A hand writing in a grid notebook with a fountain pen at a dark desk", altJa: "暗い机で、方眼のノートに万年筆で書く手",
    sourceUrl: "https://unsplash.com/photos/UOiNcIb6IWQ", license: "Unsplash License", retrievedOn: "2026-12-07",
  },
].map((photo) => Object.freeze(photo)));

// export は default の 1 つだけ（Eleventy は default だけの時に中身を global data の photos にする）。
// 型は名で引く（photos.byName["code-colour-screen"]）。写真の門は PHOTOS と上限の 3 つを読む。
export default Object.freeze({
  PHOTO_MAX_WIDTH_PX,
  PHOTO_MAX_BYTES,
  PHOTO_ALLOWED_LICENSES,
  PHOTOS,
  byName: Object.freeze(Object.fromEntries(PHOTOS.map((photo) => [photo.name, photo]))),
});
