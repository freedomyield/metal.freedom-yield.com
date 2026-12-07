// 計算機の画面の部品の試験。DOM は最小の偽物（querySelector・属性・textContent・イベントだけ）。
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { mountRewardCalculator } from "../../site/assets/js/reward-calculator-view.js";
import { calculateReward } from "../../site/assets/js/reward-calculator.js";

const OUT_NAMES = ["expected", "lowEnd", "highEnd", "apy", "period"];
const VIEW_PATH = new URL("../../site/assets/js/reward-calculator-view.js", import.meta.url);
const CSS_PATH = new URL("../../site/assets/css/reward-calculator.css", import.meta.url);

function fakeElement(initial = {}) {
  const listeners = {};
  const attrs = {};
  return {
    value: "", textContent: "", ...initial, attrs,
    setAttribute(name, v) { attrs[name] = String(v); },
    removeAttribute(name) { delete attrs[name]; },
    addEventListener(type, fn) { (listeners[type] ||= []).push(fn); },
    fire(type) { for (const fn of listeners[type] || []) fn({ target: this }); },
  };
}

function fakeRoot({ amount = "10000", period = "30" } = {}) {
  const nodes = {
    'input[data-calc="amount"]': fakeElement({ value: amount }),
    'select[data-calc="period"]': fakeElement({ value: period }),
    "[data-calc-results]": fakeElement(),
  };
  for (const name of OUT_NAMES) nodes[`[data-calc-out="${name}"]`] = fakeElement({ textContent: "—" });
  return { nodes, querySelector: (s) => nodes[s] ?? null };
}

const fakeT = (key, lang, values = {}) => `${lang}:${key}:${Object.values(values).join(",")}`;
const outText = (root, name) => root.nodes[`[data-calc-out="${name}"]`].textContent;

test("(A) 10,000 METAL・30 日は calculateReward と同じ値が描かれる", () => {
  const root = fakeRoot();
  mountRewardCalculator(root, { lang: "en", t: fakeT });
  const r = calculateReward({ amountMetal: 10000, periodDays: 30 });
  assert.equal(outText(root, "expected"), r.netMetalByScenario.expected.toFixed(2));
  assert.equal(outText(root, "lowEnd"), r.netMetalByScenario.lowEnd.toFixed(2));
  assert.equal(outText(root, "highEnd"), r.netMetalByScenario.highEnd.toFixed(2));
  assert.equal(outText(root, "apy"), `${r.apyPct.toFixed(1)}%`);
  assert.equal(outText(root, "period"), "en:calc.periodDays:30");
  assert.equal(root.nodes['input[data-calc="amount"]'].attrs["aria-invalid"], undefined);
});

test("(A2) 入力が変わると描き直す", () => {
  const root = fakeRoot();
  mountRewardCalculator(root, { lang: "en", t: fakeT });
  root.nodes['input[data-calc="amount"]'].value = "20000";
  root.nodes['input[data-calc="amount"]'].fire("input");
  const r = calculateReward({ amountMetal: 20000, periodDays: 30 });
  assert.equal(outText(root, "expected"), r.netMetalByScenario.expected.toFixed(2));
  root.nodes['select[data-calc="period"]'].value = "365";
  root.nodes['select[data-calc="period"]'].fire("change");
  assert.equal(outText(root, "apy"), "9.6%");
});

test("(B) 24・3,000,001・abc・空は計算せず — と aria-invalid、直ると戻る", () => {
  for (const bad of ["24", "3000001", "abc", "", "Infinity"]) {
    const root = fakeRoot({ amount: bad });
    mountRewardCalculator(root, { lang: "en", t: fakeT });
    for (const name of OUT_NAMES) assert.equal(outText(root, name), "—", `${bad}:${name}`);
    assert.equal(root.nodes['input[data-calc="amount"]'].attrs["aria-invalid"], "true", bad);
  }
  const hintRoot = fakeRoot({ amount: "24" });
  hintRoot.nodes["[data-calc-hint]"] = fakeElement();
  mountRewardCalculator(hintRoot, { lang: "en", t: fakeT });
  assert.equal(hintRoot.nodes["[data-calc-hint]"].textContent, "en:calc.rangeHint:25,3000000");
  for (const edge of ["25", "3000000"]) {
    const root = fakeRoot({ amount: edge });
    mountRewardCalculator(root, { lang: "en", t: fakeT });
    assert.notEqual(outText(root, "expected"), "—", edge);
  }
  const root = fakeRoot({ amount: "abc" });
  mountRewardCalculator(root, { lang: "en", t: fakeT });
  root.nodes['input[data-calc="amount"]'].value = "500";
  root.nodes['input[data-calc="amount"]'].fire("input");
  assert.notEqual(outText(root, "expected"), "—");
  assert.equal(root.nodes['input[data-calc="amount"]'].attrs["aria-invalid"], undefined);
});

test("(B2) 結果の欄の根に aria-live=polite", () => {
  const root = fakeRoot();
  mountRewardCalculator(root, { lang: "en", t: fakeT });
  assert.equal(root.nodes["[data-calc-results]"].attrs["aria-live"], "polite");
});

test("(C) 英語の文に日本語が 0（偽の t の en）", () => {
  const enT = (key, lang, values = {}) => (lang === "en" ? `${values.days} days` : `${values.days} 日`);
  const root = fakeRoot();
  mountRewardCalculator(root, { lang: "en", t: enT });
  for (const name of OUT_NAMES) assert.doesNotMatch(outText(root, name), /[぀-ヿ㐀-鿿]/, name);
});

test("(D) 部品の源に innerHTML・fetch(・色の 16 進・rgb( が 0", () => {
  for (const url of [VIEW_PATH, CSS_PATH]) {
    const src = readFileSync(url, "utf8");
    assert.doesNotMatch(src, /innerHTML|fetch\(|#[0-9a-fA-F]{3,8}\b|rgba?\(|"\/api\//, url.pathname);
  }
});

test("(E) 式を部品に書かない（calculateReward を使う）", () => {
  const src = readFileSync(VIEW_PATH, "utf8");
  assert.match(src, /calculateReward/);
  assert.doesNotMatch(src, /\/\s*365|\*\s*0\.0\d/);
});

const TOKENS_COMMIT = "2611617";

test("(F) CSS の var(--名) は全て tokens.css（2611617）に定義が在る", () => {
  const tokens = execFileSync("git", ["show", `${TOKENS_COMMIT}:site/assets/css/tokens.css`], { encoding: "utf8" });
  const defined = new Set([...tokens.matchAll(/^\s*(--[a-z0-9-]+)\s*:/gm)].map((m) => m[1]));
  const used = new Set([...readFileSync(CSS_PATH, "utf8").matchAll(/var\((--[a-z0-9-]+)/g)].map((m) => m[1]));
  assert.ok(used.size > 0);
  for (const name of used) assert.ok(defined.has(name), `tokens.css に無い: ${name}`);
});
