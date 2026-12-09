// 最初の画面の数字を、スロットのように回して止める（Controller）。
// 数字の 1 文字ごとに 0〜9 の帯を作り、帯を CSS のアニメーションで上へ送って、その文字で止める。
// 帯の止まる行は --slot-stop、回り始めの順は --slot-order（element.style.setProperty だけ。CSP）。
// CSS は止まった位置を素の形にしているので、アニメーションが動かなくても正しい数字が見える（安全な側）。
// 全ての帯が止まったら、元の文字（1 つの文字の並び）に戻す。動きを減らす設定では何もしない。

import { REDUCED_MOTION_QUERY, SLOT_SPIN_ROUNDS } from "./constants.41dd2d5e.js";

export const SLOT_TARGET_SELECTOR = ".home-figure__value";
const DIGIT_PATTERN = /^[0-9]$/;
const DIGITS_PER_ROUND = 10;
const TEXT_NODE = 3;
const ROLLING_CLASS = "is-rolling";
const SETTLED_CLASS = "is-settled";

// 帯の行（0〜9 を rounds 回、続けて 0〜digit）と、止まる行の番号
export function slotRows(digit, rounds = SLOT_SPIN_ROUNDS) {
  const rows = [];
  for (let round = 0; round < rounds; round += 1) {
    for (let value = 0; value < DIGITS_PER_ROUND; value += 1) rows.push(String(value));
  }
  for (let value = 0; value <= digit; value += 1) rows.push(String(value));
  return { rows, stopIndex: rows.length - 1 };
}

function makeSpan(doc, className, text) {
  const span = doc.createElement("span");
  span.className = className;
  if (text !== undefined) span.textContent = text;
  return span;
}

function buildDigit(doc, character, order) {
  const { rows, stopIndex } = slotRows(Number(character));
  const digit = makeSpan(doc, "slot__digit");
  const strip = makeSpan(doc, "slot__strip", rows.join("\n"));
  strip.style.setProperty("--slot-stop", String(stopIndex));
  strip.style.setProperty("--slot-order", String(order));
  digit.append(makeSpan(doc, "slot__sizer", character), strip);
  return digit;
}

function buildReel(doc, text) {
  const reel = makeSpan(doc, "slot");
  reel.setAttribute("aria-hidden", "true");
  let order = 0;
  for (const character of text) {
    if (DIGIT_PATTERN.test(character)) reel.append(buildDigit(doc, character, order++));
    else reel.append(makeSpan(doc, "slot__mark", character));
  }
  return { reel, digitCount: order };
}

export function startSlot(root, { win = globalThis } = {}) {
  if (typeof win.matchMedia !== "function" || win.matchMedia(REDUCED_MOTION_QUERY).matches) return;
  const button = root?.querySelector(SLOT_TARGET_SELECTOR);
  const textNode = button?.firstChild;
  if (!textNode || textNode.nodeType !== TEXT_NODE || !/[0-9]/.test(textNode.data)) return;
  const text = textNode.data;
  const doc = button.ownerDocument;
  const label = makeSpan(doc, "slot__label", text);
  const { reel, digitCount } = buildReel(doc, text);
  let settledCount = 0;
  reel.addEventListener("animationend", () => {
    settledCount += 1;
    if (settledCount < digitCount) return;
    button.replaceChild(doc.createTextNode(text), label);
    reel.remove();
    button.classList.remove(ROLLING_CLASS);
    button.classList.add(SETTLED_CLASS);
  });
  button.classList.add(ROLLING_CLASS);
  button.replaceChild(label, textNode);
  label.after(reel);
}
