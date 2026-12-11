// 本文の中の数字を少し強く、単位を数字の 0.7 の大きさにする（2026-12-11 経営者「数字を際立たせるように」）。
// 見た目は base.css の .n-num・.n-unit（--weight-number・--unit-scale）。ここは「どこが数字と単位か」を決めて印を付けるだけ。
// 全てのページの main に効く。JS が後から書き込む値（委任の手数料の帯など）も MutationObserver で印を付ける。
// 触らない所: 見出し・code の類・<time>・入力の部品・svg・既に太い字（大きな数字の札など）・data-no-num の中。

// 単位の表（正本）。tight = 数字に続けて書く単位、spaced = 空白を挟んでもよい単位、prefix = 数字の前に付く単位
const UNITS = {
  prefix: ["$"],
  tight: ["%", "×", "ms", "h", "s", "d"],
  spaced: ["METAL", "XPR", "MTL", "vCPU", "bytes", "min", "years", "year", "months", "month", "weeks", "week", "days", "day", "hours", "hour", "minutes", "minute", "seconds", "second",
    "MiB", "GiB", "KiB", "MB", "GB", "KB", "日", "時間", "分", "秒", "件", "回", "人", "台", "年", "か月", "ヶ月", "円", "倍"],
};
// 単位の無い数字が名前の一部の時は触らない: 大文字を含む語の直後（FIPS 204・ISO 8601・OpenSSL 3.5・macOS 11・May 2026）、
// 名付けの語の直後（cycle 2・block 390918553・step 3）、§ の直後、(1) のような番号
const NAMING_WORDS = ["cycle", "cycles", "block", "step", "steps", "phase", "version", "lane", "tier", "level", "chapter", "section"];
const NAME_BEFORE = new RegExp(`(?:\\b[A-Za-z]*[A-Z][A-Za-z]*|\\b(?:${NAMING_WORDS.join("|")})|§)\\s?$`);
const SKIP_TAGS = new Set(["CODE", "PRE", "KBD", "SAMP", "SCRIPT", "STYLE", "SVG", "TIME", "H1", "H2", "H3", "H4", "H5", "H6",
  "TEXTAREA", "INPUT", "SELECT", "OPTION", "TITLE"]);
const NUMBER_CLASS = "n-num";
const UNIT_CLASS = "n-unit";
const REGULAR_WEIGHT_LIMIT = 500; // これ以上に太い字は、既に強調されているので触らない

const escapeForPattern = (text) => text.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
const alternation = (list) => [...list].sort((a, b) => b.length - a.length).map(escapeForPattern).join("|");
// 英字・数字・区切りに挟まれた数字（P2P・SEV-1・v1.14.2・2026-05-19・14:00・x402）は数字として扱わない
const NUMBER_RUN = new RegExp(
  `(?<![A-Za-z\\d.\\-_/:#§])(${alternation(UNITS.prefix)})?(\\d{1,3}(?:,\\d{3})+(?:\\.\\d+)?|\\d+(?:\\.\\d+)?)` +
  `(?:(${alternation(UNITS.tight)})|(\\s?)(${alternation(UNITS.spaced)}))?(?![A-Za-z\\d]|[-/:.,]\\d)`,
  "g",
);

// 名前の数字に続く列（steps 1–4 の 4・ML-DSA-44・65・87 の 65 と 87）も名前の一部
const NAME_LIST_JOINER = /^\s?[–\-・,、/]\s?$/;
const NAME_ENDING_IN_DIGITS = /[A-Za-z][\w-]*\d[・,、]\s?$/;

function isPartOfName(text, start, length, previousNameEnd) {
  const before = text.slice(0, start);
  if (NAME_BEFORE.test(before) || NAME_ENDING_IN_DIGITS.test(before)) return true;
  if (previousNameEnd >= 0 && NAME_LIST_JOINER.test(text.slice(previousNameEnd, start))) return true;
  return text[start - 1] === "(" && text[start + length] === ")";
}

// 文字列を、文字・数字・単位の切れに分ける（DOM を使わない。試験はここを照らす）
export function splitNumberRuns(text) {
  const parts = [];
  let last = 0;
  let previousNameEnd = -1;
  for (const match of text.matchAll(NUMBER_RUN)) {
    const [whole, prefix, digits, tight, gap, spaced] = match;
    if (!prefix && !tight && !spaced && isPartOfName(text, match.index, whole.length, previousNameEnd)) {
      previousNameEnd = match.index + whole.length;
      continue;
    }
    if (match.index > last) parts.push({ kind: "text", value: text.slice(last, match.index) });
    parts.push({ kind: "number", prefix: prefix ?? "", digits, gap: gap ?? "", unit: tight ?? spaced ?? "" });
    last = match.index + whole.length;
  }
  if (last < text.length) parts.push({ kind: "text", value: text.slice(last) });
  return parts;
}

function buildNumberNode(doc, part) {
  const number = doc.createElement("span");
  number.className = NUMBER_CLASS;
  if (part.prefix) number.append(buildUnitNode(doc, part.prefix));
  number.append(part.digits + part.gap);
  if (part.unit) number.append(buildUnitNode(doc, part.unit));
  return number;
}

function buildUnitNode(doc, unitText) {
  const unit = doc.createElement("span");
  unit.className = UNIT_CLASS;
  unit.textContent = unitText;
  return unit;
}

function isSkipped(element, view) {
  for (let node = element; node && node.tagName !== "MAIN"; node = node.parentElement) {
    if (SKIP_TAGS.has(node.tagName.toUpperCase()) || node.classList.contains(NUMBER_CLASS) || node.hasAttribute("data-no-num")) return true;
  }
  return Number.parseInt(view.getComputedStyle(element).fontWeight, 10) >= REGULAR_WEIGHT_LIMIT;
}

function markTextNode(textNode, doc, view) {
  const parent = textNode.parentElement;
  if (!parent || isSkipped(parent, view)) return;
  const parts = splitNumberRuns(textNode.nodeValue);
  if (!parts.some((part) => part.kind === "number")) return;
  const fragment = doc.createDocumentFragment();
  for (const part of parts) fragment.append(part.kind === "text" ? part.value : buildNumberNode(doc, part));
  textNode.replaceWith(fragment);
}

function markNumbersIn(root, doc, view) {
  if (root.nodeType === 3) { markTextNode(root, doc, view); return; }
  const walker = doc.createTreeWalker(root, 4 /* NodeFilter.SHOW_TEXT */);
  const textNodes = [];
  for (let node = walker.nextNode(); node; node = walker.nextNode()) if (/\d/.test(node.nodeValue)) textNodes.push(node);
  for (const textNode of textNodes) markTextNode(textNode, doc, view);
}

export function startNumberMarks(doc = document, view = window) {
  const main = doc.querySelector("main");
  if (!main) return;
  markNumbersIn(main, doc, view);
  const observer = new view.MutationObserver((records) => {
    observer.disconnect();
    for (const record of records) {
      if (record.type === "characterData") markNumbersIn(record.target, doc, view);
      for (const added of record.addedNodes) if (added.nodeType === 1 || added.nodeType === 3) markNumbersIn(added, doc, view);
    }
    observer.observe(main, { childList: true, characterData: true, subtree: true });
  });
  observer.observe(main, { childList: true, characterData: true, subtree: true });
}

if (typeof document !== "undefined") startNumberMarks();
