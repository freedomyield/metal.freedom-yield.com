// 記録の帯の「表で見る」（glyph-field-table.js）の試験。偽の DOM と偽の t で回す。実データの写しは fixtures/record-strip/。
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import { buildStripModel, DAY_STATES, STRIP_WINDOW_DAYS } from "../../site/assets/js/record-strip-model.js";

const HERE = dirname(fileURLToPath(import.meta.url));
const FIXTURE_DIR = join(HERE, "fixtures", "record-strip");
// 壊しの試し用: 環境変数で別の写しを読む。ふだんは本物。
const TABLE_PATH = process.env.GLYPH_FIELD_TABLE_PATH ?? "../../site/assets/js/glyph-field-table.js";
const { renderGlyphFieldTable } = await import(TABLE_PATH);

const readJson = (name) => JSON.parse(readFileSync(join(FIXTURE_DIR, name), "utf8"));
const readJsonLines = (name) =>
  readFileSync(join(FIXTURE_DIR, name), "utf8").split("\n").filter(Boolean).map((l) => JSON.parse(l));
const NOW_FIXTURE_END = Date.UTC(2026, 9, 10, 12) / 1000; // fixture の最後の日（10-10）が窓の最後の日
const loadInputs = () => ({
  uptimeCycles: readJson("uptime-cycles.json"),
  uptimeRecent: readJson("uptime-recent.json"),
  nodeHealthRecent: readJson("node-health-recent.json"),
  anchorHistory: readJsonLines("anchor-history.jsonl"),
  validator: readJson("validator.json"),
});
const modelWith = (overrides = {}) => buildStripModel({ ...loadInputs(), ...overrides }, NOW_FIXTURE_END);

function makeDocument() {
  const doc = { createElement: (tag) => makeElement(tag) };
  return doc;
}
function makeElement(tagName) {
  return {
    tagName, children: [], attrs: {}, className: "", text: "",
    setAttribute(name, value) { this.attrs[name] = String(value); },
    getAttribute(name) { return Object.hasOwn(this.attrs, name) ? this.attrs[name] : null; },
    append(...nodes) { for (const n of nodes) this.children.push(n); },
    replaceChildren(...nodes) { this.children = [...nodes]; this.text = ""; },
    set textContent(value) { this.children = []; this.text = String(value); },
    get textContent() { return this.text + this.children.map((c) => c.textContent).join(""); },
  };
}
const walk = (el, visit) => { visit(el); for (const c of el.children) walk(c, visit); };
const findAll = (el, tag) => { const out = []; walk(el, (n) => { if (n.tagName === tag) out.push(n); }); return out; };
const allStrings = (el) => { const out = []; walk(el, (n) => out.push(n.text, ...Object.values(n.attrs), n.className)); return out.join("\n"); };

const TEXTS = {
  en: {
    "strip.table.caption": "Daily record, newest first",
    "strip.table.date": "Date (UTC)",
    "strip.table.state": "Day",
    "strip.table.peers": "Peers",
    "strip.table.height": "P-Chain height",
    "strip.table.noRecord": "No record",
    "strip.day.good": "Good", "strip.day.serious": "Serious", "strip.day.nodata": "No data", "strip.day.unknown": "Unconfirmed",
  },
  ja: {
    "strip.table.caption": "毎日の記録（新しい順）",
    "strip.table.date": "日付（UTC）",
    "strip.table.state": "その日",
    "strip.table.peers": "peer の数",
    "strip.table.height": "P-Chain の高さ",
    "strip.table.noRecord": "記録なし",
    "strip.day.good": "良い", "strip.day.serious": "重い", "strip.day.nodata": "データ無し", "strip.day.unknown": "未確認",
  },
};
const fakeT = (key, lang) => {
  if (!Object.hasOwn(TEXTS[lang], key)) throw new Error(`missing ${key}`);
  return TEXTS[lang][key];
};
const render = (model, lang = "en") => {
  const doc = makeDocument();
  const root = doc.createElement("div");
  renderGlyphFieldTable(root, model, { lang, t: fakeT, document: doc });
  return root;
};
const bodyRows = (root) => findAll(findAll(root, "tbody")[0], "tr");
const cellTexts = (row) => row.children.map((c) => c.textContent);

// (A) 実データの写し
test("(A) 90 行・新しい順（先頭が最後の日・末尾が最初の日）", () => {
  const model = modelWith();
  const rows = bodyRows(render(model));
  assert.equal(rows.length, STRIP_WINDOW_DAYS);
  const dates = rows.map((r) => cellTexts(r)[0]);
  assert.equal(dates[0], model.days.at(-1).dateUtc);
  assert.equal(dates.at(-1), model.days[0].dateUtc);
  assert.deepEqual(dates, [...dates].sort().reverse());
});

test("(A) caption と th scope を持ち、日の状態は言葉で出る", () => {
  const root = render(modelWith());
  const [table] = findAll(root, "table");
  assert.ok(table);
  assert.equal(findAll(table, "caption").length, 1);
  const heads = findAll(table, "th").filter((th) => th.getAttribute("scope") === "col");
  assert.equal(heads.length, 4);
  const rows = bodyRows(root);
  assert.ok(rows.every((r) => r.children[0].tagName === "th" && r.children[0].getAttribute("scope") === "row"));
  const serious = rows.find((r) => cellTexts(r)[0] === "2026-09-26");
  assert.equal(cellTexts(serious)[1], "Serious");
});

// (B) 欠けの日は「記録なし」（作り話で埋めない）
test("(B) 欠けの日は state が No data・peer と高さが No record", () => {
  const root = render(modelWith({ nodeHealthRecent: { entries: [] } }));
  const rows = bodyRows(root);
  assert.equal(rows.length, STRIP_WINDOW_DAYS);
  for (const row of rows) {
    const [, state, peers, height] = cellTexts(row);
    assert.equal(state, "No data");
    assert.equal(peers, "No record");
    assert.equal(height, "No record");
  }
});

test("(B) peer だけ欠けた良い日は peer が No record・高さは数のまま", () => {
  const model = modelWith();
  model.days[10] = { ...model.days[10], state: DAY_STATES.GOOD, peerCount: null, pChainHeight: 12345 };
  const row = bodyRows(render(model)).find((r) => cellTexts(r)[0] === model.days[10].dateUtc);
  assert.equal(cellTexts(row)[2], "No record");
  assert.equal(cellTexts(row)[3], "12345");
});

test("(B) 想定外の model・想定外の state は安全な側（0 行・未確認）", () => {
  assert.equal(bodyRows(render(null)).length, 0);
  assert.equal(bodyRows(render({})).length, 0);
  const model = { days: [{ dateUtc: "2026-01-01", state: "weird", peerCount: 3, pChainHeight: 7 }] };
  assert.equal(cellTexts(bodyRows(render(model))[0])[1], "Unconfirmed");
});

test("(B) 描き直しで行が積み上がらない", () => {
  const doc = makeDocument();
  const root = doc.createElement("div");
  const model = modelWith();
  renderGlyphFieldTable(root, model, { lang: "en", t: fakeT, document: doc });
  renderGlyphFieldTable(root, model, { lang: "en", t: fakeT, document: doc });
  assert.equal(findAll(root, "table").length, 1);
});

// (C) 英語に日本語 0
test("(C) en の出力に日本語の字が 0・ja は言葉が日本語", () => {
  const model = modelWith({ nodeHealthRecent: { entries: [] } });
  assert.doesNotMatch(allStrings(render(model, "en")), /[぀-ヿ㐀-鿿]/);
  assert.match(allStrings(render(model, "ja")), /記録なし/);
});

// (D) 静的な守り
test("(D) glyph-field-table.js に innerHTML・fetch(・色の 16 進・rgb( が 0", () => {
  const source = readFileSync(join(HERE, "..", "..", "site", "assets", "js", "glyph-field-table.js"), "utf8");
  assert.doesNotMatch(source, /innerHTML|insertAdjacentHTML|fetch\(|["']\/api\//);
  assert.doesNotMatch(source, /#[0-9a-fA-F]{3,8}\b|\brgba?\(/);
});
