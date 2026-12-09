// 出所の引き出しの描く部品（source-drawer.js）の試験。偽の document と偽の fetch だけを使う
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  formatSourceValue,
  resolveMaskPolicy,
  renderSourceValues,
  openSourceDrawer,
} from "../../site/assets/js/source-drawer.js";
import { MASKED_FIELD_NAMES } from "../../site/assets/js/constants.js";
import { FEED_URLS } from "../../site/assets/js/feed-urls.js";
import { t } from "../../site/assets/js/i18n.js";

const FIXTURE_DIR = new URL("./fixtures/source-drawer/", import.meta.url);
const SOURCE_FILE = new URL("../../site/assets/js/source-drawer.js", import.meta.url);
const FAKE_VALUES = ["fakeacct1234", "fakecontract", "fakesender12", "fakerecipient", "fakeco-signer"];
const FEED_FILE = "validator.json";
const ESCAPE_EVENT = { key: "Escape", preventDefault() {} };
const HIT_CLASS = "source-drawer__line--hit";

const readFixture = (name) => JSON.parse(readFileSync(new URL(name, FIXTURE_DIR), "utf8"));

// ---- 偽の DOM（この試験が使う分だけ）----
class FakeText {
  constructor(text) { this.textContent = String(text); }
}

class FakeElement {
  constructor(tagName, ownerDocument) {
    this.tagName = tagName.toUpperCase();
    this.ownerDocument = ownerDocument;
    this.children = [];
    this.parent = null;
    this.attributes = new Map();
    this.dataset = {};
    this.listeners = {};
    this.classes = new Set();
    this.classList = { add: (...names) => names.forEach((n) => this.classes.add(n)) };
  }
  get className() { return [...this.classes].join(" "); }
  set className(value) { this.classes = new Set(String(value).split(/\s+/).filter(Boolean)); }
  get textContent() { return this.children.map((child) => child.textContent).join(""); }
  set textContent(value) { this.children = [new FakeText(value)]; }
  append(...nodes) {
    for (const node of nodes) {
      const child = typeof node === "string" ? new FakeText(node) : node;
      if (child instanceof FakeElement) child.parent = this;
      this.children.push(child);
    }
  }
  appendChild(node) { this.append(node); return node; }
  remove() {
    if (this.parent) this.parent.children = this.parent.children.filter((child) => child !== this);
    this.parent = null;
  }
  setAttribute(name, value) { this.attributes.set(name, String(value)); }
  getAttribute(name) { return this.attributes.has(name) ? this.attributes.get(name) : null; }
  addEventListener(type, handler) { (this.listeners[type] ??= []).push(handler); }
  removeEventListener(type, handler) {
    this.listeners[type] = (this.listeners[type] ?? []).filter((h) => h !== handler);
  }
  dispatch(type, event = {}) { for (const handler of [...(this.listeners[type] ?? [])]) handler(event); }
  click() { this.dispatch("click", { preventDefault() {} }); }
  focus() { this.ownerDocument.activeElement = this; }
  walk() { return this.children.flatMap((child) => (child instanceof FakeElement ? [child, ...child.walk()] : [])); }
  findAll(className) { return this.walk().filter((el) => el.classes.has(className)); }
  querySelectorAll(selector) {
    if (selector === "button, a[href]") {
      return this.walk().filter((el) => el.tagName === "BUTTON" || (el.tagName === "A" && el.getAttribute("href") !== null));
    }
    assert.ok(selector.includes("source-value"), `unexpected selector ${selector}`);
    return this.walk().filter((el) => el.tagName === "BUTTON" && el.classes.has("source-value")
      && el.dataset.sourceFile !== undefined && el.dataset.sourcePointer !== undefined);
  }
}

class FakeDocument {
  constructor(page) {
    this.listeners = {};
    this.activeElement = null;
    this.documentElement = { lang: "en" };
    this.body = new FakeElement("body", this);
    if (page !== undefined) this.body.dataset.page = page;
  }
  createElement(tagName) { return new FakeElement(tagName, this); }
  addEventListener(type, handler) { (this.listeners[type] ??= []).push(handler); }
  removeEventListener(type, handler) {
    this.listeners[type] = (this.listeners[type] ?? []).filter((h) => h !== handler);
  }
  dispatch(type, event) { for (const handler of [...(this.listeners[type] ?? [])]) handler(event); }
  get drawers() { return this.body.findAll("source-drawer"); }
}

function makeTrigger(doc, dataset) {
  const trigger = doc.createElement("button");
  trigger.classList.add("source-value");
  Object.assign(trigger.dataset, { sourceFile: FEED_FILE, sourcePointer: "/signing_actor", format: "text" }, dataset);
  doc.body.append(trigger);
  return trigger;
}

const fetchReturning = (fixtureName) => async () => readFixture(fixtureName);
const fetchFailing = async () => { throw new Error("offline"); };

async function openFor(page, { fetchFeedImpl = fetchReturning("anchor-receipt.fake.json"), dataset } = {}) {
  const doc = new FakeDocument(page);
  const trigger = makeTrigger(doc, dataset);
  await openSourceDrawer(trigger, { fetchFeedImpl, documentImpl: doc });
  return { doc, trigger, drawer: doc.drawers[0] };
}

// ---- formatSourceValue ----
test("formatSourceValue: the five formats and the dash for unusable values", () => {
  assert.equal(formatSourceValue(33835, "metal", "en"), "33,835 METAL");
  assert.equal(formatSourceValue(97.5, "percent", "en"), "97.50%");
  assert.equal(formatSourceValue("2026-12-07T04:00:21Z", "date", "en"), "2026-12-07");
  assert.equal(formatSourceValue(125, "ago", "en"), "2 min ago");
  assert.equal(formatSourceValue("abc", "text", "en"), "abc");
  assert.equal(formatSourceValue(7, "text", "ja"), "7");
  assert.equal(formatSourceValue(undefined, "text", "en"), "—");
  assert.equal(formatSourceValue({ a: 1 }, "text", "en"), "—");
  assert.equal(formatSourceValue("x", "metal", "en"), "—");
});

test("formatSourceValue: an unknown format throws (including names on the prototype)", () => {
  assert.throws(() => formatSourceValue(1, "bogus", "en"));
  assert.throws(() => formatSourceValue(1, "constructor", "en"));
  assert.throws(() => formatSourceValue(1, undefined, "en"));
});

// ---- resolveMaskPolicy ----
test("resolveMaskPolicy: maskedNames is always MASKED_FIELD_NAMES, whatever the page", () => {
  for (const page of ["home", "verify", undefined, "", null, "VERIFY", 7]) {
    const policy = resolveMaskPolicy(page);
    assert.equal(policy.page, page);
    assert.deepEqual(policy.maskedNames, MASKED_FIELD_NAMES);
  }
});

// ---- (G) 伏せる ----
test("(G) masked pages show none of the fake account names; verify shows them all", async () => {
  for (const page of ["home", "journal", undefined]) {
    const { drawer } = await openFor(page);
    for (const value of FAKE_VALUES) assert.equal(drawer.textContent.includes(value), false, `${page}: ${value}`);
    assert.ok(drawer.textContent.includes(t("drawer.maskedValue", "en")), `${page}: masked word present`);
  }
  const { drawer } = await openFor("verify");
  for (const value of FAKE_VALUES) assert.ok(drawer.textContent.includes(value), `verify: ${value}`);
});

test("(G) the anchor-history fixture is masked the same way", async () => {
  const fetchFeedImpl = fetchReturning("anchor-history.fake.json");
  const { drawer } = await openFor("home", { fetchFeedImpl, dataset: { sourcePointer: "" } });
  for (const value of FAKE_VALUES) assert.equal(drawer.textContent.includes(value), false, value);
});

// ---- 引き出しの中身 ----
test("drawer: dialog attributes, url, observedAt, open link and the hit line", async () => {
  const { drawer, doc } = await openFor("verify");
  assert.equal(drawer.tagName, "ASIDE");
  assert.equal(drawer.getAttribute("role"), "dialog");
  assert.equal(drawer.getAttribute("aria-modal"), "true");
  assert.ok(drawer.textContent.includes(FEED_URLS.validator));
  assert.ok(drawer.textContent.includes("2026-12-03T10:00:00Z"));
  const link = drawer.walk().find((el) => el.tagName === "A");
  assert.equal(link.getAttribute("href"), FEED_URLS.validator);
  assert.equal(link.textContent, t("drawer.openFile", "en"));
  const hits = drawer.findAll(HIT_CLASS);
  assert.equal(hits.length, 1);
  assert.ok(hits[0].textContent.includes("signing_actor"));
  assert.equal(doc.drawers.length, 1);
});

test("drawer: a pointer that points nowhere highlights nothing", async () => {
  const { drawer } = await openFor("verify", { dataset: { sourcePointer: "/nope" } });
  assert.equal(drawer.findAll(HIT_CLASS).length, 0);
});

test("drawer: a derived value shows its fields and formula", async () => {
  const { drawer } = await openFor("verify", { dataset: { derived: "daysLeft" } });
  assert.ok(drawer.textContent.includes("floor((endTime - now) / 86400)"));
  assert.ok(drawer.textContent.includes("/endTime"));
  assert.ok(drawer.textContent.includes(t("drawer.formula", "en")));
  const plain = await openFor("verify");
  assert.equal(plain.drawer.textContent.includes(t("drawer.formula", "en")), false);
  const unknown = await openFor("verify", { dataset: { derived: "bogus" } });
  assert.equal(unknown.drawer.textContent.includes(t("drawer.formula", "en")), false);
});

test("drawer: a failed fetch shows the message with the url only, no json", async () => {
  const { drawer } = await openFor("verify", { fetchFeedImpl: fetchFailing });
  assert.ok(drawer.textContent.includes(t("drawer.fetchFailed", "en", { url: FEED_URLS.validator })));
  assert.equal(drawer.findAll("source-drawer__json").length, 0);
  assert.equal(drawer.findAll(HIT_CLASS).length, 0);
});

test("drawer: opening again keeps exactly one drawer", async () => {
  const { doc, trigger } = await openFor("verify");
  await openSourceDrawer(trigger, { fetchFeedImpl: fetchReturning("anchor-receipt.fake.json"), documentImpl: doc });
  assert.equal(doc.drawers.length, 1);
});

// ---- (H) 閉じる・焦点 ----
test("(H) Esc closes the drawer and focus returns to the trigger", async () => {
  const { doc, trigger, drawer } = await openFor("home");
  assert.equal(doc.activeElement === trigger, false);
  doc.dispatch("keydown", ESCAPE_EVENT);
  assert.equal(doc.drawers.length, 0);
  assert.equal(drawer.parent, null);
  assert.equal(doc.activeElement, trigger);
  assert.equal((doc.listeners.keydown ?? []).length, 0);
});

test("(H) the close button closes the drawer and focus returns to the trigger", async () => {
  const { doc, trigger, drawer } = await openFor("home");
  drawer.findAll("source-drawer__close")[0].click();
  assert.equal(doc.drawers.length, 0);
  assert.equal(doc.activeElement, trigger);
});

test("other keys do not close the drawer", async () => {
  const { doc } = await openFor("home");
  doc.dispatch("keydown", { key: "Enter", preventDefault() {} });
  assert.equal(doc.drawers.length, 1);
});

// ---- (J) Tab の回し ----
const tabEvent = (shiftKey) => ({ key: "Tab", shiftKey, defaultPrevented: false, preventDefault() { this.defaultPrevented = true; } });

test("(J) Tab from the last element goes to the first; Shift+Tab from the first goes to the last", async () => {
  const { doc, drawer } = await openFor("verify");
  const first = drawer.findAll("source-drawer__close")[0];
  const last = drawer.findAll("source-drawer__open")[0];
  assert.equal(doc.activeElement, first);
  last.focus();
  const forward = tabEvent(false);
  doc.dispatch("keydown", forward);
  assert.equal(doc.activeElement, first);
  assert.equal(forward.defaultPrevented, true);
  const backward = tabEvent(true);
  doc.dispatch("keydown", backward);
  assert.equal(doc.activeElement, last);
  assert.equal(backward.defaultPrevented, true);
});

test("(J) Tab in the middle is left to the browser; focus outside the drawer is pulled back in", async () => {
  const { doc, drawer, trigger } = await openFor("verify");
  const first = drawer.findAll("source-drawer__close")[0];
  const middle = tabEvent(false);
  doc.dispatch("keydown", middle);
  assert.equal(middle.defaultPrevented, false);
  assert.equal(doc.activeElement, first);
  trigger.focus();
  doc.dispatch("keydown", tabEvent(false));
  assert.equal(doc.activeElement, first);
});

test("(J) while the fetch fails the loop still holds (close button and file link)", async () => {
  const { doc, drawer } = await openFor("verify", { fetchFeedImpl: fetchFailing });
  const last = drawer.findAll("source-drawer__open")[0];
  last.focus();
  doc.dispatch("keydown", tabEvent(false));
  assert.equal(doc.activeElement, drawer.findAll("source-drawer__close")[0]);
});

// ---- (I) innerHTML・fetch ----
test("(I) source-drawer.js has no innerHTML and does not call fetch itself", () => {
  const source = readFileSync(SOURCE_FILE, "utf8");
  assert.equal((source.match(/innerHTML|outerHTML|insertAdjacentHTML/g) ?? []).length, 0);
  assert.equal((source.match(/(^|[^A-Za-z])fetch\(/g) ?? []).length, 0);
});

// ---- renderSourceValues ----
function makeValueRoot(doc, specs) {
  const root = doc.createElement("div");
  const buttons = specs.map((dataset) => {
    const button = doc.createElement("button");
    button.classList.add("source-value");
    Object.assign(button.dataset, dataset);
    root.append(button);
    return button;
  });
  return { root, buttons };
}

test("renderSourceValues: draws formatted values; missing ones get a dash and a flag", async () => {
  const doc = new FakeDocument("home");
  const { root, buttons } = makeValueRoot(doc, [
    { sourceFile: FEED_FILE, sourcePointer: "/stake/self", format: "metal" },
    { sourceFile: FEED_FILE, sourcePointer: "/nope", format: "metal" },
    { sourceFile: "unknown.json", sourcePointer: "/a", format: "text" },
  ]);
  const fetchFeedImpl = async (name) => {
    assert.equal(name, "validator");
    return { stake: { self: 33835 } };
  };
  await renderSourceValues(root, "en", { fetchFeedImpl, documentImpl: doc });
  assert.equal(buttons[0].textContent, "33,835 METAL");
  assert.equal(buttons[0].dataset.sourceMissing, undefined);
  assert.equal(buttons[1].textContent, "—");
  assert.equal(buttons[1].dataset.sourceMissing, "true");
  assert.equal(buttons[2].textContent, "—");
  assert.equal(buttons[2].dataset.sourceMissing, "true");
});

test("renderSourceValues: a failed fetch marks every value of that feed as missing", async () => {
  const doc = new FakeDocument("home");
  const { root, buttons } = makeValueRoot(doc, [{ sourceFile: FEED_FILE, sourcePointer: "/stake/self", format: "metal" }]);
  await renderSourceValues(root, "en", { fetchFeedImpl: fetchFailing, documentImpl: doc });
  assert.equal(buttons[0].textContent, "—");
  assert.equal(buttons[0].dataset.sourceMissing, "true");
});

test("renderSourceValues: pressing a value opens the drawer (once per button, even after a redraw)", async () => {
  const doc = new FakeDocument("home");
  doc.body.dataset.page = "home";
  const { root, buttons } = makeValueRoot(doc, [{ sourceFile: FEED_FILE, sourcePointer: "/signing_actor", format: "text" }]);
  doc.body.append(root);
  const fetchFeedImpl = fetchReturning("anchor-receipt.fake.json");
  await renderSourceValues(root, "en", { fetchFeedImpl, documentImpl: doc });
  await renderSourceValues(root, "en", { fetchFeedImpl, documentImpl: doc });
  assert.equal((buttons[0].listeners.click ?? []).length, 1);
  buttons[0].click();
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(doc.drawers.length, 1);
  for (const value of FAKE_VALUES) assert.equal(doc.drawers[0].textContent.includes(value), false);
});

test("renderSourceValues: a percent value keeps its text and puts the % in its own span", async () => {
  const doc = new FakeDocument("home");
  const { root, buttons } = makeValueRoot(doc, [
    { sourceFile: FEED_FILE, sourcePointer: "/uptime/network", format: "percent" },
    { sourceFile: FEED_FILE, sourcePointer: "/stake/self", format: "metal" },
  ]);
  const fetchFeedImpl = async () => ({ uptime: { network: 100 }, stake: { self: 33835 } });
  await renderSourceValues(root, "en", { fetchFeedImpl, documentImpl: doc });
  assert.equal(buttons[0].textContent, "100.00%");
  const units = buttons[0].findAll("source-value__unit");
  assert.equal(units.length, 1);
  assert.equal(units[0].textContent, "%");
  assert.equal(buttons[1].findAll("source-value__unit").length, 0);
});
