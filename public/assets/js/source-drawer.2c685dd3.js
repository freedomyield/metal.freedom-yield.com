// 画面の数字（button.source-value）と、押すと右から開く出所の引き出し（View）。
// 取得は feed-client.js を通すだけ。伏せる判定・整形の JSON・行の位置は source-drawer-model.js の側。
// 外から来た文字列は textContent だけで置く（HTML の文字列は作らない）。

import { MASKED_FIELD_NAMES } from "./constants.eedc066d.js";
import { DERIVED_FORMULAS } from "./derived-values.37098a18.js";
import { fetchFeed, readPointer } from "./feed-client.1c8d719e.js";
import { FEED_URLS } from "./feed-urls.817e08a2.js";
import { formatAgo, formatDate, formatMetal, formatPercent } from "./format.4485b4bb.js";
import { detectLang, t } from "./i18n.4119de15.js";
import { buildDrawerModel } from "./source-drawer-model.ecb58e92.js";

const DASH = "—";
const SOURCE_VALUE_SELECTOR = "button.source-value[data-source-file][data-source-pointer]";
const ESCAPE_KEY = "Escape";
const TAB_KEY = "Tab";
const PERCENT_SIGN = "%";
const UNIT_CLASS = "source-value__unit";
const FOCUSABLE_SELECTOR = "button, a[href]";

const VALUE_FORMATTERS = Object.freeze({
  metal: formatMetal,
  percent: formatPercent,
  date: formatDate,
  ago: formatAgo,
  text: formatText,
});

// 1 つの document に引き出しは 1 つだけ（document → 閉じる関数）
const openCloseHandlers = new WeakMap();
// 数字の button に押す動きを 1 回だけ付けるための印
const boundButtons = new WeakSet();

function formatText(value) {
  return typeof value === "string" || typeof value === "number" ? String(value) : DASH;
}

export function formatSourceValue(value, format, lang) {
  if (typeof format !== "string" || !Object.hasOwn(VALUE_FORMATTERS, format)) {
    throw new Error(`unknown format: ${String(format)}`);
  }
  return VALUE_FORMATTERS[format](value, lang);
}

// 伏せる名は常に MASKED_FIELD_NAMES。伏せるかどうかの判定は model の側（page が "verify" の時だけ伏せない）
export function resolveMaskPolicy(pageSlug) {
  return { page: pageSlug, maskedNames: MASKED_FIELD_NAMES };
}

// ファイル名（validator.json）から feed の名（validator）を引く。引けなければ null
function findFeedName(fileName) {
  const found = Object.keys(FEED_URLS).find((name) => FEED_URLS[name].split("/").pop() === fileName);
  return found ?? null;
}

function feedUrlFor(fileName) {
  const name = findFeedName(fileName);
  return name === null ? fileName : FEED_URLS[name];
}

function markMissing(button) {
  button.textContent = DASH;
  button.dataset.sourceMissing = "true";
}

function paintValue(button, doc, lang) {
  const value = doc === undefined ? undefined : readPointer(doc, button.dataset.sourcePointer);
  const text = value === undefined || value === null ? DASH : formatSourceValue(value, button.dataset.format, lang);
  if (text === DASH) {
    markMissing(button);
    return;
  }
  paintText(button, text);
  delete button.dataset.sourceMissing;
}

// 率の「%」は別の span に入れる（数字と単位の大きさを CSS で分けられるように）。文字の並びは変えない
function paintText(button, text) {
  if (button.dataset.format !== "percent" || !text.endsWith(PERCENT_SIGN)) {
    button.textContent = text;
    return;
  }
  const unit = button.ownerDocument.createElement("span");
  unit.className = UNIT_CLASS;
  unit.textContent = PERCENT_SIGN;
  button.textContent = text.slice(0, -PERCENT_SIGN.length);
  button.append(unit);
}

async function loadFeedOrUndefined(feedName, fetchFeedImpl) {
  if (feedName === null) return undefined;
  try {
    return await fetchFeedImpl(feedName);
  } catch {
    return undefined;
  }
}

function bindOpenOnPress(button, options) {
  if (boundButtons.has(button)) return;
  boundButtons.add(button);
  button.addEventListener("click", () => {
    openSourceDrawer(button, options);
  });
}

// root の中の数字を、同じ組（data-source-file・data-source-pointer）から読んで描く
export async function renderSourceValues(root, lang, { fetchFeedImpl = fetchFeed, documentImpl = globalThis.document } = {}) {
  const buttons = [...root.querySelectorAll(SOURCE_VALUE_SELECTOR)];
  const feedNames = [...new Set(buttons.map((button) => findFeedName(button.dataset.sourceFile)))];
  const loaded = new Map(
    await Promise.all(feedNames.map(async (name) => [name, await loadFeedOrUndefined(name, fetchFeedImpl)])),
  );
  for (const button of buttons) {
    paintValue(button, loaded.get(findFeedName(button.dataset.sourceFile)), lang);
    bindOpenOnPress(button, { fetchFeedImpl, documentImpl });
  }
}

function makeElement(doc, tagName, className, text) {
  const element = doc.createElement(tagName);
  element.className = className;
  if (text !== undefined) element.textContent = text;
  return element;
}

function buildHeader(doc, lang, onClose) {
  const header = makeElement(doc, "div", "source-drawer__header");
  const title = makeElement(doc, "h2", "source-drawer__title", t("drawer.title", lang));
  const close = makeElement(doc, "button", "source-drawer__close", t("drawer.close", lang));
  close.setAttribute("type", "button");
  close.addEventListener("click", onClose);
  header.append(title, close);
  return { header, close };
}

function buildJsonBlock(doc, model) {
  const pre = makeElement(doc, "pre", "source-drawer__json");
  model.prettyJson.split("\n").forEach((lineText, index) => {
    const hit = model.highlightLine === index + 1;
    pre.append(makeElement(doc, "span", hit ? "source-drawer__line source-drawer__line--hit" : "source-drawer__line", lineText));
  });
  return pre;
}

function buildDerivedBlock(doc, lang, derivedName) {
  if (typeof derivedName !== "string" || !Object.hasOwn(DERIVED_FORMULAS, derivedName)) return null;
  const { inputs, formula } = DERIVED_FORMULAS[derivedName];
  const block = makeElement(doc, "div", "source-drawer__derived");
  const inputList = makeElement(doc, "ul", "source-drawer__inputs");
  inputs.forEach((pointer) => inputList.append(makeElement(doc, "li", "source-drawer__input", pointer)));
  block.append(
    makeElement(doc, "h3", "source-drawer__heading", t("drawer.inputs", lang)),
    inputList,
    makeElement(doc, "h3", "source-drawer__heading", t("drawer.formula", lang)),
    makeElement(doc, "code", "source-drawer__formula", formula),
  );
  return block;
}

function buildOpenLink(doc, lang, url) {
  const link = makeElement(doc, "a", "source-drawer__open", t("drawer.openFile", lang));
  link.setAttribute("href", url);
  return link;
}

function fillBody(body, doc, lang, trigger, model) {
  body.append(
    makeElement(doc, "p", "source-drawer__url", model.url),
    makeElement(doc, "p", "source-drawer__observed", `${t("drawer.observedAt", lang)}: ${model.observedAt ?? DASH}`),
    buildJsonBlock(doc, model),
  );
  const derivedBlock = buildDerivedBlock(doc, lang, trigger.dataset.derived);
  if (derivedBlock !== null) body.append(derivedBlock);
  body.append(buildOpenLink(doc, lang, model.url));
}

function fillFailure(body, doc, lang, url) {
  body.append(makeElement(doc, "p", "source-drawer__failed", t("drawer.fetchFailed", lang, { url })));
  body.append(buildOpenLink(doc, lang, url));
}

function makeModel(trigger, feedDoc, doc, lang) {
  const { sourceFile, sourcePointer, derived } = trigger.dataset;
  const derivedEntry = typeof derived === "string" && Object.hasOwn(DERIVED_FORMULAS, derived) ? DERIVED_FORMULAS[derived] : null;
  const policy = resolveMaskPolicy(doc.body.dataset.page);
  return buildDrawerModel(
    { fileName: sourceFile, pointer: sourcePointer, doc: feedDoc, derived: derivedEntry },
    { ...policy, maskedValue: t("drawer.maskedValue", lang), feedUrl: feedUrlFor },
  );
}

// 開いた引き出しを閉じ、焦点を trigger に戻す
function closeDrawer(doc, state) {
  if (state.closed) return;
  state.closed = true;
  doc.removeEventListener("keydown", state.onKeydown);
  state.aside.remove();
  openCloseHandlers.delete(doc);
  state.trigger.focus();
}

// 開いている間、Tab・Shift+Tab は引き出しの中の焦点を持てる要素だけで回す（aria-modal の約束）
function keepFocusInside(event, doc, aside) {
  const items = [...aside.querySelectorAll(FOCUSABLE_SELECTOR)];
  if (items.length === 0) {
    event.preventDefault();
    return;
  }
  const first = items[0];
  const last = items[items.length - 1];
  const active = doc.activeElement;
  if (event.shiftKey && (active === first || !items.includes(active))) {
    event.preventDefault();
    last.focus();
  } else if (!event.shiftKey && (active === last || !items.includes(active))) {
    event.preventDefault();
    first.focus();
  }
}

function mountDrawer(doc, lang, trigger) {
  const state = { closed: false, trigger, aside: makeElement(doc, "aside", "source-drawer") };
  const { header, close } = buildHeader(doc, lang, () => closeDrawer(doc, state));
  const body = makeElement(doc, "div", "source-drawer__body");
  state.aside.setAttribute("role", "dialog");
  state.aside.setAttribute("aria-modal", "true");
  state.aside.setAttribute("aria-label", t("drawer.title", lang));
  state.aside.append(header, body);
  state.onKeydown = (event) => {
    if (event.key === TAB_KEY) keepFocusInside(event, doc, state.aside);
    if (event.key !== ESCAPE_KEY) return;
    event.preventDefault();
    closeDrawer(doc, state);
  };
  doc.addEventListener("keydown", state.onKeydown);
  doc.body.append(state.aside);
  openCloseHandlers.set(doc, () => closeDrawer(doc, state));
  close.focus();
  return { state, body };
}

// 右から開く。取り直した JSON を整形して見せる。取れなかった時は URL だけ（古い値を新しく見せない）
export async function openSourceDrawer(trigger, { fetchFeedImpl = fetchFeed, documentImpl = globalThis.document } = {}) {
  const doc = documentImpl;
  openCloseHandlers.get(doc)?.();
  const lang = detectLang(doc);
  const { state, body } = mountDrawer(doc, lang, trigger);
  const feedName = findFeedName(trigger.dataset.sourceFile);
  const feedDoc = await loadFeedOrUndefined(feedName, fetchFeedImpl);
  if (state.closed) return;
  if (feedDoc === undefined) {
    fillFailure(body, doc, lang, feedUrlFor(trigger.dataset.sourceFile));
    return;
  }
  fillBody(body, doc, lang, trigger, makeModel(trigger, feedDoc, doc, lang));
}
