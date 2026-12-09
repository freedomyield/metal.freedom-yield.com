#!/usr/bin/env bash
# test-field-contracts.sh — suite for scripts/check-field-contracts.py.
#
# CHAIN: none — builds throwaway synthetic repos in a tempdir and copies a
#        read-only subset of this repo; no network, no host, no broadcast.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe.
#
# Two layers:
#
#   A. Synthetic fixtures — a minimal repo with one writer and one reader, so
#      each detection rule (guarded / unguarded / dead-alternative / JS /
#      --slurpfile scoping / waivers / comment handling) is exercised in
#      isolation and cannot be masked by real-repo content.
#
#   B. Mutation tests against a COPY of this repo — reintroduce, one at a
#      time, each field-name bug that has actually happened here and assert
#      the checker turns red. A static checker nobody has watched fail is not
#      evidence of anything; these are that evidence. B2 in particular
#      restores the exact 2026-08-04 anchor-history read that would have
#      severed the on-chain hash chain.
#
# Usage:
#   bash tests/field-contracts/test-field-contracts.sh
#
# Exit codes:
#   0  all cases PASS
#   1  any case FAILED

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
. "$REPO_ROOT/tests/lib/assert.sh"
CHECKER="${REPO_ROOT}/scripts/check-field-contracts.py"

if [ ! -f "$CHECKER" ]; then
	echo "FATAL: checker not found at $CHECKER" >&2
	exit 1
fi
if ! command -v python3 >/dev/null 2>&1; then
	echo "FATAL: python3 required" >&2
	exit 1
fi

ok()  { t_pass "$1"; }
bad() { t_fail "$1"; }

# macOS `mktemp -t` ignores TMPDIR (it asks the OS), which a safe-run sandbox denies.
. "$REPO_ROOT/tests/lib/tmpdir-guard.sh"
BASE="$(tg_make_tmpdir field-contracts-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
cleanup() { tg_remove_tmpdir "$BASE"; }
trap cleanup EXIT

# run <repo> [args...] -> sets RC and OUT
run() {
	local repo="$1"; shift
	OUT="$(python3 "$CHECKER" --repo="$repo" "$@" 2>&1)"
	RC=$?
}

# ---------------------------------------------------------------------------
# A. Synthetic fixture repo
# ---------------------------------------------------------------------------
# thing.json deliberately carries a key named "odi" that other.json does NOT.
# That is what makes case A7 meaningful: without --slurpfile scoping, a bad
# read of `.odi` on the slurped artifact would be silently excused by the main
# artifact's vocabulary.
new_fixture() {
	local t="$1"
	rm -rf "$t"
	mkdir -p "$t/scripts" "$t/public/api" "$t/public/assets"

	cat > "$t/public/api/thing.example.json" <<'EOF'
{"alpha": 1, "beta": 2, "odi": "z", "list": [{"gamma": 3}]}
EOF
	cat > "$t/public/api/other.example.json" <<'EOF'
{"items": [{"oid": "x"}]}
EOF

	cat > "$t/scripts/writer.sh" <<'EOF'
#!/usr/bin/env bash
OUT="${ROOT}/public/api/thing.json"
jq -n '{alpha: 1, beta: 2, odi: "z", list: [{gamma: 3}]}' > "$OUT"
EOF

	cat > "$t/scripts/reader.sh" <<'EOF'
#!/usr/bin/env bash
THING="${ROOT}/public/api/thing.json"
A="$(jq -r '.alpha' "$THING")"
EOF

	cat > "$t/public/assets/app.js" <<'EOF'
(function () {
	function render(it) { return it.gamma; }
	async function load() {
		var res = await fetch("/api/thing.json", { cache: "no-store" });
		var data = await res.json();
		var list = data.list || [];
		document.title = (data.alpha || "-") + list.map(render).join("");
	}
	load();
})();
EOF
}

T="$BASE/fixture"

# ---- A1: clean fixture -> exit 0, zero findings ----------------------------
new_fixture "$T"
run "$T" --strict
[ "$RC" -eq 0 ] && echo "$OUT" | grep -q "CRITICAL=0 HIGH=0 LOW=0" \
	&& ok "A1 clean fixture: exit 0, no findings" \
	|| bad "A1 clean fixture (rc=$RC): $OUT"

# ---- A2: guarded unknown key -> CRITICAL (the accident's disguise) ---------
new_fixture "$T"
sed -i.bak "s|jq -r '.alpha'|jq -r '.alfa // \"\"'|" "$T/scripts/reader.sh"
run "$T"
[ "$RC" -eq 1 ] && echo "$OUT" | grep -q "^CRITICAL" && echo "$OUT" | grep -q "\.alfa" \
	&& ok "A2 guarded unknown jq key -> CRITICAL + exit 1" \
	|| bad "A2 guarded unknown jq key (rc=$RC): $OUT"

# ---- A3: unguarded unknown key -> HIGH -------------------------------------
new_fixture "$T"
sed -i.bak "s|jq -r '.alpha'|jq -r '.alfa'|" "$T/scripts/reader.sh"
run "$T"
[ "$RC" -eq 1 ] && echo "$OUT" | grep -q "^HIGH" \
	&& ok "A3 unguarded unknown jq key -> HIGH + exit 1" \
	|| bad "A3 unguarded unknown jq key (rc=$RC): $OUT"

# ---- A4: dead later alternative -> LOW, non-fatal unless --strict ----------
new_fixture "$T"
sed -i.bak "s|jq -r '.alpha'|jq -r '.alpha // .alfa // \"\"'|" "$T/scripts/reader.sh"
run "$T"
RC_LOOSE="$RC"; OUT_LOOSE="$OUT"
run "$T" --strict
[ "$RC_LOOSE" -eq 0 ] && [ "$RC" -eq 1 ] && echo "$OUT_LOOSE" | grep -q "^LOW" \
	&& ok "A4 dead fallback -> LOW: exit 0 normally, exit 1 under --strict" \
	|| bad "A4 dead fallback (loose=$RC_LOOSE strict=$RC): $OUT_LOOSE"

# ---- A5: JS await-fetch reader, guarded unknown prop -> CRITICAL -----------
new_fixture "$T"
sed -i.bak 's|(data\.alpha |(data.alfa |' "$T/public/assets/app.js"
run "$T"
[ "$RC" -eq 1 ] && echo "$OUT" | grep -q "\[js\]" && echo "$OUT" | grep -q "\.alfa" \
	&& ok "A5 JS await-fetch guarded unknown prop -> flagged" \
	|| bad "A5 JS await-fetch (rc=$RC): $OUT"

# ---- A6: JS callback passed BY NAME is followed into its function ----------
new_fixture "$T"
sed -i.bak 's|return it\.gamma;|return it.gama;|' "$T/public/assets/app.js"
run "$T"
[ "$RC" -eq 1 ] && echo "$OUT" | grep -q "\.gama" \
	&& ok "A6 JS named-callback body analyzed (list.map(render))" \
	|| bad "A6 JS named callback (rc=$RC): $OUT"

# ---- A7: --slurpfile scoping attributes reads to the SLURPED artifact ------
# `.odi` is a real key of thing.json but NOT of other.json. Charged to the
# main operand it would be excused; scoped correctly it must be reported.
new_fixture "$T"
cat >> "$T/scripts/reader.sh" <<'EOF'
OTHER="${ROOT}/public/api/other.json"
B="$(jq -c --slurpfile o "$OTHER" '[ $o[0].items[]? | select(.odi == "x") ]' "$THING")"
EOF
run "$T"
[ "$RC" -eq 1 ] && echo "$OUT" | grep -q "artifact : other.json" && echo "$OUT" | grep -q "\.odi" \
	&& ok "A7 --slurpfile read scoped to the slurped artifact, not the operand" \
	|| bad "A7 slurpfile scoping (rc=$RC): $OUT"

# ---- A8: waivers ------------------------------------------------------------
new_fixture "$T"
sed -i.bak "s|jq -r '.alpha'|jq -r '.alfa'|" "$T/scripts/reader.sh"
mkdir -p "$T/tests/field-contracts"
echo 'thing.json alfa  # test waiver: intentional' > "$T/tests/field-contracts/waivers.txt"
run "$T" --strict
[ "$RC" -eq 0 ] \
	&& ok "A8a justified waiver suppresses the finding" \
	|| bad "A8a justified waiver (rc=$RC): $OUT"

echo 'thing.json alfa' > "$T/tests/field-contracts/waivers.txt"
run "$T"
[ "$RC" -eq 2 ] && echo "$OUT" | grep -q "without a \`# justification\`" \
	&& ok "A8b unjustified waiver is itself an error (exit 2)" \
	|| bad "A8b unjustified waiver (rc=$RC): $OUT"

# ---- A9: comments naming a field must not be parsed as reads ---------------
new_fixture "$T"
printf '# a .alfa fallback used to live here\n' >> "$T/scripts/reader.sh"
printf '\n// note: data.alfa was removed 2026-08-06\n' >> "$T/public/assets/app.js"
printf '\n/* block comment: inc.alfa is gone */\n' >> "$T/public/assets/app.js"
run "$T" --strict
[ "$RC" -eq 0 ] \
	&& ok "A9 field names inside comments are not treated as reads" \
	|| bad "A9 comment handling (rc=$RC): $OUT"

# ---- A10: --json is machine-readable ---------------------------------------
new_fixture "$T"
sed -i.bak "s|jq -r '.alpha'|jq -r '.alfa'|" "$T/scripts/reader.sh"
run "$T" --json
echo "$OUT" | python3 -c 'import json,sys; d=json.load(sys.stdin); sys.exit(0 if d["counts"]["HIGH"]>=1 and d["findings"][0]["key"]=="alfa" else 1)' \
	&& ok "A10 --json emits parseable findings with counts" \
	|| bad "A10 --json output: $OUT"

# ---- A11: reads inside a jq string interpolation are analyzed --------------
# `"\(.foo)"` is executable jq, not text. Blanking whole string literals used
# to hide these entirely.
new_fixture "$T"
# Written directly rather than sed-substituted: the replacement text contains
# `\(`, which sed would read as a BRE group opener.
cat > "$T/scripts/reader.sh" <<'EOF'
#!/usr/bin/env bash
THING="${ROOT}/public/api/thing.json"
A="$(jq -r '"a=\(.alpha) b=\(.alfa)"' "$THING")"
EOF
run "$T"
[ "$RC" -eq 1 ] && echo "$OUT" | grep -q "\.alfa" \
	&& ok "A11 field read inside a jq string interpolation is analyzed" \
	|| bad "A11 jq interpolation (rc=$RC): $OUT"

# ---- A12: a variable used only as a jq --arg VALUE must not bind ------------
# Regression guard. `--arg id "$BOUND"` passes a scalar; it does not make the
# jq INPUT be that artifact. Treating it as a binding audited an unrelated API
# response against a local feed's vocabulary and produced a pure false positive
# (check-validator.sh's `.weight`, 2026-08-06).
new_fixture "$T"
cat >> "$T/scripts/reader.sh" <<'EOF'
RESP="$(cat /dev/null)"
W="$(echo "$RESP" | jq -r --arg id "$A" '.result.validators[]? | .weight')"
EOF
run "$T" --strict
[ "$RC" -eq 0 ] \
	&& ok "A12 --arg scalar does not bind the consumer to that artifact" \
	|| bad "A12 --arg binding leak (rc=$RC): $OUT"

# ---- A13: artifact reached only through a ${VAR_DIR}/ path is discovered ----
new_fixture "$T"
cat >> "$T/scripts/writer.sh" <<'EOF'
STATE_DIR="/var/lib/example"
GATE_FILE="${STATE_DIR}/my-gate-state.json"
jq -n '{approved: true, seq: 1}' > "$GATE_FILE"
EOF
cat >> "$T/scripts/reader.sh" <<'EOF'
STATE_DIR="/var/lib/example"
GATE_FILE="${STATE_DIR}/my-gate-state.json"
G="$(jq -r '.approvd // empty' "$GATE_FILE")"
EOF
run "$T"
[ "$RC" -eq 1 ] && echo "$OUT" | grep -q "my-gate-state.json" \
	&& ok "A13 \${VAR_DIR}/-composed artifact is discovered and checked" \
	|| bad "A13 var-dir discovery (rc=$RC): $OUT"

# ---- A14: which named-callback declaration forms are actually followed -----
# Pins the limit docs/FIELD_CONTRACTS.md states, so the doc cannot drift from
# behaviour. Block bodies are followed; a concise-body arrow is not, because
# the body extractor needs a `{`. Asserting the NEGATIVE too is deliberate: a
# documented gap that quietly closes is fine, but a documented gap that is
# actually wider than claimed is how a checker over-promises.
for form in 'var f = (x) => x.bad;|no' \
            'var f = x => x.bad;|no' \
            'var f = (x) => { return x.bad; };|yes' \
            'var f = x => { return x.bad; };|yes' \
            'function f(x) { return x.bad; }|yes'; do
	decl="${form%|*}"
	want="${form#*|}"
	new_fixture "$T"
	cat > "$T/public/assets/app.js" <<EOF
(function () {
	${decl}
	async function load() {
		var res = await fetch("/api/thing.json", { cache: "no-store" });
		var data = await res.json();
		var list = data.list || [];
		document.title = list.map(f).join("");
	}
	load();
})();
EOF
	run "$T"
	if echo "$OUT" | grep -q "\.bad"; then got=yes; else got=no; fi
	[ "$got" = "$want" ] \
		&& ok "A14 [$decl] followed=$got (as documented)" \
		|| bad "A14 [$decl] followed=$got, documented $want"
done

# ---------------------------------------------------------------------------
# A'. The rebuilt site's JS (site/assets/js/) — JSON Pointer reads
# ---------------------------------------------------------------------------
# The new site reads a feed through a name (fetchFeed("thing")) and then by
# JSON Pointer strings ("/list/0/gamma", readPointer(doc, "/alpha")), not by
# fetch() + property access. So the checker must (1) read site/assets/js/ at
# all, and (2) take every non-numeric pointer segment as a field name. The
# feeds a pointer may belong to are the /api/*.json paths named in that same
# directory (feed-urls.js), so nothing is listed twice.
add_site_js() {
	local t="$1" pointer="$2"
	mkdir -p "$t/site/assets/js"
	cat > "$t/site/assets/js/feed-urls.js" <<'EOF'
export const FEED_URLS = Object.freeze({
  thing: "/api/thing.json",
});
EOF
	cat > "$t/site/assets/js/format.js" <<EOF
import { readPointer } from "./feed-client.js";
export const INPUTS = Object.freeze(["/alpha", "/list/0/gamma"]);
export function readValue(doc) {
  return readPointer(doc, "${pointer}");
}
EOF
}

# ---- A15: unknown pointer segment in site/assets/js -> CRITICAL -------------
new_fixture "$T"
add_site_js "$T" "/alfa"
run "$T"
[ "$RC" -eq 1 ] && echo "$OUT" | grep -q "^CRITICAL" \
	&& echo "$OUT" | grep -q "site/assets/js/format.js:4" && echo "$OUT" | grep -q "\.alfa" \
	&& ok "A15 unknown JSON Pointer segment in site/assets/js -> CRITICAL + exit 1" \
	|| bad "A15 unknown pointer (rc=$RC): $OUT"

# ---- A16: known pointers (nested, numeric index) pass ----------------------
new_fixture "$T"
add_site_js "$T" "/list/0/gamma"
run "$T" --strict
[ "$RC" -eq 0 ] && echo "$OUT" | grep -q "CRITICAL=0 HIGH=0 LOW=0" \
	&& ok "A16 known pointers pass; a numeric segment is an index, not a name" \
	|| bad "A16 known pointers (rc=$RC): $OUT"

# ---- A17: the wrong NESTED segment is caught, the right ones around it not ---
new_fixture "$T"
add_site_js "$T" "/list/0/gama"
run "$T"
[ "$RC" -eq 1 ] && echo "$OUT" | grep -q "\.gama" && ! echo "$OUT" | grep -q "\.list " \
	&& ok "A17 each pointer segment is checked (/list/0/gama flags gama only)" \
	|| bad "A17 nested segment (rc=$RC): $OUT"

# ---- A18: URLs, trailing-slash paths and comments are not pointers ---------
new_fixture "$T"
add_site_js "$T" "/alpha"
cat >> "$T/site/assets/js/format.js" <<'EOF'
export const PAGE = "/journal/";
export const FILE = "/api/thing.json";
// readPointer(doc, "/alfa") used to sit here
/* "/alfa" */
EOF
run "$T" --strict
[ "$RC" -eq 0 ] \
	&& ok "A18 page paths, /api/ URLs and commented-out pointers are not read as pointers" \
	|| bad "A18 non-pointer strings (rc=$RC): $OUT"

# ---- A19: no feed named in site/assets/js -> nothing to bind to -> stop -----
# Safe side (§5.3): a pointer that cannot be tied to any feed is a finding,
# not a pass.
new_fixture "$T"
add_site_js "$T" "/alpha"
rm "$T/site/assets/js/feed-urls.js"
run "$T"
[ "$RC" -eq 1 ] && echo "$OUT" | grep -q "^CRITICAL" \
	&& ok "A19 pointers with no feed named in site/assets/js are not passed silently" \
	|| bad "A19 unbound pointers (rc=$RC): $OUT"

# ---- A20: a waiver for the feed excuses the pointer segment ----------------
new_fixture "$T"
add_site_js "$T" "/alfa"
mkdir -p "$T/tests/field-contracts"
echo 'thing.json alfa  # test waiver: defined outside this repo' > "$T/tests/field-contracts/waivers.txt"
run "$T" --strict
[ "$RC" -eq 0 ] \
	&& ok "A20 a justified waiver excuses a pointer segment" \
	|| bad "A20 pointer waiver (rc=$RC): $OUT"

# ---- A21: fetch()-style property reads in site/assets/js are read too -------
new_fixture "$T"
add_site_js "$T" "/alpha"
cat > "$T/site/assets/js/i18n.js" <<'EOF'
async function load() {
	var res = await fetch("/api/thing.json", { cache: "no-store" });
	var data = await res.json();
	document.title = (data.alfa || "-");
}
EOF
run "$T"
[ "$RC" -eq 1 ] && echo "$OUT" | grep -q "site/assets/js/i18n.js" && echo "$OUT" | grep -q "\.alfa" \
	&& ok "A21 site/assets/js is a place the fetch()-callback reader scans" \
	|| bad "A21 site/assets/js fetch reader (rc=$RC): $OUT"

# ---------------------------------------------------------------------------
# A''. Dot-access reads in site/assets/js (SITE_JS_FEED_READERS)
# ---------------------------------------------------------------------------
# site_js_property_findings() is a pure function over (text, table, vocabulary),
# so these cases call it directly with a table of their own. The real table is
# exercised against the real repo in B1 and B6-B9.
cat > "$BASE/harness.py" <<'PYEOF'
import importlib.util, json, os, sys
spec = importlib.util.spec_from_file_location("fc", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
d = json.load(sys.stdin)
root = "/virtual/js"
text = {os.path.join(root, r): m.strip_js_comments(t) for r, t in d["files"].items()}
vocab = {a: set(v) for a, v in d["vocab"].items()}
arts = {a: {} for a in vocab}
unreadable = {os.path.join(root, r) for r in d.get("unreadable", [])}
table = {k: tuple(v) for k, v in d["table"].items()}
for cls, rel, off, key, feeds in m.site_js_property_findings(
        text, unreadable, table, root, arts, vocab, set()):
    path = os.path.join(root, rel)
    print(cls, rel, text[path].count("\n", 0, off) + 1, key)
PYEOF

# harness <json> -> OUT (one finding per line); HCHECK picks the checker under test
HCHECK="$CHECKER"
harness() { OUT="$(printf '%s' "$1" | python3 -I "$BASE/harness.py" "$HCHECK" 2>&1)"; }

VOCAB_JSON='"vocab": {"validator.json": ["startTime", "endTime", "list"]}'
ONE_TABLE='"table": {"a.js": ["validator.json"]}'

check_a() {
	harness '{"files": {"a.js": "export function f(validator) {\n  return validator.startTime;\n}\n"}, '"$ONE_TABLE"', '"$VOCAB_JSON"'}'
	[ -z "$OUT" ] && ok "A22 (A) a read of a name in the feed vocabulary -> no finding" \
		|| bad "A22 known dot read: $OUT"
}
check_b() {
	harness '{"files": {"a.js": "export function f(validator) {\n  return validator.startTimee;\n}\n"}, '"$ONE_TABLE"', '"$VOCAB_JSON"'}'
	[ "$OUT" = "site_property a.js 2 startTimee" ] && ok "A23 (B) a misspelled dot read -> HIGH at file:line name" \
		|| bad "A23 misspelled dot read: $OUT"
}
check_c() {
	harness '{"files": {"a.js": "export const X = 1;\n", "b.js": "export const Y = 2;\n"}, '"$ONE_TABLE"', '"$VOCAB_JSON"'}'
	[ "$OUT" = "site_unclassified b.js 1 b.js" ] && ok "A24 (C) a file missing from the table -> HIGH" \
		|| bad "A24 unclassified file: $OUT"
}
check_d() {
	harness '{"files": {"a.js": "const own = { made: 1, sh };\nconst r = list.map((x) => x.startTime);\nconst z = own.made + own.sh; // v.nope\n/* v.nope2 */\nconst s = \"v.nope3 and .nope4\";\nconst t = `v.nope5 ${own.made}`;\nimport * as ns from \"./x.js\";\nns.whatever;\n"}, '"$ONE_TABLE"', '"$VOCAB_JSON"'}'
	[ -z "$OUT" ] && ok "A25 (D) calls, the part's own keys (incl. shorthand), comments, strings, namespace reads -> no finding" \
		|| bad "A25 excluded forms: $OUT"
}
check_f() {
	harness '{"files": {"a.js": "el.textContent = 1;\nel.dataset;\nconst id = globalThis.setInterval;\nglobalThis.clearInterval(1);\nconst k = { keyA, keyB: 1 };\nk.keyA;\nk.keyB;\n"}, '"$ONE_TABLE"', '"$VOCAB_JSON"'}'
	[ -z "$OUT" ] && ok "A26 (F) host names and a shorthand-built key are not feed reads" \
		|| bad "A26 host names / shorthand key: $OUT"
}
check_h() {
	harness '{"files": {"a.js": "const s = `${validator.startTimee} and validator.zzz`;\n"}, '"$ONE_TABLE"', '"$VOCAB_JSON"'}'
	[ "$OUT" = "site_property a.js 1 startTimee" ] && ok "A27 code inside a template placeholder is read; the template text is not" \
		|| bad "A27 template literal: $OUT"
}
check_gates() {
	harness '{"files": {"a.js": "v.startTime;\n"}, "table": {"a.js": ["nope.json"]}, '"$VOCAB_JSON"'}'
	echo "$OUT" | grep -q "^site_feed_gate a.js 1 nope.json" && echo "$OUT" | grep -q "^site_property a.js 1 startTime" \
		&& ok "A28 a table feed name that is not an artifact -> HIGH (and its reads are HIGH)" \
		|| bad "A28 unknown feed name: $OUT"
	harness '{"files": {"a.js": "v.startTime;\nv.endTime;\n"}, "table": {"a.js": ["validator.json"]}, "vocab": {"validator.json": []}}'
	echo "$OUT" | grep -q "^site_feed_gate a.js 1 validator.json" && echo "$OUT" | grep -q "^site_property a.js 1 startTime" && echo "$OUT" | grep -q "^site_property a.js 2 endTime" \
		&& ok "A29 a feed with an empty vocabulary -> every read of the file is HIGH" \
		|| bad "A29 empty vocabulary: $OUT"
	harness '{"files": {"a.js": ""}, '"$ONE_TABLE"', '"$VOCAB_JSON"', "unreadable": ["a.js"]}'
	[ "$OUT" = "site_unreadable a.js 1 a.js" ] && ok "A30 an unreadable file -> HIGH" \
		|| bad "A30 unreadable file: $OUT"
}
check_a; check_b; check_c; check_d; check_f; check_h; check_gates

# ---- A31: the CLI reads an unreadable site JS file as HIGH ------------------
new_fixture "$T"
add_site_js "$T" "/alpha"
chmod 000 "$T/site/assets/js/format.js"
run "$T"
chmod 644 "$T/site/assets/js/format.js"
[ "$RC" -eq 1 ] && echo "$OUT" | grep -q "^HIGH  site/assets/js/format.js" \
	&& ok "A31 an unreadable file under site/assets/js is a HIGH finding on the CLI" \
	|| bad "A31 unreadable on the CLI (rc=$RC): $OUT"

# ---------------------------------------------------------------------------
# B. Mutation tests against a copy of THIS repo
# ---------------------------------------------------------------------------
MIRROR="$BASE/mirror"
mkdir -p "$MIRROR/public"
cp -R "${REPO_ROOT}/scripts" "$MIRROR/scripts"
cp -R "${REPO_ROOT}/public/api" "$MIRROR/public/api"
mkdir -p "$MIRROR/public/assets"
# .js only, and never the vendored bundles (huge, and not our contract).
find "${REPO_ROOT}/public/assets" -maxdepth 1 -name '*.js' ! -name '*.min.js' \
	-exec cp {} "$MIRROR/public/assets/" \;
mkdir -p "$MIRROR/site/assets"
cp -R "${REPO_ROOT}/site/assets/js" "$MIRROR/site/assets/js"

restore_mirror() {
	cp "${REPO_ROOT}/scripts/gen-anchor-source.sh" "$MIRROR/scripts/gen-anchor-source.sh"
	cp "${REPO_ROOT}/scripts/gen-cycle-history.sh" "$MIRROR/scripts/gen-cycle-history.sh"
	cp "${REPO_ROOT}/site/assets/js/incidents-model.js" "$MIRROR/site/assets/js/incidents-model.js"
	cp "${REPO_ROOT}/site/assets/js/derived-values.js" "$MIRROR/site/assets/js/derived-values.js"
}

# ---- B1: the repo as it stands is clean ------------------------------------
run "$MIRROR" --strict
[ "$RC" -eq 0 ] \
	&& ok "B1 repo mirror is clean under --strict" \
	|| bad "B1 repo mirror not clean (rc=$RC): $OUT"

# ---- B2: reintroduce the exact 2026-08-04 anchor-history bug ---------------
restore_mirror
sed -i.bak "s|'\.dag_root_hash // \"\"'|'.dag_root // .dag_root_computed // \"\"'|" \
	"$MIRROR/scripts/gen-anchor-source.sh"
if ! grep -q "dag_root //" "$MIRROR/scripts/gen-anchor-source.sh"; then
	bad "B2 setup: could not reintroduce the 2026-08-04 read shape"
else
	run "$MIRROR"
	[ "$RC" -eq 1 ] \
		&& echo "$OUT" | grep -q "^CRITICAL" \
		&& echo "$OUT" | grep -q "artifact : anchor-history.jsonl" \
		&& echo "$OUT" | grep -q "\.dag_root " \
		&& ok "B2 the 2026-08-04 anchor-history bug is caught as CRITICAL" \
		|| bad "B2 anchor-history mutation (rc=$RC): $OUT"
fi

# ---- B3: regress today's gen-cycle-history fix -----------------------------
restore_mirror
sed -i.bak 's|\.detectionDate >= \$c\.start_iso|.date >= $c.start_iso|g' \
	"$MIRROR/scripts/gen-cycle-history.sh"
run "$MIRROR"
[ "$RC" -eq 1 ] && echo "$OUT" | grep -q "artifact : incidents.json" \
	&& ok "B3 gen-cycle-history .detectionDate -> .date regression is caught" \
	|| bad "B3 cycle-history mutation (rc=$RC): $OUT"

# ---- B4: regress today's incidents page fix (now in site/assets/js/incidents-model.js) ----------------------------------
restore_mirror
sed -i.bak 's|incident\.detectionDate|incident.detectionDatee|g' "$MIRROR/site/assets/js/incidents-model.js"
run "$MIRROR"
[ "$RC" -eq 1 ] && echo "$OUT" | grep -q "HIGH  site/assets/js/incidents-model.js" && echo "$OUT" | grep -q "\.detectionDatee" \
	&& ok "B4 incidents-model.js detectionDate misread is caught" \
	|| bad "B4 incidents-model.js mutation (rc=$RC): $OUT"

# ---- B5: a misspelled pointer in the real derived-values.js is caught ------
restore_mirror
sed -i.bak 's|"/endTime"|"/endTimee"|' "$MIRROR/site/assets/js/derived-values.js"
run "$MIRROR"
[ "$RC" -eq 1 ] && echo "$OUT" | grep -q "site/assets/js/derived-values.js" && echo "$OUT" | grep -q "\.endTimee" \
	&& ok "B5 a misspelled JSON Pointer in site/assets/js/derived-values.js is caught" \
	|| bad "B5 derived-values pointer mutation (rc=$RC): $OUT"

# ---- B6: a misspelled dot read in the real derived-values.js is caught -----
restore_mirror
sed -i.bak 's|validator\.startTime)|validator.startTimee)|' "$MIRROR/site/assets/js/derived-values.js"
run "$MIRROR"
[ "$RC" -eq 1 ] && echo "$OUT" | grep -qE "^HIGH  site/assets/js/derived-values.js:[0-9]+" && echo "$OUT" | grep -q "\.startTimee " \
	&& ok "B6 a misspelled dot read in site/assets/js/derived-values.js is a HIGH" \
	|| bad "B6 derived-values dot mutation (rc=$RC): $OUT"

# ---- B7: a new part that is not in SITE_JS_FEED_READERS is a HIGH ----------
restore_mirror
echo 'export const NEW_PART = 1;' > "$MIRROR/site/assets/js/new-part.js"
run "$MIRROR"
[ "$RC" -eq 1 ] && echo "$OUT" | grep -q "HIGH  site/assets/js/new-part.js" \
	&& ok "B7 a site/assets/js file missing from the table is a HIGH" \
	|| bad "B7 unclassified new part (rc=$RC): $OUT"
rm -f "$MIRROR/site/assets/js/new-part.js"

# ---- B8: break-to-prove — each rule removed turns its case red -------------
# A checker copy with one rule taken out must FAIL the case that claims the rule.
mutant_checker() { # <name> <text to replace> <replacement>
	python3 - "$CHECKER" "$BASE/mutant-$1.py" "$2" "$3" <<'PYEOF'
import sys
src = open(sys.argv[1]).read()
assert sys.argv[3] in src, "mutation target not found"
open(sys.argv[2], "w").write(src.replace(sys.argv[3], sys.argv[4], 1))
PYEOF
}
expect_red() { # <label> <case function> <mutant file>
	local before=$FAIL
	HCHECK="$3"
	"$2" >/dev/null 2>&1
	HCHECK="$CHECKER"
	if echo "$OUT" | grep -q "Traceback"; then
		bad "B8 $1: the mutant crashed instead of failing the case"
	elif [ "$FAIL" -gt "$before" ]; then
		FAIL=$before
		ok "B8 $1: the case goes red without the rule"
	else
		bad "B8 $1: the case stayed green without the rule"
	fi
}
mutant_checker unclassified 'found.append(("site_unclassified", rel, 0, rel, ()))' 'pass'
expect_red "rule 2 (unclassified file) removed -> (C)" check_c "$BASE/mutant-unclassified.py"
mutant_checker property 'found.append(("site_property", rel, offset, name, feeds))' 'pass'
expect_red "rule 3 (name against vocabulary) removed -> (B)" check_b "$BASE/mutant-property.py"
mutant_checker host '"textContent", "dataset", "setInterval", "clearInterval"' '"textContent", "setInterval", "clearInterval"'
expect_red "JS_HOST_NAMES without dataset -> (F)" check_f "$BASE/mutant-host.py"
mutant_checker shorthand 'names.update(SHORTHAND_KEY_RE.findall(blank_js_strings(text)))' 'pass'
expect_red "shorthand keys not counted -> (F)" check_f "$BASE/mutant-shorthand.py"
mutant_checker gate 'found.append(("site_feed_gate", rel, 0, aid, feeds))' 'pass'
expect_red "feed gate removed -> A28/A29" check_gates "$BASE/mutant-gate.py"

# ---- B9: the real live-status.js read fails without dataset in JS_HOST_NAMES -
restore_mirror
OUT="$(python3 "$BASE/mutant-host.py" --repo="$MIRROR" 2>&1)"; RC=$?
[ "$RC" -eq 1 ] && echo "$OUT" | grep -q "site/assets/js/live-status.js" && echo "$OUT" | grep -q "\.dataset " \
	&& ok "B9 live-status.js's .dataset read is HIGH once dataset leaves JS_HOST_NAMES" \
	|| bad "B9 live-status host mutation (rc=$RC): $OUT"

# ---- B10: the real journal-view.js .ownerDocument read fails without ownerDocument
restore_mirror
mutant_checker owner '"clearInterval",
                 "ownerDocument", "location"}' '"clearInterval", "location"}'
OUT="$(python3 "$BASE/mutant-owner.py" --repo="$MIRROR" 2>&1)"; RC=$?
[ "$RC" -eq 1 ] && echo "$OUT" | grep -q "site/assets/js/journal-view.js" && echo "$OUT" | grep -q "\.ownerDocument " \
	&& ok "B10 journal-view.js's .ownerDocument read is HIGH once ownerDocument leaves JS_HOST_NAMES" \
	|| bad "B10 ownerDocument host mutation (rc=$RC): $OUT"

# ---- B10b: the real peer-map.js .location read fails without location in JS_HOST_NAMES
restore_mirror
mutant_checker location '"ownerDocument", "location"}' '"ownerDocument"}'
OUT="$(python3 "$BASE/mutant-location.py" --repo="$MIRROR" 2>&1)"; RC=$?
[ "$RC" -eq 1 ] && echo "$OUT" | grep -q "site/assets/js/peer-map.js" && echo "$OUT" | grep -q "\.location " \
	&& ok "B10b peer-map.js's .location read is HIGH once location leaves JS_HOST_NAMES" \
	|| bad "B10b location host mutation (rc=$RC): $OUT"

# ---- B11: every real part has its row — dropping one row from the table is HIGH
restore_mirror
mutant_checker row '    "parallax.js": (),
' ''
OUT="$(python3 "$BASE/mutant-row.py" --repo="$MIRROR" 2>&1)"; RC=$?
[ "$RC" -eq 1 ] && echo "$OUT" | grep -q "HIGH  site/assets/js/parallax.js" \
	&& ok "B11 a real part whose row is dropped from the table is HIGH" \
	|| bad "B11 dropped-row mutation (rc=$RC): $OUT"

restore_mirror

# ---------------------------------------------------------------------------
echo
# Format required by tests/run-all-tests.sh's summary extractor
# (`^(test-.*summary:|RESULTS:|Ran [0-9]+ tests? in)`). Anything else makes the
# aggregator print this suite as an empty "PASS ()" and the case counts vanish
# from CI output — the suite still gates, but silently.
t_summary field-contracts || exit 1
exit 0
