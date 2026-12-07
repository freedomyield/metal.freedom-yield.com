#!/usr/bin/env bash
# tests/site-pages/test-page-home.sh — ホーム（/ と /ja/）の生成物と入口の JS（lane W10H）。
# public/ に書かず tests/site-pages/.tmp-home-out へ build し、照らし、消す。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../.." && pwd)"
out="$here/.tmp-home-out"
log="$here/.tmp-home-build.log"
pass=0; fail=0
ok()  { echo "PASS: $1"; pass=$((pass+1)); }
bad() { echo "FAIL: $1"; fail=$((fail+1)); }
cleanup() { rm -rf "$out" "$log"; }
trap cleanup EXIT
cleanup

# 1. 入口の JS（偽の DOM・偽の fetchFeed）
if node --test "$here/page-home.test.mjs" >/dev/null 2>&1; then ok "入口の JS の試験"; else bad "入口の JS の試験"; fi

# 2. build（重い処理。呼ぶ側が loadavg と時刻を見る）
if (cd "$root" && npx @11ty/eleventy --config=eleventy.config.mjs --output="tests/site-pages/.tmp-home-out" >"$log" 2>&1); then ok "build が通る"; else bad "build が通らない"; tail -5 "$log"; fi

# 3. 生成物の照らし（lang・theme・JS と CSS・部品の付け先・数字なし・日本語なし・インラインなし）
if node --input-type=module - "$out" "$root" <<'NODE'
import { readFileSync } from "node:fs";
import { join } from "node:path";
const [out, root] = process.argv.slice(2);
const { HOME_SELECTORS } = await import(join(root, "site/assets/js/page-home.js"));
const STYLES = ["live-status.css", "prism.css", "prism-cards.css", "glyph-field.css", "source-drawer.css", "page-home.css"];
const JA_CHARS = /[　-ヿ一-鿿＀-￯]/;
const problems = [];
const check = (cond, what) => { if (!cond) problems.push(what); };
for (const [lang, file] of [["en", "index.html"], ["ja", "ja/index.html"]]) {
  let html;
  try { html = readFileSync(join(out, file), "utf8"); } catch { problems.push(`${file}: missing`); continue; }
  check(html.includes(`<html lang="${lang}">`), `${file}: html lang`);
  check(/<body data-theme="instrument" data-page="home">/.test(html), `${file}: body theme/page`);
  check(html.includes('<script type="module" src="/assets/js/page-home.js"></script>'), `${file}: page-home.js`);
  const hrefs = [...html.matchAll(/<link rel="stylesheet" href="([^"]+)">/g)].map((m) => m[1]);
  const tail = hrefs.slice(-STYLES.length);
  check(JSON.stringify(tail) === JSON.stringify(STYLES.map((s) => `/assets/css/${s}`)), `${file}: pageStyles links in order`);
  for (const [key, selector] of Object.entries(HOME_SELECTORS)) {
    const attr = selector.replace(/^\[|\]$/g, "");
    check(new RegExp(`\\s${attr}(?=[\\s=>])`).test(html), `${file}: ${key} (${attr})`);
  }
  const values = [...html.matchAll(/<button[^>]*class="source-value[^"]*"[^>]*>([^<]*)<\/button>/g)].map((m) => m[1]);
  check(values.length === 3, `${file}: three source values (found ${values.length})`);
  for (const v of values) check(v === "" || v === "—", `${file}: number written in HTML: ${v}`);
  check(!/\sstyle=/.test(html) && !/<style[\s>]/.test(html), `${file}: inline style`);
  check(![...html.matchAll(/<script(?![^>]*\ssrc=)[^>]*>/g)].length, `${file}: inline script`);
  if (lang === "en") {
    const text = html.replace(/<link rel="alternate"[^>]*>/g, "");
    check(!JA_CHARS.test(text), `${file}: Japanese characters on the English page`);
  } else {
    check(JA_CHARS.test(html), `${file}: Japanese page has Japanese text`);
  }
}
if (problems.length) { problems.forEach((p) => console.log(`  ${p}`)); process.exit(1); }
NODE
then ok "生成物（lang・theme・JS・CSS・付け先・数字なし・日本語なし・インラインなし）"; else bad "生成物の照らし"; fi

# 4. 英語のページの門（site-lang）
if node "$root/tests/site-lang/check-site-lang.mjs" "$out" >/dev/null 2>&1; then ok "英語のページの門（site-lang）"; else bad "英語のページの門"; fi

# 5. 後始末の後に public/ が汚れていない・site/content に試しの物が無い
cleanup
if [ -z "$(git -C "$root" status --porcelain -- public)" ]; then ok "public が汚れていない"; else bad "public が汚れている"; fi
stray="$(git -C "$root" status --porcelain --untracked-files=all -- site/content | grep -v -E ' site/content/(en|ja)/index\.njk$' || true)"
if [ -z "$stray" ]; then ok "site/content に試しの物が無い"; else bad "site/content に余計な物: $stray"; fi

echo "page-home: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
