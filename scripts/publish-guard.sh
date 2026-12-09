#!/usr/bin/env bash
# publish-guard.sh — prevent forbidden host identifiers AND operator PII from
# being published (committed / pushed / written into a tracked file).
#
# WHY: on 2026-07-03 a real validator host IP + the operator handle were
# committed into a public-tracked file (docs/audits/constitution-
# 2026-07-03T16-33-audit.md documents the leak). gitleaks did not catch it
# (it scans key/token secrets, not host IPs, handles, names, phones, emails).
# This guard is the missing host-identifier + PII layer, wired at three points
# (Claude PreToolUse, git pre-commit, git pre-push) for defense in depth.
#
# WHAT IT BLOCKS:
#   A.  real public IPv4 literal (RFC5737 doc / RFC1918 / loopback / link-local
#       / CGNAT / multicast are ALLOWED).
#   A2. real public IPv6 literal (2001:db8::/32 doc / fc00::/7 unique-local /
#       fe80::/10 link-local / ::1 loopback / :: unspecified / ff00::/8
#       multicast are ALLOWED — analogous to the IPv4 exclusions above).
#   A3. Japanese phone-number literal (mobile 070/080/090, ± separators).
#   A4. personal email literal (any domain NOT in the allowlist below).
#   A5. ntfy topic literal (fy-metal-<32 hex>) — the push channel's only secret.
#   B.  forbidden ASCII word-literals (operator handle, surname, company slug,
#       validator SSH key name) matched by sha256(lowercased token).
#   C.  forbidden non-ASCII (CJK) literals (operator real name, company name in
#       kana) matched by sha256(raw UTF-8 bytes).
#   D.  optional local .publish-denylist (gitignored) of exact substrings —
#       the robust layer for values embedded in longer prose (CJK especially).
#
# The raw forbidden words / name / emails / phone / IP are INTENTIONALLY ABSENT
# from this tracked file — only sha256 hashes and generic patterns appear — so
# this guard does not itself leak what it protects.
#
# MODES:
#   1. Claude Code PreToolUse hook (default; stdin = tool JSON):
#        Write/Edit/MultiEdit -> scan content bound for a PUBLISHABLE
#          (in-repo, non-gitignored) file; ignored/out-of-repo paths skipped.
#        Bash -> refuse a command whose text holds a git hook or gate-state word
#          (GATE_STATE_WORDS, design 5.3); refuse `git commit|push --no-verify|-n`
#          (hook-bypass); else allow.
#        other tools -> allow.
#   2. git hook:  publish-guard.sh --diff   (stdin = git diff; scans + lines)
#   3. raw text:  publish-guard.sh --text    (stdin = text; scans everything)
#
# NUL / BINARY (design 5.4): the guard, not the tools it calls, decides how a NUL
# byte falls. Every mode reads a NUL as NUL_REPLACEMENT (one space): no glued
# words, no split lines. grep reads the diff as text (-a) in the C locale, so
# bytes that are not UTF-8 are text too. A Bash command that carries a NUL is
# refused (no legitimate use; what the shell would run is not known).
#
# BINARY FILES IN A DIFF (design 5.4, the operator's choice A, 2026-12-08; the rule by
# the path's extension, the chief supervisor's ruling of the same day): the bytes of a
# binary file (a font, a signature) match the shapes (IPv6, IPv4, ...) by chance.
# --diff cuts its input into file sections (a line that starts with DIFF_SECTION_HEAD
# opens one). A section is binary only when its head line is readable (a/<p> b/<p2>, no
# space, quote or backslash in the paths), every "+++" header of the section (before its
# first @@ line) says b/<p2> too, and the extension of <p2> (after the last dot of the
# last name, lower-cased) is exactly one word of BINARY_PATH_EXTENSIONS. Only the
# word-hash checks (B, C) and the local denylist (D) read the added lines of a binary
# section. A NUL byte decides nothing: a text file with a NUL in it keeps every check.
# Every other added line gets all the checks: no head line, lines before the first head,
# a head of another kind (diff --cc), a path that cannot be read, a header that
# disagrees, any other extension, or a split that did not finish -> text.
#
# EXIT: 0 = allow/clean. Block is MODE-AWARE (fail-closed, stderr shown):
#   hook mode          -> exit 2 (Claude Code PreToolUse blocks ONLY on 2;
#                         any other non-zero is a non-blocking warning)
#   --diff / --text    -> exit 1 (git hook convention)
#
# Refs: memory/feedback_no_literal_host_identifier.md,
#       memory/feedback_no_operator_name.md, memory/feedback_no_personal_finance.md,
#       docs/CONSTITUTION.md §4.1 S8.

set -u

# What a NUL byte of the scanned text becomes: one space (it keeps the word and
# line boundaries). The only place the value is written; the tr below and the
# jq gsub (passed with --arg) both read it.
NUL_REPLACEMENT=" "

# The first characters of the line that opens a file section of a git diff. The only
# place the value is written; pg_split_diff_lines reads it.
DIFF_SECTION_HEAD="diff --git "

# The extensions (lower case, no dot, separated by a space) of the files whose added lines
# are binary in a diff (design 5.4): the extensions of the files git read as binary in
# main's history up to 989b438. The only place the list is written: pg_split_diff_lines
# gets it through the environment. A new binary kind goes here, and so through the
# operator's approval of a change to this guard.
BINARY_PATH_EXTENSIONS="ico jpg png sig ttf webp woff2"

# The words that change a git hook or the gate's state (design 5.3), lower case, one
# word each, separated by a space: hookspath; git_config (GIT_CONFIG_COUNT / KEY_n /
# VALUE_n / PARAMETERS / GLOBAL / SYSTEM / NOSYSTEM); --config-env; include.path;
# includeif; metal.prepush (the pin and the approval record). The only place the list
# is written: pg_gate_state_hit gets it through the environment (perl), and
# pg_gate_state_backstop reads it in bash (no perl needed).
GATE_STATE_WORDS="hookspath git_config --config-env include.path includeif metal.prepush"

# The characters of a plain path word (a perl character class, no brackets): the write
# target of a cat/tee heredoc and the file of a `bash -n <path>` syntax check. The only
# place the value is written; pg_strip_heredocs and the Bash flag judgement get it
# through the environment.
PATH_WORD_CHARS="A-Za-z0-9_./~+-"

# sha256(lowercased) of forbidden ASCII word-literals. Raw words NOT present.
# Overridable for tests via FYD_PUBLISH_WORD_HASHES.
WORD_HASHES="${FYD_PUBLISH_WORD_HASHES:-f2af0a6dbe5973c0a15cbcabb9d71b020a5065d2910c107bc07200fd57bedfd8,6b63988f732f4ac10ef4c0595464238abc3b61db8fe9621eee9564d0d19750eb,ec81007f8a9941a1bfcd0718c93e5d95042483a064abfe4fddbee870d5d1c7f4,afc9728fa107a6bfd5a850aa925c1eceeb6d10ef6c53b84dd765eb24ffec621f,294aa8d75483b8331e3ba6a7f24aea15202747f36de65197e7bc6194880b2558,4d152202c32e7468c36b81247a172f5689f7d13bbe90b5c45a4372f9d61b2de6,aa4f98a4484d1bffd6f11b2b5c9eafe3ddd86da94eabffeb328b01dc641acbdb}"
# sha256(raw UTF-8 bytes) of forbidden non-ASCII (CJK) literals. Overridable via FYD_PUBLISH_CJK_HASHES.
CJK_HASHES="${FYD_PUBLISH_CJK_HASHES:-00bb0a1ec63ccbc0348e1afd6c70153b9a5c531fe2341019addbe46b186acb9c,008dbb256d8722dbe73317ddf8c5a5b910d64d3709fa13f48c482505e42e6601}"

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
DENYLIST_FILE="${FYD_PUBLISH_DENYLIST:-$REPO_ROOT/.publish-denylist}"

# Path helpers for the repo-membership test in hook mode (see the long note at
# that test). Both resolve to PHYSICAL paths so that symlink and case aliasing
# cannot make one spelling of a path look like a different location.

# pg_common_dir <existing-dir> -> physical .git common dir of the repository
# that directory belongs to (shared by all worktrees of one repository).
pg_common_dir() {
	( cd "$1" 2>/dev/null || exit 1
	  pg_d="$(git rev-parse --git-common-dir 2>/dev/null)" || exit 1
	  [ -n "$pg_d" ] || exit 1
	  cd "$pg_d" 2>/dev/null || exit 1
	  pwd -P )
}

# pg_canon_file <path> -> physical directory + original basename. The file
# itself need not exist; if its directory does not either, echoes the input.
pg_canon_file() {
	pg_d="${1%/*}"
	[ "$pg_d" = "$1" ] && pg_d="."
	[ -z "$pg_d" ] && pg_d="/"
	pg_p="$( (cd "$pg_d" 2>/dev/null && pwd -P) 2>/dev/null || true )"
	if [ -n "$pg_p" ]; then printf '%s/%s' "$pg_p" "${1##*/}"; else printf '%s' "$1"; fi
}

# pg_strip_heredocs: stdin = a Bash command, stdout = the judgement text of the command
# (every heredoc body taken out, see below) or, when any heredoc of it cannot be read
# safely, the command unchanged; then the marker line PG_HD_OK (the caller proves the run
# completed by that marker, as for the other perl steps).
#
# WHY: a heredoc body is data handed to a command, not a command line. A ledger note, a
# brief or a commit message that merely mentions the bypass flag was refused as if it
# were a real flag on git commit/push. Used ONLY for the flag detection in the Bash
# branch; the content scan (host identifier / PII) never calls it, so bodies stay scanned.
#
# SAFE SIDE (allow-list, design 2026-12-09): the command is read left to right with its
# quoting. A heredoc operator outside quotes is taken out only when ALL of these hold:
#   - the delimiter is quoted (<<'D' <<"D" <<-'D' <<-"D"; D is [A-Za-z0-9_]+), so the
#     body is not expanded; it is the only operator of its line;
#   - the head word of its segment (text between two separators ; && || | & newline)
#     is exactly one of @HEREDOC_DATA_HEADS (none of them runs its standard input);
#   - a cat/tee segment is exactly one write ($WRITE_FORM: the target made of
#     PATH_WORD_CHARS only) and becomes the word cat; any other segment ends with the
#     operator, which becomes a blank (its words stay and are judged);
#   - after the operator line, a line is exactly D (dash form: leading tabs dropped)
#     and no line before it starts with D.
# The body lines and the delimiter line are taken out; the separators and the other
# segments stay, so a command after the heredoc is still judged. Anything else (an
# unquoted D, <<<, a lookalike or missing delimiter line, a head outside the list, two
# operators on a line, an unbalanced quote, a \r) -> the command unchanged, which the
# caller judges as a whole line (the refusing behaviour).
pg_strip_heredocs() {
	PATH_CHARS="$PATH_WORD_CHARS" perl -0777 -ne '
		my @HEREDOC_DATA_HEADS = qw(cat tee git);
		my %data_head = map { $_ => 1 } @HEREDOC_DATA_HEADS;
		my $PATHRE = qr/[$ENV{PATH_CHARS}]+/;
		my $HD = qr/<<-?(?:\x27[A-Za-z0-9_]+\x27|"[A-Za-z0-9_]+")/;
		my $WRITE_FORM = qr/\A[ \t]*(?:cat[ \t]+>>?[ \t]*$PATHRE[ \t]+$HD|cat[ \t]+$HD(?:[ \t]+>>?[ \t]*$PATHRE)?|tee[ \t]+(?:-a[ \t]+)?$PATHRE[ \t]+$HD)[ \t]*\z/;
		# The judgement text of a segment that holds one operator, or undef.
		my $data_segment_text = sub {
			my ($seg) = @_;
			return undef unless $seg =~ /\A[ \t]*([^ \t]+)/ && $data_head{$1};
			my $head = $1;
			if ($head eq "cat" || $head eq "tee") { return $seg =~ $WRITE_FORM ? " cat " : undef; }
			return $seg =~ /\A([ \t]*\Q$head\E[ \t][^\n]*?)$HD[ \t]*\z/ ? "$1 " : undef;
		};
		# From pos($s) (the line after the operator line): skip to the end of the line that
		# is exactly the word. 1 when found (pos at the newline after it, or the end).
		my $skip_body = sub {
			my ($s, $word, $dash) = @_;
			while ($$s =~ /\G([^\n]*)(\n|\z)/gc) {
				my ($line, $nl) = ($1, $2);
				my $cmp = $dash ? ($line =~ s/^\t+//r) : $line;
				if ($cmp eq $word) { pos($$s) -= length $nl; return 1; }
				return 0 if $line =~ /^[ \t]*\Q$word\E/;
				return 0 if $nl eq "";
			}
			return 0;
		};
		my $strip_data_heredocs = sub {
			my ($s) = @_;
			return $s if index($s, "<<") < 0;
			return undef if $s =~ /\r/;
			my ($out, $seg, $ops, $pending, $did) = (q{}, q{}, 0, undef, 0);
			my $close_segment = sub {
				if ($ops == 1) { my $t = $data_segment_text->($seg); return 0 unless defined $t; $out .= $t; }
				elsif ($ops == 0) { $out .= $seg; }
				else { return 0; }
				($seg, $ops) = (q{}, 0);
				return 1;
			};
			pos($s) = 0;
			while (pos($s) < length $s) {
				if ($s =~ /\G([^\x27"\\;&|\n<]+|<(?!<))/gc) { $seg .= $1; next; }
				if ($s =~ /\G(\\.?|\x27[^\x27]*\x27|"(?:[^"\\]|\\.)*")/gcs) { $seg .= $1; next; }
				if ($s =~ /\G(<<(-?)(?:\x27([A-Za-z0-9_]+)\x27|"([A-Za-z0-9_]+)"))/gc) {
					return undef if defined $pending;
					$pending = [defined $3 ? $3 : $4, $2];
					$seg .= $1; $ops++; next;
				}
				if ($s =~ /\G(&&|\|\||[;&|])/gc) { return undef unless $close_segment->(); $out .= $1; next; }
				if ($s =~ /\G\n/gc) {
					return undef unless $close_segment->();
					if (!defined $pending) { $out .= "\n"; next; }
					return undef unless $skip_body->(\$s, @$pending);
					($pending, $did) = (undef, 1);
					next;
				}
				return undef;
			}
			return undef if defined $pending || !$close_segment->();
			$out =~ s/[ \t\n]+\z// if $did;
			return $out;
		};
		my $text = $strip_data_heredocs->($_);
		print defined $text ? $text : $_, "\nPG_HD_OK";
	' 2>/dev/null
}

# pg_split_diff_lines: stdin = a git diff, stdout = the line PG_SPLIT_BEGIN, then each
# added line (a + line; a +++ line too once an @@ line has been read) with its NUL
# bytes read as NUL_REPLACEMENT,
# prefixed T (text) or B (binary), then the line PG_SPLIT_OK (the caller proves the run
# completed by it). A section is the lines from one DIFF_SECTION_HEAD line to the next
# (any other "diff " line also closes it and opens a text one). It is binary only when
# its head reads as a/<p> b/<p2> with no space, quote, backslash or NUL in the paths,
# every "+++" line before its first @@ line is exactly "+++ b/<p2>", and the extension of
# <p2> is a word of BINARY_PATH_EXTENSIONS (extension_of). The bytes of the lines decide
# nothing. A "+++" line is a header only before the first @@ line of its section;
# after it, it is an added line whose content starts with "++". Lines before the first
# head line are text.
pg_split_diff_lines() {
	DIFF_HEAD="$DIFF_SECTION_HEAD" NUL_REP="$NUL_REPLACEMENT" BIN_EXTS="$BINARY_PATH_EXTENSIONS" perl -0777 -ne '
		my $head = $ENV{DIFF_HEAD};
		my $rep  = $ENV{NUL_REP};
		my %binary_ext = map { $_ => 1 } split " ", $ENV{BIN_EXTS};
		# the extension: after the last dot of the last name, when a character that is
		# not a dot comes before that dot (".png" and "foo." have none)
		my $extension_of = sub {
			my ($base) = $_[0] =~ m{([^/]*)\z};
			return $base =~ /^.*[^.]\.([^.]+)\z/ ? lc $1 : "";
		};
		my ($path, $in_hunk, $headers_agree, @lines);
		my $reset = sub { ($path, $in_hunk, $headers_agree, @lines) = (undef, 0, 1); };
		my $flush = sub {
			my $binary = defined $path && $headers_agree && $binary_ext{ $extension_of->($path) };
			my $prefix = $binary ? "B" : "T";
			print map { "$prefix$_\n" } @lines;
			$reset->();
		};
		$reset->();
		print "PG_SPLIT_BEGIN\n";
		for my $line (split /\n/, $_, -1) {
			if (index($line, $head) == 0) {
				$flush->();
				$path = $2 if substr($line, length $head) =~ m{^a/([^\s"\\\0]+) b/([^\s"\\\0]+)\z};
				next;
			}
			if ($line =~ /^diff /) { $flush->(); next; }
			if ($line =~ /^\@\@/) { $in_hunk = 1; next; }
			if (!$in_hunk && $line =~ /^\+\+\+/) {
				$headers_agree = 0 unless defined $path && $line eq "+++ b/$path";
				next;
			}
			next unless $line =~ /^\+/;
			(my $text = $line) =~ s/\0/$rep/g;
			push @lines, substr($text, 1);
		}
		$flush->();
		print "PG_SPLIT_OK\n";
	' 2>/dev/null
}

# pg_gate_state_hit: stdin = a Bash command, stdout = PG_GATE_HIT when a word of
# GATE_STATE_WORDS is in any of three copies of the command, PG_GATE_CLEAR when in none
# (nothing at all when perl or its input did not run, or the word list is empty: the
# caller treats anything but PG_GATE_HIT as "perl did not find one" and reads the bash
# backstop too). All three copies are made from the raw text, lower-cased:
#   1. the text as it is;
#   2. the text with every \ ' " removed (hooks"P"ath, hooks\Path, 'hooks''Path');
#   3. the shell words (Text::ParseWords::shellwords) joined by a space (a word split by
#      quotes is one word again). Copy 3 is skipped when the tokenizer fails.
# Only ever ORed into the refusal: no copy can allow what another refuses.
pg_gate_state_hit() {
	GATE_WORDS="$GATE_STATE_WORDS" perl -0777 -ne '
		my @words = split " ", $ENV{GATE_WORDS};
		exit unless @words;
		my $raw = $_;
		(my $unquoted = $raw) =~ s/[\\\x27"]//g;
		my @copies = (lc $raw, lc $unquoted);
		my @shell = eval {
			local $SIG{__WARN__} = sub {};
			require Text::ParseWords;
			Text::ParseWords::shellwords($raw);
		};
		push @copies, lc join(" ", grep { defined } @shell) unless $@;
		my $hit = 0;
		for my $copy (@copies) {
			for my $word (@words) { $hit = 1 if index($copy, $word) >= 0; }
		}
		print $hit ? "PG_GATE_HIT" : "PG_GATE_CLEAR";
	' 2>/dev/null
}

# pg_gate_state_backstop <command>: rc 0 when the lower-cased command holds a word of
# GATE_STATE_WORDS. Bash only (tr and case), so it runs whether or not perl works.
pg_gate_state_backstop() {
	local lower word
	lower="$(printf '%s' "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]')"
	for word in $GATE_STATE_WORDS; do
		case "$lower" in *"$word"*) return 0 ;; esac
	done
	return 1
}

# pg_touches_gate_state <command>: rc 0 when the command touches a git hook or the gate's
# state. The perl judgement (3 copies) and the bash backstop are ORed; perl failing
# only takes the first away.
pg_touches_gate_state() {
	[ "$(printf '%s' "$1" | pg_gate_state_hit)" = "PG_GATE_HIT" ] && return 0
	pg_gate_state_backstop "$1"
}

MODE="hook"
case "${1:-}" in
	--diff) MODE="diff" ;;
	--text) MODE="text" ;;
esac

SCAN_TEXT=""
BIN_TEXT=""
CTX=""

# Claude Code PreToolUse blocks ONLY on exit 2 (any other non-zero exit is a
# non-blocking warning and the tool call proceeds). git hooks conventionally
# treat exit 1 as failure. Pick the blocking exit per mode.
if [ "$MODE" = "hook" ]; then BLOCK_EXIT=2; else BLOCK_EXIT=1; fi

if [ "$MODE" = "diff" ]; then
	# NUL -> NUL_REPLACEMENT and the text / binary split in one pass (see
	# pg_split_diff_lines); then every tool reads bytes as text (-a, C locale). No
	# proof of completion -> the added lines were never split: fail closed.
	SPLIT_RAW="$(LC_ALL=C pg_split_diff_lines)"
	case "$SPLIT_RAW" in
		*$'\n'PG_SPLIT_OK) ;;
		*)
			printf 'publish-guard: the diff could not be split into text and binary lines; failing closed.\n' >&2
			exit "$BLOCK_EXIT" ;;
	esac
	SCAN_TEXT="$(printf '%s\n' "$SPLIT_RAW" | LC_ALL=C grep -a '^T' | LC_ALL=C sed 's/^T//' || true)"
	BIN_TEXT="$(printf '%s\n' "$SPLIT_RAW" | LC_ALL=C grep -a '^B' | LC_ALL=C sed 's/^B//' || true)"
	CTX="git diff (added lines)"
elif [ "$MODE" = "text" ]; then
	SCAN_TEXT="$(LC_ALL=C tr '\000' "$NUL_REPLACEMENT")"
	CTX="text"
else
	INPUT="$(cat)"
	if ! command -v jq >/dev/null 2>&1; then
		printf 'publish-guard: jq not found; cannot parse tool input; failing closed.\n' >&2
		exit "$BLOCK_EXIT"
	fi
	# `command -v jq` proves only that SOMETHING named jq exists. Prove it
	# actually parses, with the same positive-marker contract used for perl: a
	# present-but-broken jq emitting garbage would yield a garbage tool name,
	# which falls through the case below to "other tools -> allow" and lets
	# every tool call past completely unexamined.
	if [ "$(printf '{"pg":"ok"}' | jq -r '.pg' 2>/dev/null)" != "ok" ]; then
		printf 'publish-guard: jq is present but did not parse a known probe; failing closed.\n' >&2
		exit "$BLOCK_EXIT"
	fi
	# pg_jq <filter>: the filter over the tool input, raw output, $r = NUL_REPLACEMENT.
	pg_jq() { printf '%s' "$INPUT" | jq -r --arg r "$NUL_REPLACEMENT" "$1" 2>/dev/null; }
	# A filter tail: the text with every NUL read as NUL_REPLACEMENT (bash would drop it).
	JQ_NUL_TO_REPLACEMENT='tostring | gsub("\u0000"; $r)'
	TOOL="$(pg_jq '.tool_name // empty')"
	# `command -v jq` above only proves a jq EXISTS. A jq that is present but
	# broken (empty or garbage output) yields an empty tool name, which fell
	# through the case below to the catch-all `exit 0` -- allowing every tool
	# call unexamined. Non-empty input with no parseable tool name means the
	# parse failed, not that the tool is uninteresting.
	if [ -z "$TOOL" ] && [ -n "$INPUT" ]; then
		printf 'publish-guard: tool input did not parse (jq produced no tool_name); failing closed.\n' >&2
		exit "$BLOCK_EXIT"
	fi
	FP=""
	case "$TOOL" in
		Write)
			FP="$(pg_jq '.tool_input.file_path // empty')"
			SCAN_TEXT="$(pg_jq "(.tool_input.content // empty) | $JQ_NUL_TO_REPLACEMENT")"
			CTX="Write $FP" ;;
		Edit)
			FP="$(pg_jq '.tool_input.file_path // empty')"
			SCAN_TEXT="$(pg_jq "(.tool_input.new_string // empty) | $JQ_NUL_TO_REPLACEMENT")"
			CTX="Edit $FP" ;;
		MultiEdit)
			FP="$(pg_jq '.tool_input.file_path // empty')"
			SCAN_TEXT="$(pg_jq '([.tool_input.edits[]?.new_string] | join("\n")) | '"$JQ_NUL_TO_REPLACEMENT")"
			CTX="MultiEdit $FP" ;;
		Bash)
			# A NUL in the command is refused, and so is "no answer": only the exact
			# answer false lets the command on (design 5.5).
			CMD_HAS_NUL="$(pg_jq '(.tool_input.command // "") | contains("\u0000")')"
			if [ "$CMD_HAS_NUL" != "false" ]; then
				cat >&2 <<'EOF'
=== PUBLISH_GUARD_BLOCK ===
The command has a NUL byte (or the guard could not tell whether it has one).
A NUL has no legitimate use in a command and what the shell would really run is
not known. Re-run the command without it.
EOF
				exit "$BLOCK_EXIT"
			fi
			CMD="$(pg_jq '.tool_input.command // empty')"
			# A word that changes a git hook or the gate's state (design 5.3) is refused
			# whether or not the command has a git commit|push, and BEFORE any allowance
			# below (a heredoc body, a quoted message): it reads the raw command.
			if [ -n "$CMD" ] && pg_touches_gate_state "$CMD"; then
				cat >&2 <<'EOF'
=== PUBLISH_GUARD_BLOCK ===
A command that changes git's hook and gate state is refused (the words hooksPath,
GIT_CONFIG_*, --config-env, include.path, includeIf, metal.prepush; also inside a
quoted message or a heredoc body). Change that setting from the operator's own
terminal. A commit message goes in a file: `git commit -F <file>`.
EOF
				exit "$BLOCK_EXIT"
			fi
			# Detect `git commit|push --no-verify` / `-n` as an ACTUAL flag on the
			# command line (a hook-bypass attempt).
			#
			# DESIGN (round 4, 2026-08-06). Three previous attempts failed the same
			# way, so the MECHANISM that produced the failures is removed rather
			# than tuned once more:
			#
			#   r1  tokenized the command (Text::ParseWords) and scanned the TOKENS
			#       INSTEAD of the raw text. Six real bypasses opened, because a
			#       static tokenizer does not perform shell EXPANSION:
			#       $'--no-verify' (ANSI-C quoting), F=--no-verify; ... $F,
			#       $(echo --no-verify), `echo --no-verify`, ${Q:---no-verify}, and a
			#       backslash-newline continuation. A real shell turns each into the
			#       literal flag at execution time; the tokenizer resolved none.
			#   r2  went back to a substring scan but first DELETED the value spans
			#       of message-carrying options. Deleting text can delete the
			#       payload: the value branch ate the NEXT, genuine token
			#       (`git commit -m x file-c --no-verify`) as a bogus "value".
			#   r3  refined the deletion rules. Two more deletion-shaped bypasses
			#       appeared (`git commit '-sm' x --no-verify 'y'`,
			#       `git commit -nm --no-verify`).
			#
			# Root cause: SPAN DELETION combined with FLAG-OWNERSHIP INFERENCE. Any
			# rule that decides "these bytes are option X's value, drop them" can be
			# steered into dropping a real flag instead, so every new rule creates a
			# new way to hide the payload -- the reason three rounds did not
			# converge. Round 4 removes both. Nothing is deleted and no option
			# ownership is inferred; the checks below are pure ORs, so each one can
			# only ever turn ALLOW into BLOCK, never the reverse.
			#
			#   G.  Is this a `git commit` / `git push` invocation at all? Decided on
			#       the RAW text, never on a transformed copy -- deciding it on a
			#       masked/stripped copy would let `eval "git commit --no-verify"`
			#       hide the subcommand and skip the entire check. Global options
			#       (-C <dir>, -c k=v, --no-pager) are allowed between `git` and the
			#       subcommand: without that, `git -C /path commit --no-verify` was
			#       never even examined (a hole present since the original version).
			#   P1. Literal "--no-verify" anywhere in the RAW text. This is the
			#       original pre-r1 check, byte for byte, and it alone covers all six
			#       r1 forms: every one of them still carries the literal characters
			#       in the unexecuted command text. It is never masked, so no
			#       transformation can lose it. A commit message that merely mentions
			#       "--no-verify" therefore still blocks; that is deliberate and
			#       unchanged (use `git commit -F <file>`), and it is NOT the false
			#       positive this work was asked to fix.
			#   P2. A short-option cluster containing "n" (-n, -an, -nm, -nam) in the
			#       QUOTE-MASKED text. Masking is purely lexical: scan left to right
			#       and replace the CONTENTS of each CLOSED quoted region with a
			#       placeholder. This is the whole fix for the reported false
			#       positive (a commit message mentioning "bash -n"), and unlike
			#       deletion it cannot lose a payload: each quoted region is decided
			#       by the quoting itself, not by guessing which option it belongs
			#       to, and text outside quotes is never touched. Contents that are
			#       EXACTLY a flag are kept (so a deliberately quoted '-n' is still
			#       caught); an unbalanced quote falls back to the raw text.
			#   P3. Exact-token match over Text::ParseWords::shellwords. ADDITIVE --
			#       never a replacement for P1/P2. The tokenizer is the only one of
			#       the three that resolves split-quote concatenation (--no-ver"ify",
			#       -'n', --no-ver\ify); P1/P2 are the only ones that survive shell
			#       expansion. Neither is complete alone, so both run. Because it is
			#       OR-ed in (r1 REPLACED the substring scan with it), it cannot
			#       reintroduce the r1 regression.
			#
			# Fail-closed on tool failure. The trust signal is the EXACT literal
			# stdout text "BLOCK" or "ALLOW" printed by the perl script below --
			# not its exit code. An exit code alone is NOT a safe signal here: a
			# broken/absent perl (or any other malfunction) could easily exit 0
			# or 1 by coincidence with no real detection logic having run at
			# all, and 0/1 are exactly the two codes this check would otherwise
			# treat as legitimate decisions -- silently swallowing a real
			# bypass. Requiring the precise marker string means any malfunction
			# (missing perl -> no output at all, a crash, a truncated run, a
			# stray warning polluting stdout) fails the exact-match and falls
			# through to the ORIGINAL raw substring scan below, i.e. it
			# degrades to exactly the pre-existing (already safe) behavior,
			# never to "allow".
			BASH_BLOCK=0
			if [ -n "$CMD" ]; then
				# Heredoc bodies are data, not command lines: the flag detection below
				# reads SCAN_CMD (bodies removed). If the stripper does not prove it
				# completed (marker missing), SCAN_CMD stays the raw command = the
				# refusing behaviour. The content scan never uses SCAN_CMD.
				SCAN_CMD="$CMD"
				HD_STRIPPED="$(printf '%s' "$CMD" | pg_strip_heredocs)"
				case "$HD_STRIPPED" in
					*$'\n'PG_HD_OK) SCAN_CMD="${HD_STRIPPED%$'\n'PG_HD_OK}" ;;
				esac
				# perl reads the raw command and the judgement text, split by a NUL (the
				# command has none: refused above). Not exactly two parts -> no marker.
				DECISION="$(printf '%s\0%s' "$CMD" "$SCAN_CMD" | PATH_CHARS="$PATH_WORD_CHARS" perl -0777 -ne '
					my @parts = split /\0/, $_, -1;
					exit unless @parts == 2;
					# $raw: the command as given. $cmd: the judgement text (heredoc
					# bodies out; equal to $raw when none was taken out).
					my ($raw, $cmd) = @parts;
					# A short-option cluster containing "n": a bare -n, or -n
					# bundled with other boolean short options (-an, -nm, -nam).
					my $NC = qr/-[A-Za-z]*n[A-Za-z]*/;
					# A `git commit|push` invocation. Global options (-C <dir>,
					# -c k=v, --no-pager) may precede the subcommand, and the
					# separators accept a backslash so a line continuation
					# between `git` and the subcommand cannot hide it.
					my $GC = qr/git(?:[\s\\]+-\S*(?:[\s\\]+[^-\s]\S*)?){0,5}[\s\\]+(?:commit|push)(?![\w-])/;
					# G. RAW text only (see header). No left word-boundary on
					# "git" -- deliberately, because the original check had none
					# either and adding one made a quoted
					# `eval "git commit --no-verify"` stop matching (round-4
					# self-test X1: a regression this file must not ship).
					my $has_gitcmd = ($raw =~ /$GC/) ? 1 : 0;
					# P1. Literal long flag, never masked. Over the whole raw command,
					# or (segment scope, below) over each segment that is looked at.
					my $has_long_flag = sub { return $_[0] =~ /--no-verify/ ? 1 : 0; };
					my $flag = 0;
					# P2. Quote-masked short-option cluster.
					my $balanced = 1;
					my $mask;
					$mask = sub {
						my ($s, $depth) = @_;
						my $out = q{};
						pos($s) = 0;
						while (pos($s) < length($s)) {
							# Runs of ordinary characters pass through untouched.
							if ($s =~ /\G([^\x27"\\]+)/gcs) { $out .= $1; next; }
							# A backslash escape outside quotes takes its next
							# character with it (covers \\ and line continuations).
							if ($s =~ /\G(\\.?)/gcs)        { $out .= $1; next; }
							my $c;
							if    ($s =~ /\G\x27([^\x27]*)\x27/gcs)  { $c = $1; }
							elsif ($s =~ /\G"((?:[^"\\]|\\.)*)"/gcs) { $c = $1; }
							else  { $balanced = 0; last; }
							# Space-padded so masking can neither create nor
							# destroy a word boundary for the scan below.
							if ($c eq q{--no-verify} || $c =~ /\A$NC\z/) {
								$out .= qq{ $c };
							}
							# A quoted region that is ITSELF a git commit|push
							# invocation is a command, not a message: masking it
							# away is how `eval "git commit -m x -n"` and
							# `bash -c "... git commit -nm y"` escaped -- the
							# whole region collapsed to a placeholder and the
							# tokenizer then saw one opaque token. Recurse into
							# it instead of blanking it, so its own quoting is
							# still masked one level down and a message that
							# merely mentions a syntax-check flag is unaffected
							# (such a message contains no `git commit`).
							elsif ($c =~ /$GC/) {
								$out .= q{ } . ($depth < 16 ? $mask->($c, $depth + 1) : $c) . q{ };
							}
							else { $out .= qq{ \x01 }; }
						}
						return $out;
					};
					# P2 + P3 over one piece of text: the quote-masked short-flag
					# cluster, then the exact-token match over shellwords. The
					# whole command line and (below) one segment both use it.
					my $scan_short = sub {
						my ($text) = @_;
						$balanced = 1;
						my $out  = $mask->($text, 0);
						my $scan = $balanced ? $out : $text;
						# Left boundary: start / whitespace / backslash (so an
						# escaped \-n is not read as mid-word). Right boundary: not
						# alphanumeric, so a bundled -nm"msg" is caught while an
						# attached numeric argument (-n1, `tail -n20`) is not.
						return 1 if $scan =~ /(?<![^\s\\])$NC(?![A-Za-z0-9])/;
						# P3. Additive exact-token check (split-quote concatenation).
						my @w = eval {
							local $SIG{__WARN__} = sub {};
							require Text::ParseWords;
							Text::ParseWords::shellwords($text);
						};
						if (!$@) {
							for my $t (@w) {
								next unless defined $t;
								return 1 if $t eq q{--no-verify} || $t =~ /\A$NC\z/;
							}
						}
						return 0;
					};
					# SEGMENT SCOPE (2026-11-30). A short flag that belongs to a
					# DIFFERENT command of the same line (grep -nE, git log -n 3,
					# tail -n 5) is not a hook bypass. The short-flag check may look
					# only at some segments, but ONLY when ALL five conditions hold.
					# $segment_scope_ok starts at 0 and becomes 1 only when every
					# one is explicitly true; one missing or not evaluable -> the
					# whole-line judgement on the raw command (the refuse side). The
					# grep backstop outside this script is never narrowed; P1 is
					# narrowed only as (iv) below says.
					#   1. quotes are closed;
					#   2. outside quotes there are only plain characters
					#      ($SAFE_CHARS) and separators -- no expansion, redirect,
					#      grouping, function, heredoc, continuation, non-ASCII;
					#   3. no quoted region contains a git commit|push;
					#   4. no indirect-execution word (@INDIRECT_WORDS) outside quotes;
					#   5. EVERY segment head word (the first word, no leading
					#      blanks) is exactly one of @SEGMENT_GIT_WORDS or
					#      @SEGMENT_READER_WORDS. Exact match: no lower-casing, no
					#      quote, path or assignment. An empty segment has no head
					#      word, so it fails. A name is never trusted by its text
					#      alone (alias, symlink, PATH, pager), so only this closed
					#      list of heads can be looked at by segment.
					# A git segment is judged, except a read-only one (below). A
					# reader segment is skipped only when its text, quotes removed
					# and lower-cased, has no git, commit or push in it.
					# Two narrow additions (2026-12-08), both only inside the five
					# conditions above:
					#   (i)  the word 2>&1 (exactly, bounded by a blank, a separator
					#        or a line edge) is not a redirect condition 2 refuses. Any
					#        other redirect (>f 2>f >&2 &> 1>&2 2>&1x x2>&1) still does;
					#   (ii) a git segment whose SECOND word is exactly one of
					#        @SEGMENT_GIT_READ_SUBCOMMANDS (a global option such as
					#        -c or -C before it does not match) and whose text, quotes
					#        removed and lower-cased, has no commit or push, and the
					#        WHOLE line (same normal form) has no config, pager or alias
					#        (a pager set by an earlier `git config` segment would run
					#        git again when the log opens it) is skipped like a reader
					#        segment: git ignores an alias that shadows a built-in
					#        subcommand, and a global option before the subcommand
					#        (-c, -C) does not match the second-word rule.
					# Two more (2026-12-09), again only inside the five conditions:
					#   (iii) a segment that is exactly `bash -n <path>...`
					#        ($SYNTAX_CHECK_SEGMENT: no other flag, no -c, no --, no
					#        quote or $; each path word of PATH_WORD_CHARS and not
					#        starting with -) is a syntax check: bash -n runs nothing.
					#        It counts as listed (condition 5), its bash is not an
					#        indirect word (condition 4), and it is not looked at;
					#   (iv) the conditions are read on the judgement text (heredoc
					#        bodies out, see pg_strip_heredocs), and P1 is looked at
					#        only in the segments the short flag is looked at. When the
					#        five conditions do not all hold, P1 and the short flag are
					#        judged on the RAW command (no body taken out).
					my $SAFE_CHARS = qr/[A-Za-z0-9 \t\n_.\/:=,@%+\-]/;
					my $SYNTAX_CHECK_SEGMENT = qr/\A[ \t]*bash[ \t]+-n(?:[ \t]+(?!-)[$ENV{PATH_CHARS}]+)+[ \t]*\z/;
					my $GIT_CONFIG_WORDS = qr/config|pager|alias/;
					my $SAFE_REDIRECT_WORD = qr/(?<![^\s;&|])2>&1(?![^\s;&|])/;
					my @INDIRECT_WORDS = qw(eval alias exec xargs source function env command sudo bash sh zsh);
					my @SEGMENT_GIT_WORDS = qw(git);
					my @SEGMENT_GIT_READ_SUBCOMMANDS = qw(log status show diff rev-parse);
					my @SEGMENT_READER_WORDS = qw(grep egrep fgrep head tail cat wc nl echo shasum);
					my %segment_git_word = map { $_ => 1 } @SEGMENT_GIT_WORDS;
					my %segment_git_read_subcommand = map { $_ => 1 } @SEGMENT_GIT_READ_SUBCOMMANDS;
					my %segment_reader_word = map { $_ => 1 } @SEGMENT_READER_WORDS;
					my $HEAD_WORD = qr/\A[ \t]*([^ \t]+)/;
					# Condition 5 for one segment: 1 when its head word is on a list.
					my $is_syntax_check_segment = sub { return $_[0] =~ $SYNTAX_CHECK_SEGMENT ? 1 : 0; };
					my $is_listed_segment_head = sub {
						my ($seg) = @_;
						return 1 if $is_syntax_check_segment->($seg);
						return 0 unless $seg =~ $HEAD_WORD;
						return ($segment_git_word{$1} || $segment_reader_word{$1}) ? 1 : 0;
					};
					# Split the raw command on ; && || | & newline OUTSIDE quotes,
					# one separator at a time: text between two separators, before
					# the first and after the last, is a segment (maybe empty).
					# Returns (segments, quoted-region contents, outside-text with
					# each quoted region replaced by \x01, words-text with each
					# quoted-region contents inlined (its blanks and separators
					# turned to \x02 so it stays one word), closed-quotes flag).
					my $split_segments = sub {
						my ($s) = @_;
						my (@segs, @quoted);
						my ($cur, $outside, $words) = (q{}, q{}, q{});
						my $closed = 1;
						pos($s) = 0;
						while (pos($s) < length($s)) {
							# The word 2>&1 stays inside its segment (its & is not a
							# separator) and is left out of the outside text.
							if ($s =~ /\G$SAFE_REDIRECT_WORD/gcs)  { $cur .= q{2>&1}; $words .= q{ }; next; }
							if ($s =~ /\G((?:(?!$SAFE_REDIRECT_WORD)[^\x27"\\;&|\n])+)/gcs) { $cur .= $1; $outside .= $1; $words .= $1; next; }
							if ($s =~ /\G(\\.?)/gcs)             { $cur .= $1; $outside .= $1; $words .= $1; next; }
							if ($s =~ /\G(&&|\|\||[;&|\n])/gcs)  { push @segs, $cur; $cur = q{}; $outside .= $1; $words .= $1; next; }
							if ($s =~ /\G(\x27([^\x27]*)\x27)/gcs || $s =~ /\G("((?:[^"\\]|\\.)*)")/gcs) {
								$cur .= $1; push @quoted, $2; $outside .= qq{\x01};
								(my $inline = $2) =~ s/[\s;&|]/\x02/g;
								$words .= $inline; next;
							}
							$closed = 0; last;
						}
						push @segs, $cur;
						return (\@segs, \@quoted, $outside, $words, $closed);
					};
					my ($segs, $quoted, $outside, $words, $closed) = $split_segments->($cmd);
					my $segment_scope_ok = 0;
					if ($closed
						&& $outside =~ /\A(?:$SAFE_CHARS|[;&|\x01])*\z/
						&& $cmd =~ /\A[^\x00-\x08\x0b-\x1f\x7f]*\z/
						&& !grep { /$GC/ } @$quoted) {
						# Condition 4 on the words with quoted contents inlined, so a
						# word glued from quotes ("ev"al) still counts, and compared
						# by basename so /usr/bin/env counts too. Read segment by
						# segment; a syntax-check segment is the one exception.
						my %indirect = map { $_ => 1 } @INDIRECT_WORDS;
						my $indirect_found = 0;
						for my $seg (grep { !$is_syntax_check_segment->($_) } @$segs) {
							my $seg_words = ($split_segments->($seg))[3];
							for my $word (split /[\s;&|]+/, $seg_words) {
								(my $base = $word) =~ s{.*/}{};
								if ($indirect{$word} || $indirect{$base}) { $indirect_found = 1; last; }
							}
						}
						my $listed_heads = grep { $is_listed_segment_head->($_) } @$segs;
						if (!$indirect_found && @$segs > 0 && $listed_heads == @$segs) {
							$segment_scope_ok = 1;
						}
					}
					if ($segment_scope_ok) {
						for my $seg (@$segs) {
							next if $is_syntax_check_segment->($seg);
							# A reader segment with no git, commit or push in its
							# text (quotes removed, lower-cased) is skipped; every
							# other segment gets the long- and short-flag judgement.
							if ($seg =~ $HEAD_WORD && $segment_reader_word{$1}) {
								(my $plain = lc $seg) =~ s/[\x27"]//g;
								next unless $plain =~ /git|commit|push/;
							}
							# A read-only git segment: head git, second word exactly a
							# listed read subcommand, no commit or push in its text, no
							# config|pager|alias anywhere in the raw command.
							if ($seg =~ /\A[ \t]*git[ \t]+([^ \t]+)/ && $segment_git_read_subcommand{$1}) {
								(my $plain = lc $seg) =~ s/[\x27"]//g;
								(my $line_plain = lc $raw) =~ s/[\x27"]//g;
								next unless $plain =~ /commit|push/ || $line_plain =~ $GIT_CONFIG_WORDS;
							}
							if ($has_long_flag->($seg) || $scan_short->($seg)) { $flag = 1; last; }
						}
					}
					else {
						$flag = ($has_long_flag->($raw) || $scan_short->($raw)) ? 1 : 0;
					}
					print(($has_gitcmd && $flag) ? "BLOCK" : "ALLOW");
				' 2>/dev/null)"
				# The raw long-flag scan runs ALWAYS and is OR-ed in, not only
				# when the marker check fails. The exact-marker contract cannot
				# distinguish a working perl from a stand-in that prints ALLOW,
				# and the realistic failure here is an accident (a broken PATH,
				# a shadowed interpreter), not an attacker. Running this one
				# grep unconditionally removes any need to trust perl for the
				# long flag at all. It is NOT extended to -n: that pattern is
				# the originally reported false positive, and re-running it
				# unconditionally would resurrect it.
				if printf '%s' "$SCAN_CMD" | grep -qE 'git[[:space:]]+(commit|push)([[:space:]]|$)' \
					&& printf '%s' "$SCAN_CMD" | grep -qF -- '--no-verify'; then
					BASH_BLOCK=1
				fi
				case "$DECISION" in
					BLOCK) BASH_BLOCK=1 ;;
					ALLOW) : ;;
					*)
						if printf '%s' "$SCAN_CMD" | grep -qE 'git[[:space:]]+(commit|push)([[:space:]]|$)' \
							&& printf '%s' "$SCAN_CMD" | grep -qE '(--no-verify|[[:space:]]-n([[:space:]]|$))'; then
							BASH_BLOCK=1
						fi
						;;
				esac
			fi
			if [ "$BASH_BLOCK" -eq 1 ]; then
				cat >&2 <<'EOF'
=== PUBLISH_GUARD_BLOCK ===
`git commit|push --no-verify` (or -n) is refused: it would skip the
pre-commit/pre-push hooks that block host IP / handle / name / phone / email
from being published. Re-run WITHOUT --no-verify.
EOF
				exit "$BLOCK_EXIT"
			fi
			exit 0 ;;
		*)
			exit 0 ;;
	esac

	if [ -n "$FP" ]; then
		# Repo membership decides whether this write is scanned AT ALL, so it
		# must not rest on a raw string prefix compare of two unnormalised
		# paths: any aliasing between the two spellings silently converts an
		# in-repo write into an unscanned one -- precisely the failure this
		# guard exists to prevent. Four escapes were reproduced on 2026-08-06,
		# each with a real public IPv4 payload the guard then never looked at:
		#   1. /tmp/<repo>/f against the /private/tmp/<repo>/f that git
		#      reports (macOS symlinks /tmp): logical vs physical path;
		#   2. any symlinked ancestor directory on the way to the repo;
		#   3. case aliasing on a case-insensitive volume (/users vs /Users);
		#   4. worst, a LINKED WORKTREE of this same repository: its toplevel
		#      differs from the main checkout's, so with the hook running from
		#      the main checkout (CLAUDE_PROJECT_DIR) every write an agent made
		#      inside a worktree -- this project's standard subagent workflow
		#      -- was skipped.
		# Fixed by comparing PHYSICAL paths (pwd -P canonicalises symlinks and
		# case) and by asking git whether the target belongs to the same
		# REPOSITORY rather than to the same directory string. Every branch
		# below can only ADD "inside", so nothing previously scanned stops
		# being scanned.
		FP_INSIDE=0
		case "$FP" in "$REPO_ROOT"/*) FP_INSIDE=1 ;; esac

		# Nearest existing ancestor directory of $FP: for a Write neither the
		# file nor its parent directory necessarily exists yet.
		FP_DIR="${FP%/*}"
		[ "$FP_DIR" = "$FP" ] && FP_DIR="."
		[ -z "$FP_DIR" ] && FP_DIR="/"
		while [ ! -d "$FP_DIR" ]; do
			FP_NEXT="${FP_DIR%/*}"
			[ -z "$FP_NEXT" ] && FP_NEXT="/"
			[ "$FP_NEXT" = "$FP_DIR" ] && break
			FP_DIR="$FP_NEXT"
		done
		FP_DIR_P="$( (cd "$FP_DIR" 2>/dev/null && pwd -P) 2>/dev/null || true )"

		if [ "$FP_INSIDE" -eq 0 ] && [ -n "$FP_DIR_P" ]; then
			REPO_ROOT_P="$( (cd "$REPO_ROOT" 2>/dev/null && pwd -P) 2>/dev/null || printf '%s' "$REPO_ROOT" )"
			case "$FP_DIR_P/" in "$REPO_ROOT_P"/*) FP_INSIDE=1 ;; esac
		fi

		if [ "$FP_INSIDE" -eq 0 ] && [ -n "$FP_DIR_P" ]; then
			# Same repository through a different worktree? The common dir is
			# shared by every worktree of one repository and differs between
			# repositories, so it identifies "ours" exactly.
			PG_OURS="$(pg_common_dir "$REPO_ROOT" || true)"
			PG_THEIRS="$(pg_common_dir "$FP_DIR_P" || true)"
			# Compared by IDENTITY (-ef = same device + inode), not by string.
			# `pwd -P` resolves symlinks but, in bash, leaves the CASE exactly
			# as it was typed, so on a case-insensitive volume /users/... and
			# /Users/... canonicalise to two different strings for one
			# directory and a string compare silently reported "outside" --
			# measured against this very repository. Identity collapses case,
			# symlinks and relative spellings at once. The string compare is
			# kept as a cheap first branch only.
			if [ -n "$PG_OURS" ] && [ -n "$PG_THEIRS" ] \
				&& { [ "$PG_OURS" = "$PG_THEIRS" ] || [ "$PG_OURS" -ef "$PG_THEIRS" ]; }; then
				FP_INSIDE=1
			fi
		fi

		if [ "$FP_INSIDE" -eq 0 ]; then
			case "$FP" in /*) exit 0 ;; esac
		fi

		# Ignore status is a property of the WORKTREE that contains the file,
		# not of whichever checkout the hook happens to run from.
		#
		# This project's SDD worktrees live at <repo>/.claude/worktrees/<name>/,
		# i.e. physically INSIDE the main checkout, and the main checkout's
		# .gitignore has `.claude/*`. Asked from $REPO_ROOT (= the main
		# checkout whenever CLAUDE_PROJECT_DIR is the main repo), check-ignore
		# therefore answered "ignored" for EVERY file in such a worktree --
		# including files tracked on the worktree's own branch -- and every
		# Write/Edit an agent made there skipped this layer entirely (found by
		# two audits on 2026-10-07; R4-H8 failed when the suite ran from a
		# worktree, and R4-H13/H14 pin the layout itself).
		#
		# So: when the nearest existing ancestor of the file belongs to a
		# worktree of THIS repository (same common dir), decide ignore status
		# from that worktree alone. Tracked files are not ignored there
		# (check-ignore consults the index), untracked ones follow that
		# worktree's own .gitignore -- so scratch, .env, docs/tasks/ etc.
		# keep being skipped exactly as before. Any other case (no owning
		# worktree, or a nested DIFFERENT repository) keeps the previous
		# two-step check unchanged, so nothing that was scanned before stops
		# being scanned and no unrelated nested repo is newly scanned.
		PG_OWN_TOP=""
		if [ -n "$FP_DIR_P" ]; then
			PG_OWN_TOP="$(git -C "$FP_DIR_P" rev-parse --show-toplevel 2>/dev/null || true)"
			if [ -n "$PG_OWN_TOP" ]; then
				PG_OURS="${PG_OURS:-$(pg_common_dir "$REPO_ROOT" || true)}"
				PG_OWN_COMMON="$(pg_common_dir "$PG_OWN_TOP" || true)"
				if [ -z "$PG_OURS" ] || [ -z "$PG_OWN_COMMON" ] \
					|| ! { [ "$PG_OURS" = "$PG_OWN_COMMON" ] || [ "$PG_OURS" -ef "$PG_OWN_COMMON" ]; }; then
					PG_OWN_TOP=""
				fi
			fi
		fi
		if [ -n "$PG_OWN_TOP" ]; then
			# Physical spelling of the file: physical nearest existing
			# ancestor + the (not yet existing) remainder of the path, so a
			# logical /tmp vs /private/tmp spelling cannot make git call the
			# path "outside repository" (which would read as not-ignored and
			# so only ever over-scan, but keep it exact anyway).
			case "$FP" in
				"$FP_DIR"/*) PG_FP_REST="${FP#"$FP_DIR"}" ;;
				*)           PG_FP_REST="/${FP##*/}" ;;
			esac
			[ "$FP_DIR_P" = "/" ] && PG_FP_REST="${PG_FP_REST#/}"
			if git -C "$PG_OWN_TOP" check-ignore -q -- "$FP_DIR_P$PG_FP_REST" 2>/dev/null; then exit 0; fi
		else
			# check-ignore from the file's own directory too: a path in a
			# linked worktree is not resolvable from $REPO_ROOT, and without
			# this a file genuinely gitignored there would newly be scanned.
			if git -C "$REPO_ROOT" check-ignore -q "$FP" 2>/dev/null; then exit 0; fi
			if [ -n "$FP_DIR_P" ] && git -C "$FP_DIR_P" check-ignore -q "$FP" 2>/dev/null; then exit 0; fi
		fi
		if [ "$FP" = "$DENYLIST_FILE" ]; then exit 0; fi
		if [ -n "$FP_DIR_P" ] && [ "$FP_DIR_P/${FP##*/}" = "$(pg_canon_file "$DENYLIST_FILE")" ]; then exit 0; fi
	fi
fi

[ -z "$SCAN_TEXT" ] && [ -z "$BIN_TEXT" ] && exit 0

# ---- core scan (A: IPv4, A2: IPv6, A3: phone, A4: email, B: word hash, C: CJK hash) ----
# Completion is proved by a trailing marker, exactly as the Bash branch proves
# its decision, and for the same reason: "produced no findings" and "never ran"
# are the same empty string. Without the marker a missing/crashing/killed perl
# (or a missing Digest::SHA) made EVERY mode return 0 = allow -- including
# --diff, which is the layer-2 pre-commit backstop, i.e. the thing that makes
# "nothing reaches history" true. Fail closed instead.
# pg_core_scan <text> <shapes: 1 or 0>: stdout = the findings, then the completion marker.
# shapes 1 = every check (A..C); 0 = the word-hash checks only (B, C), for the added
# lines of a binary file. Anything but exactly 0 is 1 (the safe side).
pg_core_scan() {
	printf '%s' "$1" | SHAPES="$2" WORDH="$WORD_HASHES" CJKH="$CJK_HASHES" \
	perl -MDigest::SHA=sha256_hex -0777 -ne '
		my %wh = map { $_ => 1 } grep { length } split /,/, ($ENV{WORDH} // "");
		my %ch = map { $_ => 1 } grep { length } split /,/, ($ENV{CJKH}  // "");
		my @hits;
		my $shapes = (($ENV{SHAPES} // "1") ne "0");
		if ($shapes) {
			# A. public IPv4 literals
			while (/(?<![\d.])(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})(?![\d.])/g) {
				my @o = ($1,$2,$3,$4); next if grep { $_ > 255 } @o;
				my ($a,$b,$c) = @o;
				next if $a==0 || $a==10 || $a==127;
				next if $a==172 && $b>=16 && $b<=31;
				next if $a==192 && $b==168;
				next if $a==169 && $b==254;
				next if $a==100 && $b>=64 && $b<=127;
				next if $a==192 && $b==0 && $c==2;
				next if $a==198 && $b==51 && $c==100;
				next if $a==203 && $b==0 && $c==113;
				next if $a>=224;
				push @hits, "public-IPv4 literal ($a.$b.x.x)";
			}
			# A2. public IPv6 literals. Candidate shapes are the standard compressed
			# and uncompressed forms (adapted from the widely-used RFC4291 regex);
			# excluded ranges mirror the IPv4 exclusions above:
			#   ::1        loopback         (cf. IPv4 127.0.0.0/8)
			#   ::         unspecified      (cf. IPv4 0.0.0.0)
			#   fc00::/7   unique-local     (cf. IPv4 RFC1918 private)
			#   fe80::/10  link-local       (cf. IPv4 169.254.0.0/16)
			#   2001:db8::/32 documentation (cf. IPv4 RFC5737 doc)
			#   ff00::/8   multicast        (cf. IPv4 >=224 multicast)
			while (/(?<![0-9A-Fa-f:])((?:[0-9A-Fa-f]{1,4}:){7}[0-9A-Fa-f]{1,4}|(?:[0-9A-Fa-f]{1,4}:){1,7}:|(?:[0-9A-Fa-f]{1,4}:){1,6}:[0-9A-Fa-f]{1,4}|(?:[0-9A-Fa-f]{1,4}:){1,5}(?::[0-9A-Fa-f]{1,4}){1,2}|(?:[0-9A-Fa-f]{1,4}:){1,4}(?::[0-9A-Fa-f]{1,4}){1,3}|(?:[0-9A-Fa-f]{1,4}:){1,3}(?::[0-9A-Fa-f]{1,4}){1,4}|(?:[0-9A-Fa-f]{1,4}:){1,2}(?::[0-9A-Fa-f]{1,4}){1,5}|[0-9A-Fa-f]{1,4}:(?::[0-9A-Fa-f]{1,4}){1,6}|:(?::[0-9A-Fa-f]{1,4}){1,7})(?![0-9A-Fa-f:])/g) {
				my $addr = lc $1;
				next if $addr eq "::1" || $addr eq "::";
				# Minimum-specificity gate: a real routable/assigned IPv6 literal
				# is written with at least one FULL 16-bit hextet (4 hex digits in
				# one unbroken colon-delimited segment) -- global-unicast prefixes
				# (2xxx/3xxx) are always written that way. Below that, the "::"-
				# compressed shape matches ubiquitous non-IP syntax too eagerly:
				# CSS pseudo-elements/classes (`::before`, `pre::-webkit-
				# scrollbar`), C++/Rust/Ruby namespace separators (`std::vector`,
				# `Foo::Bar`), and generic `a::b` code all parse as syntactically-
				# valid (if absurdly minimal) IPv6 shorthand.
				#
				# A same-total-digit-count gate (">=4 digits summed across all
				# segments") is NOT enough here: `h3::before` / `.status-
				# badge::before` / `.commitment-card::before` (real selectors)
				# each combine one short leading hex fragment (e.g. the "3" off
				# "h3", or the "e" off "badge") with the "bef" that "before"
				# happens to start with (b/e/f are all valid hex letters) and land
				# at EXACTLY 4 total digits split across two short segments,
				# passing a total-count gate while still not being an address.
				# Requiring one segment to independently reach the full 4 digits
				# closes that: no real host address is written any other way, and
				# no incidental code/CSS collision plausibly produces one unbroken
				# 4-hex-char run immediately adjacent to "::".
				my @hx = grep { length } split /:/, $addr;
				next unless grep { length($_) == 4 } @hx;
				my ($first) = $addr =~ /^([0-9a-f]{1,4})/;
				my $f = defined($first) ? hex($first) : 0;
				next if ($f & 0xffc0) == 0xfe80;   # fe80::/10 link-local
				next if ($f & 0xfe00) == 0xfc00;   # fc00::/7 unique-local
				next if ($f & 0xff00) == 0xff00;   # ff00::/8 multicast
				if ($f == 0x2001) {
					my ($second) = $addr =~ /^[0-9a-f]{1,4}:([0-9a-f]{1,4})/;
					next if defined($second) && hex($second) == 0x0db8;  # 2001:db8::/32 doc
				}
				push @hits, "public-IPv6 literal (redacted)";
			}
			# A3. Japanese mobile phone (070/080/090, optional separators). Boundaries
			# exclude adjacent alphanumerics so an 11-digit run inside a hex string
			# (e.g. a git SHA or a sha256 literal) is not mistaken for a phone.
			while (/(?<![0-9A-Za-z])0[789]0[-\s]?\d{4}[-\s]?\d{4}(?![0-9A-Za-z])/g) {
				push @hits, "phone-number literal (redacted)";
			}
			# A4. personal email (any domain NOT allowlisted)
			while (/[A-Za-z0-9._%+\-]+\@([A-Za-z0-9.\-]+\.[A-Za-z]{2,})/g) {
				my $dom = lc $1;
				next if $dom =~ /(?:^|\.)(?:metal\.freedom-yield\.com|freedom-yield\.com|anthropic\.com|(?:users\.)?noreply\.github\.com|example\.(?:com|org|net))$/;
				next if $dom =~ /\.(?:invalid|test|example|localhost|local)$/;   # RFC 6761/6762 reserved (placeholder), never real
				push @hits, "personal-email literal (redacted)";
			}
			# A5. ntfy topic literal (fy-metal-<32 hex>). A topic is the only
			# credential of a push channel (anyone who knows it can read/publish);
			# the real ones live only in mode-600 files on the hosts (the validator
			# host, and the web-host watch with a topic of its own). Constitution
			# 4.1 S5: never in a public file. Case-insensitive. A match needs a
			# non-alphanumeric character (or line start/end) on both sides, so a
			# topic inside a URL, a quote or KEY=VALUE is caught, while a 32-hex
			# run glued to more alphanumerics (a longer hash, or a letter right
			# before fy-metal-) is intentionally NOT matched: not a topic of this shape.
			while (/(?<![0-9A-Za-z])fy-metal-[0-9a-f]{32}(?![0-9A-Za-z])/gi) {
				push @hits, "ntfy-topic literal (redacted)";
			}
		}
		# B. forbidden ASCII word-literals by hash
		while (/([A-Za-z0-9_]{3,})/g) {
			push @hits, "forbidden handle/identifier (redacted)" if $wh{ sha256_hex(lc $1) };
		}
		# C. forbidden non-ASCII (CJK) literals by hash of raw bytes
		while (/([^\x00-\x7F]{3,})/g) {
			push @hits, "forbidden name/word (redacted)" if $ch{ sha256_hex($1) };
		}
		if (@hits) { my %s; print join("\n", grep { !$s{$_}++ } @hits), "\n"; }
		print "PUBLISH_GUARD_SCAN_OK";
	'
}

# pg_collect_findings <text> <shapes> <label>: scans the text and appends its findings
# (each with the label) to FINDINGS. A text that is empty is not scanned. No completion
# marker -> SCANNER_BROKEN=1.
pg_collect_findings() {
	[ -n "$1" ] || return 0
	pg_raw="$(pg_core_scan "$1" "$2")"
	case "$pg_raw" in
		*PUBLISH_GUARD_SCAN_OK)
			pg_found="${pg_raw%PUBLISH_GUARD_SCAN_OK}"
			pg_found="${pg_found%$'\n'}"
			[ -n "$pg_found" ] && FINDINGS="${FINDINGS:+$FINDINGS$'\n'}$(printf '%s\n' "$pg_found" | sed "s/\$/$3/")"
			;;
		*) SCANNER_BROKEN=1 ;;
	esac
}
SCANNER_BROKEN=0
FINDINGS=""
pg_collect_findings "$SCAN_TEXT" 1 ""
pg_collect_findings "$BIN_TEXT" 0 " (in a binary file)"

if [ "$SCANNER_BROKEN" -eq 1 ]; then
	{
		echo "=== PUBLISH_GUARD_BLOCK ==="
		echo "Context: ${CTX:-$MODE}"
		echo "The content scanner did not run to completion (perl missing, crashed,"
		echo "killed, or Digest::SHA unavailable), so this content was NEVER checked"
		echo "for host IP / handle / name / phone / email. Failing closed."
		echo
		echo "Fix: make a working perl with Digest::SHA available on PATH, then retry."
	} >&2
	exit "$BLOCK_EXIT"
fi

# ---- D: optional local denylist (exact substrings, gitignored) ----
DENY_HIT=""
DENY_TEXT="${SCAN_TEXT}${BIN_TEXT:+$'\n'$BIN_TEXT}"
if [ -f "$DENYLIST_FILE" ]; then
	while IFS= read -r line || [ -n "$line" ]; do
		[ -z "$line" ] && continue
		case "$line" in \#*) continue ;; esac
		# Pure-ASCII-word entries -> whole-word match, so a company/handle slug
		# does not false-positive as a substring of an unrelated word (a short
		# slug appearing inside e.g. "inspiring" / "aspiring"). Entries with
		# @ . digits, or non-ASCII (emails / phone / IP / CJK names) -> substring
		# match: they are unique enough and this catches prose embedding.
		if printf '%s' "$line" | LC_ALL=C grep -qE '^[A-Za-z0-9_]+$'; then
			gflags="-wqF"
		else
			gflags="-qF"
		fi
		if printf '%s' "$DENY_TEXT" | LC_ALL=C grep -a $gflags -- "$line"; then
			DENY_HIT="local denylist entry matched (redacted)"
			break
		fi
	done < "$DENYLIST_FILE"
fi

if [ -n "$FINDINGS" ] || [ -n "$DENY_HIT" ]; then
	{
		echo "=== PUBLISH_GUARD_BLOCK ==="
		echo "Context: ${CTX:-$MODE}"
		echo "Forbidden host identifier / operator PII would be published. Blocked (fail-closed)."
		[ -n "$FINDINGS" ] && printf '%s\n' "$FINDINGS"
		[ -n "$DENY_HIT" ] && printf '%s\n' "$DENY_HIT"
		echo
		echo "Fix: use an RFC5737 doc IP (192.0.2/198.51.100/203.0.113.x) or a 2001:db8::/32 doc"
		echo "     IPv6 not a real host IP;"
		echo "     never commit the operator handle / real name / company name / phone / personal email"
		echo "     / validator SSH key name. Keep genuinely local files gitignored."
	} >&2
	exit "$BLOCK_EXIT"
fi

exit 0
