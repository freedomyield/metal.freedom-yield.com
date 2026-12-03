// pages.js・nav.js と今の public/ の URL を照らす。使い方: node check-pages-table.mjs [--pages f] [--nav f] [--public dir]
import { readdirSync, existsSync } from "node:fs";
import { dirname, join, relative, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const TYPES = ["home", "guide", "record", "hub", "scorecard", "policy", "ledger", "changelog", "document"];
const THEMES = ["instrument", "paper"];
const GROUPS = ["evidence", "commitments", "risk", "contact", null];
const NEW_SLUGS = ["institutions"];
const DATED_TYPES = ["policy", "ledger", "scorecard", "changelog"];
const ISO_DATE = /^(\d{4})-(\d{2})-(\d{2})$/;
const SKIP_DIRS = ["api", "status", ".well-known"];

function parseArgs(argv) {
  const opt = {
    pages: join(here, "../../site/_data/pages.js"),
    nav: join(here, "../../site/_data/nav.js"),
    publicDir: join(here, "../../public"),
  };
  const keys = { "--pages": "pages", "--nav": "nav", "--public": "publicDir" };
  for (let i = 0; i < argv.length; i += 2) {
    if (!(argv[i] in keys)) throw new Error(`unknown option ${argv[i]}`);
    opt[keys[argv[i]]] = resolve(argv[i + 1]);
  }
  return opt;
}

function listHtmlFiles(dir, base = dir) {
  const found = [];
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const full = join(dir, entry.name);
    const rel = relative(base, full);
    if (entry.isDirectory()) {
      if (dir === base && SKIP_DIRS.includes(entry.name)) continue;
      found.push(...listHtmlFiles(full, base));
    } else if (entry.name === "index.html" || entry.name === "404.html") found.push(rel);
  }
  return found;
}

function fileToUrl(rel) {
  return "/" + rel.replace(/index\.html$/, "");
}

function checkRows(pages) {
  const errors = [];
  const seen = new Set();
  for (const row of pages) {
    if (seen.has(row.slug)) errors.push(`duplicate slug: ${row.slug}`);
    seen.add(row.slug);
    if (!TYPES.includes(row.type)) errors.push(`bad type: ${row.slug}`);
    if (!THEMES.includes(row.theme)) errors.push(`bad theme: ${row.slug}`);
    if (!GROUPS.includes(row.group)) errors.push(`bad group: ${row.slug}`);
  }
  return errors;
}

function isCalendarDate(value) {
  if (typeof value !== "string" || !ISO_DATE.test(value)) return false;
  const date = new Date(`${value}T00:00:00Z`);
  return !Number.isNaN(date.getTime()) && date.toISOString().slice(0, 10) === value;
}

function checkPublishedOn(pages) {
  const errors = [];
  const warnings = [];
  for (const row of pages) {
    if (!("publishedOn" in row)) errors.push(`publishedOn missing: ${row.slug}`);
    else if (row.publishedOn === null) {
      if (DATED_TYPES.includes(row.type)) warnings.push(`warn: publishedOn is null: ${row.slug}`);
    } else if (!isCalendarDate(row.publishedOn)) errors.push(`bad publishedOn: ${row.slug}`);
  }
  return { errors, warnings };
}

function checkUrls(pages, publicDir) {
  const errors = [];
  const tableUrls = new Set(pages.flatMap((row) => [row.urlEn, row.urlJa]));
  const siteUrls = new Set(listHtmlFiles(publicDir).map(fileToUrl));
  for (const url of siteUrls) if (!tableUrls.has(url)) errors.push(`url missing from table: ${url}`);
  const newUrls = new Set(NEW_SLUGS.flatMap((slug) => pages.filter((r) => r.slug === slug).flatMap((r) => [r.urlEn, r.urlJa])));
  for (const url of tableUrls) {
    if (!siteUrls.has(url) && !newUrls.has(url)) errors.push(`url missing from public: ${url}`);
  }
  return errors;
}

function checkNav(nav, pages) {
  const known = new Set(pages.map((row) => row.slug));
  const used = [...nav.global, ...nav.footer.flatMap((g) => g.slugs)];
  return used.filter((slug) => !known.has(slug)).map((slug) => `nav slug not in table: ${slug}`);
}

async function main() {
  const opt = parseArgs(process.argv.slice(2));
  if (!existsSync(opt.publicDir)) throw new Error("public dir not found");
  const pages = (await import(pathToFileURL(opt.pages))).default;
  const nav = (await import(pathToFileURL(opt.nav))).default;
  const published = checkPublishedOn(pages);
  const errors = [...checkRows(pages), ...published.errors, ...checkUrls(pages, opt.publicDir), ...checkNav(nav, pages)];
  for (const message of published.warnings) console.log(message);
  for (const message of errors) console.error(message);
  if (errors.length) process.exit(1);
  console.log(`OK: ${pages.length} rows`);
}

main().catch((err) => {
  console.error(err.message);
  process.exit(1);
});
