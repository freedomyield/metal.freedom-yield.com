import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { buildIncidentTimeline } from "../../site/assets/js/incidents-model.js";
import { renderIncidentTimeline } from "../../site/assets/js/incidents-view.js";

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
