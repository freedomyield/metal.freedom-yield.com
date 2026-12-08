// サイトで共通の値（正本）。head・footer の値はここだけに書く。値は作り直しの前の公開ページ（07f413e の public/index.html）から写した物。
export default {
  langs: ["en", "ja"],
  origin: "https://metal.freedom-yield.com",
  // ページの front matter が robots を持たない（空を含む）時の値。欠けたら検索に載らない側へ倒す
  robotsDefault: "noindex, nofollow",
  // hreflang x-default が指す言語
  defaultLang: "en",
  head: {
    // ブラウザの枠の色。meta は CSS の変数を読めないので、ここに 1 か所で持つ
    themeColor: "#faf7f2",
    colorScheme: "light",
    faviconPath: "/favicon.ico",
    iconSvgPath: "/assets/logo.svg",
    manifestPath: "/manifest.json",
    appleTouchIconPath: "/assets/apple-touch-icon.png",
    appleWebAppCapable: "yes",
    appleWebAppStatusBarStyle: "black-translucent",
    // manifest.json の short_name と同じ（ホームの画面に入れた時の名）
    appleWebAppTitle: "Metal Freedom Yield",
  },
  openGraph: {
    type: "website",
    imageUrl: "https://metal.freedom-yield.com/assets/og.svg",
    imageWidthPx: 1200,
    imageHeightPx: 630,
    localeByLang: { en: "en_US", ja: "ja_JP" },
    twitterCard: "summary_large_image",
  },
  analytics: {
    gtagOrigin: "https://www.googletagmanager.com",
    gtagScriptUrl: "https://www.googletagmanager.com/gtag/js?id=G-GJY2EJE7BV",
    gtagInitPath: "/assets/gtag-init.js",
  },
  // footer の外へのリンク（旧の footer と本文に在った物）
  externalLinks: {
    explorer: "https://explorer.metalblockchain.org/",
    metalBlockchain: "https://metalblockchain.org/",
    renewalCalendarIcs: "https://metal.freedom-yield.com/calendar/schedule.ics",
  },
};
