#!/usr/bin/env bash
# mutants-cron-notifiers.sh — break a COPY of list_cron_notifiers.py (the tool), of tests/lib/cron-render.sh (the lib) or of
# docs/MONITORING_NOTIFY_CALLERS.md (the doc) one way at a time and require that
# tests/cron-notifiers/test-cron-notifiers.sh goes red, naming the case that should catch it
# (spec 2026-12-03 chapter 8, column "壊して落とす"; constitution chapter 6 #23: run it inside safe-run).
#
# Run (the mutation only ever touches copies under a temp dir; the real tool is never edited):
#   /Users/admin/htdocs/00_INFRA_TOOLS/safe-run/bin/safe-run --write <this worktree> -- bash tests/cron-notifiers/mutants-cron-notifiers.sh
#
# Each mutant: id, the test line (a substring of the FAIL line) that must appear, [tool|lib|doc, default tool], and the edit
# (old text, a line `=====>`, new text). The old text must occur exactly once in the file it edits (a mutant that does not apply
# is an error, never a silent pass).
# First the unmodified copy must pass (else the run means nothing). Exit 0 iff every mutant was caught.

set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
TEST="$HERE/test-cron-notifiers.sh"
TOOL="$HERE/list_cron_notifiers.py"
LIB="$HERE/../lib/cron-render.sh"
DOC="$HERE/../../docs/MONITORING_NOTIFY_CALLERS.md"

# shellcheck source=tests/lib/tmpdir-guard.sh
. "$HERE/../lib/tmpdir-guard.sh"
WORK="$(tg_make_tmpdir cron-notifiers-mutants)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'tg_remove_tmpdir "$WORK"' EXIT

cat > "$WORK/apply.py" <<'PY'
import sys
src, dst, spec = sys.argv[1:4]
old, new = open(spec).read().split("\n=====>\n")
new = new[:-1] if new.endswith("\n") else new
text = open(src).read()
if text.count(old) != 1:
    sys.stderr.write("mutant does not apply: the old text occurs %d times\n" % text.count(old))
    sys.exit(3)
open(dst, "w").write(text.replace(old, new))
PY

CAUGHT=0
SURVIVED=0
ERRORS=0

# mutant <id> <fragment of the FAIL line that must appear> [tool|lib|doc]   (the edit comes on stdin)
mutant() {
	local id="$1" want="$2" target="${3:-tool}" dir out rc source env_name copy
	dir="$WORK/m-$id"
	mkdir -p "$dir"
	case "$target" in
		tool) source="$TOOL"; env_name=CRON_NOTIFIERS_TOOL; copy="$dir/list_cron_notifiers.py" ;;
		lib) source="$LIB"; env_name=CRON_RENDER_LIB; copy="$dir/cron-render.sh" ;;
		doc) source="$DOC"; env_name=CRON_NOTIFIERS_DOC; copy="$dir/doc.md" ;;
		*) printf 'ERROR     %-8s unknown target %s\n' "$id" "$target"; ERRORS=$((ERRORS + 1)); return ;;
	esac
	cat > "$dir/spec"
	if ! python3 -I "$WORK/apply.py" "$source" "$copy" "$dir/spec" 2>"$dir/apply.err"; then
		printf 'ERROR     %-8s %s\n' "$id" "$(cat "$dir/apply.err")"
		ERRORS=$((ERRORS + 1))
		return
	fi
	out="$(env "$env_name=$copy" bash "$TEST" 2>&1)"
	rc=$?
	if [ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -qF "FAIL  $want"; then
		printf 'CAUGHT    %-8s by "%s"\n' "$id" "$want"
		CAUGHT=$((CAUGHT + 1))
	else
		printf 'SURVIVED  %-8s (rc=%s, wanted a FAIL line with "%s")\n' "$id" "$rc" "$want"
		SURVIVED=$((SURVIVED + 1))
	fi
}

# the control: the unmodified copy passes
if ! bash "$TEST" >/dev/null 2>&1; then
	echo "FATAL: the unmodified tool does not pass the tests; the mutants mean nothing" >&2
	exit 1
fi
echo "control   the unmodified tool passes"

mutant P1a "P1 a line of no known form is an unknown row" <<'EOF'
        elif parsed.kind == "unknown":
            add_unknown_row(analysis, key, row.cron_name, installer, subject_label(line), parsed.reason, row_info[2])
=====>
        elif parsed.kind == "unknown":
            pass
EOF

mutant P1b "lines: exit 0" <<'EOF'
        analysis.counts["unknown_lines" if parsed.kind == "unknown" else parsed.kind] += 1
=====>
        analysis.counts["unknown_lines" if parsed.kind == "unknown" else parsed.kind] += 0 if parsed.kind == "unknown" else 1
EOF

mutant P2a "P2 docker is unknown:unlisted-command" <<'EOF'
        return outcome_from_path_word(head, index)
    return Outcome("unknown", "unlisted-command", head, ())
=====>
        return outcome_from_path_word(head, index)
    return Outcome("harmless", None, head, ())
EOF

mutant P2b "lines: exit 0" <<'EOF'
            counts["unknown_segments"] += 1
            produced += 1
            add_unknown_row(analysis, key, cron_name, installer, outcome.subject, outcome.reason, machine)
=====>
            produced += 1
            add_unknown_row(analysis, key, cron_name, installer, outcome.subject, outcome.reason, machine)
EOF

mutant P5 "P5 bash -c is unknown:inline-shell" <<'EOF'
    if any(INLINE_FLAG_RE.match(flag) for flag in flags):
=====>
    if False:
EOF

mutant P6 "P6 unassigned head variable is unknown:var-path:<file>" <<'EOF'
        return edges_for_tokens(tokens, "var", index), []
    return [], ["var-path"]
=====>
        return edges_for_tokens(tokens, "var", index), []
    return [], []
EOF

mutant P7 "P7 @daily line is not an unknown line" <<'EOF'
CRON_SPECIAL_SCHEDULES = ("@reboot", "@yearly", "@annually", "@monthly", "@weekly", "@daily", "@midnight", "@hourly")
=====>
CRON_SPECIAL_SCHEDULES = ("@never",)
EOF

mutant P8a "P8 a candidate missing from the registry exits 3" <<'EOF'
    for path in sorted(candidates - registered):
=====>
    for path in []:
EOF

mutant P8b "P8 a registry row for a file the repo does not have exits 3" <<'EOF'
        if not os.path.isfile(os.path.join(repo, path)):
=====>
        if False:
EOF

mutant P9 "P9 static 2 but rendered 1 exits 3" <<'EOF'
        if static_counts[path] != rendered_counts.get(path, 0):
=====>
        if False:
EOF

mutant P10 "P10 comment-only fyd_notify: external list" <<'EOF'
        if pending is None and COMMENT_LINE_RE.match(piece):
            continue
=====>
        if False:
            continue
EOF

mutant P14a "P14 a host-only cron is one unknown row" <<'EOF'
    for name in sorted(set(host_only) - rendered_names):
=====>
    for name in []:
EOF

mutant P14b "P14 a cron that was rendered is not also host-only" <<'EOF'
    for name in sorted(set(host_only) - rendered_names):
=====>
    for name in sorted(set(host_only)):
EOF

mutant P15 "P15 a continued curl line leaves no mark" <<'EOF'
        if ends_with_continuation(piece):
=====>
        if False:
EOF

mutant P16 "P16 a periodic registry row is an unknown row" <<'EOF'
        if row.kind == "periodic":
=====>
        if False:
EOF

mutant X1 "X1 repo missing exits 2" <<'EOF'
EXIT_INPUT_MISSING = 2
=====>
EXIT_INPUT_MISSING = 0
EOF

mutant X2 "X2 an unterminated quote is unknown:unparsable" <<'EOF'
    except ValueError:
        counts["segments"] += 1
        counts["unknown_segments"] += 1
        add_unknown_row(analysis, key, cron_name, installer, subject_label(command), "unparsable", machine)
        return
=====>
    except ValueError:
        outcomes, env_items = [], []
EOF

mutant frame "frame: notify-cron-rc.sh is never a per-line entry" <<'EOF'
    if head in RUN_WORDS and basename_of(rest[0]) == CRON_RC_BASENAME:
=====>
    if False:
EOF

mutant X3a "X3 run target that is two variables" <<'EOF'
        return edges_for_variable(lone.group(1), assignments, index)
    return [], ["var-path"]
=====>
        return edges_for_variable(lone.group(1), assignments, index)
    return [], []
EOF

mutant X3b "X3 bash with no path word is unknown:unlisted-command" <<'EOF'
    if not rest:
        return Outcome("unknown", "unlisted-command", head, ())
=====>
    if False:
        return Outcome("unknown", "unlisted-command", head, ())
EOF

mutant X3c "X3 echo that is not a frame is unknown:unlisted-command" <<'EOF'
    if head == "echo" and FRAME_ECHO_RE.match(" ".join(words[1:])):
=====>
    if head == "echo":
EOF

mutant X3d "X3 a first word that is not an env name is the command" <<'EOF'
        if match is None:
            break
=====>
        if False:
            break
EOF

mutant X3e "X3 head variable whose assignment holds no script is a mark" <<'EOF'
    tokens = assignments.get(name)
    if tokens:
=====>
    tokens = assignments.get(name)
    if tokens is not None:
EOF

mutant X3f "X3 run token whose name is a variable" <<'EOF'
    if "$" in name:
        return [], "var-path"
=====>
    if False:
        return [], "var-path"
EOF

mutant X3g "X3 a line starting NAME-like but not an env name is unknown:not-a-cron-line" <<'EOF'
    return FileLine("unknown", "", "", "", "not-a-cron-line")
=====>
    return FileLine("blank", "", "", "", "")
EOF

# ---- P3: a variable path is read after rendering (the lib renders the heredoc with the row's values)
mutant P3a "P3 install-x (schedule, user and script path are variables) reaches scripts/cycle-x.sh" lib <<'EOF'
		assignments="${assignments}${pair%%=*}=\"$(cron_render_expand "${pair#*=}" "$out_file" "$work_dir" '')\"
"
=====>
		assignments=''
EOF

mutant P3b "P3 install-x (schedule, user and script path are variables) reaches scripts/cycle-x.sh" lib <<'EOF'
			printf 'cat <<EOF\n'
=====>
			printf "cat <<'EOF'\n"
EOF

# ---- P4: the failure notice is a frame, a line with no script is an unknown row
mutant P4a "P4 metal-a (nothing but cd and the failure notice) is unknown:no-entry" <<'EOF'
    if produced == 0:
=====>
    if False:
EOF

mutant P4b "P4 the failure notice is no entry of metal-a or metal-b" <<'EOF'
    if head in RUN_WORDS and basename_of(rest[0]) == CRON_RC_BASENAME:
=====>
    if False:
EOF

# ---- P11: the real repo gives today's conclusion
mutant P11a "P11 three transition rows in all" <<'EOF'
        if any(CALL_FYD_RE.search(line) for line in scanned):
=====>
        if False:
EOF

mutant P11b "P11 metal-anomalies is one row (the editor is laid over it)" lib <<'EOF'
	[ "$2" = generator ] || return 0
=====>
	:
EOF

mutant P11c "P11 seven host-only crons are unknown rows" <<'EOF'
    for name in sorted(set(host_only) - rendered_names):
=====>
    for name in sorted(set(host_only))[:3]:
EOF

# ---- P12: the document's table and the tool's output are the same
mutant P12a "P12 the document's table is the tool's output" doc <<'EOF'
| `metal-uptime-history` | `-` | `-` | `-` | `unknown:host-only` | `unknown` | `validator-host` | 1 |
=====>
EOF

mutant P12b "P12 the document's table is the tool's output" doc <<'EOF'
| `metal-uptime-history` | `-` | `-` | `-` | `unknown:host-only` | `unknown` | `validator-host` | 1 |
=====>
| `metal-uptime-history` | `-` | `-` | `-` | `unknown:host-only` | `unknown` | `validator-host` | 1 |
| `metal-made-up-row` | `-` | `-` | `-` | `unknown:host-only` | `unknown` | `validator-host` | 1 |
EOF

mutant P12c "P12 the document holds the block between" doc <<'EOF'
<!-- cron-notifiers:end -->
=====>
EOF

# ---- A1-A5 and B of the first review: rows of the tables no other case read, and the two conservation checks
mutant A1a "7.4 two rows for the one line" <<'EOF'
    if paths:
        return list(paths), None
    return [], "not-in-repo"
=====>
    if paths:
        return list(paths)[:1], None
    return [], "not-in-repo"
EOF

mutant A1b "7.4 two rows for the one line" <<'EOF'
    if paths:
        return list(paths), None
    return [], "not-in-repo"
=====>
    if paths:
        return list(paths)[-1:], None
    return [], "not-in-repo"
EOF

mutant A2 "7.2 python3 scripts/x.py is an entry" <<'EOF'
PYTHON_WORDS = ("python3", "/usr/bin/python3")
=====>
PYTHON_WORDS = ()
EOF

mutant A3 "7.3 an env value .sh not in the repo is unknown:not-in-repo" <<'EOF'
    if last.endswith(SCRIPT_SUFFIXES):
        return "unknown", "not-in-repo"
=====>
    if last.endswith(SCRIPT_SUFFIXES):
        return "setting", None
EOF

mutant A4a "7.2 a logger on its own is unknown:unlisted-command" <<'EOF'
    if head == "logger" and segment.after_pipe and segment.is_last:
=====>
    if head == "logger":
EOF

mutant A4b "7.2 a logger after a pipe with more after it is unknown:unlisted-command" <<'EOF'
    if head == "logger" and segment.after_pipe and segment.is_last:
=====>
    if head == "logger" and segment.after_pipe:
EOF

mutant A4c "7.2 a logger on its own is unknown:unlisted-command" <<'EOF'
    if head == "logger" and segment.after_pipe and segment.is_last:
=====>
    if head == "logger" and segment.is_last:
EOF

mutant A5 "7.2 a { } after a last logger does not make that logger a non-last segment (no row)" <<'EOF'
        elif is_separator_token(token):
            if current:
                segments.append((current, after_pipe))
=====>
        elif is_separator_token(token):
            segments.append((current, after_pipe))
EOF

mutant B1 "7.1 line conservation: a count that does not add up is a problem" <<'EOF'
    if parts != counts["lines"]:
=====>
    if False:
EOF

mutant B2 "7.2 segment conservation: a count that does not add up is a problem" <<'EOF'
    if parts != counts["segments"]:
=====>
    if False:
EOF

echo "caught=$CAUGHT survived=$SURVIVED errors=$ERRORS"
[ "$SURVIVED" -eq 0 ] && [ "$ERRORS" -eq 0 ]
