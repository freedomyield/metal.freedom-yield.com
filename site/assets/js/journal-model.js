// 運用の記録（サイクルの一覧）の計算。DOM に触らない。
// 移した元の旧の journal.js（2026-12-07 に消した）の式を変えずに写した（言語は引数 lang で受ける）。
const DASH = "—";

export function formatDateRange(startIso, endIso) {
	if (!startIso || !endIso) return DASH;
	return `${startIso.slice(0, 10)} → ${endIso.slice(0, 10)}`;
}

export function formatDuration(days, lang) {
	if (typeof days !== "number") return DASH;
	return lang === "ja" ? `${days} 日` : `${days} day${days === 1 ? "" : "s"}`;
}

export function formatUptime(pct) {
	if (typeof pct !== "number") return DASH;
	return `${pct.toFixed(2)}%`;
}

export function computeMedian(values) {
	const sorted = values.slice().sort((a, b) => a - b);
	const n = sorted.length;
	if (n === 0) return null;
	if (n % 2 === 1) return sorted[(n - 1) / 2];
	return (sorted[n / 2 - 1] + sorted[n / 2]) / 2;
}

export function sortCyclesNewestFirst(cycles) {
	return cycles.slice().sort((a, b) => b.cycle_n - a.cycle_n);
}

export function summarizeCycles(cycles) {
	const uptimes = cycles.map(c => c.final_uptime_pct).filter(x => typeof x === "number");
	const median = computeMedian(uptimes);
	return {
		count: cycles.length,
		medianUptimeText: median === null ? DASH : `${median.toFixed(2)}%`,
	};
}

export function describeNotes(notes, lang) {
	if (notes && typeof notes === "string" && notes.trim().length > 0) {
		return { text: notes.trim(), empty: false };
	}
	return { text: lang === "ja" ? "(ノート未記入)" : "(No notes recorded)", empty: true };
}
