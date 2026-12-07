# W23R 報告

1. ハッシュの一致: brief-s6-common.md = ec1f55f0e76f49b6、brief-s6-photos.md = d0d70f073ec1734d（自分で取り直した値。指示書の値と一致）
2. 使ったスキル: coding-design・frontend-design:frontend-design・superpowers:verification-before-completion（最初の手で全部。break-to-prove も読み込み済み）
3. 枝 feat/site-photos-w23r。commit: d1bc240（置く＋public の作り直し）・最終は `git rev-parse HEAD`（このファイルの commit の 1 つ前が e13d4d0＝帯の幅の直し）。元 2ec45ba
4. 差分: site/ の 12 ファイル（content en・ja の 5 ページ×2、`site/_layouts/hub.njk`、`site/assets/css/base.css`）＋ public/ 67 ファイル（html・hash の css 2・写真 12 の追加と旧 6 の削除・sw.js）。守る物の差 0
5. 門・試験（全て exit 0）:
   - test-site-photos 1 passed / 0 failed／test-site-photos-self 12 passed／test-site-hash passed=8 failed=0／test-no-unhashed-imports 0／test-site-sw PASS=12 FAIL=0
   - check-site-lang 23 files 0 problems／check-source-pointers 28 pairs／test-retired-assets PASS=103／test-page-institutions 4 passed／test-page-delegate 6 passed／test-hub-layout PASS=94／test-agent-readability PASS=47
   - field-contracts CRITICAL=0 HIGH=0 LOW=0／check-css-vars PASS
   - 2 回目の build 後 `git status --porcelain -- public` は 0 行。出力の HTML の `style="` は 0 ファイル
   - 注: institutions と delegate の試験は作業ツリーが汚れていると落ちる（commit 後に通った）
   ブラウザ表（port 8793・全 12 ページ×幅 1440/390。はみ出し＝scrollWidth−innerWidth）: 全 24 組で はみ出し 0・currentSrc はハッシュの名・naturalWidth>0。ホームの together-at-home だけ eager、他は全て lazy（en・ja 同じ）。1440 は -1600 版・390 は -800 版を選ぶ
   | ページ | 写真 | 形 |
   |---|---|---|
   | ホーム | together-at-home（eager・視差）／good-news-outdoors | 端まで |
   | institutions | colleagues-at-work | 列 |
   | verify | checking-together | 列 |
   | incidents | calm-morning | 列 |
   | pledge | community-outdoors | 列 |
   視差: 全スクロール位置で img が面を上下に 88px 以上はみ出して覆う（隙間 0）
6. 壊して落ちた一覧: 無し（この lane は試験を足していない。試験は W23P の物）
7. vault: 無し（引いていない理由: 実装のみ）
8. 機械化: 24 組の計測は playwright-core の使い捨て台本（scratchpad）。繰り返さない
9. 判断・直したこと:
   - 直し 1: 列の写真が文書の列より狭かった（1440 で 611px 対 737px の列）。`base.css` の `.photo-band--column` の `inline-size` を `min(46rem, 100%)` に。直後は 736px で列と左右が揃う（390 は 350px で揃う）
   - 直し 2: institutions の帯を `.hub__body` の中へ（`hub.njk`）。これで 100% が余白つきの本体の幅になり、390 で端に貼り付かない
   - institutions は content が front matter だけで本文が型から出るため、`bandPhotoName` を hub.njk に足した（指示書の例外の形）
   - verify は `{% raw %}` の中なので、part-2 と part-3 の間で endraw→include→raw にした
   - incidents の帯は導入の要約の節（Summary）の後・SEV の節の前。pledge は 2 つ目と 3 つ目の節の間
   - 古い public の写真 6 枚（旧名）は eleventy が消さず、hash-assets が二重のハッシュ名にしてしまうため、`git rm` で名指しで消してから build した。恒久の策は無い（次に写真を消す時も同じ）
   - 疑問: public/api はこの worktree に無く、ホームの JSON の取得が 404（計測に影響なし。数字は「—」のまま）
   - 定義の表に足した値: 無し
   - コメント行: 16:46 W23R: ブラウザの MCP は出力先が main の作業ツリーに限られ scratchpad へ撮れない。写しは playwright-core を直接使って撮った。main の .playwright-mcp に MCP の navigate 時のログが出た（触っていない）
10. `/tmp`・`/private/tmp` への書き込みは scratchpad（claude-501 の下）だけ。main の `.playwright-mcp/`（2026-12-07 16:45 更新・触っていない）に MCP の navigate のログが出ている。12 枚の写し: /private/tmp/claude-501/s/447798810686/scratchpad/w23r/{home-en,home-ja,institutions-en,verify-en,incidents-en,pledge-en}-{1440,390}.png
