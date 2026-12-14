# 道具の版の知らせ（metalgo・proton CLI・PulseVM・XPR）— 設計（短い版）

- 日付: 2026-12-14（同日、経営者の訂正を反映）
- 決めた人: 経営者
- 見える化のページ: `2026-12-14-tool-versions-watch-design.html`
- 監査の段: 1（Metal の側は手順書と、古い見張りの部分を消すだけ）

## 1. 目的（なぜ）

この PJ が使う道具の新しい版が出たら必ず気づき、最短で最新に上げる。

## 2. 決まったこと（経営者）

- **版の知らせは research が担当し、Metal の PJ には一切関係なく動く。** research は配布元（GitHub・npm・XPR のノード）だけを見て、前に見ていない版が出たら 1 回知らせる。Metal に申告も、今の版の記録も、push も求めない（経営者「単純に、新しい版が出たら、知らせるだけの機能」「metal PJ は、一切関係なく動けるはず」）
- **それ以降（インストールなど）は Metal が担当する。** 自動では上げない（A 案）。知らせを見た Metal の AI がその日に用意し、経営者の 1 行の承認で上げる（metalgo は憲法 §5 の 1 回ずつの承認。proton CLI は署名の道具なので）
- 知らせる物: metalgo の正式版・proton CLI の版・PulseVM の正式版・XPR mainnet のノードの版

取り消し（2026-12-14）: Metal から research への申告（`maintenance.yaml` の `tools:`）と今の版の記録（`config/tool-versions.json`）→ 使わない。PJ の状態に知らせが左右され、疎結合でないため。2 つのファイルは消した。

## 3. Metal がすること

| 何を | いつ |
|---|---|
| 手順書 `docs/PROTON_CLI_UPGRADE.md` を作る（npm で版を指定して入れる → 署名の前の門の試験を流す） | 次の作業で |
| `docs/METALGO_UPGRADE.md` の 1.1 の入口を T6 から research の知らせへ直す | research の見張りが本番で動いてから |
| `scripts/check-pulsevm-upstream.sh` の T6・S6（metalgo の release）と T7・S1（PulseVM の release）と、その状態の鍵を消す | research の見張りが本番で動いてから（先に消すと空白ができる） |

Metal に残る見張り: `check-pulsevm-upstream.sh` の T1〜T5・T8・T9。これは版の知らせではなく、XPR が PulseVM へ移る兆し（Metallicus のページへの記載・mainnet の chain id・PR #116 の状態など）を見る Metal 専用の見張りで、版の知らせの機能とは別物。

## 4. 7 つの節（Metal の分）

1. フレームワーク・既存の部品: 版の知らせは research の見張りを使う。Metal は作らない
2. 定義の表: 無し（Metal に新しい値は無い）
3. 入口／処理／保存: 無し（Metal に台本を足さない）
4. デザインパターン: 無し
5. 命名: 手順書は既存の `METALGO_UPGRADE.md` の形に倣い `PROTON_CLI_UPGRADE.md`
6. 横断の部品: 無し
7. 部品の大きさとつなぎ目: research と Metal の間につなぎ目は無い（知らせは notify で経営者に届き、Metal はそれを見て動く）
