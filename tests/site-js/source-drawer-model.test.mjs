// 出所の引き出しのデータの形（source-drawer-model.js）と、伏せる名の洗い出し（list-masked-fields.mjs）の試験
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { buildDrawerModel, maskFields } from "../../site/assets/js/source-drawer-model.js";
import { collectMaskedFieldNames } from "../../scripts/site/list-masked-fields.mjs";

const FIXTURE_DIR = new URL("./fixtures/source-drawer/", import.meta.url);
const MASKED_NAMES = ["account", "actor", "from", "signing_actor", "to"];
const MASKED_VALUE = "(masked-for-test)";
const FAKE_VALUES = ["fakeacct1234", "fakecontract", "fakesender12", "fakerecipient", "fakeco-signer"];
const feedUrl = (fileName) => `https://example.invalid/api/${fileName}`;

const readFixture = (name) => JSON.parse(readFileSync(new URL(name, FIXTURE_DIR), "utf8"));
const optionsFor = (page) => ({ page, lang: "en", maskedNames: MASKED_NAMES, maskedValue: MASKED_VALUE, feedUrl });
const modelFor = (name, pointer, page, derived) =>
  buildDrawerModel({ fileName: name, pointer, doc: readFixture(name), derived }, optionsFor(page));

test("home: every masked field value is replaced and no original value survives in prettyJson", () => {
  for (const name of ["anchor-history.fake.json", "anchor-receipt.fake.json"]) {
    const { prettyJson } = modelFor(name, "", "home");
    for (const value of FAKE_VALUES) assert.equal(prettyJson.includes(value), false, `${name}: ${value}`);
    assert.ok(prettyJson.includes(MASKED_VALUE));
  }
});

test("verify: nothing is masked", () => {
  const { prettyJson } = modelFor("anchor-receipt.fake.json", "", "verify");
  for (const value of FAKE_VALUES) assert.ok(prettyJson.includes(value), value);
  assert.equal(prettyJson.includes(MASKED_VALUE), false);
});

test("missing or unknown page masks (safe side)", () => {
  for (const page of [undefined, null, "", "Verify", "verify ", "unknown"]) {
    const { prettyJson } = modelFor("anchor-receipt.fake.json", "", page);
    assert.equal(prettyJson.includes("fakeacct1234"), false, String(page));
  }
});

test("nested objects inside arrays are masked", () => {
  const masked = maskFields(readFixture("anchor-receipt.fake.json"), MASKED_NAMES, MASKED_VALUE);
  const auth = masked.anchor.inscribe_action.authorization;
  assert.deepEqual(auth.map((a) => a.actor), [MASKED_VALUE, MASKED_VALUE]);
  assert.equal(masked.anchor.inscribe_action.permission.actor, MASKED_VALUE);
  assert.equal(maskFields(readFixture("anchor-history.fake.json"), MASKED_NAMES, MASKED_VALUE)[1].signing_actor, MASKED_VALUE);
});

test("maskFields does not change its input and keeps other fields", () => {
  const doc = readFixture("anchor-receipt.fake.json");
  const before = JSON.stringify(doc);
  const masked = maskFields(doc, MASKED_NAMES, MASKED_VALUE);
  assert.equal(JSON.stringify(doc), before);
  assert.notEqual(masked, doc);
  assert.equal(masked.anchor.tx_id, doc.anchor.tx_id);
  assert.equal(masked.signing_permission, "anchor");
});

test("buildDrawerModel does not change the input doc", () => {
  const doc = readFixture("anchor-history.fake.json");
  const before = JSON.stringify(doc);
  buildDrawerModel({ fileName: "anchor-history.jsonl", pointer: "/1/tx_id", doc }, optionsFor("home"));
  assert.equal(JSON.stringify(doc), before);
});

test("a masked field whose value is an object is replaced whole", () => {
  const masked = maskFields({ from: { deep: "secret-value" }, keep: 1 }, ["from"], MASKED_VALUE);
  assert.deepEqual(masked, { from: MASKED_VALUE, keep: 1 });
});

test("maskFields fails closed on bad arguments", () => {
  assert.throws(() => maskFields({ a: 1 }, undefined, MASKED_VALUE), TypeError);
  assert.throws(() => maskFields({ a: 1 }, "actor", MASKED_VALUE), TypeError);
  assert.throws(() => maskFields({ a: 1 }, MASKED_NAMES, undefined), TypeError);
  assert.throws(() => maskFields({ a: 1 }, MASKED_NAMES, 5), TypeError);
});

test("buildDrawerModel fails closed when masking is needed but the options are missing", () => {
  const input = { fileName: "x.json", pointer: "", doc: { actor: "fakeacct1234" } };
  assert.throws(() => buildDrawerModel(input, { page: "home", feedUrl }), TypeError);
  assert.throws(() => buildDrawerModel(input, { feedUrl, maskedNames: MASKED_NAMES }), TypeError);
  assert.throws(() => buildDrawerModel(input, { page: "home", maskedNames: MASKED_NAMES, maskedValue: MASKED_VALUE }), TypeError);
  assert.equal(buildDrawerModel(input, { page: "verify", feedUrl }).prettyJson.includes("fakeacct1234"), true);
});

test("a __proto__ key from JSON.parse is copied as data and does not pollute", () => {
  const doc = JSON.parse('{"__proto__": {"polluted": true}, "actor": "fakeacct1234"}');
  const masked = maskFields(doc, MASKED_NAMES, MASKED_VALUE);
  assert.equal(({}).polluted, undefined);
  assert.equal(masked.actor, MASKED_VALUE);
  assert.equal(Object.getPrototypeOf(masked), Object.prototype);
});

test("highlightLine points at the first line of the pointed value (1-based)", () => {
  const model = modelFor("anchor-history.fake.json", "/1/tx_id", "verify");
  const lines = model.prettyJson.split("\n");
  assert.ok(lines[model.highlightLine - 1].includes('"tx_id": "2222'));
  const whole = modelFor("anchor-receipt.fake.json", "", "verify");
  assert.equal(whole.highlightLine, 1);
  const nested = modelFor("anchor-receipt.fake.json", "/anchor/inscribe_action/authorization/1", "verify");
  assert.equal(nested.prettyJson.split("\n")[nested.highlightLine - 1].trim(), "{");
  const afterEmpty = modelFor("anchor-receipt.fake.json", "/empty_object", "verify");
  assert.ok(afterEmpty.prettyJson.split("\n")[afterEmpty.highlightLine - 1].includes('"empty_object": {}'));
});

test("highlightLine is null when the pointer does not resolve", () => {
  const bad = ["/nope", "nope", "/anchor/~2", "/1", "/anchor/inscribe_action/authorization/01", "/anchor/inscribe_action/authorization/-", "/anchor/inscribe_action/authorization/2", "/anchor/tx_id/x", undefined, null, 5];
  for (const pointer of bad) {
    assert.equal(modelFor("anchor-receipt.fake.json", pointer, "verify").highlightLine, null, String(pointer));
  }
});

test("highlightLine is null when the pointed value sits inside a masked value", () => {
  const input = { fileName: "x.json", pointer: "/from/deep", doc: { from: { deep: "secret-value" } } };
  const model = buildDrawerModel(input, optionsFor("home"));
  assert.equal(model.highlightLine, null);
  assert.equal(model.prettyJson.includes("secret-value"), false);
});

test("pointer escapes ~1 and ~0 resolve", () => {
  const doc = { "a/b": { "m~n": 1 }, z: 2 };
  const model = buildDrawerModel({ fileName: "x.json", pointer: "/a~1b/m~0n", doc }, optionsFor("verify"));
  assert.ok(model.prettyJson.split("\n")[model.highlightLine - 1].includes('"m~n"'));
});

test("observedAt: observedAt first, then generated_at, else null (arrays too)", () => {
  assert.equal(modelFor("anchor-receipt.fake.json", "", "verify").observedAt, "2026-12-03T10:00:00Z");
  const onlyGenerated = buildDrawerModel({ fileName: "x.json", pointer: "", doc: { generated_at: "G" } }, optionsFor("verify"));
  assert.equal(onlyGenerated.observedAt, "G");
  assert.equal(modelFor("anchor-history.fake.json", "", "verify").observedAt, null);
  for (const doc of [{}, { observedAt: 5 }, { observedAt: "" }, null, "text", 7]) {
    assert.equal(buildDrawerModel({ fileName: "x.json", pointer: "", doc }, optionsFor("verify")).observedAt, null, JSON.stringify(doc));
  }
});

test("url comes from feedUrl(fileName); derived is passed through or null", () => {
  const derived = { inputs: ["endTime"], formula: "(endTime - now) / 86400" };
  const withDerived = modelFor("anchor-receipt.fake.json", "", "verify", derived);
  assert.equal(withDerived.url, "https://example.invalid/api/anchor-receipt.fake.json");
  assert.deepEqual(withDerived.derived, derived);
  assert.equal(modelFor("anchor-receipt.fake.json", "", "verify").derived, null);
});

test("prettyJson is 2-space indented JSON", () => {
  const model = buildDrawerModel({ fileName: "x.json", pointer: "", doc: { a: [1] } }, optionsFor("verify"));
  assert.equal(model.prettyJson, '{\n  "a": [\n    1\n  ]\n}');
});

// ---- list-masked-fields.mjs の決め方 ----

test("collectMaskedFieldNames: by name, by description, nested, and nothing else", () => {
  const schema = {
    properties: {
      signing_actor: { type: "string" },
      holder: { type: "string", description: "The signing account of the anchor." },
      note: { type: "string", description: "Mentions the anchor account only in passing." },
      byname: { type: "string" },
      tx_id: { type: "string" },
      anchor: { properties: { authorization: { items: { properties: { actor: {} } } } } },
    },
    $defs: { d: { properties: { to: {}, from: {} } } },
    allOf: [{ then: { properties: { account: {} } } }],
  };
  assert.deepEqual(collectMaskedFieldNames([schema]), ["account", "actor", "from", "holder", "signing_actor", "to"]);
  assert.deepEqual(collectMaskedFieldNames([{ properties: { tx_id: {} } }]), []);
});

test("collectMaskedFieldNames: output is sorted and has no duplicates across schemas", () => {
  const names = collectMaskedFieldNames([{ properties: { to: {}, actor: {} } }, { properties: { actor: {}, from: {} } }]);
  assert.deepEqual(names, ["actor", "from", "to"]);
});

test("collectMaskedFieldNames fails closed on a non-object schema", () => {
  assert.throws(() => collectMaskedFieldNames([null]), TypeError);
  assert.throws(() => collectMaskedFieldNames("x"), TypeError);
});
