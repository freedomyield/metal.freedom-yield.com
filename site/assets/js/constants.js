// 公開サイトの JS が共有する定数（設計書 7.2 の定義の表。値の置き場はここだけ）。

export const LIVE_REFRESH_SECONDS = 60;
export const OBSERVATION_STALE_SECONDS = 1200;
export const MOBILE_STRIP_DAYS = 30;
export const REWARD_UPTIME_PCT = 80.0;
export const SECONDS_PER_DAY = 86400;

// 引き出しで伏せる項目の名（刻印のアカウント名を持つ項目）。
// 仮の一覧。W08M の台本が public/api/ の全 schema から洗った結果で確かめる。
export const MASKED_FIELD_NAMES = Object.freeze(["signing_actor", "actor", "account", "from", "to"]);
