#!/usr/bin/env bash
# tests/site-pages/test-page-institutions.sh — ハブ /institutions/（lane W09H）。
# 1 つの未移行のページを「題だけの試しのページ」にして build し（public/ には書かず .tmp-institutions へ）、生成物を照らす。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../.." && pwd)"
out="$here/.tmp-institutions"
pass=0; fail=0
ok()  { echo "PASS: $1"; pass=$((pass+1)); }
bad() { echo "FAIL: $1"; fail=$((fail+1)); }
hold="$here/.tmp-institutions-hold"
cleanup() {
  for held in "$hold"/*; do [ -e "$held" ] || continue; name=$(basename "$held"); mv "$held" "$root/site/content/${name%%__*}/${name#*__}"; done
  rm -rf "$hold" "$out" "$here/.tmp-institutions.log" "$root"/site/content/en/__hub-test-*.njk "$root"/site/content/ja/__hub-test-*.njk
}
trap cleanup EXIT
cleanup
statusBefore=$(git -C "$root" status --porcelain -- public site/content)

# 試しのページ（題だけ・summary と updated 無し）: group を持つ slug のうち、site/content/en にまだ無い最初の 1 つ。
# 全て移行済みなら、group を持つ最後の slug の本物のファイルを一時に退け（cleanup が戻す）、その slug を試しのページにする。
probe=$(python3 -I - "$root" <<'PY'
import re, sys, os
root = sys.argv[1]
src = open(os.path.join(root, "site/_data/pages.js"), encoding="utf-8").read()
# ハブ（institutions.njk の groups）が並べるまとまりの slug だけを対象にする（data-verify など別のハブの group は行に出ない）。
hub = open(os.path.join(root, "site/content/en/institutions.njk"), encoding="utf-8").read()
hubGroups = [g.strip() for g in re.search(r'^groups:\s*\[(.*?)\]', hub, re.M).group(1).split(",")]
rows = [(slug, group.strip('" ')) for slug, group in re.findall(r'slug: "([^"]+)".*?group: ([^,]+),', src) if group.strip('" ') in hubGroups]
for slug, group in rows:
    if not os.path.exists(os.path.join(root, "site/content/en", slug + ".njk")):
        print(slug); break
else:
    print(rows[-1][0])
PY
)
[ -n "$probe" ] || bad "試しのページの slug が決まらない（ハブのまとまりの slug が 0）"
if [ -n "$probe" ] && [ -e "$root/site/content/en/$probe.njk" ]; then
  mkdir -p "$hold"
  for lang in en ja; do mv "$root/site/content/$lang/$probe.njk" "$hold/${lang}__$probe.njk"; done
fi
if [ -n "$probe" ]; then
  printf -- '---\nslug: %s\ntitle: Probe title\npageStyles: ["doc-hub.css"]\n---\n<p>probe</p>\n' "$probe" > "$root/site/content/en/__hub-test-probe.njk"
  printf -- '---\nslug: %s\ntitle: 試しの題\npageStyles: ["doc-hub.css"]\n---\n<p>probe</p>\n' "$probe" > "$root/site/content/ja/__hub-test-probe.njk"
fi

if (cd "$root" && npx @11ty/eleventy --config=eleventy.config.mjs --output="tests/site-pages/.tmp-institutions" >"$here/.tmp-institutions.log" 2>&1); then ok "build が通る"; else bad "build が通らない"; tail -8 "$here/.tmp-institutions.log"; fi

# (A)(B)(C) 生成物の検査（python3 標準）
if python3 -I - "$out" "$probe" <<'PY'
import re, sys, os
import html as html_mod
out, probe = sys.argv[1], sys.argv[2]
root = os.path.normpath(os.path.join(out, "..", "..", ".."))
GROUPS = ["evidence", "commitments", "risk", "contact"]
problems = []
def entry(html, slug):
    m = re.search(r'<li class="hub__entry" data-slug="%s">(.*?)</li>' % re.escape(slug), html, re.S)
    return m.group(1) if m else None
for lang, path in (("en", "institutions/index.html"), ("ja", "ja/institutions/index.html")):
    try:
        html = open(os.path.join(out, path), encoding="utf-8").read()
    except OSError:
        problems.append(f"{lang}: ページが無い"); continue
    for g in GROUPS:
        if f'data-group="{g}"' not in html: problems.append(f"{lang}: まとまり {g} が無い")
    # (A)(B) 各行は、そのページの front matter にある値だけを出す。summary があれば summary、updated があれば updated。
    # 無い値は出さず「—」も出さない。型の札は全ての行に出す。リンクは全ての行に在る。
    entries = re.findall(r'<li class="hub__entry" data-slug="([^"]+)">(.*?)</li>', html, re.S)
    if entry(html, "pledge") is None: problems.append(f"{lang}: pledge の行が無い")
    if probe and not any(s == probe for s, _ in entries): problems.append(f"{lang}: 題だけの試しの行が無い")
    for s, body in entries:
        name = "__hub-test-probe.njk" if s == probe else s + ".njk"
        try:
            src = open(os.path.join(root, "site/content", lang, name), encoding="utf-8").read()
        except OSError:
            problems.append(f"{lang}: {s} の元のファイルが読めない"); continue
        fm = dict(re.findall(r'^(updated|summary):\s*"?(.*?)"?\s*$', src, re.M))
        text = html_mod.unescape(body)
        if ("summary" in fm) != ('class="hub__summary"' in body): problems.append(f"{lang}: {s} の summary の出し方が front matter と違う")
        # 要約は 1 行の字だけ（W17P 39ffaba: striptags。行そのものがリンクなので、要約の中にリンクを入れない。設計書 6.8「1 行の要約」）
        plain = html_mod.unescape(re.sub(r'<[^>]*>', '', fm["summary"].replace('\\"', '"'))) if "summary" in fm else ""
        if "summary" in fm and plain not in text: problems.append(f"{lang}: {s} の summary が無い")
        if "summary" in fm and re.search(r'<a\s', re.search(r'<p class="hub__summary">(.*?)</p>', body, re.S).group(1)): problems.append(f"{lang}: {s} の summary にリンクが入っている")
        has_time = '<time class="hub__updated"' in body
        if ("updated" in fm) != has_time: problems.append(f"{lang}: {s} の updated の出し方が front matter と違う")
        if "updated" in fm and f'datetime="{fm["updated"]}"' not in body: problems.append(f"{lang}: {s} の updated の値が違う")
        if 'class="hub__type"' not in body: problems.append(f"{lang}: {s} に型の札が無い")
        if '>—<' in body: problems.append(f"{lang}: {s} に「—」の埋めが在る")
        if '<a class="hub__link" href="' not in body: problems.append(f"{lang}: {s} にリンクが無い")
    if probe:
        b = entry(html, probe)
        want = "Probe title" if lang == "en" else "試しの題"
        if b is None or want not in b: problems.append(f"{lang}: 試しのページの題が front matter から出ていない")
    # 機械で読む方へ
    if 'class="hub__machine"' not in html: problems.append(f"{lang}: 機械で読む方への節が無い")
    for href in ("/llms.txt", "/api/openapi.json"):
        if f'href="{href}"' not in html: problems.append(f"{lang}: {href} へのリンクが無い")
    # (C) 英語に日本語 0・インラインの style／script 0
    if lang == "en":
        body = re.search(r'<main.*?</main>', html, re.S).group(0)
        if re.search(r'[　-ヿ一-鿿＀-￯]', body): problems.append("en: 日本語の字が出ている")
    if re.search(r'<style|\sstyle="|<script(?![^>]*\ssrc=)[^>]*>', html): problems.append(f"{lang}: インラインの style か script が在る")
    if '>—<' in html: problems.append(f"{lang}: 「—」の埋めが在る")
for p in problems: print(p, file=sys.stderr)
sys.exit(1 if problems else 0)
PY
then ok "4 つのまとまり・pledge の値・題だけの行・機械で読む方へ・日本語 0・インライン 0"; else bad "生成物の検査"; fi

# CSS の変数の門
if (cd "$root" && node scripts/site/check-css-vars.mjs site/assets/css/doc-hub.css >/dev/null 2>&1); then ok "doc-hub.css の変数が定義済み"; else bad "doc-hub.css の変数"; fi

# (D) 後始末の後に public と site/content が汚れていない
cleanup
if [ "$(git -C "$root" status --porcelain -- public site/content)" = "$statusBefore" ] && [ -z "$(git -C "$root" status --porcelain -- public)" ]; then ok "public が空・site/content が試す前と同じ"; else bad "public か site/content が汚れている"; fi

echo "institutions: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
