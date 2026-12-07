// 出所の引き出しのデータの形（純関数。DOM・fetch に触らない）。
// 伏せる名の一覧・伏せた値の言葉・URL の作り方は呼ぶ側（描く部品）が引数で渡す。

const UNMASKED_PAGE = "verify";
const OBSERVED_AT_KEYS = ["observedAt", "generated_at"];
const PRETTY_INDENT = 2;
const ARRAY_INDEX = /^(0|[1-9][0-9]*)$/;

function isPlainObject(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function assertMaskArguments(maskedNames, maskedValue) {
  if (!Array.isArray(maskedNames)) throw new TypeError("maskedNames must be an array");
  if (typeof maskedValue !== "string") throw new TypeError("maskedValue must be a string");
}

function copyMasked(node, nameSet, maskedValue) {
  if (Array.isArray(node)) return node.map((item) => copyMasked(item, nameSet, maskedValue));
  if (!isPlainObject(node)) return node;
  const entries = Object.entries(node).map(([key, value]) => [
    key,
    nameSet.has(key) ? maskedValue : copyMasked(value, nameSet, maskedValue),
  ]);
  return Object.fromEntries(entries);
}

// 深く写し、名が一覧にある項目の値を maskedValue に替える（入力は変えない）
export function maskFields(doc, maskedNames, maskedValue) {
  assertMaskArguments(maskedNames, maskedValue);
  return copyMasked(doc, new Set(maskedNames), maskedValue);
}

// RFC 6901。解けない形は null（呼ぶ側は「行なし」として扱う）
function parsePointer(pointer) {
  if (typeof pointer !== "string") return null;
  if (pointer === "") return [];
  if (!pointer.startsWith("/")) return null;
  const tokens = pointer.slice(1).split("/");
  if (tokens.some((token) => /~(?![01])/.test(token))) return null;
  return tokens.map((token) => token.replace(/~1/g, "/").replace(/~0/g, "~"));
}

function childKey(container, token) {
  if (Array.isArray(container)) {
    return ARRAY_INDEX.test(token) && Number(token) < container.length ? Number(token) : null;
  }
  if (isPlainObject(container)) return Object.hasOwn(container, token) ? token : null;
  return null;
}

function countLines(value) {
  return JSON.stringify(value, null, PRETTY_INDENT).split("\n").length;
}

// value を整形した時の、tokens の指す値の最初の行が、value の最初の行から何行下か（解けなければ null）
function lineOffset(value, tokens) {
  if (tokens.length === 0) return 0;
  const key = childKey(value, tokens[0]);
  if (key === null) return null;
  const keys = Array.isArray(value) ? value.map((_, index) => index) : Object.keys(value);
  const before = keys.slice(0, keys.indexOf(key)).reduce((sum, k) => sum + countLines(value[k]), 0);
  const inner = lineOffset(value[key], tokens.slice(1));
  return inner === null ? null : 1 + before + inner;
}

function findHighlightLine(doc, pointer) {
  const tokens = parsePointer(pointer);
  if (tokens === null) return null;
  const offset = lineOffset(doc, tokens);
  return offset === null ? null : offset + 1;
}

function readObservedAt(doc) {
  if (!isPlainObject(doc)) return null;
  const key = OBSERVED_AT_KEYS.find((name) => typeof doc[name] === "string" && doc[name] !== "");
  return key === undefined ? null : doc[key];
}

// page が "verify" の時だけ伏せない。page が無い・他の値は全て伏せる（安全な側）。lang は呼ぶ側が maskedValue の言葉を選ぶのに使う（ここでは使わない）
export function buildDrawerModel({ fileName, pointer, doc, derived }, { page, maskedNames, maskedValue, feedUrl }) {
  if (typeof feedUrl !== "function") throw new TypeError("feedUrl must be a function");
  const shown = page === UNMASKED_PAGE ? doc : maskFields(doc, maskedNames, maskedValue);
  return {
    url: feedUrl(fileName),
    observedAt: readObservedAt(doc),
    prettyJson: JSON.stringify(shown, null, PRETTY_INDENT),
    highlightLine: findHighlightLine(shown, pointer),
    derived: derived ?? null,
  };
}
