// Cycle tabs (1..N buttons) and the card body for the crystal. DOM API only; no fetching.
import { t } from "./i18n.js";
import { formatPercent, formatDate } from "./format.js";

const DASH = "—";
const MS_PER_SECOND = 1000;
const CYCLES_FILE = "uptime-cycles.json";
const CURRENT_FILE = "validator.json";
const CURRENT_POINTER = "/uptime/network";
const ROVING_KEYS = ["ArrowLeft", "ArrowRight", "Home", "End"];

function formatUnixDate(unix, lang) {
  if (typeof unix !== "number" || !Number.isFinite(unix)) return DASH;
  return formatDate(new Date(unix * MS_PER_SECOND).toISOString(), lang);
}

function buildAnchorText(facet, lang) {
  if (!facet.isAnchored) return t("prism.card.beforeAnchoring", lang);
  return typeof facet.txHead === "string" && facet.txHead !== "" ? facet.txHead : DASH;
}

export function buildCardText(facet, lang) {
  const title = t("prism.card.title", lang, { n: facet.cycleNumber });
  return {
    title: facet.isCurrent ? `${title} (${t("prism.card.inProgress", lang)})` : title,
    uptimeLabel: t(facet.isCurrent ? "prism.card.currentUptime" : "prism.card.finalUptime", lang),
    uptimeText: formatPercent(facet.uptimePct, lang),
    anchorLabel: t("prism.card.startAnchor", lang),
    anchorText: buildAnchorText(facet, lang),
    periodText: `${formatUnixDate(facet.startUnix, lang)} – ${formatUnixDate(facet.endUnix, lang)}`,
  };
}

// The pointer index is the facet's position: ended cycles come first, in uptime-cycles order.
export function buildSourceRef(facet, index) {
  if (facet.isCurrent) return { file: CURRENT_FILE, pointer: CURRENT_POINTER };
  return { file: CYCLES_FILE, pointer: `/cycles/${index}/final_uptime_pct` };
}

function createTextEl(doc, tag, className, text) {
  const el = doc.createElement(tag);
  el.className = className;
  el.textContent = text;
  return el;
}

function createSourceButton(doc, facet, index, text) {
  const ref = buildSourceRef(facet, index);
  const el = createTextEl(doc, "button", "prism-cards__value source-value", text);
  el.setAttribute("type", "button");
  el.setAttribute("data-source-file", ref.file);
  el.setAttribute("data-source-pointer", ref.pointer);
  el.setAttribute("data-format", "percent");
  return el;
}

function createRow(doc, label, valueEl) {
  const row = doc.createElement("div");
  row.className = "prism-cards__row";
  row.append(createTextEl(doc, "span", "prism-cards__label", label), valueEl);
  return row;
}

function renderBody(doc, body, facet, index, lang) {
  const text = buildCardText(facet, lang);
  body.replaceChildren(
    createTextEl(doc, "div", "prism-cards__title", text.title),
    createRow(doc, text.uptimeLabel, createSourceButton(doc, facet, index, text.uptimeText)),
    createRow(doc, text.anchorLabel, createTextEl(doc, "span", "prism-cards__value", text.anchorText)),
    createRow(doc, t("prism.card.period", lang), createTextEl(doc, "span", "prism-cards__value", text.periodText)),
  );
}

function nextRovingIndex(key, current, count) {
  if (key === "Home") return 0;
  if (key === "End") return count - 1;
  return (current + (key === "ArrowRight" ? 1 : -1) + count) % count;
}

export function mountPrismCards(root, facets, lang, { onPick }) {
  const doc = root.ownerDocument;
  const tabs = doc.createElement("div");
  tabs.className = "prism-cards__tabs";
  tabs.setAttribute("role", "group");
  tabs.setAttribute("aria-label", t("prism.tabsLabel", lang));
  const body = doc.createElement("div");
  body.className = "prism-cards__body";
  body.setAttribute("aria-live", "polite");
  const bindings = [];
  const buttons = facets.map((facet) => {
    const b = createTextEl(doc, "button", "prism-cards__tab", String(facet.cycleNumber));
    b.setAttribute("type", "button");
    b.setAttribute("aria-label", t("prism.tab", lang, { n: facet.cycleNumber }));
    return b;
  });
  let selected = -1;

  function setSelected(index) {
    selected = index;
    buttons.forEach((b, i) => {
      b.setAttribute("aria-pressed", i === index ? "true" : "false");
      b.setAttribute("tabindex", i === index ? "0" : "-1");
    });
    renderBody(doc, body, facets[index], index, lang);
  }
  function moveRoving(index) {
    buttons.forEach((b, i) => b.setAttribute("tabindex", i === index ? "0" : "-1"));
    buttons[index].focus();
  }
  function listen(el, name, fn) {
    el.addEventListener(name, fn);
    bindings.push([el, name, fn]);
  }
  buttons.forEach((b, i) => {
    listen(b, "click", () => { setSelected(i); onPick(facets[i].cycleNumber); });
    listen(b, "keydown", (ev) => {
      if (!ROVING_KEYS.includes(ev.key)) return;
      ev.preventDefault();
      moveRoving(nextRovingIndex(ev.key, i, buttons.length));
    });
    tabs.appendChild(b);
  });
  root.replaceChildren(tabs, body);
  if (facets.length > 0) setSelected(facets.length - 1);

  return {
    select(cycleNumber) {
      const index = facets.findIndex((f) => f.cycleNumber === cycleNumber);
      if (index >= 0 && index !== selected) setSelected(index);
    },
    destroy() {
      bindings.forEach(([el, name, fn]) => el.removeEventListener(name, fn));
      bindings.length = 0;
      root.replaceChildren();
    },
  };
}
