# W22A 報告

1. ハッシュ: common ec1f55f0e76f49b6 / lanes-2 bdba6fb8a673114f / lanes-3 fcf2ace08c873aa5（自分で取り直し、全て一致。指示書の実体は worktree 内に無く sr-int の同じ道にあった）
2. 使ったスキル: coding-design・superpowers:test-driven-development・break-to-prove（最初の手で呼んだ）
3. commit: 下の git log 参照 / 枝 feat/site-redesign-w22a（元 44a9008）
4. 差分: tests/incidents-page/test-incidents-i18n-enums.sh・tests/site-data/check-pages-table.mjs・tests/site-data/test-site-data.sh・本報告（4 件）
5. 出力: 直す前 enums PASS=11 FAIL=1、site-data pass=16 fail=2。直した後 enums PASS=12 FAIL=0、site-data pass=18 fail=0（どちらも exit 0）。test-retired-assets PASS=103 FAIL=0、check-field-contracts --strict 0、check-css-vars 0
6. 壊し（safe-run）: (a) 引退の一覧の外（check-pages-table.mjs）に旧の道を 1 行足した → enums FAIL=1 (b) pages.js の group を data-verifyy にした → site-data fail=2。どちらも戻した
7. vault: 引いていない（実装のみ）
8. 機械化: 試験の直しのみで道具化の対象外
9. 判断: (1) enums は grep の除外に引退の一覧のファイル 1 つを足しただけ。根拠: 引退の一覧そのものが旧の道を持つのが役目（設計書の引退の主張は変えていない）。(2) group の正本は nav.js の sections（設計書 5.1・5.2、nav.group.data-verify を使う）。GROUPS の直書きをやめ、nav.sections の値 + null から読む形にした（sections が空なら例外で止まる＝安全側）。(3) 「publishedOn valid date」の FAIL は (2) と同じ原因（good-date の写しも bad group: verify で落ちていた）。(4) 見つけたこと: 「nav slug not in table」の試験は sed が footerRow に当たり nav に何も足さず、(2) の group エラーで偶然 fail して合格していた空振り。footer の slugs に ghost を足す形に直し、本物の検出で落ちるようにした。なお checkNav は footerRow の slug を照らさない（範囲外。コメント: 次の工程に）
10. /tmp・/private/tmp（scratchpad を除く）には書いていない。node_modules の symlink は commit していない
