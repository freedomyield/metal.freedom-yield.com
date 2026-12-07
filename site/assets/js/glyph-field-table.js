// 記録の帯の「表で見る」（表示の部品。取得はしない）。帯と同じ中身を、色の見えない人・印刷する人のために表で出す。
// 設計書 6.5（表で見る）・6.9（スマホは 30 日に縮め、表で全部へ）。model は record-strip-model.js の buildStripModel の値。
import { DAY_STATES } from "./record-strip-model.js";

const DAY_STATE_KEYS = Object.freeze({
  [DAY_STATES.GOOD]: "strip.day.good",
  [DAY_STATES.SERIOUS]: "strip.day.serious",
  [DAY_STATES.NODATA]: "strip.day.nodata",
  [DAY_STATES.UNKNOWN]: "strip.day.unknown",
});
const COLUMN_KEYS = Object.freeze(["strip.table.date", "strip.table.state", "strip.table.peers", "strip.table.height"]);

const isFiniteNumber = (value) => typeof value === "number" && Number.isFinite(value);

// 状態の語は表に在る 4 つだけ。それ以外・欠けは「未確認」（安全な側）。
function pickStateKey(state) {
  return Object.hasOwn(DAY_STATE_KEYS, state) ? DAY_STATE_KEYS[state] : DAY_STATE_KEYS[DAY_STATES.UNKNOWN];
}

function makeCell(document, tagName, text, scope) {
  const cell = document.createElement(tagName);
  if (scope) cell.setAttribute("scope", scope);
  cell.textContent = text;
  return cell;
}

function makeHeadRow(document, t, lang) {
  const row = document.createElement("tr");
  for (const key of COLUMN_KEYS) row.append(makeCell(document, "th", t(key, lang), "col"));
  const head = document.createElement("thead");
  head.append(row);
  return head;
}

// 値が無い（null・数でない）時は作り話で埋めず「記録なし」。
function makeDayRow(document, t, lang, day) {
  const noRecord = t("strip.table.noRecord", lang);
  const row = document.createElement("tr");
  row.append(
    makeCell(document, "th", typeof day.dateUtc === "string" ? day.dateUtc : noRecord, "row"),
    makeCell(document, "td", t(pickStateKey(day.state), lang)),
    makeCell(document, "td", isFiniteNumber(day.peerCount) ? String(day.peerCount) : noRecord),
    makeCell(document, "td", Number.isInteger(day.pChainHeight) ? String(day.pChainHeight) : noRecord),
  );
  return row;
}

// 日は新しい順に全て出す（model の days は古い順）。描き直しでは中身を入れ替える。
export function renderGlyphFieldTable(root, model, { lang, t, document }) {
  const days = Array.isArray(model?.days) ? model.days.filter((day) => day !== null && typeof day === "object") : [];
  const caption = document.createElement("caption");
  caption.textContent = t("strip.table.caption", lang);
  const body = document.createElement("tbody");
  for (const day of [...days].reverse()) body.append(makeDayRow(document, t, lang, day));
  const table = document.createElement("table");
  table.className = "glyph-field-table";
  table.append(caption, makeHeadRow(document, t, lang), body);
  root.replaceChildren(table);
}
