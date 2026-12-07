# W22B 報告

1. ハッシュ: common ec1f55f0e76f49b6 / lanes-2 bdba6fb8a673114f / lanes-3 fcf2ace08c873aa5（自分で取り直して一致。最初は worktree に指示書が無く止まり、写された後に再取得）
2. 使ったスキル: coding-design・superpowers:test-driven-development・break-to-prove（最初の手で呼んだ）
3. 枝 feat/site-redesign-w22b（commit は git log を参照）
4. 差分: tests/site-hash/test-no-unhashed-imports.sh・test-no-unhashed-imports-self.sh の 2 つ
5. 出力:
   - 自己試験 safe-run の中・外とも `passed=9 failed=0`（8/0 に 1 件足した）
   - 本物の public/assets/js: 中・外とも `unhashed relative .js strings: 0`、exit 0
   - 写し（page-home の .js に `const X = ["./draw-on-view.js"];` を足した物、.tmp-w22b/js-bad）: 中・外とも `FAIL: ...page-home.bed5e09a.js:156:"./draw-on-view.js"` / `unhashed relative .js strings: 1`、exit 1
   - check-field-contracts --strict exit 0、check-css-vars exit 0
6. 壊し: 「SEEN と EXPECTED の不一致で落とす」行を外した門の写し（safe-run の中）で自己試験が `passed=8 failed=1`（足した 1 件 `list read short` が FAIL）。また足した試験は、直す前の門に当てて先に FAIL を見た（RED）
7. vault: 実装のみのため引いていない
8. 機械化: 門そのものが機械化済み。新しい道具は無し
9. 判断・疑問:
   - 直した形: here-string を使わず、`find | sort | while` のパイプで回して見た本数（SEEN）を出し、`find -exec printf` で別に数えた本数（EXPECTED）と照らす。合わなければ `FAIL: read N of M .js files` を足して exit 1。2 つの正規表現と `FAIL: <file>:<line>:<文字列>`・`unhashed relative .js strings: N` の形は変えていない
   - 足した試験は、sort を「最後の 1 行を落とす」物に PATH で差し替えて読み落としを真似る形。元の here-string の失敗そのものは、この環境の safe-run の中（bash 3.2.57）では再現できなかった（旧門でも中は FAIL を出した）。よって「旧門が safe-run の中で 0 件の合格になる」ことは確かめられていない
   - コメント行: なし
10. /tmp・/private/tmp（scratchpad を除く）に書いていない。一時の物は worktree の .tmp-w22b/（commit しない）。node_modules の symlink は commit しない
