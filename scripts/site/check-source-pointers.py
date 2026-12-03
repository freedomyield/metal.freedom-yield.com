#!/usr/bin/env python3
"""check-source-pointers.py — every number on the site names a JSON item that exists.

CHAIN: none — pure static analysis of repo files and the generated HTML. Reads
nothing outside the repo and the given directory, writes nothing, makes no
network call, runs no broadcast-capable command.
PRIME_DIRECTIVE: TESTNET-FIRST — safe (read-only static analysis).

WHY THIS EXISTS
---------------
Each number on the site carries `data-source-file` (a JSON feed) and
`data-source-pointer` (an RFC 6901 JSON Pointer into it). A component reads
the feed and draws the number from that pair. If the writer renames the item,
the pointer points at nothing, the number goes blank, and every other gate
stays green. That is the shape scripts/check-field-contracts.py already guards
for the feeds' readers (C3 in the site design); this gate guards the pairs in
the generated HTML.

WHAT IT CHECKS
--------------
Usage: python3 scripts/site/check-source-pointers.py [<dir>] [--repo=<path>]
  <dir>     directory of generated HTML (default: public). Everything under it
            is scanned except the top-level api/ and status/ directories.
  --repo    repository whose public/api/ holds the writer vocabulary (default:
            this script's own repository).

For every element carrying either attribute:
  * only one of the two attributes, or an empty value      -> FAIL
  * file is not a feed the repository knows                -> FAIL
  * the feed's schema or example cannot be read as JSON    -> FAIL
  * pointer is not valid RFC 6901, or a segment names no
    field in the feed's writer vocabulary                  -> FAIL

The writer vocabulary is the one check-field-contracts.py builds: the field
names of the feed's example file, its checked-in live file and its JSON
schema. The functions are imported from that script, which is not changed. The
vocabulary is a set of NAMES (check-field-contracts matches by name, not by
full path), so a segment is accepted when its name is in the set; an array
index (digits only) names no field and is accepted.

Everything unknown or unreadable fails (safe side): a feed with no
vocabulary, an unreadable HTML file, a missing directory.

Output: one line per FAIL `<file>:<line> <data-source-file> <data-source-pointer>`
on stdout, then a last line `<N> pairs` (`<N> pairs, <K> FAIL` when K > 0).

Exit codes:
  0  every pair resolves (0 pairs is a pass)
  1  at least one FAIL
  2  usage error / the directory or the contract script is missing
"""

import importlib.util
import json
import os
import re
import sys
from html.parser import HTMLParser

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
DEFAULT_REPO = os.path.abspath(os.path.join(SCRIPT_DIR, "..", ".."))
CONTRACT_SCRIPT = os.path.join(DEFAULT_REPO, "scripts", "check-field-contracts.py")
DEFAULT_DIR = "public"
IGNORED_TOP_DIRS = ("api", "status")
ATTR_FILE = "data-source-file"
ATTR_POINTER = "data-source-pointer"
ARRAY_INDEX_RE = re.compile(r"^(0|[1-9][0-9]*)$")
BAD_ESCAPE_RE = re.compile(r"~(?![01])")
NOTHING = "(none)"


def load_contract_module():
    """check-field-contracts.py as a module (its file name has a hyphen)."""
    sys.dont_write_bytecode = True
    spec = importlib.util.spec_from_file_location("check_field_contracts", CONTRACT_SCRIPT)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def is_readable_json(contract, path):
    """True when the file parses (a .jsonl file: every non-empty line parses)."""
    text = contract.read_text(path)
    if not text.strip():
        return False
    lines = text.splitlines() if path.endswith(".jsonl") else [text]
    try:
        for line in lines:
            if line.strip():
                json.loads(line)
    except ValueError:
        return False
    return True


def build_vocabulary(contract, repo):
    """({feed: set of field names}, set of feeds with an unreadable source file)."""
    shell, python, js = contract.collect_sources(repo, False)
    texts = [contract.read_text(p) for p in shell + python + js]
    artifacts = contract.discover_artifacts(repo, texts)
    vocabulary = {}
    unreadable = set()
    for feed, meta in artifacts.items():
        names = set()
        for path in meta["samples"] + meta["live"]:
            contract.keys_from_sample_file(path, names)
            if not is_readable_json(contract, path):
                unreadable.add(feed)
        for path in meta["schemas"]:
            contract.keys_from_schema_file(path, names)
            if not is_readable_json(contract, path):
                unreadable.add(feed)
        vocabulary[feed] = names
    return vocabulary, unreadable


def parse_pointer(pointer):
    """RFC 6901 pointer -> list of decoded segments, or None if not valid."""
    if not pointer.startswith("/") or BAD_ESCAPE_RE.search(pointer):
        return None
    return [s.replace("~1", "/").replace("~0", "~") for s in pointer[1:].split("/")]


def explain_failure(feed, pointer, vocabulary, unreadable):
    """Why this pair does not resolve, or "" when it does."""
    if not feed or not pointer:
        return "needs both %s and %s with a value" % (ATTR_FILE, ATTR_POINTER)
    if feed not in vocabulary:
        return "unknown feed"
    if feed in unreadable:
        return "a schema or example of the feed cannot be read"
    names = vocabulary[feed]
    if not names:
        return "the feed has no writer vocabulary"
    segments = parse_pointer(pointer)
    if segments is None:
        return "not a valid JSON Pointer"
    for segment in segments:
        if segment not in names and not ARRAY_INDEX_RE.match(segment):
            return "no field named %r in the feed" % segment
    return ""


class PairCollector(HTMLParser):
    """Collects (line, file, pointer) for every element with either attribute."""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.pairs = []

    def handle_starttag(self, tag, attrs):
        values = {name: (value or "") for name, value in attrs}
        if ATTR_FILE in values or ATTR_POINTER in values:
            self.pairs.append((self.getpos()[0], values.get(ATTR_FILE), values.get(ATTR_POINTER)))


def find_html_files(root):
    found = []
    for dirpath, dirnames, filenames in os.walk(root):
        if os.path.abspath(dirpath) == os.path.abspath(root):
            dirnames[:] = [d for d in dirnames if d not in IGNORED_TOP_DIRS]
        dirnames.sort()
        found += [os.path.join(dirpath, f) for f in sorted(filenames) if f.endswith(".html")]
    return found


def check_html_file(path, vocabulary, unreadable):
    """List of (line, file, pointer, reason) failures in one HTML file."""
    try:
        with open(path, encoding="utf-8", errors="replace") as handle:
            text = handle.read()
    except OSError:
        return [(0, NOTHING, NOTHING, "the file cannot be read")], 0
    collector = PairCollector()
    collector.feed(text)
    collector.close()
    failures = []
    for line, feed, pointer in collector.pairs:
        reason = explain_failure(feed, pointer, vocabulary, unreadable)
        if reason:
            failures.append((line, feed or NOTHING, pointer or NOTHING, reason))
    return failures, len(collector.pairs)


def parse_args(argv):
    directory, repo = DEFAULT_DIR, DEFAULT_REPO
    positional = []
    for arg in argv[1:]:
        if arg.startswith("--repo="):
            repo = os.path.abspath(arg.split("=", 1)[1])
        elif arg in ("-h", "--help"):
            sys.stdout.write(__doc__)
            sys.exit(0)
        elif arg.startswith("-") or len(positional) == 1:
            sys.stderr.write("ERROR: unknown arg: %s\n" % arg)
            sys.exit(2)
        else:
            positional.append(arg)
    return (positional[0] if positional else directory), repo


def main(argv):
    directory, repo = parse_args(argv)
    if not os.path.isdir(directory):
        sys.stderr.write("ERROR: not a directory: %s\n" % directory)
        return 2
    if not os.path.isfile(CONTRACT_SCRIPT):
        sys.stderr.write("ERROR: scripts/check-field-contracts.py not found\n")
        return 2
    vocabulary, unreadable = build_vocabulary(load_contract_module(), repo)

    total_pairs = 0
    failed = 0
    for path in find_html_files(directory):
        failures, pair_count = check_html_file(path, vocabulary, unreadable)
        total_pairs += pair_count
        failed += len(failures)
        for line, feed, pointer, reason in failures:
            print("%s:%d %s %s  (%s)" % (os.path.relpath(path, directory), line, feed, pointer, reason))
    print("%d pairs" % total_pairs + (", %d FAIL" % failed if failed else ""))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
