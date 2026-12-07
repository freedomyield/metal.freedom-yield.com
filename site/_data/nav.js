// ナビの表（設計書 5.1・5.2）。言葉は持たない。言葉の鍵は nav.<slug> と nav.group.<group>（辞書は別）。
export default {
  global: ["delegate", "journal", "network", "institutions", "data"],
  // 今いる所の印（data-current-section）。入口のページの下にある pages.js の group を、ナビの項目ごとに並べる
  // （機関の方へ = 文書のハブ institutions.njk の groups と同じ 4 つ）。
  sections: { institutions: ["evidence", "commitments", "risk", "contact"], data: ["data-verify"] },
  footer: [
    { group: "metal-users", slugs: ["delegate", "journal", "network", "about-metal"] },
    { group: "evidence", slugs: ["selection-evidence", "subnet-readiness", "subnet-pilot", "reference-architecture"] },
    { group: "commitments", slugs: ["pledge", "commitments", "decommission", "continuity", "jurisdiction"] },
    { group: "risk", slugs: ["risk-disclosure", "security-posture", "incidents"] },
    { group: "data-verify", slugs: ["data", "verify"] },
  ],
  // 見出しの無い 1 行のリンクの並び（組の下）。並びの正本はこの表。
  footerRow: ["institutions", "inquiry", "sitemap"],
};
