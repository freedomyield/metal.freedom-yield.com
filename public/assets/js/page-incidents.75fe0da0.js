// /incidents/ の入口。どの部品をどの欄に付けるかだけを決める（設計書 7.3）。取得は fetchFeed・計算は incidents-model・描画は incidents-view。
import { fetchFeed } from "./feed-client.1c8d719e.js";
import { buildIncidentTimeline } from "./incidents-model.7e8309e8.js";
import { renderIncidentTimeline } from "./incidents-view.effb5880.js";
import { formatDate } from "./format.4485b4bb.js";
import { detectLang, t } from "./i18n.def04900.js";

const FEED_NAME = "incidents";
const DASH = "—";

function writeField(doc, name, text) {
	const element = doc.querySelector(`[data-field="${name}"]`);
	if (element) element.textContent = text;
}

// 稼働開始日（読めなければ null）・件数・直近の検知日（無ければ null）。
function buildIncidentSummary(incidentsDoc, timeline) {
	const since = typeof incidentsDoc?.validatorSince === "string" ? formatDate(incidentsDoc.validatorSince, "en") : DASH;
	return {
		validatorSince: since === DASH ? null : since,
		count: timeline.reduce((total, day) => total + day.items.length, 0),
		lastDateUtc: timeline[0]?.dateUtc ?? null,
	};
}

function renderLog(doc, timeline, summary, { lang, translate }) {
	const list = doc.querySelector(`[data-field="incidentList"]`);
	if (!list) return;
	if (timeline.length === 0 && summary.validatorSince) {
		list.textContent = translate("incidents.noneSince", lang, { date: summary.validatorSince });
		return;
	}
	renderIncidentTimeline(list, timeline, { lang, t: translate, document: doc });
}

export async function mountIncidentsPage({ document: doc, lang, fetchFeed: loadFeed = fetchFeed, t: translate = t }) {
	let incidentsDoc;
	try {
		incidentsDoc = await loadFeed(FEED_NAME);
	} catch {
		writeField(doc, "incidentList", translate("incidents.loadError", lang));
		return;
	}
	const timeline = buildIncidentTimeline(incidentsDoc);
	const summary = buildIncidentSummary(incidentsDoc, timeline);
	writeField(doc, "validatorSince", summary.validatorSince ?? DASH);
	writeField(doc, "incidentCount", String(summary.count));
	writeField(doc, "lastIncident", summary.lastDateUtc ?? DASH);
	renderLog(doc, timeline, summary, { lang, translate });
}

if (globalThis.document) {
	mountIncidentsPage({ document: globalThis.document, lang: detectLang(globalThis.document) });
}
