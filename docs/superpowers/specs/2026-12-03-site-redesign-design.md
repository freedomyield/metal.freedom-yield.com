# 設計書: 公開サイトの作り直し（サイトマップ・デザイン・UI を一から）

- 日付: 2026-12-03（総監督のセッション。コードはまだ書いていない）
- 状態: 設計（経営者の承認待ち）。2026-12-03 の対話で経営者が決めたこと: 入口は C 案（短いトップ ＋ 2 つの入口）・サイトマップの案・方向は「インタラクティブで先進的・ハイテク」・画面の明るさは A 案（記録の画面は暗い計器盤、機関の文書は明るい紙）・記録の帯の日の色は A 案（その日の観測。累積の稼働は別の線）
- 監査の段: **段 1**（サイトの見た目と表示）。JS は公開の JSON を読んで表示するだけで、DB へ保存しない。部品ごとの段は 10 章
- 使ったスキル: superpowers:brainstorming・research-vault-first・knowledge-review・frontend-design・design:design-critique・design:design-system・dataviz・copywriting・coding-design（芯 ＋ design-sections.md）・design-view
- vault を引いた結果: `~/claude-obsidian` を `metal.freedom-yield`・`サイトマップ`・`site redesign`・`情報設計` で引いた。サイトの作りに関わる記録は 0 件。中央の知見（knowledge-review）から 2 件を当てはめた（6.6・6.8）。外の事例は Web で調べた（GitHub・Cloudflare・OpenAI の状況ページ、Kiln・Chorus One・P2P.org・Everstake・Rated の入口）
- 機械化した道具か、しない理由: 生成した HTML と素の食い違い・英語のページへの日本語の混入・色の対比は、機械の門にする（9 章）。今のサイトの批評は 1 回限りの読みなので手で行った
- 公開の repo なので、host の名・IP・アカウント名・鍵の置き場を書かない

## 0. 何をするか（1 文）

`public/` の 42 ページ（英語 21・日本語 21）を、Eleventy で 1 か所の素（ナビ・型・文字の辞書）から組み立てる作りに替え、トップを「今も動いている記録」を触って確かめる短い画面に、機関向けのページを中身の種類ごとの 4 つの型に作り直す。公開データ（`public/api/` の JSON・JSONL・署名・`llms.txt`・`openapi.json`）は、中身も出し方も変えない。

## 1. なぜ（経営者の言葉から）

1. 「ちょっと先進的じゃない」「デザインがもっさりしている」
2. 「継続してバリデートが取り組んでることを、わかりやすく、きれいにカッコよく見せたい」
3. 「銀行機関向けに追加で作成されたページがどれも一緒」「サイトマップもぐちゃぐちゃ」
4. 「jsonか何かで、銀行向けに開示をしてるはず。それらは継続してできるようにしてほしい」
5. 方向: 「インタラクティブな方向性」「先進的な、ハイテクイメージ」

今のサイトの批評（2026-12-03 に公開のサイトを画面で撮って確かめた）:

- トップは縦に約 13,800px。3D の針金の図（three.js）と、虹色の帯の英語の大文字の見出し（TRACK RECORD・ONE NODE AMONG MANY）が繰り返す。中身はスクロールで出る作り（`.reveal`）で、画面を撮るとほぼ白紙に写る
- 機関向けのページは、どれも「中身と関係の無い写真（基板・コード・会議の人物）＋ 白い箱の題 ＋ 左の一覧」の同じ形で、ページの見分けがつかない
- 一番の資産である公開データ（90 日分の日ごとの稼働と peer 数・cycle ごとの最終成績・毎 cycle のチェーンへの刻印）が、画面では奥に埋もれている
- グローバルナビは「状態・概要・機関向け・委任者向け・技術者向け」の 3 つの読み手の混在

## 2. 目標・目標外・失敗の条件

**目標**

- G1 トップを短くし（目安 2 画面）、「今も動いている」ことと 2 つの入口（Metal のユーザー・機関の方）を最初の画面で示す
- G2 毎日の記録を触って確かめられる（なぞる・押す・元の JSON を開く）
- G3 機関向けのページを 4 つの型（点数表・規程・証拠の台帳・変更の履歴）で見分けられるようにし、`/institutions/` のハブから辿れるようにする
- G4 ナビ・フッター・型を 1 か所で定義し、サイトマップが再び散らからない作りにする
- G5 公開データの開示を今のまま続ける（9 章の門で守る）

**目標外**

- 開示の文書（規程・リスク開示・誓約など）の中身の書き換え。文はそのまま新しい型に移す（Constitution §2 の 3「開示の正しさ」を優先）。見出しの英語を日本語にするなど、型に合わせる最小の整えだけ
- SEO・ブログ・啓蒙の記事の追加（「知っている人だけが見るサイト」の決まりのまま）
- 運用者だけが見る `/status/`（Cloudflare Access の内側）の見た目
- host の cron・JSON を作る台本の変更（ただし 8.3 の 1 行を除く）
- 90 日より前の日ごとの稼働の公開（今の公開は 90 日分だけ。全期間の公開は別の提案にする）
- Google Analytics の扱い（今のまま）

**失敗の条件（動いても失敗とみなす）**

- 公開の JSON の項目名・置き場・中身が 1 つでも変わる／画面の数字が JSON と食い違う
- 既存の URL が 1 つでも 404 になる
- 英語のページに日本語が混ざる（過去 3 回以上の再発。メモリの決まり）
- 誇張・最上級の言葉、小さな自己 stake を隠す表現が入る（Constitution §3.2）
- 3D の背景のような、常に重く動くものが戻る
- 記録の悪い日（cycle 5 など）を目立たなくする・省く

## 3. 制約

| # | 制約 | 出所 |
|---|---|---|
| C1 | CSP: `script-src 'self'`（と GA）・`style-src 'self'`（インラインの style 禁止）・`font-src 'self'`・`connect-src 'self'` ほか。外の CDN から読まない | `caddy/Caddyfile` |
| C2 | CI の html の門: 全ページに `<html lang=…>`・内部リンク切れ無し・外部リンクの属性（`scripts/apply-external-link-attrs.sh --check public`） | `.github/workflows/validate.yml` |
| C3 | 画面の JS が読む JSON の項目名は、書き手の項目名と一致（`scripts/check-field-contracts.py`） | 2026-08-04 の事故 |
| C4 | `llms.txt`・`openapi.json` と実際のファイルの一致、robots・CORS（`tests/agent-readability/`） | 既存の試験 |
| C5 | `public/` の公開の目録（`deploy/publication.json` と T9 の規則、`tests/publication-registry/`） | 既存の試験 |
| C6 | deploy は CI が `public/` を rsync するだけ。host で build しない。host の作る feed は rsync の `--delete` から守られている（`deploy/feed-excludes.txt`） | Constitution §5・W6 |
| C7 | 公開のブランド名は「Metal Freedom Yield」（「Freedom Yield」単体は別プロジェクト） | メモリの決まり |
| C8 | 日本語のページ: 文は日本語、短い飾りの英語（署名・タグライン）は可。英語のページに日本語を出さない（`<details>` には必ず `<summary>`） | メモリの決まり |
| C9 | 誇張・最上級の禁止、自己 stake は小さいまま明示する | Constitution §3.2・メモリの決まり |
| C10 | 12/7 13:00 JST の cycle の転換の前後は、host の台本を動かさない。push は経営者の承認（1 行） | 憲法 6 章 #1・転換の凍結 |
| C11 | 定常の流れに AI を入れない（build と門は Node と台本だけ） | 憲法「流れに AI を入れない」 |

## 4. 作り方の案（Approaches）

| 案 | 中身 | 得るもの | 費用 |
|---|---|---|---|
| **案 1（採用）** Eleventy | ナビ・フッター・型・文字の辞書を 1 か所に置き、42 ページを組み立てる。生成した HTML も repo に入れ、CI で「素から作った結果と `public/` が一致」を確かめる | 散らかりの原因（ナビの写しが 42 個）が無くなる。機関の文書は 1 つ足すだけで正しい型で増える | 開発の時だけの依存（Node・Eleventy、版は固定）と CI の門 1 つ |
| 案 2 手書きのまま | CSS と JS だけ作り直す | 依存が増えない | 42 ページがナビの写しを持ち続け、散らかりが戻る |
| 案 3 自作の組み立て台本 | Python で部品を貼り合わせる | 外の依存が増えない | 成熟した道具の自作（設計の原則 5 に反する）。手入れが続く |

決め方: 経営者は案を 2 回の問いで選ばず、方向（インタラクティブ・明るさ A）だけを決めた。AI の判断で案 1 にし、そう伝えた（経営者は止めていない）。**承認の時に、案 1 でよいかも一緒に見てほしい。**

## 5. サイトマップ

### 5.1 グローバルナビ（全ページで同じ。素は 1 か所）

```
Metal Freedom Yield │ 委任する │ 運用の記録 │ ネットワーク │ 機関の方へ │ データと検証 │ JA / EN
```

### 5.2 木

```
/                         ホーム（暗い）: 今の状態の帯 → 記録の帯 → 2 つの入口 → 3 つの数字
├─ Metal ユーザー向け
│  ├─ /delegate/          委任する（暗い）: 手順・計算機・よくある質問
│  ├─ /journal/           運用の記録（暗い）: 記録の帯の大きな版・cycle の鎖・日誌
│  ├─ /network/           ネットワーク（暗い）: peer の地図・集中度
│  └─ /about-metal/       Metal について（明るい）
├─ /institutions/  【新】 機関の方へ（明るい）: 4 つのまとまり・型の札・更新日
│  ├─ 選定の根拠: /selection-evidence/ /subnet-readiness/ /subnet-pilot/ /reference-architecture/
│  ├─ 約束と方針: /pledge/ /commitments/ /decommission/ /continuity/ /jurisdiction/
│  ├─ リスクと安全: /risk-disclosure/ /security-posture/ /incidents/
│  └─ 問い合わせ: /inquiry/
├─ データと検証
│  ├─ /data/              公開データ（明るい）
│  └─ /verify/            本人の確かめ（明るい）
├─ /sitemap/              サイトマップ（明るい）
└─ /404.html
（日本語は全て /ja/ の下に同じ並び）
```

### 5.3 URL

- 既存の URL は 1 つも変えない・消さない（銀行の方の保存したリンク・`llms.txt`・`evidence.json` の `public_pages` を切らない）。ここで言う URL は、HTML のページ・`public/api/` と `.well-known/` の全ファイル・og の画像（`/assets/og.svg`。SNS のカードが読む）・`manifest.json`・`sw.js` の置き場。CSS・JS・写真・書体などの部品のファイルは消してよい（7.7。古い service worker は新しい `sw.js` が入れ替える）
- 新しい URL は `/institutions/` と `/ja/institutions/` の 2 つだけ
- `/status/` は今のまま（作り直しの外。Eleventy の出力にも入れない）

### 5.4 ページと型と明るさの表（正本はこの表。素では `site/_data/pages.js` の 1 か所）

| ページ | 型 | 明るさ |
|---|---|---|
| `/` | ホーム | 暗い |
| `/delegate/` | 案内 | 暗い |
| `/journal/` | 記録 | 暗い |
| `/network/` | 記録 | 暗い |
| `/institutions/` | ハブ | 明るい |
| `/selection-evidence/` | 証拠の台帳 | 明るい |
| `/subnet-readiness/` | 点数表 | 明るい |
| `/subnet-pilot/` | 規程 | 明るい |
| `/reference-architecture/` | 規程 | 明るい |
| `/pledge/` `/commitments/` `/decommission/` `/continuity/` `/jurisdiction/` | 規程 | 明るい |
| `/risk-disclosure/` `/security-posture/` | 規程 | 明るい |
| `/incidents/` | 変更の履歴 | 明るい |
| `/inquiry/` `/about-metal/` `/data/` `/verify/` `/sitemap/` | 文書 | 明るい |
| `/404.html` | 案内 | 暗い |

## 6. 画面の設計

### 6.1 考え方（このサイトだけの決めごと）

- **主役は記録そのもの。** 写真・3D・飾りの帯を外し、運用の実データを一番大きく見せる。強さは 1 か所（記録の帯）に使い、他は静かにする
- **数字は全て、出所を押して確かめられる。** 「信じてください」でなく、その場で元の JSON を見せる
- **動きは、人の操作とデータの更新に答える時だけ。** 常に動く背景は置かない
- **小さく、隠さない。** 自己 stake・悪かった日・データの無い日を、そのまま見せる

### 6.2 色（2 つの組。値は 6.9 の検査で最終に決め、ずれたら近い値へ寄せる）

計器盤（暗い。ホーム・記録・委任・ネットワーク・404）:

| 名 | 値 | 役 |
|---|---|---|
| `--instrument-surface` | `#0E1726` | 地（深い青鋼） |
| `--instrument-raised` | `#16223A` | 浮いた面（引き出し・入口） |
| `--instrument-ink` | `#E6EDF5` | 文字 |
| `--instrument-muted` | `#8FA0B6` | 添えの文字・目盛り |
| `--instrument-signal` | `#8AB4FF` | 操作の印（なぞる線・選んだ日・焦点） |

紙（明るい。機関の文書・データ・検証）:

| 名 | 値 | 役 |
|---|---|---|
| `--paper-surface` | `#F6F7F9` | 地 |
| `--paper-ink` | `#172231` | 文字 |
| `--paper-muted` | `#5A6678` | 添えの文字 |
| `--paper-rule` | `#D9DEE6` | 罫 |
| `--paper-link` | `#2F5BD3` | リンク |

状態の色（両方の組で別に値を持つ。記録の帯の日の色だけに使い、他に使わない。色だけで伝えず、記号と言葉を添える）: 良い・重い・データ無し（斜線）・未確認。Metal の虹色は、ヘッダーの下の 2px の線としてだけ残す（データには使わない）。

### 6.3 文字

- 英字と数字: **Archivo**（可変。幅と太さの軸を持つ。OFL）。見出しは幅を広げた形で、数字は等幅の数字（`tabular-nums`）
- 日本語: **BIZ UDPゴシック**（OFL）。400 と 700。サイトで使う字だけに絞った woff2 を build で作る（7.1）
- 等幅: ハッシュ・NodeID・JSON の表示だけに、端末の等幅（`ui-monospace` の並び）。小さな札には使わない
- 大きさの段: 14・16・20・25・31・39・49・61px（1.25 倍）。本文 16px、行の長さは全角 40 字・半角 75 字まで
- 見出しを英語の大文字にしない。見出しの上の飾りの札を置かない

### 6.4 ホーム（`/`・暗い）

```
┌──────────────────────────────────────────────────┐
│ Metal Freedom Yield   委任する 運用の記録 … JA/EN │
│ ━━━━━━━━━━━━ (Metal の虹の 2px) ━━━━━━━━━━━━━━━ │
│ ● 稼働中   最後の観測 12 秒前   cycle 7  残り 4 日 │ ← 今の状態の帯
│                                                  │
│  毎日の記録（見出し・言葉は 6.10）                 │
│  [c1][c2][c3][c4][c5][c6]│▮▮▮▮▮▮▮▮▮▮…(90 日)▮│◆  │ ← 記録の帯
│            ┌ 2026-11-12 稼働 100% peer 261 ┐      │
│                                                  │
│ ┌ Metal を預けたい方 ┐  ┌ 機関の方 ────────┐      │ ← 2 つの入口
│ │ 手順と報酬の計算    │  │ 選定の根拠・方針  │      │
│ └───────────────────┘  └─────────────────┘      │
│  手数料 3% ⓘ   自己 stake 33,835 METAL ⓘ   前の cycle の稼働 99.99% ⓘ │
│ フッター（サイトマップ全体）                       │
└──────────────────────────────────────────────────┘
```

- 3 つの数字の値は例（実際は JSON から出す）。ⓘ は出所の引き出し（6.6）を開く
- 2 つの入口は同じ大きさ。読み手を言葉で呼ぶ（「技術者向け」の第 3 の入口は置かず、データと検証はナビとフッターから）

### 6.5 記録の帯（このサイトの見せ場）

- **日の色は「その日に観測したこと」で決める（2026-12-03 経営者が A 案で決定）**: `uptime-recent.json` の `uptime_pct` は日ごとの値ではなく cycle の始まりからの累積の値で、9/25〜9/28（peer 0 で切り離されていた日）も 100% のまま、9/29 に 85% へ落ちた。% で日を塗ると悪い日が良く、直った後の日が悪く見えるため使わない。日の色は `node-health-recent.json` の `peer_count` と `container_status`（1 日 1 回の観測）だけで決める。累積の稼働は「この cycle の累積の稼働」という名で、帯の上に別の線と数字で重ねる（`uptime-recent.json` の `uptime_pct`。cycle が変わる所で線を切る）
- 中身: 閉じた cycle は 1 つの塊（`uptime-cycles.json` の最終の稼働）、直近 90 日は 1 日 1 本の目盛り（日の色は `node-health-recent.json`、累積の線は `uptime-recent.json`）、今の cycle は残りの日を空の枠で（`validator.json` の `startTime`・`endTime`）。cycle の区切りに刻印の印 ◆（`anchor-history.jsonl`）
- 日の色: 状態の色。閾値は定義の表（7.2）。**データ無し**は「その日付の行が無い」か「使う項目が null」の時だけ。斜線で「データ無し」と書き、良い日と混ぜない。`peer_count: 0` は記録された値として出す（その日に peer から切り離されていた事実で、隠さない。AI の判断）
- 刻印は cycle 3 から。cycle 1・2 には ◆ を付けず、「刻印の始まる前」と書く
- 操作:
  - なぞる（マウス・指）・矢印のキー: その日の日付・稼働・peer 数を、帯の上の 1 か所に出す（`aria-live="polite"`）
  - cycle の塊を押す: その cycle の期間・最終の稼働・自己 stake・委任の合計・刻印の tx を開く。障害があった cycle は `/incidents/` の該当へリンク
  - 「表で見る」: 同じ中身を表で出す（色が見えない・印刷する人のため）
- 描き方: SVG（約 100 本の目盛り。Canvas や WebGL は使わない）。読み込みの時の動きは 1 回だけ（左から目盛りが並ぶ 400ms 以内）。`prefers-reduced-motion` では動かさない
- ホームは小さな版、`/journal/` は大きな版（cycle の鎖と日誌が下に続く）。部品は同じ 1 つ

### 6.6 出所の引き出し（中央の知見 PCN・外の事例「数字の食い違い」から）

- 画面の数字は全て `data-source-file`（JSON のファイル）と `data-source-pointer`（JSON Pointer、RFC 6901）を持つ
- 数字は、表示する部品がその 2 つから自分で読んで描く。手で書いた数字を置かない（表示と出所が作りの上で食い違えない）
- 押すと右から引き出しが開き、①ファイルの URL ②測った時刻（`observedAt`・`generated_at`）③今取り直した JSON の整形 ④その数字の行に光、⑤「このファイルを開く」を出す。Esc と閉じるボタンで閉じ、焦点は元の数字に戻す
- 取れなかった時: 「今は取り直せませんでした。ファイルは ◯◯ です」と URL だけ出す（古い値を新しく見せない）
- 計算で出す値（cycle の番号・残りの日・「稼働中」）は、引き出しに「使った項目」と「計算の式」を並べて見せる（例: 残りの日 = (`endTime` − 今) ÷ 86400）。式は `site/assets/js/derived-values.js` の 1 か所
- **伏せる項目**: 引き出しは、刻印のアカウント名（`signing_actor` など。憲法 6 章 #4 の例外は検証のページだけ）を「（検証のページで公開）」に置き換えて見せる。伏せる項目の名の一覧は定義の表（7.2）の 1 か所。`/verify/` のページだけは伏せない。刻印の tx はハッシュだけを出す（AI の判断。安全な側）

### 6.7 今の状態の帯

- `validator.json` を 60 秒ごとに取り直す（`cache: "no-store"`。api の上限 90 回／分の内）
- 「最後の観測 N 秒前」は 1 秒ごとに数え上げる。`observedAt` が 20 分より古い時は「観測が遅れています」と出し、● を「未確認」の色と記号にする（緑のままにしない）
- 「稼働中」と言う条件（全てが揃った時だけ。欠け・想定外は「未確認」。安全な側に倒す）: `bootstrap` の `pChain`・`xChain`・`cChain` が全て true、かつ `observedAt` が 20 分以内、かつ 今が `startTime` と `endTime` の間。cycle の番号は `uptime-cycles.json` の最後の `cycle_n` ＋ 1（その最後の `end_unix` が今の `startTime` より前の時だけ。合わなければ番号を出さない）。残りの日は `endTime` から。どれも 6.6 の式を見せる

### 6.8 機関の方へ（`/institutions/`）と 4 つの型

ハブ: 5.2 の 4 つのまとまりを並べ、各ページに「型の札・最終の更新日・1 行の要約」。下に「機械で読む方へ」（`/data/`・`llms.txt`・`openapi.json`）。

| 型 | 見た目の決まり | 当てはめるページ |
|---|---|---|
| 点数表 | 上に満たした数の要約の棒。項目は表（項目・状態の札・根拠のリンク）。状態は言葉と記号で | subnet-readiness |
| 規程 | 版と施行日の頭書き。条の番号（中身が順序なので番号を使う）。左に条の目次。印刷用の CSS | pledge・commitments・decommission・continuity・jurisdiction・risk-disclosure・security-posture・subnet-pilot・reference-architecture |
| 証拠の台帳 | 1 行 1 証拠の帳簿。列は主張・証拠のファイル・状態・更新日。行から元のファイルへ | selection-evidence |
| 変更の履歴 | 日付の見出しの縦の流れ。各項目に状態の札（調査中・対応中・解決）。障害の無い期間も「記録無し」と書く（外の事例: GitHub の状況ページ） | incidents |

中央の知見（CORE-EEAT）から: 文書の頭に「誰が・いつ・何の版で」を必ず置く（発信元の信頼を、ページの上で見えるものにする）。

### 6.9 動き・使いやすさ・検査

- 動き: 人の操作への答え（引き出しの開閉 200ms・なぞる線）と、データの更新（数字が新しい値へ回る 300ms）だけ。スクロールで中身を隠す作りは使わない（中身は最初から HTML にある）
- キーボード: 全ての操作に焦点の枠。記録の帯は矢印、引き出しは Esc
- 色の対比: 文字は WCAG AA 以上。状態の色は dataviz の `validate_palette.js` を暗い地と明るい地の両方で通す
- スマホ: 記録の帯は横にスワイプせず、直近 30 日に縮めて「全部を見る」で `/journal/` へ
- 印刷: 規程・証拠の台帳は紙の組で印刷できる

### 6.10 言葉（copywriting の決まり）

- 今の声（「One node among many」・小さく透明で誠実）を残し、深める
- 見出しは平易な日本語・英語（例のみ。最終はプレビューで決める）: 「毎日の記録」「Metal を預けたい方」「機関の方」。誇張・最上級・「〜ではなく〜」の言い回しを使わない
- ボタンは何が起きるかを書く（「報酬を計算する」「元のデータを見る」）

## 7. コードの設計（coding-design の 7 つの節）

### 7.1 フレームワーク・既存の部品

- **Eleventy 3.1.x**（`@11ty/eleventy`、npm の最新は 2026-12-03 に 3.1.8 を確かめた。`package-lock.json` で固定。開発の時だけ）。テンプレートは Nunjucks。成熟し手入れが続いている静的サイトの道具で、出力は素の HTML（host で build しない C6 に合う）
- **subset-font**（npm。HarfBuzz の WebAssembly）: 日本語の字を絞った woff2 を build で作る。代わりの fonttools は Python で、Node の build に 2 つ目の言語を足すので使わない
- **Leaflet**（`public/assets/vendor/leaflet/`、既にある）: peer の地図にそのまま使う
- **CI に Node を新しく入れる**: 今の workflows には `setup-node`・`npm` が無い。`actions/setup-node`（Node の版は `.nvmrc` で固定）と `npm ci` を、build の一致の門の job にだけ足す。新しい依存として承認の時に明示する（憲法 7.6）
- **使わない**: three.js（3D の背景をやめる）・CSS の枠組み（Tailwind など。トークンが少なく素の CSS で足りる）・グラフの道具（記録の帯は SVG 約 100 個の四角で足り、道具の重さが見合わない）・バンドラー（ES modules を `script-src 'self'` でそのまま読む）
- 書体: Archivo と BIZ UDPゴシック の元のファイルと OFL の許諾の文を `site/assets/fonts/` に置く

### 7.2 定義の表

| 名 | 値 | 置き場 |
|---|---|---|
| 素の dir | `site/` | `eleventy.config.js` |
| 出力の dir | `public/` | `eleventy.config.js` |
| 言語 | `en`（`/`）・`ja`（`/ja/`） | `site/_data/site.js` |
| ページの表（URL・型・明るさ・まとまり） | 5.4 の表 | `site/_data/pages.js` |
| ナビ・フッター | 5.1・5.2 | `site/_data/nav.js` |
| 画面の文字（両言語） | 部品の言葉 | `site/_data/i18n/en.json`・`ja.json` |
| feed の URL | `/api/validator.json` ほか 4 つ | `site/assets/js/feed-urls.js` |
| 状態の取り直しの間隔 | 60 秒 | `site/assets/js/constants.js` |
| 観測が遅れたとみなす時間 | 20 分 | `site/assets/js/constants.js` |
| 日の状態の決め方 | 良い = `container_status` が `running` かつ `peer_count` > 0。重い = `peer_count` が 0 か、`container_status` が `running` 以外。データ無し = その日の行が無いか、どちらかが null。それ以外の想定外の値は重い側に倒さず「未確認」（斜線と別の印） | `site/assets/js/constants.js` |
| 累積の稼働の線の目安の線 | 80.0%（報酬の条件。線の背景に 1 本だけ引く） | `site/assets/js/constants.js` |
| スマホで帯に出す日数 | 30 | `site/assets/js/constants.js` |
| 引き出しで伏せる項目の名 | `signing_actor` ほか刻印のアカウント名を持つ項目（実装の最初に `public/api/` の全 schema から洗い出す） | `site/assets/js/constants.js` |
| 色・文字・余白のトークン | 6.2・6.3 | `site/assets/css/tokens.css` |

### 7.3 MVC（静的サイトの言い方に置き換え）

- Model: 公開の JSON（変えない）と、読む部品 `feed-client.js`（取得と JSON Pointer の読み）
- View: Nunjucks の型（`site/_layouts/`）と CSS、表示の部品（`record-strip.js`・`source-drawer.js`・`live-status.js`）
- Controller: 各ページの入口の JS（`page-home.js` など。どの部品をどの要素に付けるかだけ）

### 7.4 デザインパターン

- 型（レイアウト）は 4 つ ＋ ホーム・案内・記録・ハブ・文書。Eleventy の layout の継承（`base.njk` → `theme-instrument.njk`／`theme-paper.njk` → 各型）で骨を 1 か所に保つ（Template Method と同じ考え）
- JS は種類が今 1 つの所ばかりなので、パターンの層を作らない（素直な関数）

### 7.5 命名

- ファイル: 役の名詞（`record-strip.js`・`source-drawer.js`・`feed-client.js`）。CSS は部品と同じ名（`record-strip.css`）
- 関数: 動詞から（`fetchFeed()`・`readPointer()`・`renderRecordStrip()`・`openSourceDrawer()`）。時刻は `…Utc`・`…Unix`、割合は `…Pct` を名に入れる（JSON の項目名と同じ語）
- CSS の class: 部品名 ＋ `__` ＋ 要素（`record-strip__day`）。明るさは `body` の `data-theme="instrument|paper"`

### 7.6 横断の部品

- `feed-client.js`: 1 つの feed を取り、同じページの中では 1 回だけ取る（部品どうしで共有）。JSON Pointer で値を読む
- `format.js`: 数・割合・日付・「N 秒前」の書式（言語ごと）
- `i18n.js`: `<html lang>` から言語を決め、JS が出す言葉を辞書から引く（英語のページに日本語を出さない作り）
- 今の `main.js`（1,312 行）・`journal.js`・`incidents.js`・`network.js`・`peer-map.js` の中の計算（報酬の計算・集中度など）は、式を変えずに新しい部品へ移す

### 7.7 部品の大きさとつなぎ目・消すもの

- 1 部品 1 仕事: 記録の帯は描くだけ、引き出しは見せるだけ、取得は `feed-client.js` だけ
- つなぎ目: 表示の部品は `(要素, 読んだ JSON)` を受けて描く。取得を自分でしない
- 消す（互換の層を残さない）: `assets/hero-3d/`・`bg-3d.js`・`vendor/three.module.min.js`・`hero-3d-bg.svg`・`hero-images/`・`photos/`・`fonts/montserrat.woff2`・`styles.css`・`main.js`。消す前に `git grep` で参照が 0 件であることを確かめる（og の画像など）
- **deploy.yml の cache-bust の段を消す**: 今は `main.js`・`hero-3d/*`・`bg-3d.js`・`styles.css` の名を決め打ちで `?v=<SHA>` を足している。新しい作りでは Eleventy が build の時に、CSS・JS のファイル名に中身のハッシュを入れる（`record-strip.3f9a1c.js` の形。ES modules どうしの import も build で書き換える）。deploy.yml のその段は消すだけで、host への道（W6 の rsync）は変えない。CI の変更なので、承認の時に明示する
- `sw.js` は素から作り、事前に読むファイルの一覧を新しい置き場に合わせる。`CACHE_VERSION` を上げる。`/status/` と `/api/*` を network-only にする今の決まりは変えない

## 8. 公開データを続ける（経営者の大切な点）

1. `public/api/`・`public/.well-known/`・`public/status/`・`public/llms.txt`・`public/robots.txt` は Eleventy の素に入れない。出力の時にも触らない（Eleventy は出力の dir を消さない。消す設定を入れない）
2. 画面の JS が読む項目名は、今と同じ語だけを使う（`check-field-contracts.py` が新しい JS の置き場も読むことを、実装の最初に確かめる。読まなければ、検査の読む場所を足す）
3. `/institutions/` を足すので、`scripts/gen-evidence.sh` の `public_pages` に 1 行（ハブの URL）と、`llms.txt` の Optional に 1 行を足す。`gen-evidence.sh` は host の cron が動かすので、**12/7 の転換の後**に入れる
4. `openapi.json` は変えない（データの形が変わらないため）

## 9. 試験と門

| 門 | 何を | 新／既存 |
|---|---|---|
| build の一致 | CI で `npm ci && npx @11ty/eleventy` の後、`git diff --exit-code -- public` が空（生成した HTML を手で直していない・素を変えて build を忘れていない） | 新（`validate.yml` と `ci-main.yml` の両方） |
| 英語のページの日本語 | `public/` の英語の HTML の本文に、かな・漢字が無い（`<summary>` の欠けも数える） | 新 |
| 色の対比 | 状態の色の組を `validate_palette.js` で暗い地・明るい地の両方 | 新（build の前の台本） |
| html・リンク・外部リンクの属性 | C2 | 既存 |
| 項目名の一致 | C3 | 既存 |
| llms・openapi・robots | C4 | 既存（ハブの 1 行を足した後も通ること） |
| 公開の目録 | C5 | 既存（新しい js・css・fonts の置き場が T9 の規則で数えられること） |
| 画面の確かめ | Playwright で両言語の全ページを開き、console の error 0・全ページの写しを目で見る | 区切りごと（手。1 回限りではないので台本 `tests/site/` にする） |

壊して落とす試し（break-to-prove）: build の一致の門は、生成した HTML を 1 字変えて落ちること、英語のページの門は、英語のページに「詳細」を足して落ちることを見せる。

## 10. 段と確認

- 段 1（見た目と表示）: ページ・CSS・表示の JS。機械の門（9 章）と経営者が画面を見ることだけ。確認役・変異の網は置かない
- 部品ごと: build の一致の門は CI の門（機械の門。毎回走る）。公開データには触れないので段 3 の部品は無い
- デプロイの前の監査 1 回（憲法 5.1）: 事実と場所だけの一覧で、①公開の JSON が 1 バイトも変わっていない ②既存の URL が全て 200 ③英語のページに日本語が無い ④最上級の語が無い ⑤個人の名・host の名が無い

## 11. 順番

1. **プレビュー**（経営者の依頼の 2）: ホーム（暗い）と規程の型の 1 ページ（明るい）を、作業の枝で静的な HTML として作り、画面の写しを経営者に見せる。色・文字・言葉はここで決め直す
2. 骨組み: Eleventy・トークン・ナビ・型・ページの表。今の文を新しい型へ移す（中身は変えない）
3. 触る部品: 記録の帯・出所の引き出し・今の状態の帯・計算機の移し・地図の移し
4. 門と試験（9 章）、古いファイルを消す
5. デプロイの前の監査 → 経営者の承認で push（12/7 13:00 の転換の後）→ CI の結果まで見る → 8.3 の 1 行を host 側に入れる

## 12. 実装の担当に残すこと

- 各規程のページで、今の HTML の見出しを条に区切る細かい当てはめ（文は変えない）
- 書体の字を絞る対象の字の集め方（両言語の生成した HTML の全文字から）
- 404 の言葉
- `/journal/` の日誌の部分の見た目（変更の履歴の型を暗い組で使うか、記録の型に足すか）

## 13. AI が決めたこと（承認の時に見てほしい一覧）

1. 作り方は案 1（Eleventy）。経営者が選ばなかったため（4 章）
2. 既存の URL を全て残し、新しい URL はハブの 2 つだけ（5.3）
3. 4 つ目の型「変更の履歴」を足し、incidents に当てた（外の事例から）
4. 日本語の書体は BIZ UDPゴシック、英字は Archivo（6.3）
5. 色の値（6.2）。プレビューで変わりうる
6. 記録の帯は 90 日の日ごと ＋ 閉じた cycle の塊。全期間の日ごとの公開はしない（2 章の目標外）
7. 開示の文書の中身は書き換えない（2 章の目標外）
8. 日の状態の決め方（7.2）と、累積の線の目安を 80.0% の 1 本にしたこと。「注意」の段は置かない（観測の値に段を作る根拠が今無い）
9. 第 3 の入口（技術者向け）を置かず、データと検証はナビから
10. 「データ無し」は行の欠けと null だけ。`peer_count: 0` は記録の値として出す（6.5）
11. 「稼働中」は 3 つの条件が全て揃った時だけ（6.7）。計算した値は引き出しに式を見せる（6.6）
12. 引き出しで刻印のアカウント名を伏せる。`/verify/` だけは伏せない（6.6）
13. CSS・JS のファイル名に中身のハッシュを入れ、deploy.yml の cache-bust の段を消す（7.7）
14. CI に Node（setup-node と npm ci）を足す。新しい依存（7.1）
15. 消してよいのは部品のファイルだけ。ページ・api・og の画像・manifest・sw の URL は残す（5.3）

## 14. 確認役の問い（2026-12-03）と答え

確認役（新しく起こした担当。設計書と repo を読むだけ）の 6 つの問いのうち、2〜6 は AI が決めて上の 13 章の 10〜15 に書いた。1 は経営者の判断が要る:

1. 記録の帯の日の色を何で決めるか（`uptime_pct` が累積の値のため）→ **経営者が A 案で決定（2026-12-03）**: 日の色はその日の観測（peer の数・ノードの状態）、累積の稼働は正しい名で別の線（6.5）
