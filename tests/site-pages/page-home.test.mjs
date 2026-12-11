// ホームの入口（site/assets/js/page-home.js）の試験。偽の DOM・偽の fetchFeed・偽の部品で、
// 「どの絵の部品をどの要素に、どの model で付けるか」と「取れない時に節ごとに取れないの文へ倒れるか」を照らす。
// 型（index.njk と includes）の試験（P2: 数字を本文に書かない・英語に日本語が無い）と CSS の待ちの規則（P3）もここ。
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { ART_BINDINGS, HOME_SELECTORS, mountHomePage } from "../../site/assets/js/page-home.js";
import { buildHomeModel } from "../../site/assets/js/home-model.js";
import { t } from "../../site/assets/js/i18n.js";

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, "../..");
const FIXTURES = join(HERE, "../site-js/fixtures/record-strip");
const JA_CHARS = /[぀-ヿ㐀-䶿一-鿿＀-￯]/;
const readJson = (name) => JSON.parse(readFileSync(join(FIXTURES, name), "utf8"));
const FEEDS = Object.freeze({
  validator: readJson("validator.json"),
  uptimeCycles: readJson("uptime-cycles.json"),
  anchorHistory: readFileSync(join(FIXTURES, "anchor-history.jsonl"), "utf8").split("\n").filter((l) => l.trim()).map((l) => JSON.parse(l)),
  knownOutages: [{ start: "2026-09-24T03:00:00Z", end: "2026-09-28T07:00:00Z", note: "fixture" }],
});
const NOW_UNIX = Math.floor(Date.parse(FEEDS.validator.observedAt) / 1000);
const UNTOUCHED = "—";

class FakeEl {
  constructor(dataset = {}) { this.dataset = { ...dataset }; this.textContent = UNTOUCHED; this.listeners = {}; this.reveal = { hidden: true, removeAttribute: (name) => { if (name === "hidden") this.reveal.hidden = false; } }; }
  closest(selector) { return selector === "[data-home-reveal]" ? this.reveal : null; }
  addEventListener(name, listener) { (this.listeners[name] ??= []).push(listener); }
  fire(name) { (this.listeners[name] ?? []).forEach((listener) => listener({})); }
}

const TEXT_KEYS = ["home.days.title", "home.cycles.title", "home.outage.title", "home.outage.lede", "home.network.title",
  "home.network.lede", "home.anchor.lede", "home.chain.lede", "home.stake.received", "home.cycles.note"];

function makeDoc() {
  const single = { liveStatus: new FakeEl(), cycleTable: new FakeEl() };
  const lists = {
    art: Object.keys(ART_BINDINGS).map((art) => new FakeEl({ homeArt: art })),
    status: Object.keys(ART_BINDINGS).map((art) => new FakeEl({ homeStatus: art })),
    text: TEXT_KEYS.map((key) => new FakeEl({ homeText: key })),
    values: [new FakeEl(), new FakeEl()],
    source: [new FakeEl({ homeSource: "" }), new FakeEl({ homeSource: "" })],
    json: [new FakeEl({ homeJson: "/uptime/network" }), new FakeEl({ homeJson: "/no/such" })],
    uptimeCaption: [new FakeEl()],
  };
  const keyOf = (selector) => Object.keys(HOME_SELECTORS).find((key) => HOME_SELECTORS[key] === selector);
  return {
    documentElement: { lang: "en" },
    querySelector: (selector) => single[keyOf(selector)] ?? null,
    querySelectorAll: (selector) => lists[keyOf(selector)] ?? [],
    single,
    lists,
    art: (name) => lists.art.find((el) => el.dataset.homeArt === name),
    status: (name) => lists.status.find((el) => el.dataset.homeStatus === name),
    text: (key) => lists.text.find((el) => el.dataset.homeText === key),
  };
}

function makeParts(order) {
  const calls = [];
  const record = (name) => (...args) => { order.push(name); calls.push({ name, args }); };
  const parts = {
    mountLiveStatus: record("mountLiveStatus"),
    renderSourceValues: async (...args) => { calls.push({ name: "renderSourceValues", args }); },
    openSourceDrawer: record("openSourceDrawer"),
    startDrawOnView: record("startDrawOnView"),
    startHeroGlow: record("startHeroGlow"),
    startSlot: record("startSlot"),
  };
  const names = Object.values(ART_BINDINGS).flatMap((binding) => [binding.render, binding.table].filter(Boolean));
  const artParts = Object.fromEntries(names.map((name) => [name, record(name)]));
  return { parts, artParts, calls, named: (name) => calls.filter((call) => call.name === name) };
}

async function mount({ missing = [], lang = "en", isNarrow = false, uptime = null } = {}) {
  const doc = makeDoc();
  const order = [];
  const fakes = makeParts(order);
  const fetchFeedImpl = (name) => {
    order.push(`fetch:${name}`);
    if (missing.includes(name)) return Promise.reject(new Error(`feed ${name}: HTTP 503`));
    if (!Object.hasOwn(FEEDS, name)) return Promise.reject(new Error(`unexpected feed ${name}`));
    const feed = structuredClone(FEEDS[name]);
    if (name === "validator" && uptime !== null) Object.assign(feed.uptime, uptime);
    return Promise.resolve(feed);
  };
  doc.lists.uptimeCaption[0].textContent = t("home.hero.captionSelfReported", lang); // build が最初に書く文
  await mountHomePage(doc, { lang, parts: fakes.parts, artParts: fakes.artParts, fetchFeedImpl, nowUnixImpl: () => NOW_UNIX, isNarrow });
  return { doc, order, ...fakes };
}

test("全ての絵の部品を、その要素とその model で 1 回ずつ呼ぶ", async () => {
  const { doc, named } = await mount();
  const model = buildHomeModel(FEEDS, { nowUnix: NOW_UNIX, lang: "en" });
  for (const [art, binding] of Object.entries(ART_BINDINGS)) {
    const calls = named(binding.render);
    assert.equal(calls.length, 1, binding.render);
    assert.equal(calls[0].args[0], doc.art(art), art);
    assert.deepEqual(calls[0].args[1], model[art], art);
    assert.equal(doc.status(art).textContent, UNTOUCHED, `${art} status`);
  }
  assert.deepEqual(named("renderCycleTable")[0].args, [doc.single.cycleTable, model.cycleBars.cycles]);
});

test("hero の説明: 外の観測と確かめられた時だけ外の観測の文に替わり、それ以外は申告の文のまま", async () => {
  const captionOf = (run) => run.doc.lists.uptimeCaption[0].textContent;
  for (const lang of ["ja", "en"]) {
    const selfText = t("home.hero.captionSelfReported", lang);
    const external = await mount({ lang, uptime: { network: 99.5, source: "external-median", sampleSize: 1 } });
    assert.equal(captionOf(external), t("home.hero.caption", lang), `${lang} external`);
    const self = await mount({ lang, uptime: { network: 99.5, source: "self-reported", sampleSize: 0 } });
    assert.equal(captionOf(self), selfText, `${lang} self`);
    const empty = await mount({ lang, uptime: { network: null, source: "self-reported", sampleSize: 0 } });
    assert.equal(captionOf(empty), selfText, `${lang} null`);
    assert.doesNotMatch(captionOf(empty), /external|外の/i, `${lang} null names no external observation`);
    const failed = await mount({ lang, missing: ["validator"] });
    assert.equal(captionOf(failed), selfText, `${lang} feed failed`);
  }
});

test("動きの部品は取得より先に付ける・状態の 1 行を付ける", async () => {
  const { order, named, doc } = await mount();
  const firstFetch = order.findIndex((step) => step.startsWith("fetch:"));
  // 視差は全てのページの入口（site-parallax.js）が 1 回だけ付ける。ホームは付けない
  assert.equal(named("startParallax").length, 0);
  for (const part of ["startDrawOnView", "startHeroGlow"]) {
    assert.equal(named(part).length, 1, part);
    assert.equal(named(part)[0].args[0], doc, part);
    assert.ok(order.indexOf(part) >= 0 && order.indexOf(part) < firstFetch, part);
  }
  assert.equal(named("mountLiveStatus")[0].args[0], doc.single.liveStatus);
});

test("見出しと文の数は辞書の差し込みで入る（数字は JS が入れる）", async () => {
  const { doc } = await mount({ lang: "ja" });
  const model = buildHomeModel(FEEDS, { nowUnix: NOW_UNIX, lang: "ja" });
  assert.equal(doc.text("home.network.title").textContent, t("home.network.title", "ja", { n: model.validatorCount }));
  assert.equal(doc.text("home.days.title").textContent, t("home.days.title", "ja", { n: model.days.count, date: model.days.startDate }));
  assert.equal(doc.text("home.outage.title").textContent, t("home.outage.title", "ja", { n: 100 }));
  assert.equal(doc.text("home.cycles.note").textContent, t("home.cycles.note", "ja", { n: model.outage.cycleNumber, hours: 100 }));
  assert.equal(doc.text("home.cycles.note").reveal.hidden, false);
  assert.equal(doc.text("home.stake.received").textContent, t("home.stake.received", "ja", { n: FEEDS.validator.stake.delegatorCount }));
});

test("出所: 値の箱は renderSourceValues、出所のボタンは押すと引き出しが開く", async () => {
  const { doc, named } = await mount();
  assert.deepEqual(named("renderSourceValues").map((call) => call.args[0]), doc.lists.values);
  doc.lists.source[1].fire("click");
  assert.equal(named("openSourceDrawer")[0].args[0], doc.lists.source[1]);
});

test("8 の節の JSON の抜き出し: 値は JSON の字のまま、無い道は「—」のまま", async () => {
  const { doc } = await mount();
  assert.equal(doc.lists.json[0].textContent, JSON.stringify(FEEDS.validator.uptime.network));
  assert.equal(doc.lists.json[1].textContent, UNTOUCHED);
  const missing = await mount({ missing: ["validator"] });
  assert.equal(missing.doc.lists.json[0].textContent, UNTOUCHED);
});

test("known-outages が取れない: 4 の時間と 7 日の帯だけ「取れない」、網と他の節は描く", async () => {
  const { doc, named } = await mount({ missing: ["knownOutages"] });
  assert.equal(named(ART_BINDINGS.outageWeek.render).length, 0);
  assert.equal(doc.status("outageWeek").textContent, t("home.unavailable", "en"));
  assert.equal(doc.text("home.outage.title").textContent, UNTOUCHED);
  assert.equal(doc.text("home.cycles.note").textContent, UNTOUCHED);
  assert.equal(doc.text("home.cycles.note").reveal.hidden, true);
  assert.equal(named(ART_BINDINGS.outageNet.render).length, 1);
  assert.equal(named(ART_BINDINGS.cycleBars.render).length, 1);
});

test("validator が取れない: 5 と 10 の絵を描かず、その数は「—」のまま", async () => {
  const { doc, named } = await mount({ missing: ["validator"] });
  for (const art of ["validatorField", "stakeLayers"]) {
    assert.equal(named(ART_BINDINGS[art].render).length, 0, art);
    assert.equal(doc.status(art).textContent, t("home.unavailable", "en"), art);
  }
  assert.equal(doc.text("home.network.title").textContent, UNTOUCHED);
});

test("全ての取得が落ちても投げず、データを持つ全ての絵の節が「取れない」", async () => {
  const { doc, named } = await mount({ missing: Object.keys(FEEDS) });
  for (const [art, binding] of Object.entries(ART_BINDINGS)) {
    if (art === "outageNet") continue;
    assert.equal(named(binding.render).length, 0, art);
    assert.equal(doc.status(art).textContent, t("home.unavailable", "en"), art);
  }
});

test("鎖の向き: 狭い幅は column、広い幅は row を svg に渡す", async () => {
  assert.equal((await mount({ isNarrow: true })).doc.art("anchorChain").dataset.layout, "column");
  assert.equal((await mount({ isNarrow: false })).doc.art("anchorChain").dataset.layout, "row");
});

// ---- 型（P2）----
const TEMPLATE_FILES = [
  join(ROOT, "site/content/en/index.njk"),
  join(ROOT, "site/content/ja/index.njk"),
  ...["home", "figures"].flatMap((dir) => readdirSync(join(ROOT, "site/_includes", dir)).filter((f) => f.endsWith(".njk"))
    .map((f) => join(ROOT, "site/_includes", dir, f))),
];

// SVG の中（座標と viewBox）・front matter・Nunjucks の {{ }} {% %} {# #}・タグの属性を除いた本文
function bodyTextOf(source) {
  return source
    .replace(/^---[\s\S]*?\n---\n/, "")
    .replace(/<svg[\s\S]*?<\/svg>/g, "")
    .replace(/\{[{%#][\s\S]*?[}%#]\}/g, "")
    .replace(/<[^>]*>/g, " ");
}

test("(P2) 型の本文に数字を書いていない（SVG の中を除く）", () => {
  assert.ok(TEMPLATE_FILES.length >= 13, `型が少ない: ${TEMPLATE_FILES.length}`);
  for (const file of TEMPLATE_FILES) {
    const digits = bodyTextOf(readFileSync(file, "utf8")).match(/[0-9０-９]+/g);
    assert.equal(digits, null, `${file} に数字: ${digits}`);
  }
});

test("(P2) 英語の型と en の辞書の home. に日本語の字が 0", async () => {
  const en = (await import("../../site/assets/js/i18n/en.js")).default;
  const englishTemplates = TEMPLATE_FILES.filter((file) => !file.includes("/content/ja/"));
  for (const file of englishTemplates) {
    const text = readFileSync(file, "utf8").replace(/\{#[\s\S]*?#\}/g, "");
    assert.ok(!JA_CHARS.test(text), `${file} に日本語の字`);
  }
  for (const [key, value] of Object.entries(en).filter(([key]) => key.startsWith("home."))) {
    assert.ok(!JA_CHARS.test(value), key);
  }
});

test("(P3) page-home.css で絵を隠す・縮める規則は .is-waiting の下だけ（入場の @keyframes を除く）", () => {
  const css = readFileSync(join(ROOT, "site/assets/css/page-home.css"), "utf8")
    .replace(/\/\*[\s\S]*?\*\//g, "")
    .replace(/@keyframes[^{]*\{(?:[^{}]*\{[^{}]*\})*[^{}]*\}/g, "");
  const HIDING = /(opacity:\s*0\s*[;}]|scale:\s*0[\s;]|scale:\s*1\s+0|stroke-dashoffset:\s*1\b|stroke-dasharray:\s*0\s+1)/;
  const rules = [...css.matchAll(/([^{}]+)\{([^{}]*)\}/g)];
  assert.ok(rules.length > 20, "規則が読めていない");
  for (const [, selector, body] of rules) {
    if (HIDING.test(body)) assert.match(selector, /\.is-waiting/, `待ちの印の無い所で隠している: ${selector.trim()}`);
  }
});
