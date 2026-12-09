// 委任の報酬の計算機の画面。View: root の中の入力を読み、結果の欄に描く。式は reward-calculator.js だけ。
import { calculateReward } from "./reward-calculator.be19b2c5.js";
import { AMOUNT_MIN_METAL, AMOUNT_MAX_METAL } from "./constants.e1514f08.js";

const EMPTY_MARK = "—";
const OUT_NAMES = ["expected", "lowEnd", "highEnd", "apy", "period"];
const SELECTOR_AMOUNT = 'input[data-calc="amount"]';
const SELECTOR_PERIOD = 'select[data-calc="period"]';
const SELECTOR_RESULTS = "[data-calc-results]";
const SELECTOR_HINT = "[data-calc-hint]";

function outElement(root, name) {
  return root.querySelector(`[data-calc-out="${name}"]`);
}

function setOut(root, name, text) {
  const el = outElement(root, name);
  if (el) el.textContent = text;
}

function parseAmountMetal(rawValue) {
  const amountMetal = Number(rawValue);
  if (String(rawValue).trim() === "" || !Number.isFinite(amountMetal)) return null;
  if (amountMetal < AMOUNT_MIN_METAL || amountMetal > AMOUNT_MAX_METAL) return null;
  return amountMetal;
}

function showInvalid(root, amountInput, { lang, t }) {
  for (const name of OUT_NAMES) setOut(root, name, EMPTY_MARK);
  amountInput.setAttribute("aria-invalid", "true");
  const hint = root.querySelector(SELECTOR_HINT);
  if (hint) hint.textContent = t("calc.rangeHint", lang, { min: AMOUNT_MIN_METAL, max: AMOUNT_MAX_METAL });
}

function showResult(root, amountInput, amountMetal, periodInput, { lang, t }) {
  const result = calculateReward({ amountMetal, periodDays: periodInput.value });
  const { expected, lowEnd, highEnd } = result.netMetalByScenario;
  setOut(root, "expected", expected.toFixed(2));
  setOut(root, "lowEnd", lowEnd.toFixed(2));
  setOut(root, "highEnd", highEnd.toFixed(2));
  setOut(root, "apy", `${result.apyPct.toFixed(1)}%`);
  setOut(root, "period", t("calc.periodDays", lang, { days: result.periodDays }));
  amountInput.removeAttribute("aria-invalid");
  const hint = root.querySelector(SELECTOR_HINT);
  if (hint) hint.textContent = "";
}

export function mountRewardCalculator(root, { lang, t }) {
  const amountInput = root.querySelector(SELECTOR_AMOUNT);
  const periodInput = root.querySelector(SELECTOR_PERIOD);
  if (!amountInput || !periodInput) return;
  root.querySelector(SELECTOR_RESULTS)?.setAttribute("aria-live", "polite");

  function render() {
    const amountMetal = parseAmountMetal(amountInput.value);
    if (amountMetal === null) showInvalid(root, amountInput, { lang, t });
    else showResult(root, amountInput, amountMetal, periodInput, { lang, t });
  }

  amountInput.addEventListener("input", render);
  periodInput.addEventListener("change", render);
  render();
}
