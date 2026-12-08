#!/usr/bin/env bash
# tests/safe-broadcast/sb-harness.sh — shared hermetic harness for the
# bin/safe-broadcast profile suites (sourced; NOT a suite itself — its name
# does not match the runner's test-*.sh glob).
#
# CHAIN: none. Every network-facing binary the wrapper calls is a stub on
#        PATH: `proton` (chain:set / chain:info / transaction:push) and `curl`
#        (history lookups, health probe). The stubs only print canned JSON and
#        append one line per call to a call log. sbh_init refuses to continue
#        unless `command -v proton` and `command -v curl` resolve to the stubs,
#        and HOME is a throwaway fixture directory holding no key, so even a
#        mis-resolved real proton-cli would have nothing to sign with.
#
# What it provides
#   sbh_init                  build $SBH_T (fixtures, stubs, HOME, config)
#   sbh_tree <dir> <wrapper> [<profiles.json>]
#                             lay out a minimal repo tree (bin/, scripts/lib/,
#                             config/) so a wrapper copy resolves the library
#                             and a FIXTURE profile file relative to itself
#                             (the library has no env var for its file path)
#   sbh_token <json|''>       fresh operator token with that content
#   sbh_ahr_stub_lib <file>   write the STUB of scripts/lib/anchor-history-read.sh
#                             (the T1 library: the 4 functions the wrapper
#                             calls + AHR_INDEX_MAX_LAG_BLOCKS). sbh_tree
#                             always installs it; the real library is never
#                             copied into a test tree
#   sbh_reset                 clean state for the next scenario: pristine
#                             proton-cli.json, empty audit/call logs, no
#                             history delays, empty $SBH_AHR_DIR, chain:info
#                             counter and saved push argument gone (set
#                             token/delays AFTER this)
#   sbh_run <name> <stdin> <wrapper> [VAR=value ...] -- <args ...>
#                             run one scenario; leaves SBH_RC and the files
#                             $SBH_T/out, err, audit.log, calls.log behind
#   sbh_block <name>          the normalized, comparable record of the last
#                             run (rc, stdout, stderr, audit log, call log)
#
# Stub controls (environment of one sbh_run)
#   STUB_CHAIN_ID=<hex>       chain:info answers this chain_id (default: the
#                             real id of the chain the fixture config's
#                             currentChain names — proton / proton-test)
#   STUB_CHAIN_INFO_RAW=<s>   chain:info prints <s> verbatim (every call)
#   STUB_HEAD_TIME=<s>        chain:info's head_block_time string (default:
#                             now, ".500" fraction); STUB_LIB_TIME likewise
#                             last_irreversible_block_time (default: now - 170 s,
#                             ".000"). STUB_OMIT_LIB=1 / STUB_OMIT_HEAD_TIME=1
#                             leave that key out
#   STUB_HEAD_TIME_2 / STUB_LIB_TIME_2 / STUB_CHAIN_ID_2 /
#   STUB_OMIT_LIB_2 / STUB_OMIT_HEAD_TIME_2 / STUB_CHAIN_INFO_RAW_2
#                             the same, for the 2nd and later chain:info call
#                             only (the count lives in $SBH_T/chaininfo.count)
#   STUB_CHAINSET_RC=<n>      chain:set exits <n>
#   STUB_CHAINSET_NOWRITE=1   chain:set does not update currentChain
#   STUB_PUSH_MODE=processed|processed_soft|idfield|idonly|noid|crash|
#                  reject_assert|reject_assert_ansi|reject_net|dup|
#                  dump_then_assert|abort|garbage|dup_assert|
#                  assert_with_signal|idonly_with_dump|abi_line_then_processed
#                             what transaction:push prints (stdout, rc 0 —
#                             the real CLI exits 0 even when the push fails);
#                             only `crash` differs: one stderr line, rc 1
#                             (it was called `fail` before the guard). The
#                             stub saves its push argument in
#                             $SBH_T/push-arg.json (overwritten per call)
#   STUB_KEYLIST_MODE=open|locked|no_keys|prompt|rc2
#                             what `proton key:list` answers (default open: 2
#                             public keys, rc 0). locked = a password prompt on
#                             stderr and no keys, rc 0 (the way a locked
#                             keystore ends on a closed stdin); no_keys = rc 0
#                             and nothing; prompt = keys AND a prompt; rc2 = a
#                             failure. key:list is logged to $SBH_T/keylist.calls
#                             and NOT to calls.log: the wrapper's keystore probe
#                             is not part of the call order the equivalence
#                             golden pins, and "nothing was called" checks read
#                             both files
#   STUB_HEALTH_FAIL=1        <base>/v2/health fails
#   $SBH_T/health/<host>.json  body <base>/v2/health answers for that host
#                             (default: healthy — all OK, head 1000, indexed 998)
#   STUB_CHAININFO_REPOINT=1  after answering chain:info, add an `endpoints`
#                             override to a clone host (simulates the config
#                             being edited while the prompt is on screen)
#   History fixtures: $SBH_T/hist/v1/<txid>.json (POST /v1/history/
#   get_transaction), $SBH_T/hist/v2/<txid>.json (GET /v2/history/
#   get_transaction?id=), $SBH_T/hist/delay/<txid> = number of lookups that
#   answer "not found" first.

# The guard remembers the HOME it was loaded under, so it is sourced here, before
# sbh_init points HOME at the fixture directory.
# shellcheck source=tests/lib/tmpdir-guard.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd)/tmpdir-guard.sh"

# shellcheck disable=SC2034  # these constants are used by the suites that source this file
SBH_TXID="f00d0000f00d0000f00d0000f00d0000f00d0000f00d0000f00d0000f00d0000"
SBH_XPR_MAIN_CID="384da888112027f0321850a169f737c33e53b388aad48b5adace4bab97f437e0"
SBH_XPR_TEST_CID="71ee83bcf52142d61019d95f9cc5427ba6a0d7ff8accd9e2088ae2abeaf3d3dd"
SBH_FAKE_ANCHOR_ACCOUNT="fakeanchor12"
SBH_FAKE_ANCHOR_SINK="fakesink1"
SBH_R16="1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef"
SBH_CYCLE2="$(printf 'aaaa2222%.0s' 1 2 3 4 5 6 7 8)"
SBH_CYCLE4="$(printf 'bbbb4444%.0s' 1 2 3 4 5 6 7 8)"
SBH_UPD_SAME="$(printf 'cccc5555%.0s' 1 2 3 4 5 6 7 8)"
SBH_UPD_DIFF="$(printf 'dddd6666%.0s' 1 2 3 4 5 6 7 8)"
SBH_NOACT="$(printf 'eeee7777%.0s' 1 2 3 4 5 6 7 8)"
SBH_ZERO="0000000000000000000000000000000000000000000000000000000000000000"
SBH_V2SHAPE="$(printf 'ffff8888%.0s' 1 2 3 4 5 6 7 8)"

# The proton-cli config path, exactly as conf/env-paths derive it (the same
# rule bin/safe-broadcast uses).
sbh_cfg_path() {
	case "$(uname -s)" in
		Darwin) printf '%s' "$HOME/Library/Preferences/@proton/cli-nodejs/proton-cli.json" ;;
		*)      printf '%s' "${XDG_CONFIG_HOME:-$HOME/.config}/@proton/cli-nodejs/proton-cli.json" ;;
	esac
}

sbh_init() {
	# The temp dir comes from the one guard (tests/lib/tmpdir-guard.sh): never
	# `mktemp -t` (it ignores $TMPDIR, which a sandbox refuses), and an empty path
	# stops the suite — an empty SBH_T once became `cd ""` = the current directory,
	# and the EXIT trap deleted the worktree the suite was started from
	# (2026-12-07, inside safe-run).
	SBH_T="$(tg_make_tmpdir sbh)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
	mkdir -p "$SBH_T/stub" "$SBH_T/home" "$SBH_T/hist/v1" "$SBH_T/hist/v2" "$SBH_T/hist/delay" "$SBH_T/health" "$SBH_T/ahr"
	export SBH_T
	export SBH_AHR_DIR="$SBH_T/ahr"
	export SBH_CALLS="$SBH_T/calls.log"
	export FYD_BROADCAST_TOKEN_FILE="$SBH_T/token"
	export FYD_BROADCAST_AUDIT_LOG="$SBH_T/audit.log"
	export HOME="$SBH_T/home"
	unset XDG_CONFIG_HOME FYD_A_CHAIN_PROFILE_MAINNET FYD_A_CHAIN_PROFILE_TESTNET \
		FYD_MAINNET_CHAIN_ID FYD_TESTNET_CHAIN_ID XPR_TESTNET_RPC FYD_SAFE_BROADCAST \
		FYD_SB_CONFIRM_ATTEMPTS FYD_SB_CONFIRM_INTERVAL

	# Pristine proton-cli.json: what `conf` persists on first run — the
	# compiled-in networks copied under `networks`, no `endpoints` override,
	# an EMPTY privateKeys list (there is no key anywhere in this harness).
	cat > "$SBH_T/proton-cli.pristine.json" <<'JSON'
{"privateKeys":[],"tryKeychain":false,"isLocked":false,
 "networks":[
  {"chain":"proton","endpoints":["https://rpc.api.mainnet.metalx.com","https://proton.cryptolions.io","https://proton.eosusa.io"]},
  {"chain":"proton-test","endpoints":["https://rpc.api.testnet.metalx.com","https://proton-testnet.eoscafeblock.com","https://test.proton.eosusa.io"]}],
 "currentChain":"proton-test"}
JSON

	# ---- stub: proton ----
	cat > "$SBH_T/stub/proton" <<'STUB'
#!/usr/bin/env bash
# Test stub for proton-cli (tests/safe-broadcast/sb-harness.sh). Never signs.
cfg() {
	case "$(uname -s)" in
		Darwin) printf '%s' "$HOME/Library/Preferences/@proton/cli-nodejs/proton-cli.json" ;;
		*)      printf '%s' "${XDG_CONFIG_HOME:-$HOME/.config}/@proton/cli-nodejs/proton-cli.json" ;;
	esac
}
case "$1" in
	chain:set)
		echo "proton chain:set $2" >> "$SBH_CALLS"
		[ "${STUB_CHAINSET_RC:-0}" = "0" ] || exit "$STUB_CHAINSET_RC"
		c="$(cfg)"
		if [ "${STUB_CHAINSET_NOWRITE:-0}" != "1" ] && [ -f "$c" ]; then
			t="$(mktemp)"; jq --arg c "$2" '.currentChain = $c' "$c" > "$t" && mv "$t" "$c"
		fi
		exit 0 ;;
	chain:info)
		echo "proton chain:info" >> "$SBH_CALLS"
		cnt="$SBH_T/chaininfo.count"; n=0; [ -f "$cnt" ] && n="$(cat "$cnt")"
		n=$((n + 1)); echo "$n" > "$cnt"
		# pick <NAME>: STUB_<NAME>_2 on the 2nd and later call when set, else STUB_<NAME>
		pick() {
			local v="STUB_$1" v2="STUB_$1_2"
			if [ "$n" -ge 2 ] && [ -n "${!v2:-}" ]; then printf '%s' "${!v2}"; else printf '%s' "${!v:-}"; fi
		}
		raw="$(pick CHAIN_INFO_RAW)"
		if [ -n "$raw" ]; then printf '%s\n' "$raw"; exit 0; fi
		cid="$(pick CHAIN_ID)"
		if [ -z "$cid" ]; then
			cc="$(jq -r '.currentChain // empty' "$(cfg)" 2>/dev/null)"
			case "$cc" in
				proton) cid="384da888112027f0321850a169f737c33e53b388aad48b5adace4bab97f437e0" ;;
				*)      cid="71ee83bcf52142d61019d95f9cc5427ba6a0d7ff8accd9e2088ae2abeaf3d3dd" ;;
			esac
		fi
		ht="$(pick HEAD_TIME)"
		if [ -z "$ht" ]; then ht="$(jq -nr 'now | floor | todate | rtrimstr("Z")').500"; fi
		lt="$(pick LIB_TIME)"
		if [ -z "$lt" ]; then lt="$(jq -nr '(now | floor - 170) | todate | rtrimstr("Z")').000"; fi
		ol="$(pick OMIT_LIB)"; oh="$(pick OMIT_HEAD_TIME)"
		jq -nc --arg cid "$cid" --arg ht "$ht" --arg lt "$lt" --arg ol "$ol" --arg oh "$oh" \
			'{chain_id: $cid, head_block_num: 1}
			 + (if $oh == "1" then {} else {head_block_time: $ht} end)
			 + (if $ol == "1" then {} else {last_irreversible_block_time: $lt} end)'
		if [ "${STUB_CHAININFO_REPOINT:-0}" = "1" ]; then
			c="$(cfg)"; cc="$(jq -r '.currentChain' "$c")"
			t="$(mktemp)"; jq --arg c "$cc" '.endpoints = [{"chain": $c, "endpoints": ["https://xpr-clone.example.net"]}]' "$c" > "$t" && mv "$t" "$c"
		fi
		exit 0 ;;
	key:list)
		echo "proton key:list" >> "$SBH_T/keylist.calls"
		cat > /dev/null
		case "${STUB_KEYLIST_MODE:-open}" in
			open)    printf 'PUB_K1_6aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\nPUB_K1_7bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\n'; exit 0 ;;
			locked)  printf 'Enter Password: ' >&2; exit 0 ;;
			no_keys) exit 0 ;;
			prompt)  printf 'PUB_K1_6aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n'; printf 'Enter Password: ' >&2; exit 0 ;;
			rc2)     echo "Error: stub key:list failed" >&2; exit 2 ;;
		esac
		exit 99 ;;
	transaction:push)
		echo "proton transaction:push" >> "$SBH_CALLS"
		printf '%s' "$2" > "$SBH_T/push-arg.json"
		tx="f00d0000f00d0000f00d0000f00d0000f00d0000f00d0000f00d0000f00d0000"
		esc="$(printf '\033')"
		case "${STUB_PUSH_MODE:-processed}" in
			processed)      printf '{"transaction_id":"%s","processed":{"id":"%s","block_num":42,"receipt":{"status":"executed"}}}\n' "$tx" "$tx" ;;
			processed_soft) printf '{"transaction_id":"%s","processed":{"id":"%s","block_num":42,"receipt":{"status":"soft_fail"}}}\n' "$tx" "$tx" ;;
			idfield)        printf '{"id":"%s"}\n' "$tx" ;;
			idonly)         printf '{"transaction_id":"%s"}\n' "$tx" ;;
			noid)           printf '{}\n' ;;
			crash)          echo "Error: assertion failure with message: stub" >&2; exit 1 ;;
			reject_assert)  echo "Error: assertion failure with message: stub reject" ;;
			reject_assert_ansi)
				printf '%s[31mError: assertion failure with message: stub reject%s[39m\n' "$esc" "$esc"
				printf '%s[33mHint: stub hint%s[39m\n' "$esc" "$esc" ;;
			reject_net)     echo "Error: transaction net usage is too high: 128 > 0"; echo "Hint: stub net hint" ;;
			dup)            echo "Error: duplicate transaction $tx" ;;
			dump_then_assert)
				echo "FetchError: request to https://node.example failed, reason: socket hang up"
				echo "    at ClientRequest.<anonymous> (node_modules/x.js:1:1)"
				echo "Error: assertion failure with message: stub reject" ;;
			abort)          echo "AbortError: The user aborted a request."; echo "    at fetch (node_modules/x.js:1:1)" ;;
			garbage)        echo "Error: deadline exceeded" ;;
			# the next three exist to pin the ORDER of the classification rules:
			# one line that is allowed AND names a duplicate; one allowed line
			# that names an RPC failure; an id-only answer followed by a stack line
			dup_assert)     echo "Error: assertion failure with message: duplicate transaction" ;;
			assert_with_signal) echo "Error: assertion failure with message: socket hang up" ;;
			idonly_with_dump)
				printf '{"transaction_id":"%s"}\n' "$tx"
				echo "    at ClientRequest.<anonymous> (node_modules/x.js:1:1)" ;;
			# the 2026-12-07 shape: the CLI prints a line before its JSON, so the
			# receipt is executed but stdout is not exactly one JSON object
			abi_line_then_processed)
				echo "get abi for fakeanchor12"
				printf '{"transaction_id":"%s","processed":{"id":"%s","block_num":42,"receipt":{"status":"executed"}}}\n' "$tx" "$tx" ;;
		esac
		exit 0 ;;
	*)
		echo "proton $*" >> "$SBH_CALLS"
		exit 0 ;;
esac
STUB

	# ---- stub: curl ----
	cat > "$SBH_T/stub/curl" <<'STUB'
#!/usr/bin/env bash
# Test stub for curl (tests/safe-broadcast/sb-harness.sh). Offline.
method=GET; body=""; url=""; prev=""
for a in "$@"; do
	case "$prev" in
		-X) method="$a" ;;
		-d) body="$a"; [ "$method" = "GET" ] && method=POST ;;
	esac
	case "$a" in https://*|http://*) url="$a" ;; esac
	prev="$a"
done
# full argv too: headers / flags are part of the request being pinned
echo "curl $method $url $body | argv: $*" >> "$SBH_CALLS"
serve() { # <id> <dir>
	local id="$1" d="$2" n
	if [ -f "$SBH_T/hist/delay/$id" ]; then
		n="$(cat "$SBH_T/hist/delay/$id")"
		if [ "$n" -gt 0 ]; then echo $((n - 1)) > "$SBH_T/hist/delay/$id"; return 1; fi
	fi
	[ -f "$SBH_T/hist/$d/$id.json" ] || return 1
	cat "$SBH_T/hist/$d/$id.json"
}
case "$url" in
	*/v1/history/get_transaction)
		id="$(printf '%s' "$body" | grep -oE '"id":"[a-f0-9]{64}"' | grep -oE '[a-f0-9]{64}')"
		serve "$id" v1 || echo '{}'
		exit 0 ;;
	*/v2/history/get_transaction\?id=*)
		id="${url##*id=}"
		serve "$id" v2 || exit 22
		exit 0 ;;
	*/v2/health)
		[ "${STUB_HEALTH_FAIL:-0}" = "1" ] && exit 7
		h="${url#https://}"; h="${h%%/*}"
		if [ -f "$SBH_T/health/$h.json" ]; then cat "$SBH_T/health/$h.json"; exit 0; fi
		echo '{"version":"3.3","health":[{"service":"RabbitMq","status":"OK"},{"service":"NodeosRPC","status":"OK","service_data":{"head_block_num":1000,"last_irreversible_block":1000}},{"service":"Elasticsearch","status":"OK","service_data":{"last_indexed_block":998,"total_indexed_blocks":998}}]}'
		exit 0 ;;
esac
echo '{}'
exit 0
STUB
	# ---- stub: mktemp ----
	# `mktemp -t <prefix>` on macOS ignores $TMPDIR and uses the user's own temp
	# dir, which a sandbox (safe-run, the only way to run a mutation) refuses — the
	# wrapper's push step could then never run there. Here `-t <prefix>` means
	# "<prefix> under $TMPDIR", as GNU mktemp does; a bare `mktemp` (the proton
	# stub's config rewrite) is a file under $TMPDIR too. Every other form is
	# passed on unchanged; with TMPDIR unset nothing is changed at all.
	cat > "$SBH_T/stub/mktemp" <<'STUB'
#!/usr/bin/env bash
# Test stub for mktemp (tests/safe-broadcast/sb-harness.sh).
args=()
if [ "$#" -eq 0 ] && [ -n "${TMPDIR:-}" ]; then args+=("${TMPDIR%/}/tmp.XXXXXX"); fi
while [ "$#" -gt 0 ]; do
	if [ "$1" = "-t" ] && [ "$#" -ge 2 ] && [ -n "${TMPDIR:-}" ]; then
		args+=("${TMPDIR%/}/$2"); shift 2; continue
	fi
	args+=("$1"); shift
done
exec /usr/bin/mktemp "${args[@]}"
STUB
	chmod +x "$SBH_T/stub/proton" "$SBH_T/stub/curl" "$SBH_T/stub/mktemp"
	export PATH="$SBH_T/stub:$PATH"
	if [ "$(command -v proton)" != "$SBH_T/stub/proton" ] || [ "$(command -v curl)" != "$SBH_T/stub/curl" ]; then
		echo "FATAL: proton/curl stubs are not first on PATH — refusing to run anything" >&2
		exit 1
	fi

	# PATH variants for "tool missing" scenarios. NOT the system dirs: macOS
	# ships /usr/bin/curl, and a real curl must never be reachable from a
	# test. A toolbox of symlinks to exactly the tools the wrapper uses, plus
	# ONE of the two stubs; the other binary is absent everywhere on PATH.
	mkdir -p "$SBH_T/toolbox" "$SBH_T/path-noproton" "$SBH_T/path-nocurl"
	local _t _p
	for _t in bash sh jq cat grep sed tr head tail awk cut sort uniq wc id uname mktemp date stat \
		sha256sum shasum dirname basename rm mv cp touch env printf ls mkdir timeout; do
		_p="$(command -v "$_t" 2>/dev/null)" || continue
		case "$_p" in /*) ln -s "$_p" "$SBH_T/toolbox/$_t" ;; esac
	done
	cp "$SBH_T/stub/curl" "$SBH_T/path-noproton/curl"
	cp "$SBH_T/stub/proton" "$SBH_T/path-nocurl/proton"
	# An `id` stub naming a user that does not exist: fyd_login_home then
	# yields the literal, relative, nonexistent "~zzsbnouser9", so the
	# audit-log FALLBACK path is unwritable without touching any real file.
	mkdir -p "$SBH_T/path-nouser"
	printf '#!/bin/sh\necho zzsbnouser9\n' > "$SBH_T/path-nouser/id"
	chmod +x "$SBH_T/path-nouser/id"
	SBH_PATH_NOUSER="$SBH_T/path-nouser:$SBH_T/stub:$SBH_T/toolbox"
	export SBH_PATH_NOUSER
	SBH_PATH_NOPROTON="$SBH_T/path-noproton:$SBH_T/toolbox"
	SBH_PATH_NOCURL="$SBH_T/path-nocurl:$SBH_T/toolbox"
	export SBH_PATH_NOPROTON SBH_PATH_NOCURL
	if PATH="$SBH_PATH_NOPROTON" command -v proton >/dev/null 2>&1 \
		|| PATH="$SBH_PATH_NOCURL" command -v curl >/dev/null 2>&1; then
		echo "FATAL: a tool-missing PATH still resolves proton/curl — refusing to run" >&2
		exit 1
	fi

	# ---- tx fixtures ----
	sbh_tx() { # <file> <account> <name> <data-json>
		printf '{"actions":[{"account":"%s","name":"%s","authorization":[{"actor":"%s","permission":"anchor"}],"data":%s}]}\n' \
			"$2" "$3" "$SBH_FAKE_ANCHOR_ACCOUNT" "$4" > "$SBH_T/$1"
	}
	sbh_tx tx-c3.json  eosio.token transfer '{"from":"'"$SBH_FAKE_ANCHOR_ACCOUNT"'","to":"'"$SBH_FAKE_ANCHOR_SINK"'","quantity":"0.0001 XPR","memo":"fya1c3-test"}'
	sbh_tx tx-c4.json  eosio.token transfer '{"from":"'"$SBH_FAKE_ANCHOR_ACCOUNT"'","to":"'"$SBH_FAKE_ANCHOR_SINK"'","quantity":"0.0001 XPR","memo":"fya1c4-test"}'
	sbh_tx tx-upd.json eosio       updateauth '{"account":"'"$SBH_FAKE_ANCHOR_ACCOUNT"'","permission":"anchor","parent":"active"}'
	sbh_tx tx-hex.json eosio.token transfer '"0011deadbeef"'
	echo '{}' > "$SBH_T/tx-empty.json"
	printf '{"dry_run":true,"target_chain":"mainnet-a","memo_prefix":"fya1c3"}\n' > "$SBH_T/dry-c3.json"
	printf '{"dry_run":true,"target_chain":"mainnet-a","memo_prefix":"fya1c4"}\n' > "$SBH_T/dry-c4.json"
	printf '{"dry_run":true,"target_chain":"testnet-a","memo_prefix":"fya1c3"}\n' > "$SBH_T/dry-wrongchain.json"
	printf '{"dry_run":true,"target_chain":"mainnet-a"}\n' > "$SBH_T/dry-noprefix.json"
	printf 'this is not json\n' > "$SBH_T/dry-text.txt"

	# ---- v1 (history plugin shape) evidence fixtures ----
	sbh_v1() { # <id> <traces-json-array> [extra-top-level-json-fields]
		printf '{"id":"%s","block_num":100,"traces":%s%s}\n' "$1" "$2" "${3:-}" > "$SBH_T/hist/v1/$1.json"
	}
	local tr_c3='{"act":{"account":"eosio.token","name":"transfer","data":{"memo":"fya1c3-test"}}}'
	local tr_c2='{"act":{"account":"eosio.token","name":"transfer","data":{"memo":"fya1c2-test"}}}'
	local tr_c4='{"act":{"account":"eosio.token","name":"transfer","data":{"memo":"fya1c4-test"}}}'
	sbh_v1 "$SBH_R16"    "[$tr_c3,$tr_c3]"
	sbh_v1 "$SBH_CYCLE2" "[$tr_c2,$tr_c2]"
	sbh_v1 "$SBH_CYCLE4" "[$tr_c4,$tr_c4,$tr_c4]"
	printf '{"id":"%s","block_num":5,"actions":[{"act":{"account":"eosio","name":"updateauth","data":{}}}]}\n' "$SBH_UPD_SAME" > "$SBH_T/hist/v1/$SBH_UPD_SAME.json"
	printf '{"id":"%s","block_num":6,"trx":{"trx":{"actions":[{"account":"eosio.token","name":"transfer","data":{"memo":"fya1c4-test"}}]}}}\n' "$SBH_UPD_DIFF" > "$SBH_T/hist/v1/$SBH_UPD_DIFF.json"
	printf '{"id":"%s","block_num":7,"traces":[],"trx":{"trx":{"actions":[]}}}\n' "$SBH_NOACT" > "$SBH_T/hist/v1/$SBH_NOACT.json"
	# A Hyperion-v2-SHAPED answer (trx_id + actions, no `id`) served on the v1
	# endpoint for a cycle-4 tx: the XPR default must NOT treat it as resolved.
	printf '{"trx_id":"%s","executed":true,"actions":[%s]}\n' "$SBH_V2SHAPE" "$tr_c4" > "$SBH_T/hist/v1/$SBH_V2SHAPE.json"
}

# sbh_ahr_stub_lib <dest-file> — write the STUB of scripts/lib/anchor-history-read.sh
# (the T1 library). It defines exactly what bin/safe-broadcast checks for after
# sourcing it: the four functions and AHR_INDEX_MAX_LAG_BLOCKS. Behaviour is
# driven by files in $SBH_AHR_DIR (see the header); counting is by file, so it
# stays right when the wrapper calls it inside $( ). The two time helpers
# really compute (jq fromdateiso8601 / todate, no `date`), with the accepted
# shapes of the T1 contract: YYYY-MM-DDTHH:MM:SS, an optional .<1-6 digits>,
# an optional Z; anything else is rc 3.
sbh_ahr_stub_lib() {
	cat > "$1" <<'LIB'
# STUB of scripts/lib/anchor-history-read.sh for tests/safe-broadcast.
AHR_INDEX_MAX_LAG_BLOCKS=30
ahr__bump() { # <name> — print the new call number of <name>
	local f="$SBH_AHR_DIR/$1.count" n=0
	[ -f "$f" ] && n="$(cat "$f")"
	n=$((n + 1)); echo "$n" > "$f"; printf '%s' "$n"
}
ahr__pick() { # <name> <n> <ext> — the per-call file, else the generic one, else nothing
	if [ -f "$SBH_AHR_DIR/$1.$2.$3" ]; then printf '%s' "$SBH_AHR_DIR/$1.$2.$3"
	elif [ -f "$SBH_AHR_DIR/$1.$3" ]; then printf '%s' "$SBH_AHR_DIR/$1.$3"; fi
}
ahr_find_cycle_anchor() {
	local n f rc=0 out
	n="$(ahr__bump find)"
	[ -n "${SBH_CALLS-}" ] && echo "ahr_find_cycle_anchor $1 $2 $3" >> "$SBH_CALLS"
	f="$(ahr__pick find "$n" rc)"; [ -n "$f" ] && rc="$(cat "$f")"
	out="$(ahr__pick find "$n" out)"
	if [ -n "$out" ]; then cat "$out"
	elif [ "$rc" = "0" ]; then
		echo '{"verdict":"clear","trx_id":null,"block_num":null,"timestamp":null,"scanned":4,"floor":"fya1c1"}'
	fi
	return "$rc"
}
ahr_index_fresh() {
	local n f rc=0
	n="$(ahr__bump fresh)"
	[ -n "${SBH_CALLS-}" ] && echo "ahr_index_fresh $1 $2" >> "$SBH_CALLS"
	f="$(ahr__pick fresh "$n" rc)"; [ -n "$f" ] && rc="$(cat "$f")"
	return "$rc"
}
ahr_utc_to_epoch() {
	jq -nr --arg s "${1:-}" '$s | if test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\\.[0-9]{1,6})?Z?$")
		then sub("\\.[0-9]+"; "") | sub("Z$"; "") | . + "Z" | fromdateiso8601
		else error("bad time") end' 2>/dev/null || return 3
}
ahr_epoch_to_utc() {
	jq -nr --arg s "${1:-}" '$s | if test("^[0-9]+$") then (tonumber | todate | rtrimstr("Z")) else error("bad epoch") end' 2>/dev/null || return 3
}
LIB
}

# sbh_tree <dir> <wrapper-source> [<profiles.json>] — minimal repo tree.
sbh_tree() {
	local d="$1" w="$2" cfg="${3:-}" root
	root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
	mkdir -p "$d/bin" "$d/scripts/lib" "$d/config"
	cp "$w" "$d/bin/safe-broadcast"
	chmod +x "$d/bin/safe-broadcast"
	cp "$root/scripts/lib/require-keystore-home.sh" "$root/scripts/lib/operator-paths.sh" "$root/scripts/lib/transition-work-dir.sh" "$d/scripts/lib/"
	[ -f "$root/scripts/lib/keystore-unlock-probe.sh" ] && cp "$root/scripts/lib/keystore-unlock-probe.sh" "$d/scripts/lib/"
	[ -f "$root/scripts/lib/a-chain-profile.sh" ] && cp "$root/scripts/lib/a-chain-profile.sh" "$d/scripts/lib/"
	[ -f "$root/scripts/lib/url-host.sh" ] && cp "$root/scripts/lib/url-host.sh" "$d/scripts/lib/"
	sbh_ahr_stub_lib "$d/scripts/lib/anchor-history-read.sh"
	cp "${cfg:-$root/config/a-chain-profiles.json}" "$d/config/a-chain-profiles.json"
}

sbh_token() { printf '%s' "$1" > "$FYD_BROADCAST_TOKEN_FILE"; }

sbh_reset() {
	local c
	c="$(sbh_cfg_path)"
	mkdir -p "$(dirname "$c")"
	cp "$SBH_T/proton-cli.pristine.json" "$c"
	: > "$SBH_T/audit.log"
	: > "$SBH_CALLS"
	rm -f "$SBH_T/hist/delay/"*
	# the guard stubs' state: the library stub's files, the chain:info call
	# counter and the saved push argument (guarded: never rm an empty path)
	if [ -n "${SBH_AHR_DIR-}" ] && [ -d "$SBH_AHR_DIR" ]; then rm -f "$SBH_AHR_DIR"/*; fi
	rm -f "$SBH_T/chaininfo.count" "$SBH_T/push-arg.json" "$SBH_T/keylist.calls"
}

# sbh_run <name> <stdin> <wrapper> [VAR=value ...] -- <args ...>
# The token is NOT reset here (callers set it with sbh_token right before).
sbh_run() {
	local stdin="$2" wrapper="$3"
	shift 3
	local envs=()
	while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do envs+=("$1"); shift; done
	[ "${1:-}" = "--" ] && shift
	(
		for e in ${envs[@]+"${envs[@]}"}; do export "${e?}"; done
		printf '%s' "$stdin" | bash "$wrapper" "$@"
	) > "$SBH_T/out" 2> "$SBH_T/err"
	SBH_RC=$?
}

# Normalize a file for comparison: temp root, timestamps, token age, invoker.
sbh_norm() {
	local lh
	lh="$(eval echo "~$(id -un)" 2>/dev/null || true)"
	sed -e "s#${SBH_T}#<T>#g" \
	    -e "s#${lh:-/nonexistent-login-home}#<LOGIN>#g" \
	    -e 's#[0-9]\{4\}-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z#<TS>#g' \
	    -e 's#token expired ([0-9]*s#token expired (<N>s#g' \
	    -e "s#invoker=[^	]*#invoker=<U>#g" "$1"
}

sbh_block() {
	printf '=== %s\nrc=%s\n--- stdout\n' "$1" "$SBH_RC"
	sbh_norm "$SBH_T/out"
	printf -- '--- stderr\n'
	sbh_norm "$SBH_T/err"
	printf -- '--- audit\n'
	sbh_norm "$SBH_T/audit.log"
	printf -- '--- calls\n'
	sbh_norm "$SBH_CALLS"
}
