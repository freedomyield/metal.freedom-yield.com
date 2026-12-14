# proton CLI の版を上げる手順書

> 対象: 刻印の署名と送信に使う、手元の Mac の proton CLI（npm の `@proton/cli`）を、新しい版（以下 `<新版>`。例: `0.1.101`）へ上げ、必要なら前の版（以下 `<今の版>`）へ戻す手順。
> 守るもの: 署名の前の門（`bin/safe-broadcast`）が proton CLI の出力を正しく読めること。鍵の置き場（`docs/CONSTITUTION.md` §3.5）。
> 公開 repo の文書なので、本人の値・host の識別子は書かない。

## 0. 原則（経営者の決定。2026-12-14）

- 新しい版は、research の版の知らせで知る。Metal は版の見張りを持たない（research は配布元だけを見て、Metal の状態に関係なく知らせる）。
- 自動では上げない。proton CLI は署名の道具で、配布元が乗っ取られた時に黙って差し替わる恐れと、署名の前の門が読む出力が黙って変わる恐れがあるため。
- 流れは metalgo と同じ。知らせを見た AI がその日に 1.2 を済ませ、経営者の 1 行の承認（1.3）の後に AI が上げる。
- 版は必ず数字で指定して入れる（`latest` で入れない）。
- **凍結の期間は上げない**: 次の cycle の転換の testnet の稽古をした後から転換の日までは、上げると稽古をやり直すことになる（2026-12-03 の前例。`docs/REHEARSAL_2026-12-03.md`）。この期間に知らせが来たら、転換の後に回す。ただし、新版が脆弱性の直しなら、経営者に「今上げて稽古をやり直す／転換の後に回す」を 1 行で聞く。

## 1. 新しい版が出た時の回し方

### 1.1 知らせから始まる

research の知らせ（`@proton/cli` の新しい版）が入口。今の版は `npm ls -g --depth=0 | grep @proton/cli` で確かめる（proton のコマンドは打たない）。

### 1.2 変わった所を読む（読むだけ）

| 項目 | 見る所（命令の例） | 当たった時 |
|---|---|---|
| 出た日と依存 | `npm view @proton/cli@<新版> time dependencies` | `@proton/js` の版が変わっていれば、下の「出力の形」を特に丁寧に読む |
| 出力の形 | `npm diff --diff=@proton/cli@<今の版> --diff=@proton/cli@<新版>` の `transaction` の push と `chain:info` の周り | `bin/safe-broadcast` が読む出力（push の応答の JSON・`chain:info` の chain id）の形や、その前に出る行が変わるなら、上げる前に門の直しが要る。経営者の判断（§2）へ |
| 鍵の置き場 | 同じ差分の、設定・鍵の読み書きの周り | 鍵の置き場の道（`Library/Preferences/@proton/cli-nodejs/`）が変わるなら上げない。経営者の判断へ（§3.5 の守りの前提が崩れるため） |
| 脆弱性 | release の本文・`npm audit` の結果 | 直しの版なら、0 の凍結の期間でも経営者に聞く |
| 動く Node の版 | `npm view @proton/cli@<新版> engines` | 手元の Node で動かないなら上げない |

一次の資料に書いてない項目は「書いてない」と書く。推測で埋めない。

### 1.3 承認の 1 行（経営者に見せる形。値は例）

> proton CLI を 0.1.100 から 0.1.101 に上げてよいですか（出力の形・鍵の置き場の変化は無し。凍結の期間ではない）。

### 1.4 上げる（AI が手元の Mac で打つ）

```
npm install -g @proton/cli@<新版>
npm ls -g --depth=0 | grep @proton/cli
```

2 行目の出力が `<新版>` であることを確かめる。鍵の dir には触らない。

### 1.5 確かめる

1. 署名の前の門の試験を流す: `bash tests/safe-broadcast/test-safe-broadcast.sh` と `bash tests/broadcast-guard/test-broadcast-guard.sh`。全て通ること
2. 次の cycle の転換の前の testnet の稽古（`docs/REHEARSAL_*.md` の形）で、前回と同じ終了コードで動くことを確かめる。稽古は転換の手順どおりに経営者の手で行う（新しい手作業は足さない）
3. 結果を稽古の記録に「proton CLI の版: `<今の版>` → `<新版>`」と書く

### 1.6 戻し

1.5 で前と違う動きが出たら、前の版に戻して止まり、経営者に 1 行で知らせる。

```
npm install -g @proton/cli@<今の版>
npm ls -g --depth=0 | grep @proton/cli
```

## 2. 経営者の判断が要る所

- 出力の形・鍵の置き場が変わる版（門の直しか、上げないか）
- 凍結の期間に出た脆弱性の直しの版（今上げて稽古をやり直すか、転換の後に回すか）
- 上げる・戻すの 1 行の承認（毎回）
