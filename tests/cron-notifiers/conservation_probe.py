#!/usr/bin/env python3
"""conservation_probe.py — print what the two conservation checks of list_cron_notifiers.py answer, for test-cron-notifiers.sh.

Usage: python3 -I conservation_probe.py <tool .py> <repo> <registry> <rendered dir> <out dir>
It loads the tool from the given path (a mutated copy when the mutant runner points at one) and prints `key=value` lines:
  line_ok / segment_ok          problems returned for counts that add up (must be 0)
  line_bad / segment_bad        problems returned for counts that do not add up (must be 1)
  run_clean_rc                  exit code of the tool's run() on the fixture as it is (must be 0)
  run_extra_line_rc / _segment_rc   exit code when analyze_rendered reports one line / one segment more than its exits hold (must be 3)
  run_extra_line_msg / _segment_msg the first word of the message that run() wrote on stderr
Nothing here changes the tool; run() is called with analyze_rendered wrapped in this process only."""
import argparse
import contextlib
import importlib.util
import io
import sys


def load_tool(path):
    spec = importlib.util.spec_from_file_location("list_cron_notifiers_under_test", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def run_with_extra(tool, args, key):
    """Run the tool with `key` counted once more than the exits hold -> (exit code, stderr text)."""
    original = tool.analyze_rendered

    def analyze_with_extra(*arguments):
        analysis = original(*arguments)
        analysis.counts[key] += 1
        return analysis

    tool.analyze_rendered = analyze_with_extra
    stderr = io.StringIO()
    try:
        with contextlib.redirect_stderr(stderr):
            code = tool.run(args)
    finally:
        tool.analyze_rendered = original
    return code, stderr.getvalue()


def main(argv):
    tool = load_tool(argv[0])
    args = argparse.Namespace(repo=argv[1], registry=argv[2], rendered=argv[3], out=argv[4])
    lines = dict.fromkeys(("lines", "blank", "comment", "env", "cron", "unknown_lines"), 0)
    lines.update(lines=3, blank=1, comment=1, cron=1)
    segments = dict.fromkeys(("segments", "frame", "harmless", "entry", "unknown_segments"), 0)
    segments.update(segments=3, frame=1, harmless=1, entry=1)
    print("line_ok=%d" % len(tool.check_line_conservation(lines)))
    print("segment_ok=%d" % len(tool.check_segment_conservation(segments)))
    lines["lines"] += 1
    segments["segments"] += 1
    print("line_bad=%d" % len(tool.check_line_conservation(lines)))
    print("segment_bad=%d" % len(tool.check_segment_conservation(segments)))
    stderr = io.StringIO()
    with contextlib.redirect_stderr(stderr):
        print("run_clean_rc=%d" % tool.run(args))
    for name, key in (("line", "lines"), ("segment", "segments")):
        code, text = run_with_extra(tool, args, key)
        print("run_extra_%s_rc=%d" % (name, code))
        print("run_extra_%s_msg=%s" % (name, (text.split() or ["none"])[1] if text else "none"))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
