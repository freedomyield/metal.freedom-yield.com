import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { TOKENS_PATH, collectDefinitions, findUndefinedUses } from "../../scripts/site/check-css-vars.mjs";

// 壊しの試し用: 環境変数で別の写しを読む。ふだんは本物。
const VIEW_PATH = process.env.JOURNAL_VIEW_PATH ?? "../../site/assets/js/journal-view.js";
const { renderCycleChain, renderJournalNotes, renderCycleDetail } = await import(VIEW_PATH);

const cyclesDoc = JSON.parse(readFileSync(new URL("./fixtures/record-strip/uptime-cycles.json", import.meta.url), "utf8"));

// 偽の DOM（view が使う最小の面だけ）。
function makeDocument() {
	const doc = { createElement: tag => makeElement(tag, doc) };
	return doc;
}
function makeElement(tagName, ownerDocument) {
	const el = {
		tagName, ownerDocument, children: [], attrs: {}, className: "", text: "",
		setAttribute(name, value) { this.attrs[name] = String(value); },
		getAttribute(name) { return Object.hasOwn(this.attrs, name) ? this.attrs[name] : null; },
		append(...nodes) { for (const n of nodes) this.children.push(n); },
		replaceChildren(...nodes) { this.children = [...nodes]; this.text = ""; },
		set textContent(value) { this.children = []; this.text = String(value); },
		get textContent() { return this.text + this.children.map(c => c.textContent).join(""); },
	};
	return el;
}
function walk(el, visit) { visit(el); for (const c of el.children) walk(c, visit); }
function findAll(el, predicate) { const out = []; walk(el, n => { if (predicate(n)) out.push(n); }); return out; }
function allStrings(el) {
	const out = [];
	walk(el, n => { out.push(n.text, ...Object.values(n.attrs), n.className); });
	return out.join("\n");
}
function hasClass(el, name) { return el.className.split(/\s+/).includes(name); }

const TEXTS = {
	en: {
		"journal.chainLabel": "Cycle chain, newest first",
		"journal.notesLabel": "Operations journal",
		"journal.cycleN": "Cycle {n}",
		"journal.uptimeLabel": "Final uptime",
		"journal.aboveTarget": "Above the {target}% target",
		"journal.belowTarget": "Below the {target}% target",
		"journal.noUptime": "No uptime recorded",
		"journal.empty": "No closed cycles yet.",
		"journal.explorerLink": "View on the explorer",
		"journal.noteRecorded": "Notes recorded",
		"journal.noteMissing": "No notes",
		"journal.detail.period": "Period",
		"journal.detail.selfStake": "Own stake",
		"journal.detail.delegated": "Delegated in total",
		"journal.detail.anchorTx": "Start anchor transaction",
		"journal.detail.beforeAnchoring": "Before on-chain anchoring began",
		"journal.detail.incidentLink": "Read the incident record",
	},
	ja: {
		"journal.chainLabel": "cycle の鎖（新しい順）",
		"journal.notesLabel": "運用の日誌",
		"journal.cycleN": "Cycle {n}",
		"journal.uptimeLabel": "最終の稼働",
		"journal.aboveTarget": "目安 {target}% の上",
		"journal.belowTarget": "目安 {target}% の下",
		"journal.noUptime": "稼働の記録なし",
		"journal.empty": "閉じた cycle はまだありません。",
		"journal.explorerLink": "エクスプローラで見る",
		"journal.noteRecorded": "記録あり",
		"journal.noteMissing": "記録なし",
		"journal.detail.period": "期間",
		"journal.detail.selfStake": "自己 stake",
		"journal.detail.delegated": "委任の合計",
		"journal.detail.anchorTx": "始まりの刻印の tx",
		"journal.detail.beforeAnchoring": "刻印の始まる前",
		"journal.detail.incidentLink": "障害の記録を読む",
	},
};
function fakeT(key, lang, values = {}) {
	return TEXTS[lang][key].replace(/\{(\w+)\}/g, (_m, name) => String(values[name]));
}
function mount(render, doc, lang) {
	const root = makeDocument().createElement("section");
	render(root, doc, { lang, t: fakeT });
	return root;
}
const chainItems = root => findAll(root, n => hasClass(n, "cycle-chain__item"));
const valueButtons = root => findAll(root, n => n.tagName === "button" && hasClass(n, "source-value"));

test("(A) cycle の数・新しい順・cycle 5 は 80% の目安の上", () => {
	const root = mount(renderCycleChain, cyclesDoc, "en");
	const items = chainItems(root);
	assert.equal(items.length, cyclesDoc.cycles.length);
	assert.deepEqual(items.map(i => i.getAttribute("data-cycle-n")), ["6", "5", "4", "3", "2", "1"]);
	const cycle5 = items.find(i => i.getAttribute("data-cycle-n") === "5");
	assert.equal(cycle5.getAttribute("data-side"), "above");
	assert.match(cycle5.textContent, /Above the 80% target/);
	assert.match(cycle5.textContent, /87\.31%/);
});

test("(A) 目安との上下: 80 ちょうどは上・79.99 は下・数でなければ不明（下でも上でもない）", () => {
	const make = pct => ({ cycles: [{ cycle_n: 1, start_iso: "2026-01-01T00:00:00Z", end_iso: "2026-02-01T00:00:00Z", duration_days: 31, final_uptime_pct: pct, notes: "" }] });
	const sideOf = pct => chainItems(mount(renderCycleChain, make(pct), "en"))[0].getAttribute("data-side");
	assert.equal(sideOf(80), "above");
	assert.equal(sideOf(79.99), "below");
	assert.equal(sideOf(null), "unknown");
	assert.equal(sideOf("99"), "unknown");
	assert.equal(sideOf(undefined), "unknown");
	assert.match(chainItems(mount(renderCycleChain, make(null), "en"))[0].textContent, /No uptime recorded/);
	assert.match(chainItems(mount(renderCycleChain, make(79.99), "en"))[0].textContent, /Below the 80% target/);
});

test("(B) pointer の添字は元の配列の位置（並べ替えても cycle_n と合う）", () => {
	for (const order of [cyclesDoc.cycles, cyclesDoc.cycles.slice().reverse(), [2, 5, 0, 3, 1, 4].map(i => cyclesDoc.cycles[i])]) {
		const doc = { cycles: order };
		const root = mount(renderCycleChain, doc, "en");
		const buttons = valueButtons(root);
		assert.equal(buttons.length, order.length);
		for (const b of buttons) {
			const m = /^\/cycles\/(\d+)\/final_uptime_pct$/.exec(b.getAttribute("data-source-pointer"));
			assert.ok(m, "pointer の形");
			const source = order[Number(m[1])];
			const li = chainItems(root).find(i => findAll(i, n => n === b).length === 1);
			assert.equal(li.getAttribute("data-cycle-n"), String(source.cycle_n));
			assert.equal(b.getAttribute("data-source-file"), "uptime-cycles.json");
			assert.equal(b.getAttribute("data-format"), "percent");
			assert.equal(b.getAttribute("type"), "button");
		}
	}
});

test("空の cycle 一覧は説明の 1 行（空の画面にしない）", () => {
	const root = mount(renderCycleChain, { cycles: [] }, "en");
	assert.equal(chainItems(root).length, 0);
	assert.match(root.textContent, /No closed cycles yet\./);
	const bad = mount(renderCycleChain, {}, "en");
	assert.match(bad.textContent, /No closed cycles yet\./);
});

test("日誌: cycle ごとに 1 項目・新しい順・describeNotes の文・無い時は札も記録なし", () => {
	const root = mount(renderJournalNotes, cyclesDoc, "en");
	const entries = findAll(root, n => hasClass(n, "journal-log__entry"));
	assert.deepEqual(entries.map(e => e.getAttribute("data-cycle-n")), ["6", "5", "4", "3", "2", "1"]);
	const first = entries.find(e => e.getAttribute("data-cycle-n") === "1");
	assert.match(first.textContent, /Inaugural cycle/);
	assert.match(first.textContent, /Notes recorded/);
	const empty = entries.find(e => e.getAttribute("data-cycle-n") === "2");
	assert.match(empty.textContent, /\(No notes recorded\)/);
	assert.match(empty.textContent, /No notes/);
	assert.equal(empty.getAttribute("data-notes"), "missing");
	assert.equal(first.getAttribute("data-notes"), "recorded");
});

test("(C) 英語の画面に日本語が 0・日本語の画面には日本語が在る", () => {
	const JA = /[぀-ヿ㐀-鿿＀-￯]/;
	for (const render of [renderCycleChain, renderJournalNotes]) {
		assert.doesNotMatch(allStrings(mount(render, cyclesDoc, "en")), JA);
		assert.match(allStrings(mount(render, cyclesDoc, "ja")), JA);
	}
});

test("(D) 部品と CSS に innerHTML・fetch(・/api/・色の 16 進・rgb( が 0", () => {
	const js = readFileSync(new URL(VIEW_PATH, import.meta.url), "utf8");
	const css = readFileSync(new URL("../../site/assets/css/journal.css", import.meta.url), "utf8");
	for (const [name, src] of [["js", js], ["css", css]]) {
		assert.doesNotMatch(src, /innerHTML|fetch\(|"\/api\/|rgba?\(|#[0-9a-fA-F]{3,8}\b/, name);
		assert.doesNotMatch(src, /\bstyle\s*=|setAttribute\(\s*["']style/, name);
	}
});

test("(E) CSS の var(--名) は全て作業ツリーの tokens.css（TOKENS_CSS_PATH で道を替えられる）に定義が在る", () => {
	const defined = collectDefinitions(readFileSync(process.env.TOKENS_CSS_PATH ?? TOKENS_PATH, "utf8"));
	const cssPath = process.env.JOURNAL_CSS_PATH ?? "../../site/assets/css/journal.css";
	const css = readFileSync(new URL(cssPath, import.meta.url), "utf8");
	assert.ok([...css.matchAll(/var\((--[a-z0-9-]+)/g)].length > 0);
	assert.deepEqual(findUndefinedUses(css, defined), []);
});

const explorerLinks = root => findAll(root, n => n.tagName === "a" && hasClass(n, "cycle-chain__explorer"));

test("(F) explorer_url が https の cycle にだけ、別窓で開く外へのリンクが出る（実データの写し）", () => {
	const root = mount(renderCycleChain, cyclesDoc, "en");
	const expected = cyclesDoc.cycles.filter(c => typeof c.explorer_url === "string" && c.explorer_url.startsWith("https://"));
	assert.ok(expected.length > 0, "写しに explorer_url が在る");
	const links = explorerLinks(root);
	assert.equal(links.length, expected.length);
	for (const link of links) {
		assert.ok(expected.some(c => c.explorer_url === link.getAttribute("href")));
		assert.equal(link.getAttribute("target"), "_blank");
		assert.equal(link.getAttribute("rel"), "noopener noreferrer");
		assert.equal(link.textContent, "View on the explorer");
	}
});

test("(G) javascript:・http://・null・無い・文字列でない時はリンクを出さない", () => {
	const make = url => ({ cycles: [{ cycle_n: 1, start_iso: "2026-01-01T00:00:00Z", end_iso: "2026-02-01T00:00:00Z", duration_days: 31, final_uptime_pct: 99, notes: "", explorer_url: url }] });
	for (const url of ["javascript:alert(1)", "http://explorer.example/x", null, undefined, 5, "", "HTTPS://x", " https://x", {}]) {
		assert.equal(explorerLinks(mount(renderCycleChain, make(url), "en")).length, 0, String(url));
	}
	assert.equal(explorerLinks(mount(renderCycleChain, make("https://explorer.example/x"), "ja")).length, 1);
});

// ---------- cycle の棒を押した時に開く中身（設計書 6.5）----------
const cycleOf = (n) => cyclesDoc.cycles.find(c => c.cycle_n === n);
const TX = "ab".repeat(32);
const detailOf = (detail, lang = "en") => {
	const root = makeDocument().createElement("div");
	renderCycleDetail(root, detail, { lang, t: fakeT });
	return root;
};
const links = root => findAll(root, n => n.tagName === "a");

test("(H) 中身: 期間・最終の稼働・自己 stake・委任の合計・始まりの刻印の tx（ハッシュだけ）", () => {
	const cycle = cycleOf(5);
	const root = detailOf({ cycle, anchorTxId: TX, hasIncident: false, incidentsUrl: "/incidents/" });
	const text = root.textContent;
	assert.ok(text.includes("Cycle 5"));
	for (const label of ["Period", "Final uptime", "Own stake", "Delegated in total", "Start anchor transaction"]) assert.ok(text.includes(label), label);
	assert.ok(text.includes("87.31") || text.includes(String(cycle.final_uptime_pct).slice(0, 4)));
	assert.ok(text.includes("METAL"));
	assert.ok(text.includes(TX));
	assert.equal(links(root).length, 0);
});

test("(H) cycle 1・2 は「刻印の始まる前」・tx が無い cycle 3 以降は —", () => {
	assert.ok(detailOf({ cycle: cycleOf(1), anchorTxId: null, hasIncident: false, incidentsUrl: null }).textContent.includes("Before on-chain anchoring began"));
	const noTx = detailOf({ cycle: cycleOf(4), anchorTxId: null, hasIncident: false, incidentsUrl: null }).textContent;
	assert.equal(noTx.includes("Before on-chain anchoring began"), false);
	assert.ok(noTx.includes("—"));
});

test("(H) 障害があった cycle だけ /incidents/ へのリンク。道がサイトの中（/ 始まり）でなければ出さない", () => {
	const cycle = cycleOf(5);
	const withLink = detailOf({ cycle, anchorTxId: TX, hasIncident: true, incidentsUrl: "/incidents/" });
	assert.deepEqual(links(withLink).map(a => a.getAttribute("href")), ["/incidents/"]);
	for (const incidentsUrl of [null, undefined, "javascript:alert(1)", "https://example.org/", "//example.org/", 7]) {
		assert.equal(links(detailOf({ cycle, anchorTxId: TX, hasIncident: true, incidentsUrl })).length, 0, String(incidentsUrl));
	}
	assert.equal(links(detailOf({ cycle, anchorTxId: TX, hasIncident: "yes", incidentsUrl: "/incidents/" })).length, 0);
});

test("(H) 欠けた値は —・cycle が無ければ中身を空にする・描き直しは前の中身を消す", () => {
	const broken = { cycle_n: 9, start_iso: null, end_iso: null, final_uptime_pct: null, final_self_stake_metal: "x" };
	assert.ok(detailOf({ cycle: broken, anchorTxId: null, hasIncident: false, incidentsUrl: null }).textContent.includes("—"));
	const root = detailOf({ cycle: cycleOf(5), anchorTxId: TX, hasIncident: false, incidentsUrl: null });
	renderCycleDetail(root, { cycle: null }, { lang: "en", t: fakeT });
	assert.equal(root.children.length, 0);
	assert.equal(root.textContent, "");
});

test("(H) 英語の中身に日本語が 0・日本語の中身には日本語が在る", () => {
	const detail = { cycle: cycleOf(5), anchorTxId: TX, hasIncident: true, incidentsUrl: "/incidents/" };
	assert.equal(/[\u3040-\u30ff\u4e00-\u9fff]/.test(allStrings(detailOf(detail, "en"))), false);
	assert.ok(/[\u3040-\u30ff\u4e00-\u9fff]/.test(allStrings(detailOf(detail, "ja"))));
});
