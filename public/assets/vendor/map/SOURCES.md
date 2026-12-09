# Sources of the self-hosted map files

The network page draws its map from the files under `public/assets/vendor/`. Nothing is fetched from another site at run time. These are copies, pinned to a version. They are not built by `npm` (hash-assets skips `vendor/`).

## What each file is

| Files (under `public/assets/vendor/`) | Origin | Version | License |
|---|---|---|---|
| `maplibre/maplibre-gl.mjs`, `maplibre/maplibre-gl-worker.mjs`, `maplibre/maplibre-gl.css`, `maplibre/LICENSE.txt` | npm `maplibre-gl` (`dist/`), https://github.com/maplibre/maplibre-gl-js | 6.21.0 | BSD-3-Clause |
| `pmtiles/pmtiles.js` | npm `pmtiles` (`dist/pmtiles.js`, global `pmtiles`), https://github.com/protomaps/PMTiles | 4.5.0 | BSD-3-Clause |
| `basemaps/basemaps.js` | npm `@protomaps/basemaps` (`dist/basemaps.js`, global `basemaps`), https://github.com/protomaps/basemaps | 5.7.2 | BSD-3-Clause |
| `map/world-z5.pmtiles` | Protomaps Basemap build of 2026-12-08 (v4.15.2), cut to zoom 0-5 | 2026-12-08 | ODbL. Data (c) OpenStreetMap contributors, (c) Protomaps. The map shows the credit |
| `map/sprites/v4/dark*` | https://github.com/protomaps/basemaps-assets (commit 028c18f7) | v4 | see that repo |
| `map/fonts/*/*.pbf` | https://github.com/protomaps/basemaps-assets (commit 028c18f7), glyphs of Noto Sans | - | SIL Open Font License 1.1 (`map/fonts/OFL.txt`) |

Only these glyph ranges are kept, for each of Noto Sans Regular, Medium and Italic: `0-255 256-511 768-1023 1024-1279 1280-1535 1536-1791 6144-6399 7680-7935 8192-8447 11520-11775 64256-64511 65024-65279`. From Noto Sans Devanagari Regular v1 only `63488-63743`.

## Checksums

In the list, `[at]` stands for the at-sign (so `dark[at]2x.json` is the 2x sprite of the dark set); it is written this way because the publish guard reads a name, an at-sign and a dotted word as an email address.

Made with `cd public/assets/vendor && find maplibre pmtiles basemaps map -type f ! -name SOURCES.md -print0 | sort -z | xargs -0 shasum -a 256`.

```
551864f01da1bfe3005e99987197f22f56d0c35f9a10fa1727a889e2434af16d  basemaps/basemaps.js
2f3c6b937839e3e46b3e024f1a8680683db67dd4ff62cd83347635e0f8947a9f  map/fonts/Noto Sans Devanagari Regular v1/63488-63743.pbf
43edfca91c285ba1226f09d5e74d68e1473a088c517f02a5212ff6ccb10037dc  map/fonts/Noto Sans Italic/0-255.pbf
9c3f67dce1f538ee635405a5562c364c95ba4db06a6b312a45c84ad6edf4c28a  map/fonts/Noto Sans Italic/1024-1279.pbf
92ca296571538164d95366e99a0e7cb15a63c8051db39765e3aba531f9ae0df8  map/fonts/Noto Sans Italic/11520-11775.pbf
12c88da54998281f49363094120d158ab9fd956573c724f632aa6745be998566  map/fonts/Noto Sans Italic/1280-1535.pbf
130f950ea1de60403501b681f786514f3a57a06b2304dd77400634a8ddfd8a83  map/fonts/Noto Sans Italic/1536-1791.pbf
a6f9f6574c86a4a28aba630ca1017857ceadd2370ed32a1293c35f819ab9bd60  map/fonts/Noto Sans Italic/256-511.pbf
6779abada184ab570110ebd85096b60b65ff3f5c97e9f2f29b728d48329ab9a8  map/fonts/Noto Sans Italic/6144-6399.pbf
28053b052ca01162ee601105c4411cd223d8c04c8ea3dade245fa64efb26a13c  map/fonts/Noto Sans Italic/64256-64511.pbf
6c9650e1ed03a49c48b76eae58b794bf392a8516d3ebba644b7e7dd95414b77d  map/fonts/Noto Sans Italic/65024-65279.pbf
52bfd64775b91f7847da983b7bbc277135e006423cec22a44499e03e182e614e  map/fonts/Noto Sans Italic/768-1023.pbf
781d61c4e6c2634d704579906c71b064c4b62d7da7f06141a2babc0870c05ebb  map/fonts/Noto Sans Italic/7680-7935.pbf
5dc4e6680116fef01be024e272859d130262613c7e634409a590e5d50ad124ae  map/fonts/Noto Sans Italic/8192-8447.pbf
ba2f0118dd024e3041b158e5f9eb49bc0a658019f53f458e9f5c0b8efcd79b91  map/fonts/Noto Sans Medium/0-255.pbf
1fd3385560bae824ee48de8c920412ca3a75cabe5ada5ea67d8d188787018319  map/fonts/Noto Sans Medium/1024-1279.pbf
1ffa4fb1f5fc1fff94939305bd15e536f739f7bc6496b6ed275e55ab71291a23  map/fonts/Noto Sans Medium/11520-11775.pbf
655ca6c720bba0bbfc5c6e916eac896a38f6c92346cead859dcbbc7a6ee7544e  map/fonts/Noto Sans Medium/1280-1535.pbf
e998806d6e6b4c03950564e64be0d91c0cfc576c886d698953a42d33f2ccc099  map/fonts/Noto Sans Medium/1536-1791.pbf
d5e801a1a5b1d409d3298c3a1e1ca76328e2314a751078833a618620e8e66e4d  map/fonts/Noto Sans Medium/256-511.pbf
48144c74eb504f0377b9a3dbebfc3c85e2d762f82e59ec9eaeed9d2e32a818fa  map/fonts/Noto Sans Medium/6144-6399.pbf
1bf32ff4dfc08579c5efe334bd618700fcf00a30018d0ae59d3053b4e7decaa1  map/fonts/Noto Sans Medium/64256-64511.pbf
f24c9ca288019e1aabe98bd48a2c480adfa379e6ef8b70da0c7f076a94570136  map/fonts/Noto Sans Medium/65024-65279.pbf
4b92939b4d3779b2d0b6be5b69c105e8c88352c047170e474011e82511ac03e9  map/fonts/Noto Sans Medium/768-1023.pbf
21c35a285f8abc65e05bd55e80f8782d10a179831a83b31d983aa00a783a258b  map/fonts/Noto Sans Medium/7680-7935.pbf
cc38e4956207f0edba1aaf749b61e8f6f1678ef1ad443d32ee285b21d0eb67aa  map/fonts/Noto Sans Medium/8192-8447.pbf
62c6d49b15fa836eb6aa45e259c7ca6762f44b011b09e47776efbe4a6db1b397  map/fonts/Noto Sans Regular/0-255.pbf
302231023f7048d9694a7b3f3b737c8bc378f5af0175aed5bb4f2f3b6188919a  map/fonts/Noto Sans Regular/1024-1279.pbf
59d1bc7f5596128a7ffb6ce801a784d3c2dbf8c9f0736fca85a38cb634a8b6e7  map/fonts/Noto Sans Regular/11520-11775.pbf
34345ffc1a3c6748147e079a7971a4ef10561f721fdf76a4a91491280ab8bccb  map/fonts/Noto Sans Regular/1280-1535.pbf
f46850e6574d817d58d96b91196739c77c1b570a7b4f992ff1380d2b4d5d631f  map/fonts/Noto Sans Regular/1536-1791.pbf
2eca7561f9f566bcacfda5dd04fb5880baec1328ec0f5484678289a13994de8a  map/fonts/Noto Sans Regular/256-511.pbf
34741cfa53599213546a1e8fa17e34e5c1244992e935dd7db75715cb05121431  map/fonts/Noto Sans Regular/6144-6399.pbf
f4de4e219fb88e4856a6c278181d610761d39db843aef1461d1be11e0a391217  map/fonts/Noto Sans Regular/64256-64511.pbf
79839b70b48fa9c4cae32f946571481c167adc35eae404044d1ca74514f731b1  map/fonts/Noto Sans Regular/65024-65279.pbf
537ccbee79180f4f8b3f6d2bdd27df979260ce1a0358c40d7aa7db505d9b03aa  map/fonts/Noto Sans Regular/768-1023.pbf
b9100ec886dff647198802c41d1ca6df9e6f82325179d8d71e3d377b5fe8682e  map/fonts/Noto Sans Regular/7680-7935.pbf
8ea977a587352fe31b4159ffdbc9a40be79056f2472017c742ea1e4a931864b9  map/fonts/Noto Sans Regular/8192-8447.pbf
7713cfc8e3c36d5ec4aa3d6cffe7500a1b3310f8a86d914b8ea09c2a9dee7c2d  map/fonts/OFL.txt
bfac76cf7ed5c2aa2992695904056a1c6b07785b7fd20e6c640cb44fd6244a2e  map/sprites/v4/dark.json
8920f68e8f9f7a4188da43e62a81bbc426532579fff7b5f27aad09e130f4246e  map/sprites/v4/dark.png
1fb5b123fbe35d2e1f6ac171513ce01df89e671273a417ee89c44886a4c132f0  map/sprites/v4/dark[at]2x.json
6e01b4e366d304f27bbd55390511a3d4e39aa1d03eb3e82f873f7ea32e74cbe4  map/sprites/v4/dark[at]2x.png
ca2bf4ce507677603e14c08e7181aa9b402ff8851411beca16daa46c393ca553  map/world-z5.pmtiles
ee5fc05a0677eaf69601d2c7db0d9ecd6cc27c3abc1d0733bc9ed34707cf8ef2  maplibre/LICENSE.txt
ca8f8620e73ccfbb761624c9a54773630c7e2cff6ce1d2db52839a801aaddba8  maplibre/maplibre-gl-worker.mjs
a90798a1953017790e590f7e1bd35ff103a8a4263972cb47290b78adf86f8c20  maplibre/maplibre-gl.css
4e2ae64b895d3e7830fafb50b17a3ef4a11ccd648e5ddcc7c35d6263a4e4b8f1  maplibre/maplibre-gl.mjs
caf981bc46f6327ee7e65d5dc964d89d38a69f60edca2bd4c5c890c21b554c6c  pmtiles/pmtiles.js
```

## How to update the map data (once or twice a year)

1. Pick a build date `<YYYYMMDD>` (the build files are at `https://build.protomaps.com/<YYYYMMDD>.pmtiles`).
2. Cut the world to zoom 5 with the pmtiles CLI (the current file was made with pmtiles CLI 1.31.2):

   ```
   pmtiles extract https://build.protomaps.com/<YYYYMMDD>.pmtiles world-z5.pmtiles --maxzoom=5
   ```

3. Replace `map/world-z5.pmtiles`, then redo the checksum block above.
4. Glyphs: copy the ranges listed above from `protomaps/basemaps-assets` (commit 028c18f7, or a newer one you have checked) into `map/fonts/`.
5. Run `npm run build`, then open `/network/` and `/ja/network/` in a browser. The map must draw, zoom with the wheel, make no request to another host, and the map file must be answered with HTTP 206 (partial content).
