// Display formatting for feed values. Pure functions; no Intl (output differs by device).
const LANGS = ["en", "ja"];
const DASH = "—";
const SECONDS_PER_MINUTE = 60;
const SECONDS_PER_HOUR = 3600;
const SECONDS_PER_DAY = 86400;
const AGO_UNITS = {
  en: { s: "s ago", min: "min ago", h: "h ago", d: "d ago" },
  ja: { s: "秒前", min: "分前", h: "時間前", d: "日前" },
};
const ISO_DATE_PATTERN = /^\d{4}-\d{2}-\d{2}/;

function assertLang(lang) {
  if (!LANGS.includes(lang)) throw new Error(`unsupported lang: ${lang}`);
}

function isFiniteNumber(value) {
  return typeof value === "number" && Number.isFinite(value);
}

export function formatPercent(value, lang) {
  assertLang(lang);
  if (!isFiniteNumber(value)) return DASH;
  return `${(Math.round(value * 100) / 100 + 0).toFixed(2)}%`;
}

export function formatDate(isoUtc, lang) {
  assertLang(lang);
  if (typeof isoUtc !== "string" || !ISO_DATE_PATTERN.test(isoUtc)) return DASH;
  const ms = Date.parse(isoUtc);
  if (Number.isNaN(ms)) return DASH;
  const day = new Date(ms).toISOString().slice(0, 10);
  return ISO_DATE_PATTERN.test(day) && day.length === 10 ? day : DASH;
}

function pickAgoUnit(seconds) {
  if (seconds < SECONDS_PER_MINUTE) return ["s", 1];
  if (seconds < SECONDS_PER_HOUR) return ["min", SECONDS_PER_MINUTE];
  if (seconds < SECONDS_PER_DAY) return ["h", SECONDS_PER_HOUR];
  return ["d", SECONDS_PER_DAY];
}

export function formatAgo(seconds, lang) {
  assertLang(lang);
  if (!isFiniteNumber(seconds) || seconds < 0) return DASH;
  const [unit, size] = pickAgoUnit(seconds);
  const count = Math.floor(seconds / size);
  return `${count} ${AGO_UNITS[lang][unit]}`;
}

export function formatMetal(value, lang) {
  assertLang(lang);
  if (!isFiniteNumber(value) || value < 0) return DASH;
  const grouped = String(Math.round(value)).replace(/\B(?=(\d{3})+(?!\d))/g, ",");
  return `${grouped} METAL`;
}
