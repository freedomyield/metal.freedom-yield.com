#!/usr/bin/env bash
# tests/site-layout/test-hub-layout.sh — ハブの型 hub.njk と doc-hub.css（lane W14B。設計書 6.8 のハブの段落）。
# Eleventy を走らせず、nunjucks で hub.njk を直に読んで描く（重い処理なし）。
# 壊しの試しは HUB_NJK・HUB_CSS に壊した写しの道を渡す（本物は変えない）。
# 要る物: worktree の根の node_modules（nunjucks）。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../.." && pwd)"
. "$root/tests/lib/assert.sh"
hub_njk="${HUB_NJK:-$root/site/_layouts/hub.njk}"
hub_css="${HUB_CSS:-$root/site/assets/css/doc-hub.css}"
export HUB_NJK_PATH="$hub_njk" ROOT_PATH="$root"

# (P1) 型の試験: 4 つのまとまりの見出しと、まとまりごとのページの数だけ行を出す（en・ja・値の有無の 3 通り）
render_out="$(cd "$root" && node --input-type=module - <<'JS'
import fs from "node:fs";
import nunjucks from "nunjucks";
const root = process.env.ROOT_PATH;
const { translateKey, pageUrlFor } = await import(`${root}/eleventy.config.mjs`);
const pages = (await import(`${root}/site/_data/pages.js`)).default;
const i18n = (await import(`${root}/site/_data/i18n.js`)).default;
const source = fs.readFileSync(process.env.HUB_NJK_PATH, "utf8").replace(/^---\n[\s\S]*?\n---\n/, "");
const groups = ["evidence", "commitments", "risk", "contact"];
const machineLinks = [
  { href: "/llms.txt", label: "hub.machine.llms" },
  { href: "/api/openapi.json", label: "hub.machine.openapi" },
];
const expectedByGroup = Object.fromEntries(groups.map((g) => [g, pages.filter((p) => p.group === g).length]));

function render(lang, withData, withUpdated) {
  const env = new nunjucks.Environment(new nunjucks.FileSystemLoader(`${root}/site/_includes`), { autoescape: true });
  env.addFilter("t", function (key) { return translateKey(i18n, this.ctx.lang, key); });
  env.addFilter("pageUrl", function (slug, l) { return pageUrlFor(pages, slug, l ?? this.ctx.lang); });
  const all = withData
    ? pages.filter((p) => groups.includes(p.group)).map((p) => ({ data: { slug: p.slug, lang, title: `T-${p.slug}`, summary: `S-${p.slug}`, ...(withUpdated ? { updated: "2026-10-29" } : {}) } }))
    : [];
  return env.renderString(source, { lang, title: "Hub", groups, machineLinks, pages, collections: { all } });
}

const out = [];
const say = (ok, name, why = "") => out.push(`${ok ? "PASS" : "FAIL"}\t${name}${why ? `\t(${why})` : ""}`);

for (const lang of ["en", "ja"]) {
  for (const [withData, withUpdated, label] of [[true, true, "データ有り"], [false, false, "データ無し（移す前のページ）"], [true, false, "updated の無いページ"]]) {
    const html = render(lang, withData, withUpdated);
    const sections = html.split('<section class="hub__group"').slice(1).map((s) => s.split("</section>")[0]);
    say(sections.length === 4, `${lang}/${label}: まとまりが 4 つ`, `got=${sections.length}`);
    groups.forEach((g, i) => {
      const s = sections[i] ?? "";
      const rows = (s.match(/<li class="hub__entry"/g) ?? []).length;
      say(rows === expectedByGroup[g], `${lang}/${label}: ${g} の行が ${expectedByGroup[g]} 行`, `got=${rows}`);
      const heading = translateKey(i18n, lang, `nav.group.${g}`);
      say(s.includes(`>${heading}</h2>`), `${lang}/${label}: ${g} の見出しの言葉`);
    });
    const entries = pages.filter((p) => groups.includes(p.group)).length;
    const tags = (html.match(/class="hub__type"/g) ?? []).length;
    const summaries = (html.match(/class="hub__summary"/g) ?? []).length;
    const updated = (html.match(/class="hub__updated"/g) ?? []).length;
    say(tags === entries, `${lang}/${label}: 型の札が各ページに 1 つ（型は pages.js が正本）`, `got=${tags}`);
    say(summaries === (withData ? entries : 0), `${lang}/${label}: 要約は front matter に在る時だけ`, `got=${summaries}`);
    say(updated === (withData && withUpdated ? entries : 0), `${lang}/${label}: 更新日は updated の在る時だけ`, `got=${updated}`);
    say(!html.includes("paper-head__edge"), `${lang}/${label}: 暗い板の飾り paper-head__edge を出さない`);
    const machineItems = (html.split('class="hub__machine"')[1] ?? "").match(/<li>/g)?.length ?? 0;
    say(machineItems === machineLinks.length + 1, `${lang}/${label}: 機械で読む方へ ${machineLinks.length + 1} 件`, `got=${machineItems}`);
  }
}
console.log(out.join("\n"));
JS
)"
if [ -z "$render_out" ]; then t_fail "hub.njk を描けた"; fi
while IFS=$'\t' read -r verdict name why; do
	[ -z "$verdict" ] && continue
	if [ "$verdict" = "PASS" ]; then t_pass "$name"; else t_fail "$name" "${why:-}"; fi
done <<<"$render_out"

# (P4) W17P: 要約にマークアップを含む文を与えても、字のマークアップ（&lt;a）を出さず素の文だけにする
markup_out="$(cd "$root" && node --input-type=module - <<'JS'
import fs from "node:fs";
import nunjucks from "nunjucks";
const root = process.env.ROOT_PATH;
const { translateKey, pageUrlFor } = await import(`${root}/eleventy.config.mjs`);
const pages = (await import(`${root}/site/_data/pages.js`)).default;
const i18n = (await import(`${root}/site/_data/i18n.js`)).default;
const source = fs.readFileSync(process.env.HUB_NJK_PATH, "utf8").replace(/^---\n[\s\S]*?\n---\n/, "");
const groups = ["evidence", "commitments", "risk", "contact"];
const env = new nunjucks.Environment(new nunjucks.FileSystemLoader(`${root}/site/_includes`), { autoescape: true });
env.addFilter("t", function (key) { return translateKey(i18n, this.ctx.lang, key); });
env.addFilter("pageUrl", function (slug, l) { return pageUrlFor(pages, slug, l ?? this.ctx.lang); });
const all = pages.filter((p) => groups.includes(p.group)).map((p) => ({ data: { slug: p.slug, lang: "en", title: `T-${p.slug}`, summary: `Plain <a href="https://example.test/a/very/long/unbroken/path">linked words</a> end-${p.slug}` } }));
const html = env.renderString(source, { lang: "en", title: "Hub", groups, machineLinks: [], pages, collections: { all } });
const summaries = [...html.matchAll(/<p class="hub__summary">([^<]*(?:<[^>]*>[^<]*)*?)<\/p>/g)].map((m) => m[1]);
console.log(`ESC\t${(html.match(/&lt;a/g) ?? []).length}`);
console.log(`ANCHOR\t${summaries.filter((s) => /<a\b/.test(s)).length}`);
console.log(`PLAIN\t${summaries.filter((s) => s.includes("Plain linked words end-")).length}`);
console.log(`ROWS\t${summaries.length}`);
JS
)"
esc_n="$(printf '%s\n' "$markup_out" | awk -F'\t' '$1=="ESC"{print $2}')"
anchor_n="$(printf '%s\n' "$markup_out" | awk -F'\t' '$1=="ANCHOR"{print $2}')"
plain_n="$(printf '%s\n' "$markup_out" | awk -F'\t' '$1=="PLAIN"{print $2}')"
rows_n="$(printf '%s\n' "$markup_out" | awk -F'\t' '$1=="ROWS"{print $2}')"
t_assert_eq "マークアップ入りの要約: 字の &lt;a が 0 件" "0" "${esc_n:-none}"
t_assert_eq "マークアップ入りの要約: 要約の欄に <a が 0 件" "0" "${anchor_n:-none}"
if [ -n "${rows_n:-}" ] && [ "${rows_n:-0}" -gt 0 ] && [ "${plain_n:-x}" = "$rows_n" ]; then t_pass "マークアップ入りの要約: 素の文だけが全ての行に出る"; else t_fail "マークアップ入りの要約: 素の文だけが全ての行に出る" "rows=${rows_n:-none} plain=${plain_n:-none}"; fi

# (P2) doc-hub.css: 色の値が 0・古い名が 0
if grep -nE '#[0-9a-fA-F]{3,8}\b|rgba?\(' "$hub_css" | grep -v '^[0-9]*:/\*' >/dev/null; then t_fail "doc-hub.css に色の値が無い"; else t_pass "doc-hub.css に色の値が無い"; fi
old_names="ground-lift glass paper-raised paper ink paper-ink live live-dot ink-soft ink-faint paper-ink-2 hairline paper-rule focus paper-accent step-0 step-1 step-2 step-3 step-4 step-5 step-6 step-7 step-8 ground-deep glow glow-hot glow-cold ember nodata unconfirmed"
old_found=""
for n in $old_names; do grep -qE "var\(--$n[,)[:space:]]" "$hub_css" && old_found="$old_found $n"; done
[ -z "$old_found" ] && t_pass "doc-hub.css に古い名と暗い地の名が無い" || t_fail "doc-hub.css に古い名と暗い地の名が無い" "$old_found"

# (P3) 見た目の決まり（設計書 6.8）: 2 列・2px の黒い線・枠だけの丸い札・押せる所 44px
css_has() { grep -qE "$2" "$hub_css" && t_pass "$1" || t_fail "$1"; }
css_has "広い画面で 2 列（auto-fit の minmax）" 'grid-template-columns:[[:space:]]*repeat\(auto-fit,[[:space:]]*minmax\('
css_has "まとまりの見出しの下に黒い 2px の線" 'border-block-end:[[:space:]]*2px solid var\(--color-text-primary\)'
css_has "型の札は枠だけの丸い札" 'border-radius:[[:space:]]*999px'
css_has "押せる所は 44px（2.75rem）以上" 'min-block-size:[[:space:]]*2\.75rem'
if grep -qE 'font-weight:[[:space:]]*(100|200|300)' "$hub_css"; then t_fail "細い字の重さを使わない"; else t_pass "細い字の重さを使わない"; fi

t_summary hub-layout
