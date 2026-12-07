# W22I 報告

1. ハッシュ: common ec1f55f0e76f49b6 / lanes-2 bdba6fb8a673114f / lanes-3 fcf2ace08c873aa5（自分で取り直し、依頼の値と一致）
2. 使ったスキル: coding-design・superpowers:test-driven-development・break-to-prove・frontend-design:frontend-design（最初の手で呼んだ。frontend-design は試験だけの直しで当てはまる所は無し）
3. commit: 下の最終行を参照（枝 feat/site-redesign-w22i、元 44a9008）
4. 差分: tests/site-pages/test-page-institutions.sh（1 ファイル）＋この報告
5. 結果: test-page-institutions 4 passed 0 failed（直す前は 3 passed 1 failed）／test-hub-layout PASS=94 FAIL=0／test-long-link-wrap PASS=3 FAIL=0／field-contracts 0／check-css-vars 0
6. 壊して落ちた（safe-run・写し。写しは消した）: (M1) 試しの slug を絞る条件を外す → FAIL 2（元の形でなく「ページが無い」で落ちる）／(M2) 要約を生の文字列で比べる → FAIL（summary が無い）en・ja／(M3) hub.njk の striptags を外す → FAIL（summary にリンクが入っている）en・ja／(M4) ハブの group を空にする → FAIL（試しの slug が決まらない）
7. vault: 引いていない（実装のみ）
8. 機械化: 無し（試験の直しのみ）
9. 原因と判断（試験を直した。中身は直さない）:
   - 原因 1: 試しの slug を「pages.js の group を持つ最後の slug」から選んでいた。全ページ移行済みなので `verify`（group `data-verify`）が選ばれ、機関のハブ（groups: evidence, commitments, risk, contact）に行が出ず、「題だけの試しの行が無い」「題が出ていない」で落ちた。直し: institutions.njk の groups に入る group の slug だけから選ぶ。0 本なら FAIL（空の試しで素通りしない）
   - 原因 2: 試験が front matter の summary（`<a>` を含む生の文字列）がそのまま出ると仮定していた。W17P（39ffaba）が行そのものがリンクなので要約を striptags の字だけにしたため、security-posture で不一致。直し: 比べる側も、タグを除いて unescape した字にする。さらに要約の中に `<a` が無いことを足した
   - 根拠の設計書 e592a0b: 6.8 の 286 行「各ページを 1 行に「題（リンク）・型の札・1 行の要約・最終の更新日」」（要約は 1 行の字。中にリンクを入れる行は無い）。5.2 の 4 つのまとまり（verify はこのハブの group でない）。取り消された主張は無い・緩めた主張は無い（むしろ 1 つ足した）
   - hub.njk は直していないので public/ の作り直しは要らない
   - コメント: 無し
10. /tmp・/private/tmp には書いていない（scratchpad 以外）。main の作業ツリーに触っていない。`.playwright-mcp/` は出ていない。node_modules の symlink は commit していない
