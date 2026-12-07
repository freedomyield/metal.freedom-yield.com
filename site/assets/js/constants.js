// 公開サイトの JS が共有する定数（設計書 7.2 の定義の表。値の置き場はここだけ）。

export const LIVE_REFRESH_SECONDS = 60;
export const OBSERVATION_STALE_SECONDS = 1200;
export const MOBILE_STRIP_DAYS = 30;
export const REWARD_UPTIME_PCT = 80.0;
export const SECONDS_PER_DAY = 86400;

// 引き出しで伏せる項目の名（刻印のアカウント名を持つ項目）。
// 仮の一覧。W08M の台本が public/api/ の全 schema から洗った結果で確かめる。
export const MASKED_FIELD_NAMES = Object.freeze(["signing_actor", "actor", "account", "from", "to"]);

// 水晶（設計書 6.4・7.2）
export const FACE_LIGHT_FLOOR_PCT = 85; // 7.2
export const FACE_LIGHT_MIN = 0.15; // 7.2
export const UNCONFIRMED_LIGHT_SCALE = 0.35; // 7.2
export const PRISM_SPIN_PERIOD_SECONDS = 60; // 7.2
export const PRISM_RESUME_SPIN_SECONDS = 3; // 7.2
export const BEAM_ANGLE_RANGE_DEG = 8; // 7.2
export const PIXEL_RATIO_MAX_WIDE = 2; // 7.2
export const PIXEL_RATIO_MAX_NARROW = 1.5; // 7.2
export const NARROW_VIEWPORT_MAX_PX = 760; // 7.2
export const PRISM_ENTRANCE = Object.freeze({ beamMs: 650, crystalDelayMs: 150, crystalMs: 750, fanDelayMs: 700, fanMs: 950 }); // 6.1
// 水晶の面と虹の扇だけに使う。状態の意味を持たせない。
export const SPECTRUM = Object.freeze(["#FF5CA8", "#FF8A3D", "#FFD84A", "#4FE0A8", "#4DB2FF", "#9B7BFF"]); // 6.2
// JS が後から読むので JS の定数に置く（site/_data/paths.js は型が使う時に作る）。
export const THREE_MODULE_URL = "/assets/vendor/three.module.min.js"; // 7.2

// 記録の帯・累積の帯・動き（設計書 6.5・7.2）
export const GLYPH_REDRAW_MAX_PER_SECOND = 30; // 7.2
export const PEER_SCALE_MAX = 300; // 7.2
export const CUMULATIVE_BAND_MIN_PCT = 75; // 7.2
export const CUMULATIVE_BAND_MAX_PCT = 100; // 7.2
export const STRIP_ENTRANCE_MS = 1500; // 7.2
export const STRIP_ENTRANCE_COLUMN_DELAY_MS = 7; // 7.2
export const COUNT_UP_MS = 1400; // 7.2
export const DRAWER_TRANSITION_MS = 240; // 6.9
export const TX_HEAD_CHARS = 12; // 6.9

// 委任の報酬の計算機の入力の範囲（METAL）と、地図の外の URL（設計書 7.2）
export const AMOUNT_MIN_METAL = 25; // 7.2
export const AMOUNT_MAX_METAL = 3000000; // 7.2
export const TILE_URL_TEMPLATE = "https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png"; // 7.2
