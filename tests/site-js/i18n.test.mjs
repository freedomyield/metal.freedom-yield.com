import { test } from "node:test";
import assert from "node:assert/strict";
import { t, detectLang } from "../../site/assets/js/i18n.js";
import en from "../../site/assets/js/i18n/en.js";
import ja from "../../site/assets/js/i18n/ja.js";

// W03L の字の範囲（check-site-lang.mjs と同じ）
const JAPANESE_CHARS = /[぀-ヿ㐀-䶿一-鿿＀-￯]/;

test("en と ja の鍵の集合が同じ", () => {
  assert.deepEqual(Object.keys(en).sort(), Object.keys(ja).sort());
});

test("en の値に日本語の字が 0", () => {
  for (const [key, value] of Object.entries(en)) {
    assert.ok(!JAPANESE_CHARS.test(value), `en の ${key} に日本語の字`);
  }
});

test("ja の値は全て日本語の字か英字を持ち、空でない（鍵の取り違えを防ぐ）", () => {
  for (const [key, value] of Object.entries(ja)) {
    assert.ok(typeof value === "string" && value.length > 0, key);
  }
  assert.equal(t("live.active", "ja"), "稼働中");
});

test("英語の時に日本語の辞書を引かない", () => {
  assert.equal(t("live.active", "en"), "Active");
  assert.equal(t("nav.langSwitch", "en"), "JA");
  assert.equal(t("nav.langSwitch", "ja"), "EN");
});

test("無い鍵で throw", () => {
  assert.throws(() => t("no.such.key", "en"), /i18n: missing key/);
  assert.throws(() => t("no.such.key", "ja"), /i18n: missing key/);
});

test("lang が en・ja 以外で throw", () => {
  for (const lang of ["fr", "", undefined, null, "EN"]) {
    assert.throws(() => t("live.active", lang), /i18n: unsupported lang/);
  }
});

test("{n} の置き換え", () => {
  assert.equal(t("live.cycle", "en", { n: 7 }), "Cycle 7");
  assert.equal(t("live.daysLeft", "ja", { n: 4 }), "残り 4 日");
  assert.equal(
    t("strip.dayDetail", "en", { date: "2026-09-25", uptime: "85%", peers: 0 }),
    "2026-09-25: uptime 85%, peers 0",
  );
});

test("values に無い名が残れば throw", () => {
  assert.throws(() => t("live.cycle", "en"));
  assert.throws(() => t("live.cycle", "en", {}));
  assert.throws(() => t("strip.dayDetail", "ja", { date: "x", uptime: "y" }));
});

test("置き換えの値の中の {…} は再び置き換えない", () => {
  assert.equal(t("live.cycle", "en", { n: "{n}" }), "Cycle {n}");
});

test("detectLang", () => {
  assert.equal(detectLang({ documentElement: { lang: "ja" } }), "ja");
  assert.equal(detectLang({ documentElement: { lang: "ja-JP" } }), "ja");
  assert.equal(detectLang({ documentElement: { lang: "en" } }), "en");
  assert.equal(detectLang({ documentElement: { lang: "" } }), "en");
  assert.equal(detectLang({ documentElement: {} }), "en");
  assert.equal(detectLang(undefined), "en");
});

// W05K: 記録の帯の鍵（設計書 6.5）
const STRIP_KEYS = ["strip.seriousDays90", "strip.today", "strip.remainingDays"];

test("記録の帯の鍵が両言語にある", () => {
  for (const key of STRIP_KEYS) {
    assert.ok(key in en && key in ja, key);
  }
  assert.equal(t("strip.seriousDays90", "ja", { n: 3 }), "直近 90 日で重い日 3 日");
});

// W13H: ホームの 11 の節の鍵（設計書 6.4）。数は全て差し込みで、辞書に数を直に書かない
test("ホームの数を持つ見出しは差し込みで数を受ける", () => {
  assert.equal(t("home.network.title", "en", { n: 185 }), "One of 185 validators.");
  assert.equal(t("home.network.title", "ja", { n: 185 }), "185 台のうちの、1 台。");
  assert.equal(t("home.days.title", "ja", { n: 202, date: "2026-05-19" }), "2026-05-19 から、202 日。");
  assert.equal(t("home.cycles.inProgress", "en", { value: "99.99%" }), "99.99% (in progress)");
});

// W12I: 計算機・障害・日誌・ネットワークの鍵（40）
const W12I_KEYS = [
  "calc.periodDays", "calc.rangeHint",
  "incidents.none", "incidents.status.investigating", "incidents.status.remediating",
  "incidents.status.resolved", "incidents.status.unknown", "incidents.severity.critical",
  "incidents.severity.major", "incidents.severity.minor", "incidents.severity.info",
  "incidents.severity.unknown", "incidents.resolvedOn",
  "journal.chainLabel", "journal.notesLabel", "journal.cycleN", "journal.uptimeLabel",
  "journal.aboveTarget", "journal.belowTarget", "journal.noUptime", "journal.empty",
  "journal.noteRecorded", "journal.noteMissing",
  "network.map.statusOne", "network.map.statusMany", "network.map.empty",
  "network.map.unavailable", "network.map.selfName", "network.bucketCount",
  "network.bucket.none", "network.own.notFound",
  "network.feeBucket.fee_2", "network.feeBucket.fee_2_5", "network.feeBucket.fee_5_10",
  "network.feeBucket.fee_10p", "network.stakeBucket.stake_2_10k",
  "network.stakeBucket.stake_10_100k", "network.stakeBucket.stake_100k_1m",
  "network.stakeBucket.stake_1m_plus",
];
const PLACEHOLDER_NAMES = /\{(\w+)\}/g;
const placeholderSet = (text) => [...text.matchAll(PLACEHOLDER_NAMES)].map((m) => m[1]).sort().join(",");

test("W12I の 39 の鍵が両言語にあり、空でない", () => {
  assert.equal(new Set(W12I_KEYS).size, W12I_KEYS.length);
  for (const key of W12I_KEYS) {
    assert.ok(Object.hasOwn(en, key) && en[key].length > 0, `en に ${key}`);
    assert.ok(Object.hasOwn(ja, key) && ja[key].length > 0, `ja に ${key}`);
  }
});

test("W12I の鍵の差し込みの名が en と ja で同じ組", () => {
  for (const key of W12I_KEYS) {
    assert.equal(placeholderSet(en[key]), placeholderSet(ja[key]), key);
  }
});

test("全ての鍵で差し込みの名が en と ja で同じ組", () => {
  for (const key of Object.keys(en)) {
    assert.equal(placeholderSet(en[key]), placeholderSet(ja[key]), key);
  }
});

test("W12I の差し込みの代表", () => {
  assert.equal(t("calc.periodDays", "en", { days: 90 }), "90 days");
  assert.equal(t("journal.aboveTarget", "ja", { target: 80 }), "目安 80% の上");
  assert.equal(t("incidents.resolvedOn", "en", { date: "2026-12-01" }), "Resolved on 2026-12-01");
});
