# ネットワークのページの地図を、自分で持つ地図に替える（2026-12-09）

監査の段: 1 弱（サイトの見た目と表示。DB へ保存しない）。ただし service worker の直しと CSP の変更は、配る前に機械の門と実物の確かめを置く。

## 意図

- ネットワークのページの地図は、OSM のタイルサーバ（tile.openstreetmap.org）から画像を取っていた。サイト全体が参照元（Referer）を送らない設定だったため、OSM の利用の決まりで自動で止められ、「Access blocked」の画像が出た（12/9）。
- 80823e4 で参照元を送るように直したが、OSM のサーバに頼る限り、決まりの変更・混み具合・止められることの心配が残る。OSM の決まりも「商用や大量の利用は予告なしに止めることがある・保証は無い」と書いている。
- 地図のデータを自分のサーバから配る形に替え、外のサーバに頼る所を無くす。動き（つかんで移動・ホイールで拡大縮小・＋−・ピンチ）は今の地図と同じにする。

## 目標・目標でないこと

- 目標: 外の地図のサーバへの通信 0。ホイールで寄る・引く。今の点（この validator と他の validator）と都市名の吹き出しをそのまま出す。
- 目標でないこと: 6 段より細かい拡大、地図の色をサイトの色に合わせ込むこと（Protomaps の暗い型のまま）、地図の自動の更新。
- 失敗の形: 地図のファイルを一部ずつ読めず、15MB を毎回まるごと落とす／service worker が地図のファイルを溜める。

## 決まったこと（経営者 12/9）

- 案 A（MapLibre GL JS ＋ 自分で持つ地図のファイル）。プレビューを見て「これで良い」。
- マウスホイールで拡大・縮小する。
- 地図のファイルは 5 段まで（15MB）で十分。
- 地図のファイルはリポジトリに入れる（地図はあまり更新しない）。

## 案（検討した 3 つ）

| 案 | 中身 | 採否 |
|---|---|---|
| A | MapLibre GL JS ＋ PMTiles（地図を 1 ファイルにした物）を自分で配る | **採る**。今と同じ動き、外の通信 0 |
| B | d3-geo で国境だけの SVG を描く | 見送り。動かせず、道や地名が無い |
| C | OSM のタイルを使い続ける | 見送り。止められる心配が仕組みから消えない |

## 7 つの節

### 1. フレームワーク・既存の部品

- 描画: `maplibre-gl` 6.21.0（BSD-3。★12k・12/4 公開・手入れが続く）。Leaflet の Protomaps 用の部品は作者が「保守だけ・新しくは MapLibre を」と書いているので使わない。
- 地図のファイルを読む: `pmtiles` 4.5.0（BSD-3）。HTTP の Range で必要な所だけを読む。
- 地図の色と層の型: `@protomaps/basemaps` 5.7.2（BSD-3）の `layers()`・`namedFlavor("dark")`。
- 地図のデータ: Protomaps Basemap の 2026-12-08 の版（v4.15.2・ODbL・OSM の出典の表示が要る）から `pmtiles extract --maxzoom=5` で切り出した `world-z5.pmtiles`（15,058,893 バイト）。
- 文字の形と記号: `protomaps/basemaps-assets` の Noto Sans（Regular・Medium・Italic）の字の形のファイルのうち、要る範囲だけ。記号の画像は `sprites/v4/dark`。
- 3 つの JS は npm に入れず、Leaflet と同じく `public/assets/vendor/` に版を固定した写しを置く（今のサイトの作り。hash-assets は vendor を飛ばす）。写しの元の版とハッシュは `public/assets/vendor/map/SOURCES.md` に書く。

### 2. 定義の表

| 名前 | 値 | 置き場 |
|---|---|---|
| `MAP_DATA_URL` | `/assets/vendor/map/world-z5.pmtiles` | `site/assets/js/constants.js` |
| `MAP_GLYPHS_URL` | `/assets/vendor/map/fonts/{fontstack}/{range}.pbf` | 同上 |
| `MAP_SPRITE_URL` | `/assets/vendor/map/sprites/v4/dark` | 同上 |
| `MAPLIBRE_MODULE_URL` | `/assets/vendor/maplibre/maplibre-gl.mjs` | 同上 |
| `MAPLIBRE_WORKER_URL` | `/assets/vendor/maplibre/maplibre-gl-worker.mjs` | 同上 |
| `MAP_FLAVOR` | `dark` | 同上 |
| `MAP_ATTRIBUTION` | Protomaps と © OpenStreetMap（著作権のページへのリンク） | 同上（`TILE_*` の 3 つは消す） |
| `MAP_MAX_ZOOM` | 7（データは 5 段まで。6〜7 は 5 段を引き伸ばす） | `peer-map.js` の地図の設定 |

URL はページから見た住所なので、どれも `https://` の外の住所を含まない。

### 3. MVC の分け方

- Model: `peer-geo.json`（今のまま）と、点の GeoJSON を作る `buildPeerFeatures(geoDoc)`。
- View: `peer-map.js`（MapLibre の地図・点の層・吹き出し）。
- Controller: `page-network.js`（地図の部品を読み、要素に付ける。読めなければ「取れない」の表示へ倒す）。

### 4. デザインパターン

無し（地図の描き方は今 1 つ）。部品は外から渡す形（今の `deps` と同じ）を続ける。

### 5. 命名

- 地図の住所の定数は `MAP_` で始める。MapLibre の本体の住所は `MAPLIBRE_` で始める。
- 関数は動詞から: `buildPeerFeatures`・`buildMapStyle`・`mountPeerMap`・`loadMapLibraries`。

### 6. 横断の部品

- 色は今の `css-palette.js` の `readPalette()`（glow・glowHot・nodata）をそのまま使う。
- 都市名の文は今の `placeText()` と、辞書の `t()` を使う。

### 7. 部品の大きさとつなぎ目

| 部品 | 1 つの仕事 | つなぎ目 |
|---|---|---|
| `loadMapLibraries()`（page-network.js） | MapLibre を読み、作業の線（worker）の住所を決め、pmtiles の読み方を登録して返す | 戻り値 `{ maplibregl, layers, namedFlavor }`。失敗は例外 |
| `buildPeerFeatures(geoDoc)`（peer-map.js） | 位置のある点だけを GeoJSON の点にする | 戻り値 `FeatureCollection`。self の印と吹き出しの文を持つ |
| `buildMapStyle(libs, features, styles)`（peer-map.js） | 地図の型（データの住所・文字・記号・層・点の層）を作る | 戻り値 MapLibre の style の物 |
| `mountPeerMap(container, geoDoc, deps)`（peer-map.js） | 地図を作り、＋−を付け、吹き出しを付け、この validator を中心にする | 戻り値 描いた点の数（今と同じ） |

古くなる物は残さず消す: Leaflet の写し（`public/assets/vendor/leaflet/`）、`TILE_URL_TEMPLATE`・`TILE_ATTRIBUTION`・`TILE_REFERRER_POLICY`、CSS の `.leaflet-*`・`.peer-map-tile`、退役の試験の「消さない物」の Leaflet の 2 行（退役の一覧へ移す）。

## service worker（同じ束）

- e7ffa72: ページ（navigate）はネットを先に取る（止めていた直し）。
- 足す: Range の付いた要求（地図のファイルの一部読み）は service worker が触らず、ブラウザに任せる。15MB を溜めない・まるごと返さない。

## Web のサーバの設定（CSP）

- `img-src` に `blob:` を足す（MapLibre の公式の CSP の説明）。`https://tile.openstreetmap.org`・`https://*.tile.openstreetmap.org` を消す。
- `worker-src 'self'`・`connect-src 'self'` は今のままで足りる（地図のファイル・文字の形は同じサイトから読む）。
- `caddy/Caddyfile` を直してコミットし、Web のサーバへの当てはめは、当てる直前に経営者の 1 行の承認を取って AI が `scripts/web-host-caddy-apply.sh` で行う。
- 順番: 先に CSP を当てる（`blob:` を足しても今の Leaflet は困らない）→ その後にサイトを push。逆にすると、配った直後に地図が CSP で止まる。

## 確かめ方

1. 手元: build・全体の門・網のページの試験。`peer-map` の試験を MapLibre の形に書き直し、点の数・self の吹き出し・ホイールの設定（`scrollZoom: true`）・外の住所が無いことを確かめる。主張する試験は safe-run の中で壊して落とす。
2. 手元のブラウザ: 本番と同じ CSP を掛けた手元のサーバで、地図が出る・ホイールで拡大縮小・外への通信 0・エラー 0。
3. 本番: CSP を当てた後に push → CI 緑 → 新しいブラウザで地図が出る・外への通信 0・地図のファイルが 206（一部読み）で返る・service worker の古いページが残らない。

## 残す判断・作る人に任せること

- 字の形の範囲: ラテン文字の範囲を基本に、世界の全体と 5 段の拡大で文字の欠けが出ない範囲を、手元のブラウザで確かめて決める（作る人の判断）。
- 地図の更新の手順（年に 1〜2 回）は `public/assets/vendor/map/SOURCES.md` に命令ごと書く。
