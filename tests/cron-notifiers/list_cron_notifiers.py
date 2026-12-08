#!/usr/bin/env python3
"""list_cron_notifiers.py - count the cron entries that can reach fyd_notify, and prove no line or word was lost.

Spec: docs/superpowers/specs/2026-12-03-cron-entry-conservation-design.md (chapters 7 and 9).
Reads (never writes) the repo, the registry table and the rendered cron files; writes four files into --out:

  cron-notifiers.tsv      one row per entry that reaches fyd_notify, and one row per thing that cannot be followed (unknown)
      columns: line_key  cron_name  installer  entry  notifier  how  relation  machine
        line_key = <cron name>:<line number of the rendered file> (or <name>:host-only / <name>:periodic / * for all-crons)
        how      = <src>:<entry>[>kind:<next>...](route)   src = cron | env;  route = i | iii:<fn>@<lib>
                   all-crons | unknown:<reason>[:<file>]
        relation = transition | daily | unknown
  not-cron-notifiers.tsv  entries that were followed and do not reach fyd_notify (line_key cron_name installer entry)
  env-settings.tsv        plain env values, kept and not dropped (line_key cron_name name value)
  counts.txt              key=value lines of every count the checks use

Everything that goes in comes out of exactly one exit (spec 7.1 / 7.2); a count that does not match ends the run with 3.
A shape this tool does not know is `unknown`, never silently skipped (芯の規則 5.3).

Exit: 0 written / 2 input missing or unreadable / 3 conservation, registry coverage or stale registry / 4 a registered generator was not rendered.
Standard library only (shlex, re, json, argparse, os, sys).
"""
import argparse
import json
import os
import re
import shlex
import sys
from collections import deque, namedtuple

# ---- 9.2 constants (the one place that defines them) ----------------------------------------------------------
REGISTRY_REL = "tests/lib/cron-generators.tsv"
CRON_RC_BASENAME = "notify-cron-rc.sh"
SIDE_EFFECTS_REL = "scripts/lib/side-effects.sh"
LIB_DIR_REL = "scripts/lib"
SCRIPT_DIRS = ("scripts", "bin")
STEPS_JSON_REL = "docs/cycle-transition-steps.json"
PUBLICATION_JSON_REL = "deploy/publication.json"
TRANSITION_NAME_RE = re.compile(r"cycle|anchor|transition|renewal")
WEB_HOST_INSTALLER_RE = re.compile(r"web-host")
CRON_SPECIAL_SCHEDULES = ("@reboot", "@yearly", "@annually", "@monthly", "@weekly", "@daily", "@midnight", "@hourly")
RUN_WORDS = ("bash", "sh", "/bin/bash", "/bin/sh")
PYTHON_WORDS = ("python3", "/usr/bin/python3")
CRON_WORD_MARKERS = ("/etc/cron.", "crontab")     # a file with one of these words writes or edits cron files (7.6 (b))
EXIT_OK = 0
EXIT_INPUT_MISSING = 2
EXIT_NOT_CONSERVED = 3
EXIT_RENDER_FAILED = 4
OUT_CRON_NOTIFIERS = "cron-notifiers.tsv"
OUT_NOT_NOTIFIERS = "not-cron-notifiers.tsv"
OUT_ENV_SETTINGS = "env-settings.tsv"
OUT_COUNTS = "counts.txt"

# the table shapes shared with tests/lib/cron-render.sh (the join between the two lanes: do not change)
REGISTRY_HEADER = ["path", "kind", "cron_name", "cron_kind", "render", "render_values", "lint", "reason"]
RENDERED_HEADER = ["generator", "cron_name", "cron_kind", "file"]
REGISTRY_KINDS = ("generator", "editor", "periodic", "mention")
CRON_KINDS = ("cron-d", "crontab")
RENDERED_TSV_NAME = "rendered.tsv"
NO_VALUE = "-"

PROG = "list_cron_notifiers"
SCRIPT_SUFFIXES = (".sh", ".py")
SUBJECT_MAX = 60

# ---- patterns (7.1 / 7.2 / 7.5) --------------------------------------------------------------------------------
_NUM_FIELD = r"[0-9*][0-9,*/-]*"
_NAME_FIELD = r"(?:" + _NUM_FIELD + r"|[A-Za-z]{3}(?:[,-][A-Za-z]{3})*)"
SCHEDULE_PATTERN = (
    r"(?:" + "|".join(re.escape(s) for s in CRON_SPECIAL_SCHEDULES) + r"|"
    + _NUM_FIELD + r"(?:[ \t]+" + _NUM_FIELD + r"){2}[ \t]+" + _NAME_FIELD + r"[ \t]+" + _NAME_FIELD + r")"
)
CRON_LINE_RE = re.compile(r"^[ \t]*(" + SCHEDULE_PATTERN + r")(?:[ \t]+(.*))?$")
STATIC_CRON_LINE_RE = re.compile(
    r"^[ \t]*(?:[A-Za-z_][A-Za-z0-9_]*=[\"'])?(?:" + SCHEDULE_PATTERN + r"|\$\{[A-Z_]*(?:CRON|SCHEDULE)[A-Z_]*\})(?:[ \t]+|$)"
)
ENV_LINE_RE = re.compile(r"^[ \t]*([A-Za-z_][A-Za-z0-9_]*)=(.*)$")
ENV_WORD_RE = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)=(.*)$", re.S)
COMMENT_LINE_RE = re.compile(r"^[ \t]*#")
FRAME_ECHO_RE = re.compile(r"^=== \S+ (?:start|end)\b")
FRAME_RC_WORD = "rc=$?"
INLINE_FLAG_RE = re.compile(r"^-[A-Za-z]*c[A-Za-z]*$")
INLINE_FLAGS_IN_TEXT_RE = re.compile(r"(?:^|[ \t])-[A-Za-z]*c[A-Za-z]*(?=[ \t]|$)")
SCRIPT_TOKEN_RE = re.compile(r"[A-Za-z0-9_./${}-]+[.](?:sh|py)")
LONE_VAR_RE = re.compile(r"^\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?$")
ASSIGN_RE = re.compile(r"^[ \t]*(?:(?:local|readonly|export)[ \t]+)?([A-Za-z_][A-Za-z0-9_]*)=(.*)$")
CALL_FYD_RE = re.compile(
    r"(?:^|[;&|({!]|(?:^|[ \t])(?:then|do|else|elif|if|while|until))[ \t]*fyd_notify(?:[ \t]|$)"
)
RUN_TARGET_RE = re.compile(
    r"(?:^|[;&|({!]|[ \t](?:then|do|else))[ \t]*(?:bash|sh|source|exec|\.|python3)((?:[ \t]+-[A-Za-z-]+)*)[ \t]+([^;|&]+)"
)
DIRECT_CALL_RE = re.compile(r"^[ \t]*\"?([^\s\"]*\.sh)\"?(?:\s|$)")
HEAD_VAR_CALL_RE = re.compile(r"^[ \t]*\"?\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?\"?(?:[ \t]|$)")
FUNC_START_RE = re.compile(r"^(?:function[ \t]+)?([A-Za-z_][A-Za-z0-9_]*)[ \t]*\(\)[ \t]*\{")
FUNC_END_RE = re.compile(r"^\}")
SEPARATOR_CHARS = frozenset(";&|()")
BRACE_SEPARATORS = ("{", "}")

# ---- shapes ----------------------------------------------------------------------------------------------------
Segment = namedtuple("Segment", "words after_pipe is_last")
Outcome = namedtuple("Outcome", "kind reason subject paths")     # kind: frame / harmless / entry / unknown
FileLine = namedtuple("FileLine", "kind name value command reason")  # kind: blank / comment / env / cron / unknown
RepoModel = namedtuple("RepoModel", "index graph hits marks steps")
RegistryRow = namedtuple("RegistryRow", "path kind cron_name cron_kind render render_values lint reason")
RenderedRow = namedtuple("RenderedRow", "generator cron_name cron_kind file")


class InputError(Exception):
    """An input that is missing or unreadable (exit 2)."""


def warn(message):
    sys.stderr.write("%s: %s\n" % (PROG, message))


def basename_of(path):
    return path.rsplit("/", 1)[-1]


def subject_label(text):
    return re.sub(r"[ \t]+", " ", text).strip()[:SUBJECT_MAX]


# ---- reading inputs ---------------------------------------------------------------------------------------------
def read_text(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as handle:
            return handle.read()
    except OSError as err:
        raise InputError("cannot read %s (%s)" % (path, err.strerror))


def read_table(path, header, what):
    """A TAB table whose first line is exactly `header`; every other non-empty line has as many columns."""
    lines = read_text(path).split("\n")
    if not lines or lines[0].rstrip("\r").split("\t") != header:
        raise InputError("%s: the header line is not `%s`" % (what, "\t".join(header)))
    rows = []
    for number, line in enumerate(lines[1:], 2):
        line = line.rstrip("\r")
        if line == "":
            continue
        cells = line.split("\t")
        if len(cells) != len(header):
            raise InputError("%s line %d: %d columns, want %d" % (what, number, len(cells), len(header)))
        rows.append(cells)
    return rows


def read_registry(path):
    rows = [RegistryRow(*cells) for cells in read_table(path, REGISTRY_HEADER, "registry")]
    for row in rows:
        if row.kind not in REGISTRY_KINDS:
            raise InputError("registry: unknown kind `%s` for %s" % (row.kind, row.path))
        if row.kind == "generator" and row.cron_kind not in CRON_KINDS:
            raise InputError("registry: unknown cron_kind `%s` for %s" % (row.cron_kind, row.path))
        if row.kind == "mention" and row.reason == NO_VALUE:
            raise InputError("registry: a mention row needs a reason (%s)" % row.path)
    return rows


def read_rendered(rendered_dir):
    """The rows of <rendered dir>/rendered.tsv, each with the text of its cron file."""
    table = os.path.join(rendered_dir, RENDERED_TSV_NAME)
    rows = []
    for cells in read_table(table, RENDERED_HEADER, RENDERED_TSV_NAME):
        row = RenderedRow(*cells)
        if row.cron_kind not in CRON_KINDS:
            raise InputError("%s: unknown cron_kind `%s` for %s" % (RENDERED_TSV_NAME, row.cron_kind, row.cron_name))
        rows.append(row)
    texts = {row.file: read_text(os.path.join(rendered_dir, row.file)) for row in rows}
    return rows, texts


def list_repo_scripts(repo):
    """Every script file of scripts/ (*.sh, *.py) and bin/ (all), as repo-relative paths, sorted."""
    found = []
    for top in SCRIPT_DIRS:
        for root, dirs, names in os.walk(os.path.join(repo, top)):
            dirs.sort()
            for name in sorted(names):
                full = os.path.join(root, name)
                rel = os.path.relpath(full, repo)
                if not os.path.isfile(full):
                    continue
                if top == "scripts" and not rel.endswith(SCRIPT_SUFFIXES):
                    continue
                found.append(rel)
    return sorted(found)


def read_json_if_present(path):
    if not os.path.isfile(path):
        return None
    try:
        return json.loads(read_text(path))
    except ValueError as err:
        raise InputError("%s is not valid JSON (%s)" % (path, err))


def load_step_scripts(repo):
    """scripts named by docs/cycle-transition-steps.json (a transition marker for `relation`)."""
    data = read_json_if_present(os.path.join(repo, STEPS_JSON_REL))
    names = set()
    steps = data.get("steps", []) if isinstance(data, dict) else []
    for step in steps:
        for script in (step.get("scripts", []) if isinstance(step, dict) else []):
            if isinstance(script, str):
                names.add("scripts/" + script)
    return names


def load_host_only_crons(repo):
    """cron file names whose installer is not in the repo (deploy/publication.json), with the machine they run on."""
    data = read_json_if_present(os.path.join(repo, PUBLICATION_JSON_REL))
    found = {}
    publications = data.get("publications", []) if isinstance(data, dict) else []
    for publication in publications:
        owner = publication.get("owner") if isinstance(publication, dict) else None
        if not isinstance(owner, dict) or owner.get("cron_installer_in_repo") is not False:
            continue
        name = owner.get("cron_file")
        if isinstance(name, str) and name:
            found.setdefault(name, owner.get("runs_on") if isinstance(owner.get("runs_on"), str) else NO_VALUE)
    return found


# ---- logical lines of a shell script -----------------------------------------------------------------------------
def ends_with_continuation(piece):
    return (len(piece) - len(piece.rstrip("\\"))) % 2 == 1


def read_logical_lines(text):
    """Non-comment lines of a shell file; a line ending in a backslash is joined with the next one (spec 7.5)."""
    logical = []
    pending = None
    for physical in text.split("\n"):
        piece = physical.rstrip("\r")
        if pending is None and COMMENT_LINE_RE.match(piece):
            continue
        if ends_with_continuation(piece):
            pending = (pending or "") + piece[:-1] + " "
            continue
        logical.append((pending or "") + piece)
        pending = None
    if pending is not None:
        logical.append(pending)
    return logical


# ---- 7.4 the one place that turns a path word into repo scripts ----------------------------------------------------
def resolve_script_path(word, index):
    """A path word -> (repo scripts, None) or ([], reason). The last name decides: a `$` there is `var-path` (a path we cannot read),
    else the name is looked up under scripts/ and bin/ (a `$` only in the directory part does not change the name)."""
    name = basename_of(word).strip("\"'")
    if "$" in name:
        return [], "var-path"
    paths = index.get(name)
    if paths:
        return list(paths), None
    return [], "not-in-repo"


# ---- 7.1 a line of a rendered cron file --------------------------------------------------------------------------
def classify_cron_file_line(line, cron_kind):
    """One line -> FileLine. A line that matches no form is kind `unknown` (reason `not-a-cron-line`), never dropped."""
    if line.strip() == "":
        return FileLine("blank", "", "", "", "")
    if COMMENT_LINE_RE.match(line):
        return FileLine("comment", "", "", "", "")
    env = ENV_LINE_RE.match(line)
    if env:
        return FileLine("env", env.group(1), unquote(env.group(2).strip()), "", "")
    cron = CRON_LINE_RE.match(line)
    if cron:
        rest = cron.group(2) or ""
        if cron_kind == "cron-d":
            parts = rest.split(None, 1)          # the user column of /etc/cron.d is not part of the command
            rest = parts[1] if len(parts) == 2 else ""
        return FileLine("cron", "", "", rest, "")
    return FileLine("unknown", "", "", "", "not-a-cron-line")


def unquote(value):
    if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
        return value[1:-1]
    return value


# ---- 7.2 the segments of a command ---------------------------------------------------------------------------------
def is_separator_token(token):
    return token in BRACE_SEPARATORS or (token != "" and all(ch in SEPARATOR_CHARS for ch in token))


def is_redirect_token(token):
    return token != "" and all(ch in "<>&" for ch in token) and ("<" in token or ">" in token)


def split_command_segments(command):
    """Split a cron command at ; && || | & { } ( ) with shlex; a redirection and its target word are dropped.
    Raises ValueError when shlex cannot read it (the caller makes the whole line `unknown:unparsable`)."""
    lexer = shlex.shlex(command, posix=True, punctuation_chars=True)
    lexer.commenters = ""
    lexer.whitespace_split = True
    segments = []
    current = []
    after_pipe = False
    drop_target = False
    for token in list(lexer):
        if drop_target:
            drop_target = False
            if not is_separator_token(token) and not is_redirect_token(token):
                continue
        if is_redirect_token(token):
            if current and current[-1].isdigit():
                current.pop()                    # the fd number of `2>`
            drop_target = True
        elif is_separator_token(token):
            if current:
                segments.append((current, after_pipe))
            current = []
            after_pipe = token == "|"
        else:
            current.append(token)
    if current:
        segments.append((current, after_pipe))
    return [Segment(words, piped, number == len(segments) - 1) for number, (words, piped) in enumerate(segments)]


def peel_leading_env(words):
    """A segment's leading NAME=value words (the env of that command) -> ([(name, value)], the rest of the words)."""
    envs = []
    position = 0
    while position < len(words):
        match = ENV_WORD_RE.match(words[position])
        if match is None:
            break
        envs.append((match.group(1), match.group(2)))
        position += 1
    return envs, words[position:]


def classify_env_value(value, index):
    """7.3: a value -> ("entry", scripts) / ("unknown", reason) / ("setting", None)."""
    if "$" in value:
        return "unknown", "var-path"
    words = value.split()
    last = words[-1] if words else ""
    paths, _ = resolve_script_path(last, index)
    if paths:
        return "entry", paths
    if last.endswith(SCRIPT_SUFFIXES):
        return "unknown", "not-in-repo"
    return "setting", None


def outcome_from_path_word(word, index):
    paths, reason = resolve_script_path(word, index)
    if paths:
        return Outcome("entry", None, word, tuple(paths))
    return Outcome("unknown", reason, word, ())


def classify_run_command(words, index):
    """bash / sh / python3 + flags + a path word (7.2 rows for the run words)."""
    head = words[0] if words else ""
    position = 1
    while position < len(words) and words[position].startswith("-"):
        position += 1
    flags = words[1:position]
    rest = words[position:]
    if any(INLINE_FLAG_RE.match(flag) for flag in flags):
        return Outcome("unknown", "inline-shell", subject_label(" ".join(words)), ())
    if not rest:
        return Outcome("unknown", "unlisted-command", head, ())
    if head in RUN_WORDS and basename_of(rest[0]) == CRON_RC_BASENAME:
        return Outcome("frame", None, "rc-notify", ())
    return outcome_from_path_word(rest[0], index)


def classify_segment(segment, index):
    """7.2: one segment -> Outcome, by the table from the top (the first row that fits)."""
    words = segment.words
    if not words:
        return Outcome("unknown", "unlisted-command", NO_VALUE, ())
    head = words[0]
    if head == "echo" and FRAME_ECHO_RE.match(" ".join(words[1:])):
        return Outcome("frame", None, "echo", ())
    if head in RUN_WORDS or head in PYTHON_WORDS:
        return classify_run_command(words, index)
    if head == "cd":
        return Outcome("harmless", None, "cd", ())
    if head == "logger" and segment.after_pipe and segment.is_last:
        return Outcome("harmless", None, "logger", ())
    if "/" in head or "$" in head:
        return outcome_from_path_word(head, index)
    return Outcome("unknown", "unlisted-command", head, ())


def classify_cron_command(command, index):
    """-> (outcomes of the command segments, [(name, value, env outcome)] of the leading envs). Raises ValueError on a shlex failure."""
    outcomes = []
    env_items = []
    for segment in split_command_segments(command):
        if segment.words == [FRAME_RC_WORD]:
            outcomes.append(Outcome("frame", None, "rc", ()))
            continue
        envs, words = peel_leading_env(segment.words)
        env_items.extend((name, value, classify_env_value(value, index)) for name, value in envs)
        if words:
            outcomes.append(classify_segment(Segment(words, segment.after_pipe, segment.is_last), index))
    return outcomes, env_items


# ---- 7.5 call graph and fyd_notify callers --------------------------------------------------------------------------
def first_assignments(lines):
    """name -> the script tokens in the first assignment of that name in the file."""
    found = {}
    for line in lines:
        match = ASSIGN_RE.match(line)
        if match and match.group(1) not in found:
            found[match.group(1)] = [m.group(0) for m in SCRIPT_TOKEN_RE.finditer(match.group(2))]
    return found


def edges_for_tokens(tokens, kind, index):
    edges = []
    for token in tokens:
        paths, _ = resolve_script_path(token, index)
        edges.extend((path, kind) for path in paths)
    return edges


def edges_for_variable(name, assignments, index):
    """A variable run at the head of a line / as a run target: an edge when the file assigns it a script, else a mark."""
    tokens = assignments.get(name)
    if tokens:
        return edges_for_tokens(tokens, "var", index), []
    return [], ["var-path"]


def edges_for_run_target(flags, target, assignments, index):
    if INLINE_FLAGS_IN_TEXT_RE.search(flags):
        return [], ["inline-shell"]
    token = SCRIPT_TOKEN_RE.search(target)
    if token:
        paths, reason = resolve_script_path(token.group(0), index)
        if paths:
            return [(path, "bash") for path in paths], []
        return [], (["var-path"] if reason == "var-path" else [])
    target_words = target.split()
    first = target_words[0].strip("\"'") if target_words else ""
    if not first.startswith("$"):
        return [], []
    lone = LONE_VAR_RE.match(first)
    if lone:
        return edges_for_variable(lone.group(1), assignments, index)
    return [], ["var-path"]


def edges_for_line(line, assignments, index):
    """The edges (target, kind) and marks a logical line of a script gives (the table of 7.5)."""
    edges = []
    marks = []
    for match in RUN_TARGET_RE.finditer(line):
        found_edges, found_marks = edges_for_run_target(match.group(1), match.group(2), assignments, index)
        edges.extend(found_edges)
        marks.extend(found_marks)
    direct = DIRECT_CALL_RE.match(line)
    if direct:
        edges.extend((path, "direct") for path in resolve_script_path(direct.group(1), index)[0])
    head_var = HEAD_VAR_CALL_RE.match(line)
    if head_var:
        found_edges, found_marks = edges_for_variable(head_var.group(1), assignments, index)
        edges.extend(found_edges)
        marks.extend(found_marks)
    return edges, marks


def build_call_graph(lines_by_file, index):
    """-> (graph: file -> sorted [(target, kind)], marks: file -> set of mark kinds)."""
    graph = {}
    marks = {}
    for path, lines in lines_by_file.items():
        assignments = first_assignments(lines)
        found = set()
        for line in lines:
            line_edges, line_marks = edges_for_line(line, assignments, index)
            found.update(line_edges)
            if line_marks:
                marks.setdefault(path, set()).update(line_marks)
        graph[path] = sorted(found)
    return graph, marks


def top_level_lines(lines):
    """Lines outside any `name() {` ... `}` block (only these run when a lib is sourced)."""
    kept = []
    inside = False
    for line in lines:
        if FUNC_START_RE.match(line):
            inside = True
        elif inside and FUNC_END_RE.match(line):
            inside = False
        elif not inside:
            kept.append(line)
    return kept


def collect_lib_functions(lines_by_file):
    """(lib, function) pairs whose body calls fyd_notify, sorted."""
    found = set()
    for path, lines in lines_by_file.items():
        if not path.startswith(LIB_DIR_REL + "/"):
            continue
        current = ""
        for line in lines:
            start = FUNC_START_RE.match(line)
            if start:
                current = start.group(1)
            elif FUNC_END_RE.match(line):
                current = ""
            elif current and CALL_FYD_RE.search(line):
                found.add((path, current))
    return sorted(found)


def command_position_call_re(function_name):
    return re.compile(r"(?:^|[;&|({!]|[ \t](?:then|do|else|if))[ \t]*" + re.escape(function_name) + r"(?:[ \t]|$)")


def find_notifier_hits(lines_by_file):
    """file -> how it calls fyd_notify: `i` (a call of its own) or `iii:<fn>@<lib>` (a call of a lib function that calls it)."""
    hits = {}
    for path in sorted(lines_by_file):
        lines = lines_by_file[path]
        scanned = top_level_lines(lines) if path.startswith(LIB_DIR_REL + "/") else lines
        if any(CALL_FYD_RE.search(line) for line in scanned):
            hits[path] = "i"
    for lib, function_name in collect_lib_functions(lines_by_file):
        lib_name = basename_of(lib)
        call_re = command_position_call_re(function_name)
        for path in sorted(lines_by_file):
            lines = lines_by_file[path]
            if path == lib or path in hits:
                continue
            if any(lib_name in line for line in lines) and any(call_re.search(line) for line in lines):
                hits[path] = "iii:%s@%s" % (function_name, lib)
    return hits


def walk_entry(entry, source, model):
    """Breadth-first from one entry script -> ([(notifier, how, relation)], first marked file as (file, kind) or None)."""
    previous = {entry: None}
    kinds = {}
    queue = deque([entry])
    found = []
    marked = None
    while queue:
        current = queue.popleft()
        if current in model.hits:
            found.append(describe_path(entry, source, current, previous, kinds, model))
        if marked is None and current in model.marks:
            marked = (current, sorted(model.marks[current])[-1])
        for target, kind in model.graph.get(current, []):
            if target not in previous:
                previous[target] = current
                kinds[target] = kind
                queue.append(target)
    return found, marked


def describe_path(entry, source, hit, previous, kinds, model):
    nodes = []
    node = hit
    while node is not None:
        nodes.append(node)
        node = previous[node]
    nodes.reverse()
    labels = ["%s:%s" % (source if node == entry else kinds[node], basename_of(node)) for node in nodes]
    transition = any(TRANSITION_NAME_RE.search(basename_of(node)) or node in model.steps for node in nodes)
    return hit, "%s(%s)" % (">".join(labels), model.hits[hit]), "transition" if transition else "daily"


# ---- 7.6 registry coverage ---------------------------------------------------------------------------------------
def count_static_cron_lines(text):
    return sum(1 for line in read_logical_lines(text) if STATIC_CRON_LINE_RE.match(line))


def find_generator_candidates(texts):
    """repo files that write cron lines: (a) a non-comment line that starts like a schedule, or (b) the words /etc/cron. or crontab."""
    candidates = set()
    for path, text in texts.items():
        if count_static_cron_lines(text) > 0 or any(marker in text for marker in CRON_WORD_MARKERS):
            candidates.add(path)
    return candidates


def check_registry_coverage(candidates, registry, repo):
    problems = []
    registered = {row.path for row in registry}
    for path in sorted(candidates - registered):
        problems.append("a cron candidate is not in the registry: %s" % path)
    for path in sorted(registered):
        if not os.path.isfile(os.path.join(repo, path)):
            problems.append("a registry row names a file the repo does not have: %s" % path)
    return problems


def find_unrendered_generators(registry, rendered):
    done = {(row.generator, row.cron_name) for row in rendered}
    return ["a registered generator was not rendered: %s (%s)" % (row.path, row.cron_name)
            for row in registry if row.kind == "generator" and (row.path, row.cron_name) not in done]


def check_rendered_count(static_counts, rendered_counts):
    """7.6: per generator, the cron lines rendered = the schedule lines written in the installer."""
    problems = []
    for path in sorted(static_counts):
        if static_counts[path] != rendered_counts.get(path, 0):
            problems.append("rendered cron lines differ from the installer's schedule lines: %s (installer %d, rendered %d)"
                            % (path, static_counts[path], rendered_counts.get(path, 0)))
    return problems


# ---- 7.1 / 7.2 conservation --------------------------------------------------------------------------------------
def check_line_conservation(counts):
    parts = counts["blank"] + counts["comment"] + counts["env"] + counts["cron"] + counts["unknown_lines"]
    if parts != counts["lines"]:
        return ["line conservation: %d lines read, %d in an exit" % (counts["lines"], parts)]
    return []


def check_segment_conservation(counts):
    parts = counts["frame"] + counts["harmless"] + counts["entry"] + counts["unknown_segments"]
    if parts != counts["segments"]:
        return ["segment conservation: %d segments read, %d in an exit" % (counts["segments"], parts)]
    return []


# ---- the analysis of the rendered files ------------------------------------------------------------------------------
def machine_of(installer):
    return "web-host" if WEB_HOST_INSTALLER_RE.search(installer) else "validator-host"


COUNT_KEYS = ("files", "lines", "blank", "comment", "env", "cron", "unknown_lines", "segments", "frame", "harmless", "entry",
              "unknown_segments", "env_setting", "env_entry", "env_unknown")


class Analysis(object):
    """The rows and counts collected while the rendered files are read."""

    def __init__(self):
        self.rows = set()
        self.not_rows = set()
        self.settings = set()
        self.counts = dict.fromkeys(COUNT_KEYS, 0)
        self.rendered_cron_lines = {}
        self.rc_notify_seen = False


def add_unknown_row(analysis, key, cron_name, installer, subject, reason, machine):
    analysis.rows.add((key, cron_name, installer, subject or NO_VALUE, NO_VALUE, "unknown:" + reason, "unknown", machine))


def add_entry_rows(analysis, key, row_info, paths, source, model):
    cron_name, installer, machine = row_info
    for path in paths:
        found, marked = walk_entry(path, source, model)
        for notifier, how, relation in found:
            analysis.rows.add((key, cron_name, installer, path, notifier, how, relation, machine))
        if not found and marked:
            add_unknown_row(analysis, key, cron_name, installer, path, "%s:%s" % (marked[1], basename_of(marked[0])), machine)
        elif not found:
            analysis.not_rows.add((key, cron_name, installer, path))


def add_env_item(analysis, key, row_info, name, value, outcome, model):
    cron_name, installer, machine = row_info
    kind, detail = outcome
    if kind == "setting":
        analysis.counts["env_setting"] += 1
        analysis.settings.add((key, cron_name, name, value))
    elif kind == "entry":
        analysis.counts["env_entry"] += 1
        add_entry_rows(analysis, key, row_info, detail, "env", model)
    else:
        analysis.counts["env_unknown"] += 1
        add_unknown_row(analysis, key, cron_name, installer, value, detail, machine)


def add_command_rows(analysis, key, row_info, command, model):
    """The rows of one cron line's command; tallies every segment into exactly one exit."""
    cron_name, installer, machine = row_info
    counts = analysis.counts
    try:
        outcomes, env_items = classify_cron_command(command, model.index)
    except ValueError:
        counts["segments"] += 1
        counts["unknown_segments"] += 1
        add_unknown_row(analysis, key, cron_name, installer, subject_label(command), "unparsable", machine)
        return
    counts["segments"] += len(outcomes)
    for name, value, outcome in env_items:
        add_env_item(analysis, key, row_info, name, value, outcome, model)
    produced = 0
    for outcome in outcomes:
        if outcome.kind == "entry":
            counts["entry"] += 1
            produced += 1
            add_entry_rows(analysis, key, row_info, outcome.paths, "cron", model)
        elif outcome.kind == "unknown":
            counts["unknown_segments"] += 1
            produced += 1
            add_unknown_row(analysis, key, cron_name, installer, outcome.subject, outcome.reason, machine)
        else:
            counts[outcome.kind] += 1
            analysis.rc_notify_seen = analysis.rc_notify_seen or outcome.subject == "rc-notify"
    if produced == 0:
        add_unknown_row(analysis, key, cron_name, installer, subject_label(command), "no-entry", machine)


def analyze_rendered_file(analysis, row, text, model):
    installer = basename_of(row.generator)
    row_info = (row.cron_name, installer, machine_of(installer))
    lines = text.split("\n")
    if lines and lines[-1] == "":
        lines.pop()
    analysis.counts["files"] += 1
    analysis.counts["lines"] += len(lines)
    for number, line in enumerate(lines, 1):
        key = "%s:%d" % (row.cron_name, number)
        parsed = classify_cron_file_line(line, row.cron_kind)
        analysis.counts["unknown_lines" if parsed.kind == "unknown" else parsed.kind] += 1
        if parsed.kind == "cron":
            analysis.rendered_cron_lines[row.generator] = analysis.rendered_cron_lines.get(row.generator, 0) + 1
            add_command_rows(analysis, key, row_info, parsed.command, model)
        elif parsed.kind == "env":
            add_env_item(analysis, key, row_info, parsed.name, parsed.value, classify_env_value(parsed.value, model.index), model)
        elif parsed.kind == "unknown":
            add_unknown_row(analysis, key, row.cron_name, installer, subject_label(line), parsed.reason, row_info[2])


def add_all_crons_row(analysis, model):
    """One row stands for the failure notice every cron line ends with (it is a frame, not an entry)."""
    if not analysis.rc_notify_seen:
        return
    paths = model.index.get(CRON_RC_BASENAME, [])
    if paths and paths[0] in model.hits:
        analysis.rows.add(("*", "*", NO_VALUE, paths[0], paths[0], "all-crons", "daily", "all"))
    else:
        analysis.rows.add(("*", "*", NO_VALUE, paths[0] if paths else CRON_RC_BASENAME, NO_VALUE,
                           "unknown:all-crons-not-a-notifier", "unknown", "all"))


def add_registry_rows(analysis, registry, rendered, host_only):
    """periodic (7.6) and host-only (7.7) crons are not rendered: each is one unknown row, so that nothing is invisible."""
    for row in registry:
        if row.kind == "periodic":
            installer = basename_of(row.path)
            add_unknown_row(analysis, "%s:periodic" % row.cron_name, row.cron_name, installer, row.path,
                            "periodic-script", machine_of(installer))
    rendered_names = {row.cron_name for row in rendered}
    for name in sorted(set(host_only) - rendered_names):
        add_unknown_row(analysis, "%s:host-only" % name, name, NO_VALUE, NO_VALUE, "host-only", host_only[name])


def analyze_rendered(registry, rendered, texts, model, host_only):
    analysis = Analysis()
    for row in rendered:
        analyze_rendered_file(analysis, row, texts[row.file], model)
    add_all_crons_row(analysis, model)
    add_registry_rows(analysis, registry, rendered, host_only)
    return analysis


# ---- output --------------------------------------------------------------------------------------------------------
def write_outputs(out_dir, analysis):
    os.makedirs(out_dir, exist_ok=True)
    tables = ((OUT_CRON_NOTIFIERS, analysis.rows), (OUT_NOT_NOTIFIERS, analysis.not_rows), (OUT_ENV_SETTINGS, analysis.settings))
    for name, rows in tables:
        with open(os.path.join(out_dir, name), "w", encoding="utf-8") as handle:
            handle.write("".join("\t".join(row) + "\n" for row in sorted(rows)))
    counts = dict(analysis.counts)
    counts["rows"] = len(analysis.rows)
    counts["not_rows"] = len(analysis.not_rows)
    counts["settings"] = len(analysis.settings)
    counts["transition"] = sum(1 for row in analysis.rows if row[6] == "transition")
    counts["daily"] = sum(1 for row in analysis.rows if row[6] == "daily")
    counts["unknown_rows"] = sum(1 for row in analysis.rows if row[6] == "unknown")
    with open(os.path.join(out_dir, OUT_COUNTS), "w", encoding="utf-8") as handle:
        handle.write("".join("%s=%d\n" % (key, counts[key]) for key in sorted(counts)))


# ---- entry point ----------------------------------------------------------------------------------------------------
def load_repo_model(repo, texts):
    """texts: repo file -> text of every script. -> the model the walk reads."""
    index = {}
    for path in texts:
        index.setdefault(basename_of(path), []).append(path)
    lines_by_file = {path: read_logical_lines(text) for path, text in texts.items() if path != SIDE_EFFECTS_REL}
    graph, marks = build_call_graph(lines_by_file, index)
    return RepoModel(index, graph, find_notifier_hits(lines_by_file), marks, load_step_scripts(repo))


def load_inputs(args):
    """Everything the checks need, or InputError."""
    for label, path, is_dir in (("repo", args.repo, True), ("registry", args.registry, False), ("rendered dir", args.rendered, True)):
        if not (os.path.isdir(path) if is_dir else os.path.isfile(path)):
            raise InputError("%s not found: %s" % (label, path))
    scripts = list_repo_scripts(args.repo)
    if not scripts:
        raise InputError("no scripts under %s in %s" % (" or ".join(d + "/" for d in SCRIPT_DIRS), args.repo))
    texts = {path: read_text(os.path.join(args.repo, path)) for path in scripts}
    registry = read_registry(args.registry)
    rendered, cron_texts = read_rendered(args.rendered)
    return texts, registry, rendered, cron_texts


def report(problems):
    for problem in problems:
        warn(problem)


def run(args):
    try:
        texts, registry, rendered, cron_texts = load_inputs(args)
        model = load_repo_model(args.repo, texts)
        host_only = load_host_only_crons(args.repo)
    except InputError as err:
        warn(str(err))
        return EXIT_INPUT_MISSING
    problems = check_registry_coverage(find_generator_candidates(texts), registry, args.repo)
    if problems:
        report(problems)
        return EXIT_NOT_CONSERVED
    problems = find_unrendered_generators(registry, rendered)
    if problems:
        report(problems)
        return EXIT_RENDER_FAILED
    analysis = analyze_rendered(registry, rendered, cron_texts, model, host_only)
    generators = {row.path for row in registry if row.kind == "generator"}
    static_counts = {path: count_static_cron_lines(texts[path]) for path in sorted(generators) if path in texts}
    problems = (check_line_conservation(analysis.counts) + check_segment_conservation(analysis.counts)
                + check_rendered_count(static_counts, analysis.rendered_cron_lines))
    if problems:
        report(problems)
        return EXIT_NOT_CONSERVED
    write_outputs(args.out, analysis)
    return EXIT_OK


def parse_args(argv):
    parser = argparse.ArgumentParser(prog=PROG, description="List the cron entries that reach fyd_notify (spec 2026-12-03).")
    parser.add_argument("--repo", required=True, help="repo root")
    parser.add_argument("--registry", required=True, help="registry table (%s in the repo)" % REGISTRY_REL)
    parser.add_argument("--rendered", required=True, help="dir with rendered.tsv and the rendered cron files")
    parser.add_argument("--out", required=True, help="dir the four output files are written to")
    return parser.parse_args(argv)


def main(argv=None):
    return run(parse_args(sys.argv[1:] if argv is None else argv))


if __name__ == "__main__":
    sys.exit(main())
