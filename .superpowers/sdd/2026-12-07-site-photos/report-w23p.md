# W23P 報告

1. ハッシュの一致: brief-s6-common.md ec1f55f0e76f49b6・brief-s6-photos.md e0a9d4366b6c8d3d（指示書の値と一致。自分で取り直した）
2. 使ったスキル: coding-design・superpowers:test-driven-development・break-to-prove・frontend-design:frontend-design（最初の手で読んだ）
3. commit: 下の git log の先頭（枝 feat/site-photos-w23p）
4. 差分: scripts/site/hash-assets.mjs・site/_includes/photo-band.njk（新）・site/_includes/home/photo-band.njk（消）・site/assets/css/base.css・page-home.css（帯の規則を消す）・tests/site-hash/（fixture の index.html と webp 2 つ・test-site-hash.sh に 2 件）・tests/site-photos/（check-site-photos.mjs 直し・test-site-photos-self.sh と fixtures 新）
5. 出力: test-site-photos-self 12 passed 0 failed／test-site-hash 8 passed 0 failed／test-no-unhashed-imports(-self) 緑／field-contracts 0／check-css-vars 0。型は nunjucks 単体で 2 通り（端まで・視差・eager／列・ja）を描いて確認
   - 本物の表への test-site-photos.sh は、W23S の前の表（variants 無し）なので FAIL（指示書どおり）。この worktree では index.njk が消えた型を include するので build は通らない（W23S が行を消す）
6. 壊して落ちた（safe-run 内・壊しの写しは消した）: 
   - 門: 版の幅の一致の検査を外す→落ちた／版のファイルの検査を外す→落ちた／表に無いファイルの検査を外す→落ちた／上限バイトの検査を外す→落ちた
   - hash: srcset の書き換えを外す→落ちた／写真のハッシュ処理を外す→落ちた（2 件）／正規表現から webp を外す→落ちた（2 件）
   - **落ちなかった 1 つ**: 門の「PHOTO_VARIANT_WIDTHS_PX が無い・空」の守りを外した壊しは、別の検査（variants の幅の一致・行の widthPx）が同じ入力で落とすため試験は緑のまま。守りは二重で、この壊しは意味のある違いを生まない（等価の壊し）。空・無しの入力で落ちる試験自体は足してあり、緑でなく落ちる
7. vault: 引いていない（実装のみ）
8. 機械化: 試験と門そのものが道具。手で繰り返した調べ物は無い
9. 定義の表: PHOTO_VARIANT_WIDTHS_PX は photos.js（W23S）の持ち分で足していない。CSS の局所の値を base.css に足した: --photo-band-bleed 80px（constants.js の PARALLAX_MAX_SHIFT_PX と同じ値）・--photo-column-inline-size 46rem（doc-document の本文の列幅と同じ）。sizes の列の形 `(min-width: 48rem) 46rem, 100vw` は njk に書いた（46rem は CSS の変数と手で揃える。疑問: 将来は 1 か所にしたい）。視差の比は 0.12（ホームの面と同じ）。build-sw は写真を入れていないので触っていない
   コメントの行: 無し
10. /tmp・/private/tmp には書いていない（一時の物は worktree の .tmp-w23p に置き、消した）
