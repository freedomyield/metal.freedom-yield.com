#!/usr/bin/env bash
# tests/vps-bootstrap/test-vps-bootstrap-staking-dir.sh — proves that
# scripts/vps-bootstrap.sh step_metalgo looks for the staker keys where compose
# ACTUALLY mounts metalgo's /data, and refuses to start metalgo when it cannot
# tell where that is.
#
# Why this exists: step_metalgo used to test a hardcoded
# /var/lib/docker/volumes/metalgo_data/_data/staking. Compose never mounts that
# path (the volume is <project>_metalgo_data, and the project name differs
# between the repo files and the stack running in production). Keys restored
# to the right volume looked "missing", and keys restored to the printed path
# were never read by metalgo, which then generated new keys = new NodeID.
#
# CHAIN: none. PRIME_DIRECTIVE: safe — no broadcast, no network, no SSH, no
#        notification, no real docker. `docker`, `curl`, `jq` and `sleep` are
#        PATH stubs; the script is sourced with VPS_BOOTSTRAP_SOURCED=1 so
#        main() never runs; only step_metalgo is called, inside a subshell,
#        against a mktemp fixture DEPLOY_DIR.
#
# Coverage:
#   T1 own container whose /data is a non-default volume path holding keys
#      -> metalgo is started (compose up -d). Break-the-property: with the old
#      hardcoded path this case prints WARNING and never starts metalgo.
#   T2 a metalgo container from ANOTHER compose project exists -> rc != 0,
#      nothing created, nothing started (the production naming hazard).
#   T3 no container yet -> compose create (never up), WARNING names the
#      RESOLVED path, rc 0, not started.
#   T4 own container without a /data mount -> rc != 0, not started.
#   T5 two own containers -> rc != 0, not started.
#   T6 no .env -> NOTE, rc 0, docker never called.
#   T7 static: the old hardcoded volume path is gone from vps-bootstrap.sh.
#   T8 a metalgo container exists and the compose naming verifier reports
#      MISMATCH -> rc != 0, compose up never runs (production NodeID guard).
#   T9 compose create / up never see the operator's stdin. If the existing
#      /data volume's compose config-hash label differs, compose asks
#      "Recreate (data will be lost)?"; a "y" there deletes the staker keys.
#      The stub reads stdin at create/up; with "y" piped into step_metalgo
#      it must read nothing.
#   T10 adopt: METALGO_DATA_VOLUME in .env (or the environment) -> every
#      compose call (ps / create / up) carries -f docker-compose.metalgo.adopt.yml,
#      stdin still /dev/null; absent / empty / commented -> no call does. Static:
#      the "is adopt requested" rule is textually the same in vps-bootstrap.sh and
#      check-compose-naming.sh (the verifier must judge the same file list).
#
# Mutation: MUTATE_OLD_PATH=1 runs T1 against a copy of the script whose
# staking dir is forced back to the old hardcoded path; T1 must then FAIL.
# MUTATE_STDIN=1 runs T9 against a copy whose metalgo_compose passes the
# caller's stdin through again; T9 must then FAIL.
# MUTATE_ADOPT=1 runs T10 against a copy whose metalgo_compose never adds the
# adopt override; T10a/T10b must then FAIL.
set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BOOTSTRAP="${REPO_ROOT}/scripts/vps-bootstrap.sh"

# shellcheck source=../lib/assert.sh
. "$REPO_ROOT/tests/lib/assert.sh"
. "$REPO_ROOT/tests/lib/tmpdir-guard.sh"
ok()  { t_pass "$1"; }
bad() { t_fail "$1" ${2:+"$2"}; }

TMP="$(tg_make_tmpdir vps-bootstrap-staking-dir)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'tg_remove_tmpdir "$TMP"' EXIT

SCRIPT="$BOOTSTRAP"
if [ "${MUTATE_OLD_PATH:-0}" = 1 ]; then
	SCRIPT="$TMP/vps-bootstrap.mutant.sh"
	sed 's|^  STAKING_DIR="\$data_dir/staking"$|  STAKING_DIR=/var/lib/docker/volumes/metalgo_data/_data/staking|' \
		"$BOOTSTRAP" > "$SCRIPT"
	grep -q 'STAKING_DIR=/var/lib/docker/volumes/metalgo_data/_data/staking' "$SCRIPT" \
		|| { echo "FAIL  mutation did not apply"; exit 1; }
fi
if [ "${MUTATE_STDIN:-0}" = 1 ]; then
	SCRIPT="$TMP/vps-bootstrap.mutant-stdin.sh"
	sed 's|^\(  docker compose "\${files\[@\]}" "\$@"\) </dev/null$|\1|' \
		"$BOOTSTRAP" > "$SCRIPT"
	if grep -q '"\$@" </dev/null' "$SCRIPT"; then echo "FAIL  mutation did not apply"; exit 1; fi
fi
if [ "${MUTATE_ADOPT:-0}" = 1 ]; then
	SCRIPT="$TMP/vps-bootstrap.mutant-adopt.sh"
	sed 's|^    files+=(-f docker-compose.metalgo.adopt.yml)$|    :|' "$BOOTSTRAP" > "$SCRIPT"
	if grep -q 'files+=(-f docker-compose.metalgo.adopt.yml)' "$SCRIPT"; then echo "FAIL  mutation did not apply"; exit 1; fi
fi

# ---- stubs -----------------------------------------------------------------
BIN="$TMP/bin"
mkdir -p "$BIN"
cat > "$BIN/docker" <<'STUB'
#!/usr/bin/env bash
# State lives in $STUB_STATE: all (ids of every metalgo container), own (ids
# compose reports for its project), mount_<id> (/data source), create_id.
echo "docker $*" >> "$STUB_STATE/calls.log"
touch "$STUB_STATE/all" "$STUB_STATE/own"
case "$1" in
ps) cat "$STUB_STATE/all" ;;
inspect)
	id="${*: -1}"
	case "$*" in
	*Mounts*) [ -f "$STUB_STATE/mount_$id" ] && cat "$STUB_STATE/mount_$id"; echo ;;
	*) echo "/other-metalgo project=other-project" ;;
	esac ;;
compose)
	case "$*" in
	*" ps -a -q metalgo") cat "$STUB_STATE/own" ;;
	*" create metalgo")
		IFS= read -r line || true; printf '%s' "$line" >> "$STUB_STATE/stdin_seen"
		id="$(cat "$STUB_STATE/create_id")"
		echo "$id" >> "$STUB_STATE/own"
		echo "$id" >> "$STUB_STATE/all" ;;
	*" up -d")
		IFS= read -r line || true; printf '%s' "$line" >> "$STUB_STATE/stdin_seen"
		echo UP >> "$STUB_STATE/started" ;;
	*) echo "stub: unexpected compose call: $*" >&2; exit 99 ;;
	esac ;;
*) echo "stub: unexpected docker call: $*" >&2; exit 99 ;;
esac
STUB
printf '#!/usr/bin/env bash\necho "{}"\n' > "$BIN/curl"
printf '#!/usr/bin/env bash\ncat >/dev/null; echo NodeID-stub\n' > "$BIN/jq"
printf '#!/usr/bin/env bash\nexit 0\n' > "$BIN/sleep"
# naming-check stub: exits with $STUB_STATE/naming_rc (default 0 = MATCH), logs the call
printf '#!/usr/bin/env bash\necho naming-check >> "$STUB_STATE/calls.log"\nexit "$(cat "$STUB_STATE/naming_rc" 2>/dev/null || echo 0)"\n' > "$BIN/naming-check"
chmod +x "$BIN"/*

ID_A=aaaaaaaaaaaa1111111111111111111111111111111111111111111111111111
ID_B=bbbbbbbbbbbb2222222222222222222222222222222222222222222222222222

# new_case <name>: fresh state + deploy dir (with .env) + a fake volume dir
new_case() {
	C="$TMP/$1"
	export STUB_STATE="$C/state"
	mkdir -p "$STUB_STATE" "$C/deploy" "$C/vol/_data"
	: > "$C/deploy/.env"
	: > "$STUB_STATE/all"
	: > "$STUB_STATE/own"
}
add_keys() { mkdir -p "$1/staking" && : > "$1/staking/staker.crt"; }

# run_step: source the script and call step_metalgo in a subshell
run_step() {
	(
		export PATH="$BIN:$PATH" VPS_BOOTSTRAP_SOURCED=1 DEPLOY_DIR="$C/deploy" COMPOSE_NAMING_CHECK="$BIN/naming-check"
		# shellcheck disable=SC1090
		. "$SCRIPT"
		step_metalgo
	) < "${STEP_STDIN:-/dev/null}" > "$C/out.txt" 2>&1
	echo $? > "$C/rc"
}
rc() { cat "$C/rc"; }
started() { [ -s "$STUB_STATE/started" ]; }
called() { grep -q -- "$1" "$STUB_STATE/calls.log" 2>/dev/null; }

# ---- T1 --------------------------------------------------------------------
new_case t1
echo "$ID_A" > "$STUB_STATE/all"
echo "$ID_A" > "$STUB_STATE/own"
echo "$C/vol/_data" > "$STUB_STATE/mount_$ID_A"
add_keys "$C/vol/_data"
run_step
if [ "$(rc)" = 0 ] && started && ! grep -q WARNING "$C/out.txt"; then
	ok "T1 keys in the compose-mounted /data (non-default volume) -> metalgo started"
else
	bad "T1 keys in the compose-mounted /data (non-default volume) -> metalgo started" "rc=$(rc) out=$(tr '\n' ' ' < "$C/out.txt")"
fi

if [ "${MUTATE_OLD_PATH:-0}" = 1 ]; then
	echo "RESULT: PASS=$PASS FAIL=$FAIL (mutation run: T1 only)"
	[ "$FAIL" -eq 0 ]
	exit $?
fi

# ---- T9 --------------------------------------------------------------------
# An operator "y" on stdin must never reach compose create / up (it would
# confirm "Recreate (data will be lost)?" on a config-hash-mismatched volume).
t9() {
	new_case "t9$1"
	printf 'y\ny\ny\n' > "$C/yes.txt"
	echo "$ID_A" > "$STUB_STATE/create_id"
	echo "$C/vol/_data" > "$STUB_STATE/mount_$ID_A"
	if [ "$1" = up ]; then
		echo "$ID_A" > "$STUB_STATE/all"; echo "$ID_A" > "$STUB_STATE/own"; add_keys "$C/vol/_data"
	fi
	STEP_STDIN="$C/yes.txt" run_step
	if [ "$(rc)" = 0 ] && called "$2" && ! [ -s "$STUB_STATE/stdin_seen" ]; then
		ok "T9 $1: compose $2 never reads the caller's stdin (no 'y' to a volume-recreate prompt)"
	else
		bad "T9 $1: compose $2 never reads the caller's stdin (no 'y' to a volume-recreate prompt)" \
			"rc=$(rc) stdin_seen='$(cat "$STUB_STATE/stdin_seen" 2>/dev/null)'"
	fi
}
t9 create "create metalgo"
t9 up "up -d"

if [ "${MUTATE_STDIN:-0}" = 1 ]; then
	echo "RESULT: PASS=$PASS FAIL=$FAIL (mutation run: T1 + T9)"
	[ "$FAIL" -eq 0 ]
	exit $?
fi

# ---- T10 -------------------------------------------------------------------
# adopt override follows METALGO_DATA_VOLUME (.env or environment)
t10() {  # t10 <label> <.env content> <expect: yes|no> [env value]
	new_case "t10$1"
	printf '%b' "$2" > "$C/deploy/.env"
	printf 'y\n' > "$C/yes.txt"
	echo "$ID_A" > "$STUB_STATE/all"; echo "$ID_A" > "$STUB_STATE/own"
	echo "$C/vol/_data" > "$STUB_STATE/mount_$ID_A"; add_keys "$C/vol/_data"
	METALGO_DATA_VOLUME="${4:-}" STEP_STDIN="$C/yes.txt" run_step
	local n_compose n_adopt
	n_compose=$(grep -c '^docker compose ' "$STUB_STATE/calls.log")
	n_adopt=$(grep -c '^docker compose .*-f docker-compose.metalgo.adopt.yml ' "$STUB_STATE/calls.log")
	local want=0; [ "$3" = yes ] && want="$n_compose"
	if [ "$(rc)" = 0 ] && started && [ "$n_compose" -ge 2 ] && [ "$n_adopt" = "$want" ] && ! [ -s "$STUB_STATE/stdin_seen" ]; then
		ok "T10 $1: adopt override on $n_adopt/$n_compose compose calls (expected $3), stdin unread"
	else
		bad "T10 $1: adopt override on $n_adopt/$n_compose compose calls (expected $3), stdin unread" \
			"rc=$(rc) calls=$(tr '\n' ';' < "$STUB_STATE/calls.log")"
	fi
}
t10a() { t10 a "METAL_NETWORK=mainnet\nMETALGO_DATA_VOLUME=t-old_data\n" yes; }
t10b() { t10 b "METAL_NETWORK=mainnet\n" yes t-old_data; }
t10a; t10b
if [ "${MUTATE_ADOPT:-0}" = 1 ]; then
	echo "RESULT: PASS=$PASS FAIL=$FAIL (mutation run: T1 + T9 + T10a/b)"
	[ "$FAIL" -eq 0 ]
	exit $?
fi
t10 c "METAL_NETWORK=mainnet\n" no
t10 d "# METALGO_DATA_VOLUME=t-old_data\nMETALGO_DATA_VOLUME=\n" no
rule='(export[[:space:]]+)?METALGO_DATA_VOLUME[[:space:]]*=[[:space:]]*[^[:space:]#]'
if grep -qF "$rule" "$BOOTSTRAP" && grep -qF "$rule" "$REPO_ROOT/scripts/check-compose-naming.sh" \
	&& grep -qF 'docker-compose.metalgo.adopt.yml' "$REPO_ROOT/scripts/check-compose-naming.sh"; then
	ok "T10e the adopt rule is the same in vps-bootstrap.sh and check-compose-naming.sh"
else
	bad "T10e the adopt rule is the same in vps-bootstrap.sh and check-compose-naming.sh"
fi

# ---- T2 --------------------------------------------------------------------
new_case t2
echo "$ID_B" > "$STUB_STATE/all"           # foreign project's metalgo
echo "$ID_A" > "$STUB_STATE/create_id"
run_step
if [ "$(rc)" != 0 ] && ! started && ! called "create metalgo" \
	&& grep -q "another compose project" "$C/out.txt"; then
	ok "T2 foreign-project metalgo present -> refuse, nothing created or started"
else
	bad "T2 foreign-project metalgo present -> refuse, nothing created or started" "rc=$(rc)"
fi

# ---- T3 --------------------------------------------------------------------
new_case t3
echo "$ID_A" > "$STUB_STATE/create_id"
echo "$C/vol/_data" > "$STUB_STATE/mount_$ID_A"
run_step
if [ "$(rc)" = 0 ] && ! started && called "create metalgo" \
	&& grep -q "WARNING: $C/vol/_data/staking/staker.crt not found" "$C/out.txt"; then
	ok "T3 no container -> compose create (not up), WARNING names the resolved path"
else
	bad "T3 no container -> compose create (not up), WARNING names the resolved path" "rc=$(rc) out=$(tr '\n' ' ' < "$C/out.txt")"
fi

# ---- T4 --------------------------------------------------------------------
new_case t4
echo "$ID_A" > "$STUB_STATE/all"
echo "$ID_A" > "$STUB_STATE/own"
run_step                                    # no mount_<id> file -> empty source
if [ "$(rc)" != 0 ] && ! started && grep -q "no /data mount" "$C/out.txt"; then
	ok "T4 unresolvable /data mount -> refuse, not started"
else
	bad "T4 unresolvable /data mount -> refuse, not started" "rc=$(rc)"
fi

# ---- T5 --------------------------------------------------------------------
new_case t5
printf '%s\n%s\n' "$ID_A" "$ID_B" > "$STUB_STATE/all"
printf '%s\n%s\n' "$ID_A" "$ID_B" > "$STUB_STATE/own"
run_step
if [ "$(rc)" != 0 ] && ! started && grep -q "expected exactly 1" "$C/out.txt"; then
	ok "T5 two metalgo containers in this project -> refuse, not started"
else
	bad "T5 two metalgo containers in this project -> refuse, not started" "rc=$(rc)"
fi

# ---- T6 --------------------------------------------------------------------
new_case t6
rm -f "$C/deploy/.env"
run_step
if [ "$(rc)" = 0 ] && ! started && ! [ -s "$STUB_STATE/calls.log" ] \
	&& grep -q "NOTE: .*\.env not present" "$C/out.txt"; then
	ok "T6 no .env -> NOTE, docker never called"
else
	bad "T6 no .env -> NOTE, docker never called" "rc=$(rc)"
fi

# ---- T8 --------------------------------------------------------------------
# Existing metalgo container + naming verifier says MISMATCH -> never compose up.
new_case t8
echo "$ID_A" > "$STUB_STATE/all"
echo "$ID_A" > "$STUB_STATE/own"
echo "$C/vol/_data" > "$STUB_STATE/mount_$ID_A"
add_keys "$C/vol/_data"
echo 1 > "$STUB_STATE/naming_rc"
run_step
if [ "$(rc)" != 0 ] && ! started && grep -q naming-check "$STUB_STATE/calls.log"; then
	ok "T8 existing container + naming MISMATCH -> refused, compose up never runs"
else
	bad "T8 existing container + naming MISMATCH -> refused, compose up never runs" "rc=$(rc) out=$(tr '\n' ' ' < "$C/out.txt")"
fi
# T1 must have consulted the verifier too (the gate is on the path to `up`).
if grep -q naming-check "$TMP/t1/state/calls.log"; then
	ok "T8b the naming verifier runs before compose up when a container exists"
else
	bad "T8b the naming verifier runs before compose up when a container exists"
fi

# ---- T7 --------------------------------------------------------------------
if grep -q '/var/lib/docker/volumes/metalgo_data/_data/staking' "$BOOTSTRAP"; then
	bad "T7 hardcoded metalgo_data staking path is gone from vps-bootstrap.sh"
else
	ok "T7 hardcoded metalgo_data staking path is gone from vps-bootstrap.sh"
fi

t_summary vps-bootstrap-staking-dir || true
if [ "$FAIL" -eq 0 ]; then echo "RESULT: PASS"; exit 0; fi
echo "RESULT: FAIL"
exit 1
