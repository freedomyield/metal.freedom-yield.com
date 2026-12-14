# 道具の版の見張り（metalgo・proton CLI・PulseVM・XPR）— 設計（短い版）

- 日付: 2026-12-14（同日、research との受け持ちの分け方を反映）
- 決めた人: 経営者（A 案。版の知らせは全て research、それ以降のインストールなどは各 PJ。2026-12-14）
- 見える化のページ: `2026-12-14-tool-versions-watch-design.html`
- 監査の段: 1（Metal の側は申告のファイルと手順書だけ。台本は作らない）

## 1. 目的（なぜ）

この PJ の道具の版上げを、PJ の決まった仕事（ルーティン）として毎日確かめ、新しい版が出たら最短で最新に上げる。
版の知らせは、全ての PJ の分を research で一元管理する。

## 2. 目標・目標でないこと・失敗とみなすこと

- 目標
  - 版の知らせは全て research が出す: metalgo の正式版・proton CLI の版・PulseVM の正式版・XPR mainnet のノードが名乗る版
  - Metal は `maintenance.yaml` で申告し、今の版を `config/tool-versions.json` に持つ
  - 知らせの後は、12/9 に決めた流れ（Metal の AI がその日に用意 → 経営者の 1 行の承認 → Metal の AI が上げる → 上がったことを確かめる → 同じ commit で `config/tool-versions.json` を直す → 早めに push）
- 目標でないこと
  - 自動で上げること（A 案。metalgo は憲法 §5 で 1 回ずつの承認、proton CLI は署名の道具なので）
  - Metal が版の見張りの台本を作ること（research が持つ）
  - PulseVM の版でない様子の見張りの作り直し（T1〜T5・T8・T9 はそのまま Metal）
- 失敗とみなすこと
  - 見張りに空白の期間ができる（research の見張りが本番で取れる前に T6・T7 を消す）
  - 開発の環境の状態で挙動が変わる（research は push 済みの main だけを読む）
  - host の識別子・鍵・アカウント名が申告に入る

## 3. 制約

- host への変更は 1 回ずつ経営者の承認（`docs/CONSTITUTION.md` §5・W7）
- push は毎回経営者の承認。申告と「上げた」の記録は push の後から research に効く
- 申告には自由に書ける文字の欄が無い形を使う（research の追補の設計書 4 章）

## 4. 案（会話で決めた）

| 案 | 中身 | 得 | 損 |
|---|---|---|---|
| **A（選んだ）** | 毎日見て、新しい版を知らせ、1 行の承認で上げる | 今の metalgo の流れとそろう。憲法の改正が要らない | 上げるたびに承認が 1 行要る |
| B | A ＋ proton CLI だけ毎晩自動で上げる | 承認が 1 つ減る | 署名の道具がサプライチェーン攻撃で黙って差し替わる。署名の前の門が読む出力が黙って変わる |

受け持ちの線（経営者の決定）: 版の知らせは research、それ以降（インストールなど）は各 PJ。

## 5. 受け持ちの分け方

| 物 | 版の知らせ | 上げる・確かめる |
|---|---|---|
| metalgo | research（GitHub の release） | Metal（§5 の承認） |
| proton CLI | research（npm） | Metal（承認） |
| PulseVM の正式版 | research（GitHub の release。今は Metal の T7） | 上げる物ではない。Metal の AI が XPR の移行の手順書への影響を確かめる |
| XPR mainnet のノードの版 | research（型は research の追補で決める） | 上げる物ではない。Metal の AI が proton CLI と署名の前の門への影響を確かめる |
| PulseVM の版でない様子（docs のサイト・Metallicus のページ・chain id・PR #116） | Metal（今の `check-pulsevm-upstream.sh` の T1〜T5・T8・T9） | — |

つなぎ目: Metal の repo の根の `maintenance.yaml`。今の形（research の追補の設計書 4 章。経営者の承認 2026-12-14）:

```yaml
version: 1
tools:
  - source: github_release
    upstream: MetalBlockchain/metalgo
    current: { json: config/tool-versions.json, key: metalgo }
  - source: npm
    upstream: "@proton/cli"
    current: { json: config/tool-versions.json, key: proton_cli }
```

- PulseVM の正式版と XPR のノードの版の行は、research の追補で形が決まってから足す（待ち）
- research は GitHub に push 済みの Metal の main から読む（経営者の決定 2026-12-14。手元の作業ツリーは読まない）。申告は push の後から効き、版を上げた後の知らせは push されるまで止まらない。だから版上げの commit は早めに push する

## 6. 作り（7 つの節。Metal が作る分）

1. フレームワーク・既存の部品: research の見張り（`maintenance.yaml` の `tools:`）を使う。Metal は台本を作らない
2. 定義の表: 今の版の正本 `config/tool-versions.json`（`metalgo`・`proton_cli`）／申告 `maintenance.yaml`（repo の根）
3. 入口／処理／保存: 無し（Metal に台本は無い。保存は上の 2 つのファイル）
4. デザインパターン: 無し（今 1 つ）
5. 命名: 鍵の名前は道具の名前の小文字と `_`（`metalgo`・`proton_cli`）
6. 横断の部品: 無し
7. 部品の大きさとつなぎ目: `maintenance.yaml` の 1 行 = 1 つの道具。つなぎ目は research の追補の設計書 4 章の形

## 7. 変える所・消す所

- 済み: `maintenance.yaml`・`config/tool-versions.json`（main 5432976）
- 足す（research の形が決まってから）: `maintenance.yaml` に PulseVM の正式版と XPR のノードの版の行
- 足す: 手順書 `docs/PROTON_CLI_UPGRADE.md`（短い。npm で版を指定して入れる → 署名の前の門の試験を流す → `config/tool-versions.json` を直す → 早めに push）
- 直す: `docs/METALGO_UPGRADE.md` の 1.1 の入口を T6 から research の知らせへ。上げた後の手順に「同じ commit で `config/tool-versions.json` の札を直し、早めに push する」を足す
- 消す（research の見張りが本番で取れたと連絡をもらってから）: `scripts/check-pulsevm-upstream.sh` の T6・S6（metalgo の release）と T7・S1（PulseVM の release）、状態の鍵 `metalgo_mainnet_tags`・`release_tag`。先に消すと空白ができるので順を守る。互換の層は残さない
- 作らない: Metal の XPR の見張りの台本（前の版のこの設計書にあった `check-xpr-node-versions.sh`）

## 8. 経営者が決めたこと

- A 案（毎日見張って知らせ、1 行の承認で上げる。自動では上げない）
- 見張る物に proton CLI と XPR を足す
- 版の知らせは全て research、それ以降（インストールなど）は各 PJ。XPR のノードの版も research
- research は push 済みの main を読む（開発の環境に依存しない）

## 9. AI の判断（読む時に確かめてください）

1. 「今の版」の正本は repo の `config/tool-versions.json`。上げる時に Metal の AI がこのファイルも同じ commit で直す
2. T6・T7 は research の見張りが本番で取れたと確かめてから消す（空白を作らない）
3. PulseVM の版でない様子（T1〜T5・T8・T9）は、版の知らせではないので Metal に残す

## 10. 組み立てる人に任せる所

- 手順書の言い回し
