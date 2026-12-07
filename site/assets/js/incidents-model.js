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
const MS_PER_DAY = 86_400_000;
const ONGOING = Number.POSITIVE_INFINITY;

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

// "YYYY-MM-DD"（暦に在る日だけ）→ UTC の通し日（整数）。読めなければ null。
function toDayNumber(dateUtc) {
	if (typeof dateUtc !== "string" || !DATE_PREFIX.test(dateUtc)) return null;
	const day = Date.parse(`${dateUtc.slice(0, DATE_CHARS)}T00:00:00Z`) / MS_PER_DAY;
	return Number.isInteger(day) && fromDayNumber(day) === dateUtc.slice(0, DATE_CHARS) ? day : null;
}

function fromDayNumber(day) {
	return new Date(day * MS_PER_DAY).toISOString().slice(0, DATE_CHARS);
}

function currentDateUtc() {
	return new Date().toISOString().slice(0, DATE_CHARS);
}

// 障害が続いていたと数える最後の日。解決日が読めればその日（検知日より前なら検知日）・
// 解決と記録されて解決日が無ければ検知日・それ以外（調査中・対応中・状態不明）は終わりなし。
function lastDayOf(item, startDay) {
	const resolvedDay = toDayNumber(item.resolvedOnUtc);
	if (resolvedDay !== null) return Math.max(startDay, resolvedDay);
	return item.status === "resolved" ? startDay : ONGOING;
}

function makePeriod(fromDay, toDay) {
	return fromDay <= toDay ? { fromUtc: fromDayNumber(fromDay), toUtc: fromDayNumber(toDay) } : null;
}

// 日付の読める日だけを、古い順に { day, startDay, endDay } へ。
function toSpans(days) {
	return days
		.map((day) => ({ day, startDay: toDayNumber(day.dateUtc) }))
		.filter((span) => span.startDay !== null)
		.map((span) => ({ ...span, endDay: Math.max(...span.day.items.map((item) => lastDayOf(item, span.startDay))) }))
		.reverse();
}

// 障害の無い期間（両端を含む日）を、日に quietNewer（その日より新しい側。最新の日は今日まで）・
// quietOlder（最も古い日の古い側。観測の始まりまで）として付ける。読めない日付・重なり・継続中は期間を作らない。
function attachQuietPeriods(days, { observedFromUtc, todayUtc }) {
	for (const day of days) {
		day.quietNewer = null;
		day.quietOlder = null;
	}
	const spans = toSpans(days);
	if (spans.length === 0) return;
	const observedDay = toDayNumber(observedFromUtc);
	if (observedDay !== null) spans[0].day.quietOlder = makePeriod(observedDay, spans[0].startDay - 1);
	let lastKnownDay = spans[0].endDay;
	for (const [index, span] of spans.entries()) {
		lastKnownDay = Math.max(lastKnownDay, span.endDay);
		const next = spans[index + 1];
		const untilDay = next ? next.startDay - 1 : toDayNumber(todayUtc);
		if (untilDay !== null) span.day.quietNewer = makePeriod(lastKnownDay + 1, untilDay);
	}
}

// 戻り値: [{ dateUtc: "YYYY-MM-DD" | null, items: [{ id, status, severity, title, summary, resolvedOnUtc }],
//   quietNewer: { fromUtc, toUtc } | null, quietOlder: { fromUtc, toUtc } | null }]（新しい日が先）。0 件は []。
// todayUtc は今日の UTC の日付（試験で差し替える。既定は今）。観測の始まりは incidentsDoc.validatorSince。
export function buildIncidentTimeline(incidentsDoc, { todayUtc = currentDateUtc() } = {}) {
	const list = incidentsDoc?.incidents;
	if (!Array.isArray(list)) return [];
	const items = list
		.filter((incident) => incident !== null && typeof incident === "object")
		.map(toItem)
		.sort(compareNewestFirst);
	const days = groupByDate(items);
	attachQuietPeriods(days, { observedFromUtc: incidentsDoc.validatorSince, todayUtc });
	return days;
}
