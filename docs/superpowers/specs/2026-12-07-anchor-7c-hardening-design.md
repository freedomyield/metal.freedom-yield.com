# 設計: 7c（mainnet の刻印）の 4 つのつまずきを仕組みで塞ぐ（2026-12-07）

- 監査の段: **3（強）**。broadcast の経路（`bin/safe-broadcast`・`scripts/sign-anchor-event.sh`）と鍵の扱いに触る。
- 状態: 下書き（経営者の承認待ち）。実装は承認の後。最初の mainnet の利用は **2027-01-11 の cycle 8→9 の転換**。
- 見える化のページ: 同じ dir の `2026-12-07-anchor-7c-hardening-design.html`
- 書いた元: main `5b36568`。事実の出所は台帳 `.superpowers/sdd/ledger.md` の 12-07 13:43〜15:48 の行と、作業メモ `docs/tasks/validator-renew-cycle-8.md` の「## 結果」（git の外）。行番号は `5b36568` のもの。
- 調べの記録: vault を引いた結果 — `wiki/projects/inbox/XPR の刻印のリソースの見積もり（2026-10）.md` に「公開の Hyperion は全履歴を持つとは限らない・ブロックが揃っていてもアクションが欠けることがある」の記録が在り、§4.1 の判断に使った。それ以外（`get abi for`・keystore の lock）は vault に無い。機械化: この設計そのものが確かめを道具（台本・ライブラリの関数・試験）にする工程。

---

## 1. 目的と経緯

2026-12-07 の転換の 7c（mainnet への刻印の送信）は、4 回目の認可でようやく載った。どの回も **何も二重に送っていない**（守りは効いた）が、経営者は 4 回、復唱つきの認可を打ち直した。経営者の手（proton の鍵の unlock/lock と認可の復唱）を、仕組みの穴のために何度も使わせたことが問題である。

| 回 | 7c の exit | 何が起きたか | 仕組みの穴 |
|---|---|---|---|
| 1 | 11（wrapper 12） | 唯一の履歴の口 `proton.eosusa.io` の `/v2/health` が Elasticsearch=Error。wrapper の check A が「無いと証明できない」で断った（正しい） | 認可の前の確かめ（7b.5 `check-anchor-history-reachable.sh`）は「過去の tx が引けるか」だけを見て、索引の健全さと「この cycle の刻印が無いこと」を見ない。だから認可の前に気づけなかった |
| 2 | 5 | `bin/safe-broadcast:1701-1706` が確認の語 `BROADCAST mainnet-a` を stdin から読む。AI が `< /dev/null` で起動し、空で abort | 7c の印字の行（`scripts/cycle-transition.sh:754`）と `docs/CYCLE_GATE.md` の 7c が、AI が起動する形での語の渡し方を決めていない |
| 3 | 9（署名の前） | mainnet の keystore が lock。push の段の `proton` が非 TTY でパスワードの prompt を繰り返し、AI が PID で止めた | wrapper も手順も、送る前に「keystore が開いているか」を確かめない（稽古の台本の step 3・4 `scripts/run-testnet-rehearsal.sh:455-473`・`:524-530` だけが確かめている） |
| 4 | 9（載った） | proton CLI が push の stdout の JSON の前に `get abi for <口座>` を出し、`sb_receipt_is_executed`（`bin/safe-broadcast:1190`）が読めず unknown。そのため `sign-anchor-event.sh` は断片（`--output` の fragment）を書かず、総監督が 7b の dry-run log と tx_id から同じ形を手で作って unit 8 に渡した（7-PASS） | 判定が CLI の出力の行に依存している（`docs/CYCLE_GATE.md:1343` の 2026-11-24 の注記「12/7 の後に直す」）。exit 9 で検証用の断片を残す正式な道が無い |

## 2. 目標・目標でないもの・失敗とみなすもの

**目標**
- G1: 1〜3 の型は **認可を求める前に** 機械で見つかり、経営者は認可を 1 回だけ打てばよい。
- G2: 4 の型（チェーンに載ったのに出力が読めない）は、wrapper が履歴で確かめて exit 0 で終わる。確かめきれない時（exit 9）も、unit 8 に渡す断片が台本から出る（手で作らない）。
- G3: 二重刻印の守り（`docs/superpowers/specs/2026-10-16-anchor-double-inscription-guard-design.md`。以下「守りの設計書」）の性質を 1 つも弱めない。

**目標でないもの**
- 2 つ目の履歴の口を足すこと（§4.1。今は健全な候補が無い）。
- `/tmp` の置き場の直し（token・dry-run log・断片が `/tmp` に在り、2026-12-03 の `guard-tmp-write.py` とぶつかる件）。7c の経路に関わるが、この設計の 4 つとは別の工程として総監督に返す（§11 の 4）。
- 稽古の台本（`scripts/run-testnet-rehearsal.sh`）と 7b.5 の中身。どちらも変えない（§4.3 の注）。

**失敗とみなすもの（技術的に動いても）**
- 経営者の手の作業が 1 つでも増える（memory `feedback_no_new_operator_manual_steps`）。
- 「出力が読めない」を、履歴の証拠なしに成功と扱う（安全な側を外す）。
- 判定を緩める設定の鍵・旗を足す（守りの設計書 J2「止める旗は作らない」）。

## 3. 制約

- PRIME DIRECTIVE（`docs/CONSTITUTION.md` の先頭）: wrapper を変えたら、mainnet で使う前に testnet で同じ形を通す（gate 1「same library version」）。だから §9 の稽古は必須で、2027-01-11 より前に済ませる。
- 経営者の手は proton の keystore の unlock/lock と、認可の復唱だけ。稽古でも同じ。
- AI は Docker・host・push・broadcast を独自にしない。稽古の起動は経営者の chat での指示 1 回につき 1 回（`scripts/cycle-transition.sh:719`）。
- 守りの設計書の §11.10（J1 = 床が見えた時だけ「無い」・J2 = 止める旗なし）はそのまま。
- 憲法の 0 章の 8 つ: 互換の層を残さない・予防の抽象を作らない・既に在る部品を先に使う。

## 4. 案と推奨（つまずきごと）

### 4.1 つまずき 1: 索引の不調に、認可の前に気づく

**芯の考え**: 7c の中の check A と **同じ前提を、同じコードで、認可の前に** 走らせる。新しい読み手は作らない。

| 案 | 中身 | 得るもの | 失うもの |
|---|---|---|---|
| **A（推奨）** | 7b（`scripts/preview-cycle-anchor-broadcast.sh`）の `[4/5]` に、`scripts/check-cycle-anchor-absent.sh --chain=mainnet-a --memo-prefix=<dry-run log の memo_prefix>` を子として呼ぶ行を足す。exit 0 でなければ 7b を新しい exit 12 で止め、「unlock しない・認可を求めない」と印字する | 7b は unlock と認可の直前に走る（12-07 は 13:43 の 7b の時点で eosusa は既に Error だった → 1 回目は認可の前に止まっていた）。守りの設計書 §3 の「Optional (T6): the 7b preview could call the same library function as one more read-only pre-check」そのもの | 7b と 7c の間に索引が壊れたら、7c の check A が断る（今と同じ。何も送らない） |
| B | 7b.5（host）に `/v2/health` を足す | host の確かめが 1 か所に集まる | 7b.5 は「unit 8 が過去の tx を引けるか」の確かめで、7c の前提（この cycle の刻印が無い・床が見える）とは別の仕事。混ぜると 1 部品 2 仕事になり、しかも absence の判定を 2 つ目の場所に書くことになる |
| C | 新しい単位 7b.6 を転換の表に足す | 単位として見える | `scripts/cycle-transition.sh:457` の「順番は CYCLE_GATE と一字一句同じ」・単位の数を数える試験・状態の読み（`:1645` の 17 単位の一覧）が全部動く。A と同じ確かめに対して変更が大きい |

**base を 1 つにするか、「どれか健全な 1 つ」で通すか（依頼の 1 の後半）**

今の作りの事実（`5b36568`）:
- wrapper の check A（`bin/safe-broadcast:1027-1065`）は「どの base にも見つからず、**少なくとも 1 つの健全な base** で床つきの不在が見えた」で通す。不健全な base は飛ばす。
- 読み取りの absence check（`scripts/check-cycle-anchor-absent.sh:48-50`）は「**全ての base** で不在」で通す（"One base's 'absent' never decides alone"）。UNKNOWN の後の再実行の判断という、一番危うい場面のための厳しさ。
- 今は base が 1 つなので、2 つは同じ答えを出す。

2026-12-07 15:3x に読むだけで測った `/v2/health`: saltant は全て OK（missing_blocks 0）。eosusa は Elasticsearch=Error（first_indexed_block 4・missing_blocks 4。最初の 3 ブロックが無いので、恐らく恒常的に Error）。protonuk も Elasticsearch=Error。cryptolions・metalx は `/v2/health` を出さない（Hyperion ではない）。**今、健全な 2 つ目の候補が無い。**

| 案 | 中身 | 得るもの | 失うもの |
|---|---|---|---|
| **1 つのまま（推奨）** | `history_bases` は saltant 1 つ。absence check は「全部」のまま。7b が認可の前に不調を見つける（上の A） | 守りの深さ（absence check の「全部」）を保つ。変更が無い。vault の記録「ブロックが揃っていてもアクションが欠けることがある」に対して、1 つの口の「無い」だけで再実行を決めない形が残る | saltant が当日壊れたら、12-07 と同じく base を入れ替えるコミット（CI・deploy で 30〜60 分）が要る。その判断は経営者 |
| 2 つにして「どれか」 | 2 つ目の base を足し、absence check も wrapper と同じ「どれか健全な 1 つ」にそろえる | 片方が壊れても止まらない | 今、健全な候補が無い（足しても飛ばされるだけ）。absence check の「全部」は守りの設計書が再実行の判断のために選んだ厳しさで、これを緩める |
| 2 つにして「全部」のまま | 2 つ目を足し、どちらも今の規則 | 守りは最も深い | 片方でも不調なら止まる。今の候補は常に Error なので、毎回止まる |

推奨は「1 つのまま」。健全な 2 つ目が実際に現れた時に、改めて設計室に戻す（今に無い要件の層を作らない）。

### 4.2 つまずき 2: 確認の語の渡し方

| 案 | 中身 | 得るもの | 失うもの |
|---|---|---|---|
| **A（推奨）** | 7c を `--non-interactive` で起動する形に固定する（`scripts/cycle-transition.sh` の 7c の行・7b の `[5/5]` の印字・`docs/CYCLE_GATE.md` の 7c）。token を書く命令と 7c の起動を **1 行の `&&` でつなぐ**（非対話では token の期限が 60 秒。`bin/safe-broadcast:1523-1529`）。wrapper は、非対話でも `BROADCAST CONFIRMATION` の表示の塊を stderr に出す（今は対話の時だけ。記録に残すため）。読む `read` だけを対話の時に限る | testnet の稽古（7a）は既に `--non-interactive` で wrapper を呼んでいる（`scripts/run-testnet-rehearsal.sh:580`）。mainnet も同じ呼び方になり、PRIME DIRECTIVE gate 1 の「同じ形」に近づく。token の期限が 300 秒 → 60 秒に縮む（厳しくなる） | 確認の語という儀式が消える。ただし 12-07 の流れでは語は AI が打っており、gate 2 の実体は chat の復唱（`docs/CYCLE_GATE.md` の「認可の返答形式」）。失う守りは無い |
| B | 確認の語を残し、7c の行を `printf 'BROADCAST mainnet-a\n' \| …` で始める形に固定する | wrapper の表示を変えない。token の期限は 300 秒のまま | AI が語を打つ儀式が残る。稽古と mainnet で呼び方が違うまま |

A の 60 秒の見積もり（builder check の問い 7）: token の時刻を確かめる gate 2（`bin/safe-broadcast:1504`）より前に走るネットワークの待ちは gate 1 の testnet の履歴の引きだけで、`sb_history_lookup`（`:748-760`）は v1 と v2 を各 15 秒の上限で引く。testnet の base は 1 つなので、最悪 30 秒。gate 4 は手元のファイルだけ。だから 60 秒に収まる（余り 30 秒）。mainnet の非対話はまだ実物で通っていないので、W2 は「gate 1 が 2 回とも上限まで待つ偽の curl でも gate 2 を通る」試験を 1 つ足す。間に合わなくても exit 3 で何も送らない（G1 の失敗にはなる）。

どちらでも、**印字の行に渡し方が入っていることを試験で数える**（`tests/cycle-transition/` に「7c の行に `--non-interactive` が在る」の 1 項）。

### 4.3 つまずき 3: keystore の lock に、認可の前に気づく

推奨は 1 つ（他の形は弱い）: **確かめる関数を 1 か所に置き、3 か所から呼ぶ。**

- 部品: 新しいライブラリ `scripts/lib/keystore-unlock-probe.sh` の関数 `ksp_keystore_is_unlocked`。今の `$HOME` のまま `timeout <KSP_TIMEOUT_SECONDS> proton key:list < /dev/null` を呼び、**全てが揃った時だけ** 0（開いている）: rc 0・時間内に終わった・stdout に公開鍵の形（`PUB_K1_…` か `EOS…`）が 1 つ以上・stdout と stderr のどこにも語 `KSP_PROMPT_WORD`（`password`。大文字小文字を問わない）が無い。それ以外（時間切れ 124・rc ≠ 0・鍵 0・prompt らしい語が出た・`timeout` が無い・`proton` が無い）は全て 1（開いていない、または分からない）。prompt の正確な文は lock の時の `key:list` について記録が無い（`docs/CYCLE_GATE.md` に在るのは `key:lock` の prompt だけ）ので、文の一致ではなく語の有無で見る（広く拾う側＝安全な側。設計室の判断）。なお lock の keystore は鍵を並べないので、鍵の数だけでも 1 に倒れる。語の確かめは重ねの守り。
- 呼ぶ所:
  1. 新しい読み取りの台本 `scripts/check-keystore-unlocked.sh --chain=<mainnet-a|testnet-a>`: 7c の箱で、**経営者の unlock の後・認可を求める前** に AI が走らせる。**HOME は呼んだ側のものを使わず、`--chain` から `scripts/lib/operator-paths.sh` の名前（`FYD_KEYSTORE_MAINNET_REL`・`FYD_KEYSTORE_TESTNET_REL`）で組み、その HOME で関数を呼ぶ**（呼んだ側の HOME が別の network の keystore を指していて偽の「開いている」になる道を作らない。設計室の判断）。exit 0 で `UNLOCKED keystore=<mainnet|testnet> keys=<n>` の 1 行。lock なら exit 2 で「unlock を経営者にお願いする（新しい手ではない。stop 4(a) の unlock がまだ効いていない）」。
  2. `bin/safe-broadcast`: `require_project_keystore_home`（`:1599`）の直後・gate 3 の前に呼ぶ。開いていなければ **exit 8**（既に在る「keystore の守り」の番号。`sign-anchor-event.sh` は 2〜8 を exit 5「何も送っていない」に写すので、写しの表は変わらない）。後ろの守り。
  - 注: 稽古の台本の step 3（`:455-473`）は `key:list` の一覧を使って「チェーンの `@anchor` の鍵が keystore に在るか」まで照らす別の仕事（鍵 0 個は exit 1 で import の案内）なので、置き換えない（builder check の問い 1 への答え。設計室の判断）。台本は wrapper を呼ぶので、wrapper の中の新しい確かめも稽古で通る。
- 呼ぶ所は上の 1・2 の 2 か所。12-07 15:16 に総監督が手で打った確かめ（`key:list` を 15 秒の上限で）と同じもの。手で 2 回目をしないために道具にする（6 章 #18）。

### 4.4 つまずき 4: 載ったのに出力が読めない

| 案 | 中身 | 得るもの | 失うもの |
|---|---|---|---|
| **A（推奨）** | wrapper の push の分類が `unknown` で、**64 hex の tx_id が在る** 時は、履歴で確かめる。確かめ方は id-only の profile の為に既に在る確かめのループ（`bin/safe-broadcast:1866-1912`）を関数 `sb_confirm_tx_in_history` に出し、processed の profile にも使う。確かめられた（その tx が引けて、`{account,name}` の組が送った物と同じ）→ exit 0。確かめきれない → exit 9 | CLI の出力の書式（`get abi for` に限らず、版が上がって変わる物）に依存しない。証拠は unit 8 と同じ「チェーンの履歴」。既に在るループの再利用で、新しい判定を書かない。7a（稽古）も同じ理由で exit 9 だったので、7a も exit 0 になり、7b に tx_id が自動で渡る | push の後に最大 60 秒（20 回 × 3 秒。`FYD_SB_CONFIRM_*` の既定）待つことがある。履歴の口が壊れていれば exit 9（今と同じ扱い） |
| B | `sb_receipt_is_executed` の前に、決まった雑音の行 `get abi for <口座名>` だけを落とす | 小さい | CLI の書式に依存し続ける（次の版で別の行が出れば、また止まる）。exit 9 の時の断片の問題は残る |

推奨 A の細部:
- tx_id の無い unknown（出力が空・deadline 等）は今のまま exit 10。
- **exit の意味をそろえる**: 0 = tx_id があり履歴で確かめた（processed の profile では、読めた receipt が executed の時も今どおり 0）／9 = tx_id はあるが確かめきれない／10 = tx_id が無く結果が分からない。
- **exit 9 では、stdout に tx_id を 1 行出す**（今は stderr の帯だけ）。exit 0 と同じ 1 行の形。`sign-anchor-event.sh` の分類（`:218-238`）は rc 9 を stdout に関わらず unknown にするので、成功と取り違えない。
- `sign-anchor-event.sh` は、wrapper の rc が 9 で stdout がちょうど 64 hex の 1 行の時だけ、断片を **`--output` のファイルにだけ** 書き（stdout には出さない。`docs/CYCLE_GATE.md` の「成功の証拠は stdout の断片の tx_id だけ」を保つ）、stderr に `UNCONFIRMED fragment written: <path> tx_id=<tx_id> — unit 8 decides` の 1 行を出して、exit 9 で終わる。断片の形は exit 0 の時と同じ（`RECEIPT_JSON` を作る処理を関数 `sae_build_receipt_fragment <tx_id>` に出し、2 か所から呼ぶ）。unit 8 の 7-gate はチェーンで独立に確かめるので、載っていない tx_id の断片は unit 8 で落ちる（安全な側）。
- `docs/CYCLE_GATE.md` の 7c の exit 9 の道に 1 項を足す: absence check `--not-before=<E>` が 10 を返し、その trx_id が断片の tx_id と同じ時だけ、その断片を 7.5（host へ）と 8 の入力に使ってよい。違えば断片を使わず止めて経営者に報告。**誰が決めるかは変えない**: 今の「trx_id を operator に示し、step 8 の照合（operator の判断）へ」のまま（builder check の問い 4 への答え）。変わるのは、総監督が手で断片を作る作業が無くなることだけ。
- 履歴で確かめられた時は、wrapper が stderr に `CONFIRMED via <base> (round <n>)` の 1 行を出し、audit log の `phase=confirm` の行に `base=<url>` の欄を足す（今は失敗の時の note だけ。builder check の問い 5 への答え。設計室の判断）。§9 の R5 の実物の証拠は、この audit log の行。
- 2026-11-24 の注記（`docs/CYCLE_GATE.md:1343-1355`）は外す。

## 5. 決めた形（つまずきごとのまとめ）

| # | 変える部品 | 何をする | 経営者の判断 |
|---|---|---|---|
| 1 | `scripts/preview-cycle-anchor-broadcast.sh` | `[4/5]` で absence check を子として呼び、0 以外なら exit 12 で止める | base の数（§4.1）: 推奨は 1 つのまま |
| 2 | `scripts/cycle-transition.sh`・`scripts/preview-cycle-anchor-broadcast.sh` の `[5/5]`・`docs/CYCLE_GATE.md`・`bin/safe-broadcast`（表示の塊） | 7c を `--non-interactive`、token と起動を 1 行に | 確認の語をやめる（§4.2 A）か残す（B） |
| 3 | 新 `scripts/lib/keystore-unlock-probe.sh`・新 `scripts/check-keystore-unlocked.sh`・`bin/safe-broadcast` | 開いているかを 1 つの関数で確かめ、認可の前と送る直前に使う | 無し（技術の判断） |
| 4 | `bin/safe-broadcast`・`scripts/sign-anchor-event.sh`・`docs/CYCLE_GATE.md` | tx_id のある unknown は履歴で確かめる。exit 9 でも断片を `--output` に書く | 履歴で確かめて成功とする（§4.4 A）か、行の読み方だけ直す（B） |

7c の当日の流れ（変えた後）: 7a → 7b（**absence check を含む**。0 以外なら unlock に進まない）→ 7b.5（今のまま）→ 経営者の unlock（今のまま）→ **AI が `check-keystore-unlocked.sh`** → 認可の復唱（今のまま）→ **AI が token と 7c を 1 行で**（`--non-interactive`）→ exit 0 なら断片あり → 7.5 → 8。経営者の手の数は今と同じ（unlock・復唱・lock）。

## 6. コーディングの 7 つの節

### 6.1 フレームワーク・既存の部品
- 新しい依存は無い。`jq`・`curl`・`timeout`（GNU coreutils。稽古の台本が既に要求する。`scripts/run-testnet-rehearsal.sh:383-388`）・`proton` だけ。
- 再利用: absence の判定 = `scripts/check-cycle-anchor-absent.sh`（子として呼ぶ。判定を写さない）。履歴での確かめ = `bin/safe-broadcast` の id-only のループ（関数に出して共用）。keystore の確かめ = 稽古の台本の `timeout … proton key:list </dev/null` の呼び方（2026-07-31 から lock の keystore に当ててきた形）をそのまま使う。断片の形 = `sign-anchor-event.sh` の `RECEIPT_JSON`（関数に出して共用）。
- 自分で書くのは「関数に出す」と「呼ぶ」だけ。新しい読み手・新しい判定は書かない。

### 6.2 定義の表

| 名前 | 値 | 置き場 |
|---|---|---|
| `KSP_TIMEOUT_SECONDS` | `15`（12-07 に開いた keystore で 15 秒の上限で通った実測。稽古の今の 5 秒より長くするのは、開いている時の誤判定を避けるため。lock の時に失うのは最大 15 秒） | `scripts/lib/keystore-unlock-probe.sh` の定義の節 |
| `KSP_PROMPT_WORD` | `password`（大文字小文字を問わない。§4.3） | 同上 |
| `KSP_PUBKEY_PATTERN` | `(PUB_K1_\|EOS)[1-9A-HJ-NP-Za-km-z]+`（稽古の台本の今の形） | 同上 |
| `FYD_SB_CONFIRM_ATTEMPTS`・`FYD_SB_CONFIRM_INTERVAL` | 既定 20・3（既に在る。範囲 1–60・0–30） | `bin/safe-broadcast`（今の場所のまま） |
| preview の exit 12 | 「この cycle の不在が証明できない（absence check が 0 以外）」 | `scripts/preview-cycle-anchor-broadcast.sh` の exit の表 |
| `check-keystore-unlocked.sh` の exit | 0 開いている／2 開いていない・分からない／1 使い方の誤り（HOME は `--chain` から組むので、HOME の守りの exit 8 は無い） | その台本の頭の表 |
| 非対話の token の期限 | 60 秒（既に在る。`bin/safe-broadcast:1523-1529`） | 変えない |

keystore の HOME の道（`~/.config/metal.freedom-yield.com/key/mainnet` 等）は `scripts/lib/operator-paths.sh` の名前だけを使う（今のまま）。

### 6.3 MVC の分け方（CLI なので 入口／処理／保存）
- 入口: `check-keystore-unlocked.sh`（引数を読み、関数を呼び、1 行を出す）・`preview-cycle-anchor-broadcast.sh` の `[4/5]`（子を呼んで印字）・`cycle-transition.sh` の 7c の行（印字だけ）。
- 処理: `ksp_keystore_is_unlocked`（判定だけ。印字しない）・`sb_confirm_tx_in_history`（判定だけ）・`sae_build_receipt_fragment`（形を作るだけ）。
- 保存: wrapper の audit log（`phase=confirm` の行を processed の profile でも書く）・`write_output_fragment`（今のまま）。

### 6.4 デザインパターン
- 無し（今 1 つ）。keystore の確かめも履歴の確かめも、種類は 1 つ。素直な関数にする。

### 6.5 命名
- ライブラリの関数は、ファイルの頭字の接頭辞（`ksp_`）＋真偽を返すので `is_`。wrapper の関数は今の `sb_` の規則、`sign-anchor-event.sh` は今の `sae_` の規則。
- 台本の名前は「動詞-対象」（`check-keystore-unlocked.sh`。`check-cycle-anchor-absent.sh` と同じ形）。
- 印字の 1 行は大文字の語で始める（`UNLOCKED`・`UNCONFIRMED`。既に在る `ABSENT`・`REACHABLE` と同じ）。

### 6.6 横断の部品（Utility）
- `scripts/lib/keystore-unlock-probe.sh`（新）: keystore が開いているかの判定。呼ぶのは 3 か所（§4.3）。
- `scripts/lib/anchor-history-read.sh`・`scripts/lib/require-keystore-home.sh`・`scripts/lib/operator-paths.sh`: 今のまま使う。
- 同じ処理を 2 か所に書かない: id-only のループは関数に出して、元の場所はその呼び出しにする。稽古の台本の step 3 は鍵の照合という別の仕事なので残す（§4.3 の注）。

### 6.7 部品の大きさとつなぎ目

| 部品 | 1 つの仕事 | つなぎ目 |
|---|---|---|
| `ksp_keystore_is_unlocked` | 今の `$HOME` の keystore が開いているかを答える | 引数なし。rc 0 = 開いている／1 = それ以外。stdout に見えた鍵の数を 1 行（呼ぶ側の印字用）。stderr に理由を 1 行 |
| `check-keystore-unlocked.sh` | 認可の前に keystore が開いているかを人に見せる | 引数 `--chain=`。exit は §6.2 |
| `sb_confirm_tx_in_history <tx_id>` | 送った tx が履歴に載り、`{account,name}` の組が送った物と同じかを確かめる | rc 0 = 確かめた／1 = 確かめきれない。`CONFIRM_NOTE` を設定。audit log に `phase=confirm` を 1 行 |
| wrapper の結果の出し方 | exit 0 / 9 / 10 の意味（§4.4）。exit 0 と 9 は stdout に tx_id の 1 行 | 頭の exit の表を書き直す（9 の説明を「profile を問わず」に） |
| `sae_build_receipt_fragment <tx_id>` | 断片の JSON を作る | stdout に JSON。呼ぶのは exit 0 の道と exit 9 の道 |
| preview の `[4/5]` の absence の行 | 7c の check A と同じ前提が今あるかを見せる | 子の exit を印字し、0 以外は exit 12 |

古くなる物: `docs/CYCLE_GATE.md:1343-1355` の注記・`[5/5]` の「typing verbatim」の行・7c の箱の確認の語の説明（§4.2 A を選んだ時）。互換の層を残さず消す。

## 7. AI が外に働きかける口の 5 つの節（憲法 6 章 #20）

新しい口は作らない（既に在る broadcast の口の直し）。それでも 5 つを書く。
1. **絞った権限**: 送るのは `<刻印の口座>@anchor` の権限だけ（今のまま）。新しい確かめは `proton key:list`（手元の keystore を読むだけ）と履歴の GET だけで、署名も送信もしない。
2. **上限**: 1 回の 7c で 4 つの transfer × 0.0001 XPR（今のまま）。1 cycle に 1 回（check A と journal。今のまま）。履歴の確かめは最大 20 回 × 3 秒、keystore の確かめは 15 秒。push は自動で再送しない（今のまま）。
3. **許可の一覧**: push の先は profile の `node_hosts`（gate 3。今のまま）、履歴の口は profile の `history_bases`（今のまま）。足さない。
4. **読まれる記録とその読み手**: Mac の wrapper の audit log（`phase=pre`・`post`・`confirm`。processed の profile でも `confirm` の行が出るようになる）。読み手は 7c の後の AI（総監督）と journal（次の試行を止める）。exit 9 の断片のファイルは unit 8 が読む。
5. **人の承認の所**: 経営者の chat での復唱つきの認可（gate 2。1 回につき 1 回）と、keystore の unlock/lock（経営者の手）。どちらも今のまま。この設計は、承認を **無駄にしない**（認可の前に機械で止める）だけで、承認を減らしも増やしもしない。

## 8. 守る性質・壊して落とす項目・欠けの表

### 8.1 守る性質（不変条件）
- P1: keystore の確かめは、全ての条件が揃った時だけ「開いている」。欠け・時間切れ・prompt・想定外の出力は全て「開いていない」（憲法 org §5.3）。
- P2: wrapper は、keystore が開いていないと分かったら、`proton chain:set` も push も呼ばずに exit 8。
- P3: tx_id の無い unknown は、決して exit 0 にならない。tx_id のある unknown が exit 0 になるのは、履歴で tx が引け、`{account,name}` の組が送った物と一致した時だけ。
- P4: exit 9 の時、`sign-anchor-event.sh` の stdout は空（断片はファイルにだけ）。exit は 9 のまま。
- P5: 7b は、absence check が 0 でなければ exit 0 にならない。
- P6: 7c の印字の行は `--non-interactive` を含み（§4.2 A の時）、token を書く命令と同じ 1 行。
- P7: check A・journal・J1（床）・テストネット限定の旗の扱いは変わらない（守りの設計書 §7 の試験が全て緑のまま）。

### 8.2 壊して落とす項目（確認役が使う。変異の試しは safe-run の中で。6 章 #23）
- K1: `ksp_keystore_is_unlocked` の prompt の確かめを外す → 「鍵は出たが prompt も出た」偽の proton の試験が落ちる。
- K2: 時間切れ（rc 124）を 0 に倒す → 「眠り続ける偽の proton」の試験が落ちる。
- K3: wrapper の probe の呼び出しを消す → 「lock の偽の proton で exit 8・`chain:set` が呼ばれていない」試験が落ちる。
- K4: `sb_confirm_tx_in_history` の組の比べを外す → 「履歴は別の action の組を返す」試験が exit 0 になって落ちる。
- K5: tx_id の無い unknown にも確かめを走らせる → 「tx_id 無し・履歴は何かを返す」試験が落ちる（exit 10 のはず）。
- K6: exit 9 で断片を stdout にも出す → P4 の試験が落ちる。
- K7: preview の absence の exit を無視する → 「absence check が 3 を返す偽の子」の試験が落ちる（exit 12 のはず）。
- K8: 7c の行から `--non-interactive` を消す → `tests/cycle-transition/` の項が落ちる。

### 8.3 欠けの表（判定の部品の入力ごと）

`ksp_keystore_is_unlocked`:

| 入力 | 欠け・NULL・想定外 | 答え |
|---|---|---|
| `timeout` | PATH に無い | 1 |
| `proton` | PATH に無い | 1 |
| rc | 124（時間切れ）・0 以外 | 1 |
| stdout | 空・鍵の形が 0 | 1 |
| stdout/stderr | prompt の文が在る | 1（鍵が出ていても） |
| 全て揃う | rc 0・鍵 ≥ 1・prompt 無し | 0 |

`sb_confirm_tx_in_history`（tx_id は呼ぶ前に 64 hex と確かめ済み）:

| 入力 | 欠け・想定外 | 答え |
|---|---|---|
| history_bases | 空 | 1 |
| 履歴の答え | 引けない・JSON でない・`executed:false` | その回は未確認、次の回へ。全部の回で同じなら 1 |
| action の組 | 送った物と違う・読めない・空 | 1（`CONFIRM_NOTE` に理由） |
| 送った物の組 | 読めない・空 | 1 |
| 揃う | 引けて組が一致 | 0 |

`sign-anchor-event.sh` の exit 9 の断片:

| wrapper の rc | stdout | 断片 |
|---|---|---|
| 9 | ちょうど 64 hex の 1 行 | `--output` にだけ書く |
| 9 | 空・2 行以上・64 hex でない | 書かない（今と同じ） |
| 10 ほか | 何でも | 書かない |

## 9. testnet の稽古の段取り（2027-01-11 より前・平日の稼働帯）

経営者の手は testnet の keystore の unlock と lock の 2 つだけ（今の 7a と同じ）。稽古の起動は経営者の chat での指示 1 回につき 1 回。新しい手は足さない。

| 段 | 誰 | 何 | 期待 |
|---|---|---|---|
| R0 | AI | 実装の束が main に入り、CI が緑（push は経営者の確認） | 緑 |
| R1 | AI（読むだけ） | testnet の keystore が **lock のまま**（ふだんの状態）で `check-keystore-unlocked.sh --chain=testnet-a` | exit 2・`UNLOCKED` の行が無い（lock を見つけた実物の証拠） |
| R2 | AI（読むだけ） | mainnet で `check-cycle-anchor-absent.sh --chain=mainnet-a --memo-prefix=fya1c9` | exit 0・`floor=fya1c8`（cycle 9 は未刻印・床は 12-07 の刻印） |
| R3 | 経営者 | testnet の keystore を unlock（今の 7a と同じ手） | いつもの password で開く（R1 の確かめが password を作り替えていないことの実物の証拠。開かなければ止めて報告。testnet なので mainnet には及ばない） |
| R4 | AI（読むだけ） | `check-keystore-unlocked.sh --chain=testnet-a` | exit 0・`UNLOCKED keystore=testnet keys=<n>` |
| R5 | 経営者の指示 → AI | 稽古 `run-testnet-rehearsal.sh` を 1 回 | **exit 0**（今まで 9）・tx_id の自動の印字。Mac の audit log の `phase=confirm` の行に `confirmed=1 base=<url>` が在れば、§4.4 A の道を通った実物の証拠（CLI がまだ `get abi for` を出している時。読めた receipt で 0 になった時はその行が無く、それも記録する） |
| R6 | 経営者 | testnet の keystore を lock | ― |
| R7 | AI（読むだけ） | `check-keystore-unlocked.sh --chain=testnet-a` | exit 2（閉じたことの実測。12-07 に手でした確かめを道具で） |

試験の中だけで確かめるもの（実物で起こさない。守りの設計書 Q4 と同じ考え）: 確かめきれない exit 9 と断片（K6）・wrapper の lock の時の exit 8（K3。稽古の台本は wrapper の前に同じ関数で止まるので、実物では台本の exit 2 が出る）・7b の exit 12（K7）。

記録は `docs/REHEARSAL_2027-01-XX.md`（日付は当日）に、段ごとの命令・exit・時刻を書く。

## 10. 工程の分け方（触ってよいファイル。重ならない）

| 工程 | 触ってよいファイル | 依存 |
|---|---|---|
| W1 keystore の確かめ | 新 `scripts/lib/keystore-unlock-probe.sh`・新 `scripts/check-keystore-unlocked.sh`・新 `tests/keystore-unlock-probe/` | 無し |
| W2 wrapper | `bin/safe-broadcast`・`tests/safe-broadcast/`（等価の試験 `test-safe-broadcast-equivalence.sh` の golden は作り直さない。2026-11-17 の先例どおり、probe と表示の塊で変わる場面のブロックを golden から消し、消したことと新しく固定した試験の名を試験の頭の注に書く。設計室の判断。builder check の問い 6） | W1 の関数名と rc の形（このつなぎ目の表で先に決めた）。W1 の合流の後に結合の試験 |
| W3 断片 | `scripts/sign-anchor-event.sh`・`tests/sign-anchor-event/` | W2 の「exit 9 で stdout に tx_id」の形（§4.4）。並行で書ける |
| W4 7b | `scripts/preview-cycle-anchor-broadcast.sh`・`tests/preview-cycle-anchor-broadcast/` | 無し |
| W5 手順 | `scripts/cycle-transition.sh`・`tests/cycle-transition/`・`docs/CYCLE_GATE.md` | 無し（文言は W1〜W4 の名前を使う） |

W1・W3・W4・W5 は同時に始められる。W2 は W1 のつなぎ目が決まっているので同時に書き、合流は W1 の後。確認役は束の最後に 1 回（段 3 なので盲検・変異の網は safe-run の中）。デプロイ（main への push）の前に監査室を 1 回。

## 11. 経営者が決めること（推奨が先頭）

1. **確認の語をやめて、7c を稽古と同じ非対話の形にするか**（§4.2）。推奨: やめる（A）。語は今も AI が打っていて、認可の実体は chat の復唱。token の期限は 300 秒 → 60 秒に縮む（送る前の待ちは最悪 30 秒の見積もりで収まるが、mainnet の非対話はまだ実物で通っていない。間に合わなければ何も送らずに止まり、認可がもう 1 回要る）。
2. **送った後に結果が読めない時、履歴で確かめて成功とするか**（§4.4）。推奨: する（A）。証拠は unit 8 と同じチェーンの履歴。CLI の版が変わっても止まらない。7a も exit 0 になる。
3. **履歴の口は 1 つのままにするか**（§4.1）。推奨: 1 つのまま。今、健全な 2 つ目が無い（測った）。当日 saltant が壊れたら、12-07 と同じく入れ替えのコミットを経営者が決める。
4. （この設計の外・総監督へ）`/tmp` の置き場（token・dry-run log・断片）と `guard-tmp-write.py` のぶつかりを、2027-01-11 の前に別の工程で直すか。12-07 は hook を外して起動し直した。

## 12. builder に任せること・UNVERIFIED

- 任せる: 関数の中の書き方・試験の偽の `proton` の作り方・印字の文の言い回し（意味は §4〜§8 のとおり）。
- builder の判断として決めた所（設計室の判断）: `KSP_TIMEOUT_SECONDS` = 15・preview の新しい exit = 12・`check-keystore-unlocked.sh` の exit の番号。
- UNVERIFIED: (1) proton CLI 0.1.100 が lock の時に `key:list` でも prompt を出すか、時間切れになるか（どちらでも P1 で 1 になる）。R1 で実物を見る。(2) 12-07 の 4 回目の push の stdout の正確な形（`get abi for` の行の数）。§4.4 A は形に依存しないので、設計は変わらない。(3) saltant の Hyperion が、送った直後の tx を 60 秒以内に引けるか（12-07 は 7c の rc 9 の直後に引けた）。R5 で見る。(4) lock の keystore に入力なし（EOF）で `key:list` を当てた時、password の「作り直し」に進まないこと。同じ呼び方は稽古の台本が 2026-07-31 から lock の時に当ててきて、その後の unlock は通ってきた（12-07 の閉めた後の確かめも同じ）が、明示の確かめは無い。だから R1 は testnet で先に当て、R3 の unlock で確かめる。mainnet の keystore には、7c の当日に unlock の後（開いている時）にだけ当てる。

## 13. builder check の結果（2026-12-07・opus の新しい読み手 1 回）

問いは 7 つ。仕分け:
- 既に答えがあった・この設計書に答えを書いた: 問い 4（exit 9 の道の判断は経営者のまま。§4.4）・問い 7（60 秒の見積もり。§4.2）。
- 小さい（設計室が決めて印を付けた）: 問い 1（稽古の台本の step 3 は置き換えない。§4.3 の注）・問い 2（prompt は語で見る・EOF の確かめは R1→R3。§4.3・§12）・問い 3（HOME は `--chain` から組む。§4.3）・問い 5（成功の時の stderr の行と audit log の `base=`。§4.4）・問い 6（等価の試験は先例どおりブロックを消す。§10）。
- 経営者のもの: 新しく出た物は無し。問い 7 は §11 の 1 の得失に入れた。
