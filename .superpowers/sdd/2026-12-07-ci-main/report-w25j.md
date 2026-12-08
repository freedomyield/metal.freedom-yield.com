# W25J 報告（止まって監督を呼ぶ: 原因は持ち場の外）

1. ハッシュの一致: brief-s6-common.md = ec1f55f0e76f49b6、brief-s6-ci.md = 2255ade7e1fdaafb（自分で取り直して一致）
2. 使ったスキル: small-steps-debugging・superpowers:systematic-debugging・coding-design・superpowers:test-driven-development・break-to-prove（最初の手で読んだ）
3. commit: この報告 1 ファイルだけ（枝 fix/ci-main-w25j）。コード・試験の変更は無し
4. 差分: 報告のみ（1 件）
5. 原因（実測）: CI の `tests` ジョブ（ci-main.yml 62〜86 行）に setup-node と `npm ci` が無く、node_modules が無い。`tests/site-pages/page-journal.test.mjs` の「型」の試験が `import("nunjucks")` で ERR_MODULE_NOT_FOUND になり、pass=14 fail=1。TZ・LANG・TMPDIR・浅い clone・node の版は原因ではない（手元で全部真似ても node_modules が見える所では 15 通る）
   - 再現: scratchpad の浅い clone（node_modules なし）で `env -u TMPDIR TZ=UTC LANG=C node --test tests/site-pages/page-journal.test.mjs` → pass 14 / fail 1「Cannot find package 'nunjucks'」。同じ clone で test-glyph-field-gone.sh → PASS=12 FAIL=1
   - node_modules を置くと同じ clone で test-glyph-field-gone.sh → PASS=13 FAIL=0、exit 0
   - 落ち方に注意: worktree の中に clone すると上の階層の node_modules（symlink）が見えて再現しない。clone は worktree の外で
6. 壊して落ちた一覧: 直しを入れていないので無し
7. vault: 引いていない（実装のみ）
8. 機械化: 該当なし（1 回限りの特定）
9. 判断: 直す所は持ち場の外。選択肢 A（推奨）= ci-main.yml の `tests` ジョブに `actions/setup-node`（node-version-file: .nvmrc・cache: npm）と `npm ci --no-audit --no-fund` を足す（site-build ジョブと同じ 2 手）。試験の主張も最小の数も変わらない。B = 試験を nunjucks 無しで skip にする → pass が 14 のまま P3 が落ちるので不可（最小を下げることになる）。注意: A を入れると `tests` ジョブで npm 依存の試験が実際に走るようになり、今は隠れている別の赤（test-page-*.sh は npx eleventy を呼ぶ）が出うる
10. /tmp・/private/tmp に書いたのは scratchpad（claude-501/s/…/scratchpad/w25j）だけ。public/ の作り直しは不要（public/ も site/ も触っていない）

## 追記（監督の判断 A で再開）
- commit c1eeeb7: ci-main.yml と validate.yml の tests ジョブに、checkout の直後へ setup-node（.nvmrc・cache: npm）と `npm ci --no-audit --no-fund` を足した（site-build ジョブと同じ書き方・同じ版）。両ファイルとも yaml として読める。
- 確かめ: 浅い clone（scratchpad の下）に node_modules の symlink を置き `env -u TMPDIR TZ=UTC LANG=C bash tests/site-assets/test-glyph-field-gone.sh` → PASS=13 FAIL=0・exit 0。
- node_modules が在ると新しく走る試験の一覧は grep で出した（下）。流していない: 時刻が 16:50 で 12:45 を過ぎ、loadavg が 114 のため、重い処理（eleventy の build）を新しく始めない決まりに従った。新しい赤が出るかは未確認。
  - eleventy を呼ぶ: tests/site-content/test-site-content.sh・tests/site-layout/test-site-layout.sh・tests/site-pages/test-page-{delegate,home,incidents,institutions,journal,network}.sh
  - nunjucks 等を読む（build は無し）: tests/site-layout/test-{changelog,hub,ledger,policy-head,scorecard}-layout.sh 系
  - npx を呼ぶ（ajv など。既存の setup-schema-validator の経路）: tests/anchor-history・append-anchor-history・gen-anchor-receipt・gen-anchor-source・gen-identity-pq
