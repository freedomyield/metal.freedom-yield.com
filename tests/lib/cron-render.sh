#!/usr/bin/env bash
# cron-render.sh — renders every cron file the repo's installers can produce, without touching a real
# /etc/cron.d, a real crontab, a host or $HOME. Sourced (never executed) by the lint test and the
# cron-notifier test. Spec: docs/superpowers/specs/2026-12-03-cron-entry-conservation-design.md 6, 7.6.
#
# CHAIN: none. No network, no broadcast, no AI call. Every write goes under <out-dir> (the caller's dir).
#
# Entry:   cron_render_all <out-dir>
#            reads the registry (CRON_REGISTRY_REL), renders each `generator` row that has a render word, writes
#            <out-dir>/<cron name>.cron and one row per generator in <out-dir>/rendered.tsv; then lays each `editor` row
#            over the file of the generator whose cron name it carries (spec 7.6: no file of another name, no row of its own).
#            exit 0 ok / 4 something could not be rendered (one line on stderr per cause; nothing is skipped silently)
# Helpers: cron_registry_check_shape <registry>   rc 0 = every row has the right shape (violations on stdout)
#          cron_render_work_dir <out-dir> <cron name>   the per-row work dir of a generator (render.out / render.err live there)
#          cron_render_work_name <kind> <cron name> <path>   the work dir's name: the cron name; an editor adds `.edit-<installer>`
#          cron_render_rerun <out-dir> <cron name>      runs an `override` installer again on its own output (idempotency)
#
# Registry columns (TAB; line 1 is the header):
#   path kind cron_name cron_kind render render_values lint reason        (`-` = no value)
# render words (the only three): override | heredoc | fake-remote
# render_values: NAME=value joined by `;`. Placeholders inside a value:
#   @OUT@ the file this row writes   @WORK@ the row's work dir   @REPO@ this checkout (read only)
#   @FAKE_REPO@ a fake checkout inside @WORK@   @CRON_REPO@ @CRON_USER@ the stand-in host values (below)
#   @FAKES@ the row's fake-binary dir   @ME@ the account that runs the render
# Names the renderer itself consumes (everything else is exported to the installer):
#   ARGS        installer arguments (space separated)        FAKE_FILES  files to create as stubs in @FAKE_REPO@ (comma separated)
#   FAKES       a subdir of CRON_RENDER_FAKES_REL put first in PATH (a `setup.sh` in it runs first, with @WORK@ as $1).
#               Every installer run also gets TMPDIR=@WORK@/tmp and the fake mktemp of the `common` subdir.
#   RESULT      the file the installer wrote, when it is not @OUT@ (copied to @OUT@)

# --- definition table (the only place these values are written)
CRON_RENDER_REPO='/home/cronuser/metal.freedom-yield.com'
CRON_RENDER_USER='cronuser'
CRON_REGISTRY_REL='tests/lib/cron-generators.tsv'
CRON_RENDER_FAKES_REL='tests/lib/cron-render-fakes'
CRON_RENDER_COMMON_FAKES='common'   # fake binaries every installer run gets (a subdir of the fakes dir)
CRON_RENDER_WORDS='override heredoc fake-remote'
# the two marker lines a `heredoc` installer may carry its cron text behind (the only places the cron text is cut out):
#   cat > /etc/cron.d/<cron name> <<EOF      (the text runs to a line EOF)
#   read -r -d '' <var> <<CRON [|| true]     (the text runs to a line CRON; <var> is printed)
# Any other marker line is not read, and never run.
CRON_RENDER_CAT_MARKER='cat > /etc/cron.d/%s <<EOF'
CRON_RENDER_READ_MARKER_ERE="^[[:space:]]*read -r -d '' [A-Za-z_][A-Za-z0-9_]* <<CRON( [|][|] true)?[[:space:]]*\$"
CRON_REGISTRY_KINDS='generator editor periodic mention'
CRON_REGISTRY_CRON_KINDS='cron-d crontab'
CRON_REGISTRY_COLUMN_COUNT=8
CRON_RENDERED_TSV_NAME='rendered.tsv'
CRON_RENDER_WORK_NAME='.work'
CRON_RENDER_EXIT_FAILED=4

# Test-time overrides (a synthetic repo / registry): set before the call, otherwise these defaults.
CRON_RENDER_REPO_ROOT="${CRON_RENDER_REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
CRON_REGISTRY_PATH="${CRON_REGISTRY_PATH:-${CRON_RENDER_REPO_ROOT}/${CRON_REGISTRY_REL}}"

cron_render_work_dir() { printf '%s/%s/%s' "$1" "$CRON_RENDER_WORK_NAME" "$2"; }

# an editor has its own work dir, so that it does not wipe the render.out / render.err of the generator it edits
cron_render_work_name() { # <kind> <cron name> <path>
	if [ "$1" = editor ]; then printf '%s.edit-%s' "$2" "$(basename "$3")"; else printf '%s' "$2"; fi
}

cron_render_has_word() { # <word> <list of words>
	case " $2 " in *" $1 "*) return 0 ;; *) return 1 ;; esac
}

# cron_registry_check_shape <registry> — one line per violation on stdout; rc 0 when none.
cron_registry_check_shape() {
	local registry="$1" n=0 bad=0 line cols kind cron_kind render lint reason path
	[ -f "$registry" ] || { echo "registry missing: $registry"; return 1; }
	while IFS= read -r line || [ -n "$line" ]; do
		n=$((n + 1))
		[ "$n" -eq 1 ] && continue
		cols="$(printf '%s' "$line" | awk -F'\t' '{print NF}')"
		if [ "$cols" != "$CRON_REGISTRY_COLUMN_COUNT" ]; then
			echo "line $n: $cols columns, want $CRON_REGISTRY_COLUMN_COUNT"; bad=1; continue
		fi
		if printf '%s' "$line" | awk -F'\t' '{for (i = 1; i <= NF; i++) if ($i == "") e = 1} END {exit !e}'; then
			echo "line $n: an empty column (write - for no value)"; bad=1; continue
		fi
		IFS=$'\t' read -r path kind _ cron_kind render _ lint reason <<< "$line"
		cron_render_has_word "$kind" "$CRON_REGISTRY_KINDS" || { echo "line $n: kind '$kind' is not one of: $CRON_REGISTRY_KINDS"; bad=1; }
		if [ "$render" != '-' ] && ! cron_render_has_word "$render" "$CRON_RENDER_WORDS"; then
			echo "line $n: render '$render' is not one of: $CRON_RENDER_WORDS or -"; bad=1
		fi
		if [ "$render" != '-' ] && ! cron_render_has_word "$cron_kind" "$CRON_REGISTRY_CRON_KINDS"; then
			echo "line $n: a rendered row needs cron_kind in: $CRON_REGISTRY_CRON_KINDS"; bad=1
		fi
		case "$lint" in
			full) [ "$render" != '-' ] || { echo "line $n: lint=full needs a render word"; bad=1; } ;;
			none) [ "$reason" != '-' ] || { echo "line $n: lint=none needs a reason"; bad=1; } ;;
			*) echo "line $n: lint '$lint' is not full or none"; bad=1 ;;
		esac
		if [ "$kind" = mention ] && [ "$reason" = '-' ]; then echo "line $n: a mention row needs a reason"; bad=1; fi
		if [ "$kind" = generator ] && [ "$render" = '-' ]; then echo "line $n: a generator row needs a render word"; bad=1; fi
		[ "$path" != '-' ] || { echo "line $n: path is empty"; bad=1; }
	done < "$registry"
	[ "$n" -ge 1 ] || { echo "registry is empty"; return 1; }
	return "$bad"
}

# cron_render_expand <value> <out file> <work dir> <fakes dir> — fills the placeholders of one render_values field.
cron_render_expand() {
	local v="$1"
	v="${v//@OUT@/$2}"
	v="${v//@WORK@/$3}"
	v="${v//@FAKE_REPO@/$3/fake-repo}"
	v="${v//@FAKES@/$4}"
	v="${v//@REPO@/$CRON_RENDER_REPO_ROOT}"
	v="${v//@CRON_REPO@/$CRON_RENDER_REPO}"
	v="${v//@CRON_USER@/$CRON_RENDER_USER}"
	v="${v//@ME@/$(id -un)}"
	printf '%s' "$v"
}

# cron_render_override <installer path> <cron name> <out file> <work dir> <render_values> <fresh> — installer run with the env/args of the row.
# Also used for `fake-remote` (the same run, with the row's fake binaries first in PATH). <fresh> 0 = a re-run on the output
# that is already there (no new fake files).
cron_render_override() {
	local installer="$1" out_file="$3" work_dir="$4" values="$5" fresh="$6"
	local -a pairs=() env_pairs=()
	local pair name value args='' result='' fakes_name='' fakes_dir='' fake_files='' rc
	mkdir -p "$work_dir/tmp"
	IFS=';' read -ra pairs <<< "$values"
	# the fakes dir is needed before the other values are expanded (@FAKES@)
	for pair in ${pairs[@]+"${pairs[@]}"}; do
		case "$pair" in FAKES=*) fakes_name="${pair#FAKES=}" ;; esac
	done
	[ -z "$fakes_name" ] || fakes_dir="${CRON_RENDER_REPO_ROOT}/${CRON_RENDER_FAKES_REL}/${fakes_name}"
	for pair in ${pairs[@]+"${pairs[@]}"}; do
		name="${pair%%=*}"
		value="$(cron_render_expand "${pair#*=}" "$out_file" "$work_dir" "$fakes_dir")"
		case "$name" in
			ARGS) args="$value" ;;
			RESULT) result="$value" ;;
			FAKES) ;;
			FAKE_FILES) fake_files="$value" ;;
			*) env_pairs+=("${name}=${value}") ;;
		esac
	done
	if [ "$fresh" = 1 ]; then
		[ -z "$fake_files" ] || cron_render_make_fake_files "$work_dir/fake-repo" "$fake_files"
		if [ -n "$fakes_dir" ] && [ -f "$fakes_dir/setup.sh" ]; then bash "$fakes_dir/setup.sh" "$work_dir" || return 1; fi
	fi
	local run_path="${CRON_RENDER_REPO_ROOT}/${CRON_RENDER_FAKES_REL}/${CRON_RENDER_COMMON_FAKES}:$PATH"
	[ -z "$fakes_dir" ] || run_path="$fakes_dir:$run_path"
	# shellcheck disable=SC2086
	env "TMPDIR=${work_dir}/tmp" ${env_pairs[@]+"${env_pairs[@]}"} CRON_RENDER_REAL_PATH="$PATH" PATH="$run_path" \
		bash "${CRON_RENDER_REPO_ROOT}/${installer}" $args > "$work_dir/render.out" 2> "$work_dir/render.err" < /dev/null
	rc=$?
	[ "$rc" -eq 0 ] || return "$rc"
	if [ -n "$result" ]; then cp "$result" "$out_file" || return 1; fi
	[ -f "$out_file" ]
}

# cron_render_make_fake_files <fake repo dir> <comma separated repo-relative files> — stub scripts, as the installers' own tests do.
cron_render_make_fake_files() {
	local dir="$1" rel
	for rel in ${2//,/ }; do
		mkdir -p "$dir/$(dirname "$rel")"
		printf '#!/usr/bin/env bash\ntrue\n' > "$dir/$rel"
	done
}

# cron_render_heredoc <installer path> <cron name> <out file> <work dir> <render_values> — the installer is NOT run: the cron text
# inside it is cut out (`cat > /etc/cron.d/<name> <<EOF` .. `EOF`, or `read -r -d '' <var> <<CRON` .. `CRON`; the two marker lines of
# the definition table) and printed by a subshell that holds the row's variables. Only the text is put in the render script: the marker
# line of the first form is never in it, and a `<<CRON` marker of any other form is not read (the row ends with 1: "no heredoc").
# A variable the row does not give stays empty (the line then shows up as not-a-cron-line later). render_values `-` is "no value".
cron_render_heredoc() {
	local installer="$1" cron_name="$2" out_file="$3" work_dir="$4" values="$5"
	local source_file="${CRON_RENDER_REPO_ROOT}/${installer}" body_file="$work_dir/heredoc-body.txt" script_file="$work_dir/heredoc-render.sh"
	local -a pairs=()
	local pair assignments='' cat_marker read_var
	# shellcheck disable=SC2059
	cat_marker="$(printf "$CRON_RENDER_CAT_MARKER" "$cron_name")"
	mkdir -p "$work_dir"
	[ "$values" != '-' ] || values=''
	IFS=';' read -ra pairs <<< "$values"
	for pair in ${pairs[@]+"${pairs[@]}"}; do
		assignments="${assignments}${pair%%=*}=\"$(cron_render_expand "${pair#*=}" "$out_file" "$work_dir" '')\"
"
	done
	awk -v pat="$cat_marker" 'index($0, pat){flag=1; next} flag && /^EOF$/{exit} flag{print}' "$source_file" > "$body_file"
	if [ -s "$body_file" ]; then
		{
			printf '#!/usr/bin/env bash\nset -eo pipefail\n'
			printf '%s' "$assignments"
			printf 'cat <<EOF\n'
			cat "$body_file"
			printf 'EOF\n'
		} > "$script_file"
	else
		awk -v pat="$CRON_RENDER_READ_MARKER_ERE" '!flag && $0 ~ pat{flag=1} flag{print} flag && /^CRON$/{exit}' "$source_file" > "$body_file"
		[ -s "$body_file" ] || { echo "cron_render: no heredoc for ${cron_name} in ${installer}" >&2; return 1; }
		read_var="$(awk 'NR==1{print $5}' "$body_file")"
		{
			printf '#!/usr/bin/env bash\nset -eo pipefail\n'
			printf '%s' "$assignments"
			cat "$body_file"
			printf 'printf "%%s\\n" "$%s"\n' "$read_var"
		} > "$script_file"
	fi
	bash "$script_file" > "$out_file" 2> "$work_dir/render.err"
}

# cron_render_row <path> <kind> <cron name> <cron kind> <render word> <values> — dispatches one row (the one `case`).
# A generator starts from nothing; an editor starts from the file its generator already wrote (and fails when there is none).
cron_render_row() {
	local path="$1" kind="$2" cron_name="$3" render="$5" values="$6" out_file work_dir
	out_file="$CRON_RENDER_OUT_DIR/${cron_name}.cron"
	work_dir="$(cron_render_work_dir "$CRON_RENDER_OUT_DIR" "$(cron_render_work_name "$kind" "$cron_name" "$path")")"
	rm -rf "$work_dir"
	if [ "$kind" = editor ]; then
		[ -s "$out_file" ] || { echo "cron_render: editor ${path} edits ${cron_name}.cron, which no generator rendered" >&2; return 1; }
	else
		rm -f "$out_file"
	fi
	mkdir -p "$work_dir"
	[ -f "${CRON_RENDER_REPO_ROOT}/${path}" ] || { echo "cron_render: ${path} (${cron_name}) does not exist" >&2; return 1; }
	case "$render" in
		override|fake-remote) cron_render_override "$path" "$cron_name" "$out_file" "$work_dir" "$values" 1 ;;
		heredoc) cron_render_heredoc "$path" "$cron_name" "$out_file" "$work_dir" "$values" ;;
		*) echo "cron_render: render word '${render}' (${path}, ${cron_name}) is not one of: ${CRON_RENDER_WORDS}" >&2; return 1 ;;
	esac
	[ -s "$out_file" ] || { echo "cron_render: ${path} (${cron_name}) rendered nothing" >&2; return 1; }
}

# cron_render_record <path> <kind> <cron name> <cron kind> — the rendered.tsv row (a generator's only: an editor edits that row's file).
cron_render_record() {
	[ "$2" = generator ] || return 0
	printf '%s\t%s\t%s\t%s.cron\n' "$1" "$3" "$4" "$3" >> "$CRON_RENDER_OUT_DIR/$CRON_RENDERED_TSV_NAME"
}

# cron_render_pass <kind> — renders every row of that kind that has a render word; returns 1 when any failed.
cron_render_pass() {
	local want_kind="$1" failed=0 path kind cron_name cron_kind render values rest
	while IFS=$'\t' read -r path kind cron_name cron_kind render values rest; do
		[ "$kind" = "$want_kind" ] || continue
		[ "$render" != '-' ] || continue
		if cron_render_row "$path" "$kind" "$cron_name" "$cron_kind" "$render" "$values"; then
			cron_render_record "$path" "$kind" "$cron_name" "$cron_kind"
		else
			failed=1
		fi
	done < <(tail -n +2 "$CRON_REGISTRY_PATH")
	return "$failed"
}

cron_render_all() {
	local out_dir="$1" shape rc=0
	[ -n "$out_dir" ] || { echo "cron_render: no out dir given" >&2; return "$CRON_RENDER_EXIT_FAILED"; }
	if ! shape="$(cron_registry_check_shape "$CRON_REGISTRY_PATH")"; then
		printf 'cron_render: registry shape: %s\n' "$shape" | head -n 3 >&2
		return "$CRON_RENDER_EXIT_FAILED"
	fi
	mkdir -p "$out_dir" || return "$CRON_RENDER_EXIT_FAILED"
	CRON_RENDER_OUT_DIR="$(cd "$out_dir" && pwd)"
	printf 'generator\tcron_name\tcron_kind\tfile\n' > "$CRON_RENDER_OUT_DIR/$CRON_RENDERED_TSV_NAME"
	# generators first: an editor starts from a rendered generator file
	cron_render_pass generator || rc="$CRON_RENDER_EXIT_FAILED"
	cron_render_pass editor || rc="$CRON_RENDER_EXIT_FAILED"
	return "$rc"
}

# cron_render_rerun <out-dir> <cron name> — the same `override` installer run again against its own output; its stdout and stderr are printed.
cron_render_rerun() {
	local out_dir="$1" cron_name="$2" path kind name cron_kind render values rest work_dir
	CRON_RENDER_OUT_DIR="$(cd "$out_dir" && pwd)"
	while IFS=$'\t' read -r path kind name cron_kind render values rest; do
		[ "$name" = "$cron_name" ] && [ "$render" = override ] || continue
		work_dir="$(cron_render_work_dir "$CRON_RENDER_OUT_DIR" "$(cron_render_work_name "$kind" "$name" "$path")")"
		cron_render_override "$path" "$name" "$CRON_RENDER_OUT_DIR/${name}.cron" "$work_dir" "$values" 0 || true
		cat "$work_dir/render.out" "$work_dir/render.err"
		return 0
	done < <(tail -n +2 "$CRON_REGISTRY_PATH")
	return 1
}
