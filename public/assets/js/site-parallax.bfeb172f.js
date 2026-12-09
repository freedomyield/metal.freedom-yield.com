// 写真のあるページの視差の入口（photo-band.njk が読み込む。2026-12-09 経営者「写真がある場合は、パララックスで動きをつけて」）。
// [data-parallax] の面（写真の帯・ホームの絵）が 1 つも無いページでは、startParallax が何もせずに戻る。
// 動きを減らす設定では動かさない（parallax.js が見る）。
import { startParallax } from "./parallax.81adba31.js";

startParallax(document);
