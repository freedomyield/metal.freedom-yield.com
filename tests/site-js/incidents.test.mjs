import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { buildIncidentTimeline } from "../../site/assets/js/incidents-model.js";
import { renderIncidentTimeline } from "../../site/assets/js/incidents-view.js";
import { t as realT } from "../../site/assets/js/i18n.js";
import enDictionary from "../../site/assets/js/i18n/en.js";
import jaDictionary from "../../site/assets/js/i18n/ja.js";

// 偽の t: 鍵と言語をそのまま文字にする。en は ASCII だけ。
const fakeT = (key, lang, values = {}) => `${lang}:${key}${values.date ? `:${values.date}` : ""}`;

// 最小の偽の DOM（描く側が使う API だけ）。
function makeNode(tag) {
	return {
		tag, className: "", textContent: "", attrs: {}, children: [],
		setAttribute(name, value) { this.attrs[name] = value; },
		append(...nodes) { this.children.push(...nodes); },
		replaceChildren(...nodes) { this.children = nodes; },
	};
}
const fakeDocument = { createElement: makeNode };
function collectText(node) {
	return [node.textContent, ...node.children.map(collectText)].join("|");
}
function collectByClass(node, cls, out = []) {
	if (node.className.split(" ").includes(cls)) out.push(node);
	node.children.forEach((c) => collectByClass(c, cls, out));
	return out;
}

const liveDoc = JSON.parse(readFileSync("public/api/incidents.json", "utf8"));

// 今の public/assets/incidents.js の並べ方（日付の降順・localeCompare）をそのまま写した基準。
function legacyOrderIds(doc) {
	return doc.incidents.slice().sort((a, b) =>
		(b.detectionDate || "").localeCompare(a.detectionDate || "")).map((i) => i.id);
}
const flatIds = (timeline) => timeline.flatMap((d) => d.items.map((i) => i.id));

test("(A) 今の incidents.json: 件数と順が今の incidents.js と同じ", () => {
	const timeline = buildIncidentTimeline(liveDoc, { lang: "en" });
	assert.ok(liveDoc.incidents.length > 0);
	assert.deepEqual(flatIds(timeline), legacyOrderIds(liveDoc));
	const dates = timeline.map((d) => d.dateUtc);
	assert.deepEqual(dates, dates.slice().sort().reverse());
});

test("(A2) 同じ日の障害は 1 つの日付の見出しにまとまる", () => {
	const doc = { incidents: [
		{ id: "a", detectionDate: "2026-01-02", status: "open", severity: "Minor", title: "A" },
		{ id: "b", detectionDate: "2026-01-02", status: "resolved", severity: "Major", title: "B" },
		{ id: "c", detectionDate: "2026-01-03", status: "resolved", severity: "Info", title: "C" },
	] };
	const tl = buildIncidentTimeline(doc, { lang: "en" });
	assert.equal(tl.length, 2);
	assert.equal(tl[0].dateUtc, "2026-01-03");
	assert.deepEqual(tl[1].items.map((i) => i.id), ["a", "b"]);
});

test("(B) 0 件・欠けは空の並びを返し、view は「記録無し」の 1 行を描く", () => {
	for (const doc of [{ incidents: [] }, {}, null, undefined, { incidents: "x" }]) {
		assert.deepEqual(buildIncidentTimeline(doc, { lang: "en" }), []);
	}
	for (const lang of ["en", "ja"]) {
		const root = makeNode("div");
		renderIncidentTimeline(root, [], { lang, t: fakeT, document: fakeDocument });
		assert.equal(root.children.length, 1);
		assert.equal(root.children[0].textContent, `${lang}:incidents.none`);
	}
});

test("(C) 想定外の状態は「不明」（調査中に倒さない）。既知の 3 つはそのまま", () => {
	const doc = { incidents: [
		{ id: "1", detectionDate: "2026-02-01", status: "open", severity: "Minor", title: "t" },
		{ id: "2", detectionDate: "2026-02-02", status: "under_remediation", severity: "Minor", title: "t" },
		{ id: "3", detectionDate: "2026-02-03", status: "resolved", severity: "Minor", title: "t" },
		{ id: "4", detectionDate: "2026-02-04", status: "weird", severity: "Minor", title: "t" },
		{ id: "5", detectionDate: "2026-02-05", severity: "Minor", title: "t" },
		{ id: "6", detectionDate: "2026-02-06", status: null, severity: "Minor", title: "t" },
	] };
	const byId = Object.fromEntries(flatIds2(buildIncidentTimeline(doc, { lang: "en" })));
	assert.equal(byId["1"], "investigating");
	assert.equal(byId["2"], "remediating");
	assert.equal(byId["3"], "resolved");
	for (const id of ["4", "5", "6"]) assert.equal(byId[id], "unknown");
	const root = makeNode("div");
	renderIncidentTimeline(root, buildIncidentTimeline(doc, { lang: "en" }), { lang: "en", t: fakeT, document: fakeDocument });
	assert.ok(collectText(root).includes("en:incidents.status.unknown"));
});
function flatIds2(timeline) {
	return timeline.flatMap((d) => d.items.map((i) => [i.id, i.status]));
}

test("(C2) 重大度は大小の字を揃えて読み、想定外は unknown（緑に倒さない）", () => {
	const doc = { incidents: ["Critical", "major", "MINOR", "Info", "bogus", undefined].map((s, n) => (
		{ id: String(n), detectionDate: `2026-03-0${n + 1}`, status: "resolved", severity: s, title: "t" })) };
	const sev = buildIncidentTimeline(doc, { lang: "en" }).flatMap((d) => d.items).sort((a, b) => a.id - b.id).map((i) => i.severity);
	assert.deepEqual(sev, ["critical", "major", "minor", "info", "unknown", "unknown"]);
});

test("(C3) 日付が無い障害は落とさず、最後に並べる（日付は null）", () => {
	const doc = { incidents: [
		{ id: "x", status: "open", severity: "Minor", title: "no date" },
		{ id: "y", detectionDate: "2026-04-01", status: "open", severity: "Minor", title: "dated" },
	] };
	const tl = buildIncidentTimeline(doc, { lang: "en" });
	assert.deepEqual(flatIds(tl), ["y", "x"]);
	assert.equal(tl[1].dateUtc, null);
});

// ---- 「記録無し」の期間（W15N。設計書 6.8 の変更の履歴）----
// 期間は { fromUtc, toUtc }（両端を含む日）。day.quietNewer = その日より新しい側（次の新しい記録の前日まで・最新なら今日まで）、
// day.quietOlder = 最も古い日付ありの記録の古い側（観測の始まりまで）。
const rec = (id, detectionDate, extra = {}) => ({ id, detectionDate, status: "resolved", severity: "Minor", title: id, resolutionDate: detectionDate, ...extra });
const quietsOf = (timeline) => timeline.flatMap((d) => [d.quietNewer, d.quietOlder]).filter((q) => q !== null && q !== undefined);

test("(Q1) 記録 N 件（離れた日）で間の期間が N-1 行・隣り合う日は 0 行", () => {
	const apart = { incidents: [rec("a", "2026-01-10"), rec("b", "2026-02-10"), rec("c", "2026-03-10")] };
	const tl = buildIncidentTimeline(apart, { lang: "en", todayUtc: "2026-03-10" });
	assert.deepEqual(quietsOf(tl), [
		{ fromUtc: "2026-02-11", toUtc: "2026-03-09" },
		{ fromUtc: "2026-01-11", toUtc: "2026-02-09" },
	]);
	const adjacent = { incidents: [rec("a", "2026-01-10"), rec("b", "2026-01-11"), rec("c", "2026-01-12")] };
	assert.deepEqual(quietsOf(buildIncidentTimeline(adjacent, { lang: "en", todayUtc: "2026-01-12" })), []);
	const oneDayGap = { incidents: [rec("a", "2026-01-10"), rec("b", "2026-01-12")] };
	assert.deepEqual(quietsOf(buildIncidentTimeline(oneDayGap, { lang: "en", todayUtc: "2026-01-12" })), [{ fromUtc: "2026-01-11", toUtc: "2026-01-11" }]);
});

test("(Q2a) 欠け: 同じ日・日付の読めない記録・重なり・継続中は、無い期間を作らない", () => {
	const sameDay = { incidents: [rec("a", "2026-01-10"), rec("b", "2026-01-10")] };
	assert.deepEqual(quietsOf(buildIncidentTimeline(sameDay, { lang: "en", todayUtc: "2026-01-10" })), []);
	const unreadable = { incidents: [rec("a", "2026-01-10"), rec("x", "2026-13-45"), rec("y", "2026-02-31"), { id: "z", status: "open", title: "z" }] };
	assert.deepEqual(quietsOf(buildIncidentTimeline(unreadable, { lang: "en", todayUtc: "2026-01-10" })), []);
	const overlap = { incidents: [rec("a", "2026-01-10", { resolutionDate: "2026-03-01" }), rec("b", "2026-02-01")] };
	assert.deepEqual(quietsOf(buildIncidentTimeline(overlap, { lang: "en", todayUtc: "2026-02-01" })), []);
	const ongoing = { incidents: [rec("a", "2026-01-10", { status: "open", resolutionDate: undefined }), rec("b", "2026-03-10")] };
	assert.deepEqual(quietsOf(buildIncidentTimeline(ongoing, { lang: "en", todayUtc: "2026-06-01" })), []);
	const unknownStatus = { incidents: [rec("a", "2026-01-10", { status: "weird", resolutionDate: undefined })] };
	assert.deepEqual(quietsOf(buildIncidentTimeline(unknownStatus, { lang: "en", todayUtc: "2026-06-01" })), []);
	const backwards = { incidents: [rec("a", "2026-01-10", { resolutionDate: "2025-12-01" }), rec("b", "2026-01-20")] };
	assert.deepEqual(quietsOf(buildIncidentTimeline(backwards, { lang: "en", todayUtc: "2026-01-20" })), [{ fromUtc: "2026-01-11", toUtc: "2026-01-19" }]);
	assert.deepEqual(buildIncidentTimeline({ incidents: [] }, { lang: "en", todayUtc: "2026-01-20" }), []);
});

test("(Q2b) 欠け: 観測の始まり（validatorSince）と今日の端", () => {
	const base = [rec("a", "2026-01-10", { resolutionDate: "2026-01-12" })];
	const bounds = (extra, todayUtc) => quietsOf(buildIncidentTimeline({ ...extra, incidents: base }, { lang: "en", todayUtc }));
	assert.deepEqual(bounds({ validatorSince: "2026-01-01" }, "2026-01-12"), [{ fromUtc: "2026-01-01", toUtc: "2026-01-09" }]);
	assert.deepEqual(bounds({ validatorSince: "2026-01-10" }, "2026-01-12"), []);
	assert.deepEqual(bounds({ validatorSince: "2026-02-01" }, "2026-01-12"), []);
	for (const bad of [undefined, null, 5, "soon", "2026-13-01", "2026-02-31"]) {
		assert.deepEqual(bounds({ validatorSince: bad }, "2026-01-12"), [], String(bad));
	}
	assert.deepEqual(bounds({}, "2026-01-20"), [{ fromUtc: "2026-01-13", toUtc: "2026-01-20" }]);
	assert.deepEqual(bounds({}, "2026-01-13"), [{ fromUtc: "2026-01-13", toUtc: "2026-01-13" }]);
	for (const bad of ["soon", "2026-13-01", 5, null]) {
		assert.deepEqual(bounds({}, bad), [], String(bad));
	}
	// todayUtc を渡さない時は今の UTC の日付
	const live = buildIncidentTimeline({ incidents: base }, { lang: "en" });
	assert.match(live[0].quietNewer.toUtc, /^\d{4}-\d{2}-\d{2}$/);
	assert.equal(live[0].quietNewer.toUtc, new Date().toISOString().slice(0, 10));
});

test("(Q3) view: 期間を 1 行で描く（件数・順）。両言語の鍵が在り、英語に日本語が 0", () => {
	const doc = { validatorSince: "2026-01-01", incidents: [rec("a", "2026-01-10"), rec("b", "2026-02-10")] };
	const tl = buildIncidentTimeline(doc, { lang: "en", todayUtc: "2026-03-01" });
	for (const lang of ["en", "ja"]) {
		const root = makeNode("div");
		renderIncidentTimeline(root, tl, { lang, t: realT, document: fakeDocument });
		const quiets = collectByClass(root, "doc-changelog__quiet");
		assert.equal(quiets.length, 3);
		assert.equal(collectByClass(root, "doc-changelog__date").length, 2);
		const flow = root.children[0].children.map((li) => li.className.split(" ")[0]);
		assert.deepEqual(flow, ["doc-changelog__quiet", "doc-changelog__day", "doc-changelog__quiet", "doc-changelog__day", "doc-changelog__quiet"]);
		const texts = quiets.map(collectText);
		assert.ok(texts[0].includes("2026-02-11") && texts[0].includes("2026-03-01"));
		assert.ok(texts[1].includes("2026-01-11") && texts[1].includes("2026-02-09"));
		assert.ok(texts[2].includes("2026-01-01") && texts[2].includes("2026-01-09"));
		if (lang === "en") assert.equal(/[぀-ヿ一-鿿＀-￯〜]/.test(texts.join("")), false);
		else assert.ok(texts.every((text) => text.includes("記録無し")));
	}
	assert.ok(Object.hasOwn(enDictionary, "incidents.quiet") && Object.hasOwn(jaDictionary, "incidents.quiet"));
	assert.equal(/[぀-ヿ一-鿿＀-￯〜]/.test(enDictionary["incidents.quiet"]), false);
	const single = makeNode("div");
	const singleDoc = { incidents: [rec("a", "2026-01-10")] };
	renderIncidentTimeline(single, buildIncidentTimeline(singleDoc, { lang: "en", todayUtc: "2026-01-10" }), { lang: "en", t: realT, document: fakeDocument });
	assert.equal(collectByClass(single, "doc-changelog__quiet").length, 0);
});

test("(E) view: 日付ごとの見出し・札の言葉・解決日・textContent だけで描く", () => {
	const tl = buildIncidentTimeline(liveDoc, { lang: "en" });
	const root = makeNode("div");
	renderIncidentTimeline(root, tl, { lang: "en", t: fakeT, document: fakeDocument });
	assert.equal(collectByClass(root, "doc-changelog__date").length, tl.length);
	assert.equal(collectByClass(root, "doc-changelog__item").length, liveDoc.incidents.length);
	const text = collectText(root);
	assert.ok(text.includes("en:incidents.status.resolved"));
	assert.ok(text.includes("en:incidents.severity.critical"));
	assert.ok(text.includes(liveDoc.incidents[0].title));
	assert.ok(text.includes("en:incidents.resolvedOn:2026-10-03"));
});

test("(D) 英語の文に日本語が 0・ソースに innerHTML・fetch(・色の 16 進が 0", () => {
	const root = makeNode("div");
	renderIncidentTimeline(root, buildIncidentTimeline(liveDoc, { lang: "en" }), { lang: "en", t: fakeT, document: fakeDocument });
	// 障害の本文は元の英語。日本語の字が混ざらないこと。
	assert.equal(/[぀-ヿ一-鿿]/.test(collectText(root)), false);
	for (const file of ["site/assets/js/incidents-model.js", "site/assets/js/incidents-view.js", "site/assets/css/doc-changelog.css"]) {
		const src = readFileSync(file, "utf8");
		assert.equal(/innerHTML/.test(src), false, `${file} innerHTML`);
		assert.equal(/fetch\(/.test(src), false, `${file} fetch(`);
		assert.equal(/#[0-9a-fA-F]{3,8}\b/.test(src), false, `${file} hex`);
		assert.equal(/rgba?\(/.test(src), false, `${file} rgb`);
		assert.equal(/"\/api\//.test(src), false, `${file} /api/`);
	}
});

// (F) CSS の var(--名) は全て tokens.css（正本。commit 2611617）に定義が在る名。
const TOKENS_COMMIT = "2611617";
function definedTokenNames() {
	const css = execFileSync("git", ["show", `${TOKENS_COMMIT}:site/assets/css/tokens.css`], { encoding: "utf8" });
	return new Set([...css.matchAll(/^\s*(--[a-z0-9-]+)\s*:/gm)].map((m) => m[1]));
}
export function findUndefinedVars(cssText, defined) {
	return [...cssText.matchAll(/var\((--[a-z0-9-]+)/g)].map((m) => m[1]).filter((n) => !defined.has(n));
}
test("(F) doc-changelog.css の var(--名) は tokens.css に全て在る", () => {
	const defined = definedTokenNames();
	assert.ok(defined.has("--paper-ink"));
	const css = readFileSync(process.env.DOC_CHANGELOG_CSS ?? "site/assets/css/doc-changelog.css", "utf8");
	assert.deepEqual(findUndefinedVars(css, defined), []);
});
