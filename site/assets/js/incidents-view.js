// 障害の記録の縦の流れを描く（日付の見出し・状態の札）。取得はしない。外の文字列は textContent だけで入れる。
const BLOCK = "doc-changelog";

function createEl(doc, tag, className, text) {
	const el = doc.createElement(tag);
	el.className = className;
	if (text !== undefined) el.textContent = text;
	return el;
}

function renderItem(doc, item, { lang, t }) {
	const li = createEl(doc, "li", `${BLOCK}__item`);
	const head = createEl(doc, "p", `${BLOCK}__badges`);
	head.append(
		createEl(doc, "span", `${BLOCK}__status ${BLOCK}__status--${item.status}`, t(`incidents.status.${item.status}`, lang)),
		createEl(doc, "span", `${BLOCK}__severity ${BLOCK}__severity--${item.severity}`, t(`incidents.severity.${item.severity}`, lang)),
	);
	li.append(head, createEl(doc, "h4", `${BLOCK}__title`, item.title));
	if (item.summary) li.append(createEl(doc, "p", `${BLOCK}__summary`, item.summary));
	if (item.resolvedOnUtc) {
		li.append(createEl(doc, "p", `${BLOCK}__resolved`, t("incidents.resolvedOn", lang, { date: item.resolvedOnUtc })));
	}
	return li;
}

function renderDay(doc, day, ctx) {
	const li = createEl(doc, "li", `${BLOCK}__day`);
	const heading = createEl(doc, "h3", `${BLOCK}__date`, day.dateUtc ?? "—");
	const list = createEl(doc, "ul", `${BLOCK}__items`);
	list.append(...day.items.map((item) => renderItem(doc, item, ctx)));
	li.append(heading, list);
	return li;
}

// 要る t の鍵: incidents.none・incidents.status.{investigating|remediating|resolved|unknown}・
// incidents.severity.{critical|major|minor|info|unknown}・incidents.resolvedOn（{date}）
export function renderIncidentTimeline(root, timeline, { lang, t, document: doc = globalThis.document }) {
	if (timeline.length === 0) {
		root.replaceChildren(createEl(doc, "p", `${BLOCK}__none`, t("incidents.none", lang)));
		return;
	}
	const flow = createEl(doc, "ol", BLOCK);
	flow.append(...timeline.map((day) => renderDay(doc, day, { lang, t })));
	root.replaceChildren(flow);
}
