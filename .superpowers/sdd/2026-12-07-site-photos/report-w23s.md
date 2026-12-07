# W23S 報告（写真の選定と表）

1. ハッシュの一致: brief-s6-common.md = ec1f55f0e76f49b6、brief-s6-photos.md = e0a9d4366b6c8d3d（どちらも一致）
2. 使ったスキル: research-vault-first・coding-design・frontend-design:frontend-design（最初の手で全部読んだ）
3. commit: aefa3963bec4e99de58d754acb6f085104da5834（枝 feat/site-photos-w23s、元 5b36568）。この報告の commit は別（その次）
4. 差分のファイル: 21 件（photos.js 1・index.njk 2・assets/photos の消した 6 と足した 12）
5. 門: `check-field-contracts.py --strict` は 0、`check-css-vars.mjs` は 0。`node -e` の自前の照らし: 12 ファイル全て 300000 バイト以下・横縦が variants と一致・表に無いファイル 0・exif は 0 バイト（-strip）
6. 壊して落ちた一覧: 試験を足していないので無し（理由: この lane は表と画像だけで、門の形は W23P の持ち場）
7. vault を引いた結果: vault に Unsplash・Pexels の写真の記録は無かった（grep 済み）
8. 機械化した道具か、しない理由: 取得と変換は 1 回限り。照らしは `node -e` で、門は W23P が作る
9. 取り方の経緯: curl は Unsplash の HTML・download の口が 401、Pexels が 403 のため、監督の指示で WebFetch で写真のページの許諾と画像の URL を読み、images.unsplash.com から `?w=2400&q=85&fm=jpg` で取った（間隔 2 秒・UA は例のまま）。定義の表に足した値は `PHOTO_VARIANT_WIDTHS_PX` と variants を作る関数 `buildVariants`（photos.js）。判断・疑問: (a) good-news-outdoors は若い 2 人。年配の人は calm-morning（高齢の夫婦）が受け持つ。(b) 6 枚のうち 4〜5 枚は同じ撮影者の 2025-09 の連作で、写真の質が均一。実写の見た目だが生成かは確かめていない。(c) Pexels は 403 で使えず全て Unsplash。(d) 1600 の縦は 900 か 945 か 1200 で、good-news-outdoors の 800 は 472（floor）。コメントの行: 16:31 W23S 上の (a)(b)
10. `/tmp`・`/private/tmp` には scratchpad（見本の画像）以外に書いていない

## 6 つの名の表（許諾はどれも「Free to use under the Unsplash License」、Unsplash+ ではないことを写真のページで確認）

| 名 | 元のページ（https://unsplash.com/photos/…） | 選んだ理由 | 予備の元のページ |
|---|---|---|---|
| together-at-home | Mq3HfpG5DkM | 明るい部屋のソファで 2 人が 1 つのスマホを見て笑う | rYRn_WzGpIk（高齢の夫婦） |
| good-news-outdoors | aM-BRQtrng8 | 屋外の自然光で友人がスマホを見て笑う | UGX2qdjdKkw（森の逆光の女性） |
| colleagues-at-work | gDjp2CiOMc0 | 明るい職場で落ち着いてスマホを見て微笑む | n2ZAk3UkIwg（同僚の集合の自撮り） |
| checking-together | S-GwgDw0vjg | 2 人が 1 つのスマホを見て安心した笑顔 | O8SpYxOFnK8（ラゴスの 2 人。屋外） |
| calm-morning | rYRn_WzGpIk | 年配の夫婦がスマホを見て笑う（監督の指示で予備に差し替え。元の fgjuVSoM4Kc は電話の場面で不適） | j5B2A4R4NKU（朝食の机の女性） |
| community-outdoors | QbY3bj_8Zhk | 公園で友人たちがスマホを囲んで笑う | j6BQrKXmnWA（公園の POV） |

見本の画像（選んだ 6 枚と予備 6 枚。並びは 1 行 = 名ごとに「選んだ・予備」の 2 枚、4 列）: /private/tmp/claude-501/s/447798810686/scratchpad/w23s-contact.jpg
