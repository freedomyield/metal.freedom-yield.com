// 運用の記録のページの描く部品（設計書 5.2・6.5）。cycle の鎖と日誌を DOM に描く。
// 取得はしない（読んだ JSON を引数で受ける）。計算は journal-model.js だけを使う。
import { REWARD_UPTIME_PCT } from "./constants.js";
import {
	describeNotes, formatDateRange, formatDuration, formatUptime, sortCyclesNewestFirst,
} from "./journal-model.js";

const SOURCE_FILE = "uptime-cycles.json";
const EXPLORER_URL_PREFIX = "https://";
const SIDE_ABOVE = "above";
const SIDE_BELOW = "below";
const SIDE_UNKNOWN = "unknown";
const SIDE_MARKS = Object.freeze({ [SIDE_ABOVE]: "▲", [SIDE_BELOW]: "▼", [SIDE_UNKNOWN]: "–" });
const SIDE_KEYS = Object.freeze({
	[SIDE_ABOVE]: "journal.aboveTarget",
	[SIDE_BELOW]: "journal.belowTarget",
	[SIDE_UNKNOWN]: "journal.noUptime",
});

function createNode(doc, tagName, className, text) {
	const node = doc.createElement(tagName);
	node.className = className;
	if (text !== undefined) node.textContent = text;
	return node;
}

// 欠け・数でない値は「不明」に倒す（上とは言わない）。
function classifyAgainstTarget(uptimePct) {
	if (typeof uptimePct !== "number" || !Number.isFinite(uptimePct)) return SIDE_UNKNOWN;
	return uptimePct >= REWARD_UPTIME_PCT ? SIDE_ABOVE : SIDE_BELOW;
}

// 並べ替えの前の添字を持ったまま、新しい順にする。
function listNewestFirstWithIndex(cyclesDoc) {
	const cycles = Array.isArray(cyclesDoc?.cycles) ? cyclesDoc.cycles : [];
	const indexOf = new Map(cycles.map((cycle, index) => [cycle, index]));
	return sortCyclesNewestFirst(cycles).map(cycle => ({ cycle, sourceIndex: indexOf.get(cycle) }));
}

function renderEmpty(root, doc, { lang, t }) {
	root.replaceChildren(createNode(doc, "p", "journal-empty", t("journal.empty", lang)));
}

function createUptimeButton(doc, cycle, sourceIndex) {
	const button = createNode(doc, "button", "source-value cycle-chain__uptime", formatUptime(cycle.final_uptime_pct));
	button.setAttribute("type", "button");
	button.setAttribute("data-source-file", SOURCE_FILE);
	button.setAttribute("data-source-pointer", `/cycles/${sourceIndex}/final_uptime_pct`);
	button.setAttribute("data-format", "percent");
	return button;
}

function createVerdict(doc, cycle, { lang, t }) {
	const side = classifyAgainstTarget(cycle.final_uptime_pct);
	const verdict = createNode(doc, "p", "cycle-chain__verdict");
	const mark = createNode(doc, "span", "cycle-chain__mark", SIDE_MARKS[side]);
	mark.setAttribute("aria-hidden", "true");
	const words = createNode(doc, "span", "cycle-chain__words", t(SIDE_KEYS[side], lang, { target: REWARD_UPTIME_PCT }));
	verdict.append(mark, words);
	return { side, verdict };
}

// 外へのリンクは https で始まる文字列の時だけ（無い・null・http・javascript: などは出さない）。
function createExplorerLink(doc, cycle, { lang, t }) {
	const url = cycle.explorer_url;
	if (typeof url !== "string" || !url.startsWith(EXPLORER_URL_PREFIX)) return null;
	const link = createNode(doc, "a", "cycle-chain__explorer", t("journal.explorerLink", lang));
	link.setAttribute("href", url);
	link.setAttribute("target", "_blank");
	link.setAttribute("rel", "noopener noreferrer");
	return link;
}

function createChainItem(doc, { cycle, sourceIndex }, ctx) {
	const { lang, t } = ctx;
	const { side, verdict } = createVerdict(doc, cycle, ctx);
	const item = createNode(doc, "li", "cycle-chain__item");
	item.setAttribute("data-cycle-n", cycle.cycle_n);
	item.setAttribute("data-side", side);
	const head = createNode(doc, "h3", "cycle-chain__n", t("journal.cycleN", lang, { n: cycle.cycle_n }));
	const period = createNode(doc, "p", "cycle-chain__period",
		`${formatDateRange(cycle.start_iso, cycle.end_iso)} · ${formatDuration(cycle.duration_days, lang)}`);
	const label = createNode(doc, "span", "cycle-chain__label", t("journal.uptimeLabel", lang));
	const explorer = createExplorerLink(doc, cycle, ctx);
	item.append(head, period, label, createUptimeButton(doc, cycle, sourceIndex), verdict, ...(explorer ? [explorer] : []));
	return item;
}

export function renderCycleChain(root, cyclesDoc, ctx) {
	const doc = root.ownerDocument;
	const entries = listNewestFirstWithIndex(cyclesDoc);
	if (entries.length === 0) return renderEmpty(root, doc, ctx);
	const list = createNode(doc, "ol", "cycle-chain");
	list.setAttribute("aria-label", ctx.t("journal.chainLabel", ctx.lang));
	list.append(...entries.map(entry => createChainItem(doc, entry, ctx)));
	root.replaceChildren(list);
}

function createLogEntry(doc, { cycle }, { lang, t }) {
	const notes = describeNotes(cycle.notes, lang);
	const entry = createNode(doc, "li", "journal-log__entry");
	entry.setAttribute("data-cycle-n", cycle.cycle_n);
	entry.setAttribute("data-notes", notes.empty ? "missing" : "recorded");
	const date = createNode(doc, "h3", "journal-log__date", formatDateRange(cycle.start_iso, cycle.end_iso));
	const badge = createNode(doc, "span", "journal-log__badge",
		t(notes.empty ? "journal.noteMissing" : "journal.noteRecorded", lang));
	const title = createNode(doc, "p", "journal-log__title", t("journal.cycleN", lang, { n: cycle.cycle_n }));
	const body = createNode(doc, "p", notes.empty ? "journal-log__body journal-log__body--empty" : "journal-log__body", notes.text);
	entry.append(date, badge, title, body);
	return entry;
}

export function renderJournalNotes(root, cyclesDoc, ctx) {
	const doc = root.ownerDocument;
	const entries = listNewestFirstWithIndex(cyclesDoc);
	if (entries.length === 0) return renderEmpty(root, doc, ctx);
	const list = createNode(doc, "ol", "journal-log");
	list.setAttribute("aria-label", ctx.t("journal.notesLabel", ctx.lang));
	list.append(...entries.map(entry => createLogEntry(doc, entry, ctx)));
	root.replaceChildren(list);
}
