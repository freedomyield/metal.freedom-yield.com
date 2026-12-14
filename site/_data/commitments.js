// サイトが約束している値の正本。ページ・辞書（claim.*）・llms.txt はここを読むだけで、数を直に書かない。
// 値を変える時はここだけを直す（経営者の承認が要る）。
export default {
  // 稼働は保証しない（稼働率は観測の値）。2026-12-14 経営者
  uptimeGuaranteed: false,
  // 問い合わせへの初回の返信。日本の営業日の時間。2026-12-14 経営者
  inquiryReplyBusinessHours: 24,
  // incident（SEV-1・SEV-2）の記録を出すまでの時間。2026-12-14 経営者
  incidentRecordHours: 24,
  // incident の記録の時間を数え始める点（解決から）。2026-12-14 経営者
  incidentRecordFrom: "resolution",
  // セキュリティの報告の受け取りを返すまでの日本の営業日の時間。2026-12-14 経営者
  securityAckBusinessHours: 48,
};
