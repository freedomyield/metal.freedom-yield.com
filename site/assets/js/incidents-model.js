// 障害の記録の並べ替えと状態の決め方。DOM に触らない。
// public/assets/incidents.js の並べ方（検知日の降順）と、feed の値の読み方（大小の字を揃える）を移した。
// 想定外の状態・重大度は "unknown"（調査中や緑に倒さない。安全な側）。
const UNKNOWN = "unknown";
const DATE_PREFIX = /^\d{4}-\d{2}-\d{2}/;
const DATE_CHARS = 10;
// feed の status（schema の enum）→ 画面の状態の鍵
const STATUS_KEYS = Object.freeze({
	open: "investigating",
	under_remediation: "remediating",
	resolved: "resolved",
});
const SEVERITY_KEYS = Object.freeze(["critical", "major", "minor", "info"]);

function readStatusKey(status) {
	const key = String(status ?? "").toLowerCase();
	return Object.hasOwn(STATUS_KEYS, key) ? STATUS_KEYS[key] : UNKNOWN;
}

function readSeverityKey(severity) {
	const key = String(severity ?? "").toLowerCase();
	return SEVERITY_KEYS.includes(key) ? key : UNKNOWN;
}

function readDateUtc(value) {
	return typeof value === "string" && DATE_PREFIX.test(value) ? value.slice(0, DATE_CHARS) : null;
}

function toItem(incident) {
	return {
		id: typeof incident.id === "string" ? incident.id : null,
		dateUtc: readDateUtc(incident.detectionDate),
		status: readStatusKey(incident.status),
		severity: readSeverityKey(incident.severity),
		title: typeof incident.title === "string" ? incident.title : "",
		summary: typeof incident.summary === "string" ? incident.summary : "",
		resolvedOnUtc: readDateUtc(incident.resolutionDate),
	};
}

function compareNewestFirst(a, b) {
	return (b.dateUtc ?? "").localeCompare(a.dateUtc ?? "");
}

// 日付が同じ並びを 1 つの日にまとめる（並びは日付の降順で渡す）。
function groupByDate(sortedItems) {
	const days = [];
	for (const item of sortedItems) {
		const last = days[days.length - 1];
		if (last && last.dateUtc === item.dateUtc) last.items.push(item);
		else days.push({ dateUtc: item.dateUtc, items: [item] });
	}
	return days;
}

// 戻り値: [{ dateUtc: "YYYY-MM-DD" | null, items: [{ id, status, severity, title, summary, resolvedOnUtc }] }]（新しい日が先）。0 件は []。
export function buildIncidentTimeline(incidentsDoc) {
	const list = incidentsDoc?.incidents;
	if (!Array.isArray(list)) return [];
	const items = list
		.filter((incident) => incident !== null && typeof incident === "object")
		.map(toItem)
		.sort(compareNewestFirst);
	return groupByDate(items);
}
