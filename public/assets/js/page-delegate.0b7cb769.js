// 委任のページの入口。どの部品をどの要素に付けるかだけ（設計書 7.3）。取得と計算は部品の側。
import { detectLang, t } from "./i18n.f4e04123.js";
import { mountRewardCalculator } from "./reward-calculator-view.ad0603e4.js";
import { renderSourceValues } from "./source-drawer.08df1db8.js";

const CALC_SELECTOR = "[data-reward-calc]";
const MAIN_SELECTOR = "main";
const SOURCE_VALUE_SELECTOR = "button.source-value";
const DASH = "—";

// 数字が描けなかった時は、取れない印（「—」と data-source-missing）に倒す
function markValuesMissing(main) {
  for (const button of main.querySelectorAll(SOURCE_VALUE_SELECTOR)) {
    button.textContent = DASH;
    button.dataset.sourceMissing = "true";
  }
}

export async function mountDelegatePage(
  doc,
  { mountCalculator = mountRewardCalculator, renderValues = renderSourceValues } = {},
) {
  const lang = detectLang(doc);
  const calcRoot = doc.querySelector(CALC_SELECTOR);
  if (calcRoot) mountCalculator(calcRoot, { lang, t });
  const main = doc.querySelector(MAIN_SELECTOR);
  if (!main) return;
  try {
    await renderValues(main, lang);
  } catch {
    markValuesMissing(main);
  }
}

if (globalThis.document) mountDelegatePage(globalThis.document);
