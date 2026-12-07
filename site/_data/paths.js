// 置き場の道の正本（設計書 7.2）。build（eleventy.config.mjs）・型・写真の門がここを読む。
export default Object.freeze({
  // 写真の置き場（素）と、出力の URL の前の部分
  photosDir: "site/assets/photos",
  photosUrl: "/assets/photos/",
  // 身元の文書と 2 つの署名（ホームの 9 の節のリンク）
  identityUrl: "/api/identity.json",
  identitySignatureUrl: "/api/identity.json.sig",
  identityPqSignatureUrl: "/api/identity.json.mldsa87.sig",
});
