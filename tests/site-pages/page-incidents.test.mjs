// /incidents/ の入口（page-incidents.js）の試験と、build した生成物（OUT_DIR）の試験。
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { mountIncidentsPage } from "../../site/assets/js/page-incidents.js";

const FIELD_NAMES = ["validatorSince", "incidentCount", "lastIncident", "incidentList"];
const DASH = "—";
const fakeT = (key, lang, values = {}) => `${lang}:${key}${values.date ? `:${values.date}` : ""}`;

function makeNode(tag) {
	return {
		tag, className: "", textContent: "", children: [],
		append(...nodes) { this.children.push(...nodes); },
		replaceChildren(...nodes) { this.children = nodes; },
		set innerHTML(_value) { throw new Error("innerHTML is forbidden"); },
	};
}
function makeDocument() {
	const fields = Object.fromEntries(FIELD_NAMES.map((name) => [name, Object.assign(makeNode("dd"), { textContent: DASH })]));
	return {
		fields,
		createElement: makeNode,
		querySelector(selector) {
			const found = /^\[data-field="(\w+)"\]$/.exec(selector);
			return found ? fields[found[1]] ?? null : null;
		},
	};
}
const doc = {
	validatorSince: "2026-05-19",
	incidents: [
		{ id: "a", detectionDate: "2026-09-25", status: "resolved", severity: "Critical", title: "A" },
		{ id: "b", detectionDate: "2026-08-17", status: "resolved", severity: "Minor", title: "B" },
	],
};
const mount = (document, feed, lang = "en") => mountIncidentsPage({ document, lang, fetchFeed: feed, t: fakeT });

test("(A) 取れた時: 稼働開始日・件数・直近が入り、日付の縦の流れが描かれる", async () => {
	const document = makeDocument();
	let askedName = null;
	await mount(document, async (name) => { askedName = name; return doc; });
	assert.equal(askedName, "incidents");
	assert.equal(document.fields.validatorSince.textContent, "2026-05-19");
	assert.equal(document.fields.incidentCount.textContent, "2");
	assert.equal(document.fields.lastIncident.textContent, "2026-09-25");
	assert.equal(document.fields.incidentList.children.length, 1);
});

test("(B) feed が取れない時: 記録の欄は「取れない」の文・数の欄は — のまま（古い値や 0 を出さない）", async () => {
	const document = makeDocument();
	await mount(document, async () => { throw new Error("HTTP 500"); }, "ja");
	assert.equal(document.fields.incidentList.textContent, "ja:incidents.loadError");
	for (const name of ["validatorSince", "incidentCount", "lastIncident"]) assert.equal(document.fields[name].textContent, DASH);
});

test("(C) 0 件: 稼働開始日つきの「記録無し」・件数 0・直近 —", async () => {
	const document = makeDocument();
	await mount(document, async () => ({ validatorSince: "2026-05-19", incidents: [] }));
	assert.equal(document.fields.incidentList.textContent, "en:incidents.noneSince:2026-05-19");
	assert.equal(document.fields.incidentCount.textContent, "0");
	assert.equal(document.fields.lastIncident.textContent, DASH);
});

test("(D) 壊れた JSON・稼働開始日が無い: 落ちず、記録無しの文（稼働開始日なし）へ倒れる", async () => {
	for (const bad of [null, {}, { incidents: "x" }, { incidents: [] }]) {
		const document = makeDocument();
		await mount(document, async () => bad);
		assert.equal(document.fields.validatorSince.textContent, DASH);
		assert.equal(document.fields.incidentList.children[0].textContent, "en:incidents.none");
	}
});

test("(E) 欄が無いページでも落ちない（欄は null で飛ばす）", async () => {
	await assert.doesNotReject(mountIncidentsPage({
		document: { createElement: makeNode, querySelector: () => null }, lang: "en", fetchFeed: async () => doc, t: fakeT,
	}));
});

// ---- build した生成物（sh が OUT_DIR を渡す）----
const OUT_DIR = process.env.OUT_DIR;
const PAGES = [["en", "incidents/index.html"], ["ja", "ja/incidents/index.html"]];
function readBuilt(rel) {
	assert.ok(OUT_DIR, "OUT_DIR が無い（sh から走らせる）");
	return readFileSync(join(OUT_DIR, rel), "utf8");
}

test("(F) 生成物: lang・theme・変更の履歴の型・入口の script・2 つの CSS・欄が揃う", () => {
	for (const [lang, rel] of PAGES) {
		const html = readBuilt(rel);
		assert.match(html, new RegExp(`<html lang="${lang}">`), lang);
		assert.match(html, /data-theme="paper"/, lang);
		assert.match(html, /<article class="changelog">/, `${lang}: 変更の履歴の型`);
		assert.match(html, /<script type="module" src="\/assets\/js\/page-incidents\.js"><\/script>/, lang);
		for (const css of ["doc-policy.css", "doc-changelog.css"]) assert.ok(html.includes(`href="/assets/css/${css}"`), `${lang}: ${css}`);
		for (const name of FIELD_NAMES) assert.ok(html.includes(`data-field="${name}"`), `${lang}: ${name}`);
	}
});

test("(G) 生成物: 数字の欄は — のまま（HTML に数を書かない）・インラインの style/script が 0", () => {
	for (const [lang, rel] of PAGES) {
		const html = readBuilt(rel);
		for (const name of ["validatorSince", "incidentCount", "lastIncident"]) {
			const found = new RegExp(`data-field="${name}">([^<]*)<`).exec(html);
			assert.ok(found, `${lang}: ${name}`);
			assert.equal(found[1], DASH, `${lang}: ${name}`);
		}
		assert.doesNotMatch(html, /<[^>]*\sstyle=|<style\b|<script(?![^>]*\bsrc=)[^>]*>/i, lang);
	}
});

test("(H) 生成物: 英語のページに日本語の字が 0", () => {
	assert.doesNotMatch(readBuilt(PAGES[0][1]), /[぀-ヿ㐀-鿿]/);
});
